import Foundation
import GRDB
@testable import PromptPanel
#if canImport(XCTest)
import XCTest
#endif
#if canImport(Testing) && PROMPTPANEL_SWIFT_TESTING
import Testing
#endif

// 数据安全与同步可靠性的回归用例。每个用例对应一个曾经真实存在的缺陷。

private struct ExpectationFailure: LocalizedError {
    let message: String
    let line: UInt
    var errorDescription: String? { "\(message)（第 \(line) 行）" }
}

private func expect(_ condition: @autoclosure () throws -> Bool, _ message: String, line: UInt = #line) throws {
    guard try condition() else { throw ExpectationFailure(message: message, line: line) }
}

private func require<T>(_ value: @autoclosure () throws -> T?, _ message: String = "缺少预期的值", line: UInt = #line) throws -> T {
    guard let value = try value() else { throw ExpectationFailure(message: message, line: line) }
    return value
}

/// 一台“设备”：独立的数据库与同步服务。
private final class Device {
    let directory: URL
    let manager: DatabaseManager
    let projects: ProjectRepository
    let entries: EntryRepository
    let sync: CloudSyncService

    init() throws {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("PromptPanelReliability-\(UUID().uuidString)", isDirectory: true)
        manager = try DatabaseManager(url: directory.appendingPathComponent("promptpanel.db"))
        projects = ProjectRepository(dbQueue: manager.dbQueue)
        entries = EntryRepository(dbQueue: manager.dbQueue)
        sync = CloudSyncService(dbQueue: manager.dbQueue)
    }

    deinit { try? FileManager.default.removeItem(at: directory) }

    func addEntries(_ count: Int, prefix: String = "e") throws -> [Entry] {
        let project = try require(projects.fetchDefault())
        return try (1...count).map { index in
            let entry = Entry(id: "\(prefix)-\(index)", projectId: project.id, title: "标题 \(index)", content: "正文 \(index)")
            try entries.create(entry)
            return entry
        }
    }

    func rawEntry(_ id: String) throws -> Entry? {
        try manager.dbQueue.read { db in try Entry.fetchOne(db, key: id) }
    }

    func meta(_ key: String) throws -> String? {
        try manager.dbQueue.read { db in
            try String.fetchOne(db, sql: "SELECT value FROM sync_metadata WHERE key = ?", arguments: [key])
        }
    }

    func envelope(
        entries: [Entry],
        versions: [EntryVersion] = []
    ) -> CloudSyncEnvelope {
        CloudSyncEnvelope(deviceId: "other", exportedAt: Date(), projects: [], entries: entries, versions: versions)
    }
}

private extension CloudSyncSummary {
    func expectNoProtection(line: UInt = #line) throws {
        try expect(protectedEntriesCount == 0, "已确认的删除被误拦 \(protectedEntriesCount) 条", line: line)
    }
}

enum ReliabilityRegressionSuite {
    static func deletionConfirmedByServerIsApplied() throws {
        let device = try Device()
        let seeded = try device.addEntries(4)
        let later = Date().addingTimeInterval(60)
        let tombstones = seeded.map { entry -> Entry in
            var deleted = entry
            deleted.deletedAt = later
            deleted.updatedAt = later
            return deleted
        }

        // 文件通道没有服务端把关：同样的数据应被拦下。
        let guarded = try device.sync.mergeRemoteEnvelope(device.envelope(entries: tombstones))
        try expect(guarded.protectedEntriesCount == 4, "文件通道的异常批量删除必须被拦截")

        // 服务端确认过的删除必须生效，否则在另一台设备上清理的词条会被全部推回去。
        let evenLater = Date().addingTimeInterval(120)
        let confirmed = tombstones.map { entry -> Entry in
            var copy = entry
            copy.deletedAt = evenLater
            copy.updatedAt = evenLater
            return copy
        }
        let applied = try device.sync.mergeRemoteEnvelope(device.envelope(entries: confirmed), fromServer: true)
        try expect(applied.entriesDeleted == 4 && applied.protectedEntriesCount == 0, "服务端确认的删除必须生效")
        try expect(try device.entries.fetchAll().isEmpty, "删除后本地不应再有活跃词条")
    }

    static func gradualDeletionsAreNotTreatedAsAnomaly() throws {
        let device = try Device()
        _ = try device.addEntries(20)
        // 长期逐条删到只剩几条属于正常使用；曾经的“历史最高条数”规则会让之后每次删除都被还原。
        try device.manager.dbQueue.write { db in
            try db.execute(sql: "INSERT OR REPLACE INTO sync_metadata (key, value, updated_at) VALUES ('high_water_active_entries', '500', ?)", arguments: [Date()])
        }
        let later = Date().addingTimeInterval(60)
        var deleted = try require(device.rawEntry("e-1"))
        deleted.deletedAt = later
        deleted.updatedAt = later
        var second = try require(device.rawEntry("e-2"))
        second.deletedAt = later
        second.updatedAt = later
        let summary = try device.sync.mergeRemoteEnvelope(device.envelope(entries: [deleted, second]))
        try expect(summary.entriesDeleted == 2 && summary.protectedEntriesCount == 0, "少量删除不应触发防丢拦截")
    }

    static func editsAlwaysOutrankPreviousTimestamp() throws {
        let device = try Device()
        let project = try require(device.projects.fetchDefault())
        // 另一台设备的时钟快了一小时。
        let ahead = Date().addingTimeInterval(3600)
        try device.entries.create(Entry(id: "skew", projectId: project.id, title: "旧", content: "旧", updatedAt: ahead))
        var last = try require(device.rawEntry("skew")).updatedAt

        func expectAdvanced(_ action: String) throws {
            let now = try require(device.rawEntry("skew")).updatedAt
            try expect(now > last, "\(action) 后 updatedAt 必须严格变大，否则同步时会输给旧数据")
            last = now
        }
        _ = try device.entries.updateEditableFields(
            id: "skew", title: "新", content: "新", type: "prompt", projectId: project.id, tags: [], isPinned: false
        )
        try expectAdvanced("编辑")
        try device.entries.setPinned(id: "skew", isPinned: true)
        try expectAdvanced("置顶")
        try device.entries.setType(id: "skew", type: "todo")
        try expectAdvanced("改类型")
        try device.entries.setCompleted(id: "skew", isCompleted: true)
        try expectAdvanced("完成")
        let target = Project(name: "目标分组")
        try device.projects.create(target)
        try expect(try device.entries.moveEntries(ids: ["skew"], toProjectId: target.id) == 1, "应移动一条")
        try expectAdvanced("移动")
        try expect(try device.entries.deleteCompleted(ids: ["skew"]) == 1, "应清理一条")
        try expectAdvanced("清理")
    }

    static func pinToggleKeepsNewerContent() throws {
        let device = try Device()
        _ = try device.addEntries(1)
        let project = try require(device.projects.fetchDefault())
        _ = try device.entries.updateEditableFields(
            id: "e-1", title: "标题 1", content: "刚在主窗口写的新内容", type: "prompt", projectId: project.id, tags: [], isPinned: false
        )
        // 面板拿着旧快照切换置顶。
        try device.entries.setPinned(id: "e-1", isPinned: true)
        let entry = try require(device.entries.fetchById("e-1"))
        try expect(entry.content == "刚在主窗口写的新内容" && entry.isPinned, "切换置顶不得覆盖更新的正文")
    }

    static func staleSheetSavePreservesConcurrentText() throws {
        let device = try Device()
        _ = try device.addEntries(1)
        let opened = try require(device.entries.fetchById("e-1"))
        _ = try device.entries.updateEditableFields(
            id: "e-1", title: "标题 1", content: "弹窗打开期间同步下来的内容", type: "prompt",
            projectId: opened.projectId, tags: [], isPinned: false, recordVersion: false
        )
        _ = try device.entries.updateEditableFields(
            id: "e-1", title: "标题 1", content: "弹窗里写的内容", type: "prompt",
            projectId: opened.projectId, tags: [], isPinned: false, expectedUpdatedAt: opened.updatedAt
        )
        let texts = try device.entries.fetchVersions(forEntryId: "e-1").map(\.content)
        try expect(texts.contains("弹窗打开期间同步下来的内容"), "被覆盖的内容必须能在历史版本里找回")
        try expect(try device.entries.fetchById("e-1")?.content == "弹窗里写的内容", "以用户最后保存的为准")
    }

    static func equalTimestampConflictConvergesToServer() throws {
        let device = try Device()
        _ = try device.addEntries(1)
        let local = try require(device.rawEntry("e-1"))
        var remote = local
        remote.content = "服务端的内容"
        _ = try device.sync.mergeRemoteEnvelope(device.envelope(entries: [remote]), fromServer: true)
        try expect(try device.entries.fetchById("e-1")?.content == "服务端的内容", "时间戳相同时应以服务端为准")
        let texts = try device.entries.fetchVersions(forEntryId: "e-1").map(\.content)
        try expect(texts.contains(local.content), "落败的本地内容必须留在历史版本")
    }

    static func remoteHistoryIsImportedWithoutDuplicates() throws {
        let device = try Device()
        _ = try device.addEntries(1)
        let later = Date().addingTimeInterval(60)
        var remote = try require(device.rawEntry("e-1"))
        remote.content = "第二版"
        remote.updatedAt = later
        let remoteVersion = EntryVersion(
            id: "remote-v2", entryId: "e-1", versionNumber: 2, title: remote.title,
            content: "第二版", changeNote: "手机编辑", createdAt: later
        )
        _ = try device.sync.mergeRemoteEnvelope(device.envelope(entries: [remote], versions: [remoteVersion]), fromServer: true)
        let versions = try device.entries.fetchVersions(forEntryId: "e-1")
        try expect(versions.count == 2, "同一段文字不应既有真实版本又有自动快照，实际 \(versions.count) 条")
        try expect(versions.contains { $0.id == "remote-v2" }, "必须保留远端真实的版本记录")
    }

    static func fileChannelCursorAndAuthorization() async throws {
        let device = try Device()
        let fileA = device.directory.appendingPathComponent("a.json").path
        let fileB = device.directory.appendingPathComponent("b.json").path
        _ = try device.addEntries(4)
        _ = try await device.sync.syncNow(endpoint: fileA, apiKey: "")

        // 文件与本机都没变化时直接返回，不重写文件。
        let idle = try await device.sync.syncNow(endpoint: fileA, apiKey: "", isAutoSync: true)
        try expect(idle.direction == .alignedNoChange && idle.pushedChangesCount == 0, "无变化时应跳过写入")

        // 换到新目标先“仅拉取”，之后双向同步必须把本机内容推过去。
        try Data(contentsOf: URL(fileURLWithPath: fileA)).write(to: URL(fileURLWithPath: fileB))
        _ = try device.addEntries(1, prefix: "new")
        _ = try await device.sync.syncNow(endpoint: fileB, apiKey: "", actionMode: .pullOnly)
        try expect(try device.sync.pendingSyncState().hasPendingLocalChanges, "仅拉取不能把未推送的改动标记为已同步")
        _ = try await device.sync.syncNow(endpoint: fileB, apiKey: "", isAutoSync: true)
        let pushed = try CloudSyncService.makeDecoder().decode(
            CloudSyncEnvelope.self, from: Data(contentsOf: URL(fileURLWithPath: fileB))
        )
        try expect(pushed.entries.contains { $0.id == "new-1" }, "仅拉取之后的改动必须仍能推送")

        // 批量删除授权保存在数据库里，失败后重试仍然有效，成功后清除。
        for index in 1...3 { try device.entries.setCompleted(id: "e-\(index)", isCompleted: true) }
        _ = try device.entries.deleteCompleted(ids: ["e-1", "e-2", "e-3"])
        let unreachable = "http://127.0.0.1:1/v1/sync"
        _ = try? await device.sync.syncNow(endpoint: unreachable, apiKey: "reliability-token")
        try expect(try device.meta(SyncMetadataKey.pendingAllowMassDelete) == "1", "推送失败后授权必须保留")
        _ = try await device.sync.syncNow(endpoint: fileB, apiKey: "")
        try expect(try device.meta(SyncMetadataKey.pendingAllowMassDelete) == nil, "推送成功后授权应清除")
    }

    static func fileSyncDirectoryAliases() async throws {
        let device = try Device()
        let fm = FileManager.default
        let folder = device.directory.appendingPathComponent("real", isDirectory: true)
        let alias = device.directory.appendingPathComponent("alias", isDirectory: true)
        try fm.createDirectory(at: folder, withIntermediateDirectories: false)
        try fm.createSymbolicLink(at: alias, withDestinationURL: folder)
        let file = folder.appendingPathComponent("nested/shared #1.json")
        let viaAlias = alias.appendingPathComponent("nested/shared #1.json")

        // First sync must create both the subdirectory and the file.
        _ = try device.addEntries(1)
        let first = try await device.sync.syncNow(endpoint: viaAlias.path, apiKey: "")
        try expect(first.pushedChangesCount > 0, "首次同步应写入新文件")
        let target = try require(device.meta(SyncMetadataKey.lastSyncedTargetKey))
        let original = try Data(contentsOf: file)
        for endpoint in [viaAlias.path, file.path, viaAlias.absoluteString] {
            let idle = try await device.sync.syncNow(endpoint: endpoint, apiKey: "", isAutoSync: true)
            try expect(idle.direction == .alignedNoChange && idle.pushedChangesCount == 0, "目录别名不应触发重复写入")
            try expect(try device.meta(SyncMetadataKey.lastSyncedTargetKey) == target, "目标标识应保持稳定")
            try expect(try Data(contentsOf: file) == original, "未修改时同步文件必须保持原样")
        }

        _ = try device.addEntries(1, prefix: "edited")
        let edited = try await device.sync.syncNow(endpoint: file.path, apiKey: "", isAutoSync: true)
        try expect(edited.pushedChangesCount > 0, "通过真实路径同步时仍须推送本地修改")
        let updated = try CloudSyncService.makeDecoder().decode(CloudSyncEnvelope.self, from: Data(contentsOf: viaAlias))
        try expect(updated.entries.contains { $0.id == "edited-1" }, "通过别名应能读到新内容")

        // Identical bytes and a matching filename do not make a different directory the same target.
        let other = device.directory.appendingPathComponent(file.lastPathComponent)
        try fm.copyItem(at: file, to: other)
        let switched = try await device.sync.syncNow(endpoint: other.path, apiKey: "", isAutoSync: true)
        try expect(switched.pushedChangesCount > 0, "切换到另一目录的同名文件必须独立同步")
        try expect(try device.meta(SyncMetadataKey.lastSyncedTargetKey) != target, "不同目录不能共用同步游标")
    }

    static func confirmedDeletionsReachThirdDeviceViaFile() async throws {
        let (a, b, c) = (try Device(), try Device(), try Device())
        let file = a.directory.appendingPathComponent("shared.json").path
        _ = try a.addEntries(8)
        for device in [a, b, c] { _ = try await device.sync.syncNow(endpoint: file, apiKey: "") }

        for index in 1...6 { try a.entries.setCompleted(id: "e-\(index)", isCompleted: false) }
        for index in 1...6 { try a.entries.delete(id: "e-\(index)") }
        try await a.sync.syncNow(endpoint: file, apiKey: "", allowMassDelete: true).expectNoProtection()
        // A 再改一次，文件被重写，整份授权标记随之消失。
        _ = try a.addEntries(1, prefix: "later")
        _ = try await a.sync.syncNow(endpoint: file, apiKey: "")
        _ = try b.addEntries(1, prefix: "from-b")
        try await b.sync.syncNow(endpoint: file, apiKey: "").expectNoProtection()
        try await c.sync.syncNow(endpoint: file, apiKey: "").expectNoProtection()
        _ = try await a.sync.syncNow(endpoint: file, apiKey: "")
        for device in [a, b, c] {
            try expect(try device.entries.fetchAll().count == 4, "确认过的删除必须传到每台设备，且不得复活")
        }
    }

    static func unchangedRecordsAreNotReportedAsUpdated() throws {
        let device = try Device()
        _ = try device.addEntries(200)
        let data = try CloudSyncService.makeEncoder().encode(device.sync.buildLocalEnvelope())
        let decoded = try CloudSyncService.makeDecoder().decode(CloudSyncEnvelope.self, from: data)
        let summary = try device.sync.mergeRemoteEnvelope(decoded, fromServer: true)
        try expect(!summary.hasAnyLocalMutation, "内容没变时不应报告更新，实际 \(summary.entriesUpdated) 条")
    }

    @MainActor
    static func externalUpdatesReachIdleEditor() throws {
        let device = try Device()
        _ = try device.addEntries(2)
        let settings = SettingsRepository(dbQueue: device.manager.dbQueue)
        let logs = LogRepository(dbQueue: device.manager.dbQueue)
        let appState = AppState()
        let viewModel = MainWindowViewModel(
            appState: appState, projectRepository: device.projects, entryRepository: device.entries,
            settingsRepository: settings, logRepository: logs, permissionService: PermissionService(),
            loginItemService: LoginItemService(),
            storageMaintenanceService: StorageMaintenanceService(
                dbQueue: device.manager.dbQueue, logRepository: logs, databaseURL: device.manager.databaseURL
            ),
            updaterService: UpdaterService(), launchRecoveryReport: nil
        )
        defer { viewModel.cancelPendingBackgroundTasks() }
        let opened = try require(device.entries.fetchById("e-1"))
        viewModel.syncInlineDraft(with: opened)

        // 没有打字时，外部更新要直接进入编辑区，离开时也不能写回旧内容。
        _ = try device.entries.updateEditableFields(
            id: "e-1", title: "别处的标题", content: "别处的正文", type: "note", projectId: opened.projectId, tags: ["新"], isPinned: true
        )
        try expect(viewModel.commitPendingInlineChangesIfNeeded(), "没有修改时应直接通过")
        try expect(try device.entries.fetchById("e-1")?.content == "别处的正文", "旧草稿不得覆盖外部更新")
        viewModel.syncInlineDraft(with: try require(device.entries.fetchById("e-1")))
        try expect(viewModel.inlineDraftContent == "别处的正文" && viewModel.inlineDraftIsPinned, "编辑区应跟上外部更新")

        // 正在改正文时，只写正文，标签和置顶保留外部的新值。
        viewModel.inlineDraftContent = "我正在写"
        let current = try require(device.entries.fetchById("e-1"))
        _ = try device.entries.updateEditableFields(
            id: "e-1", title: "再次更新的标题", content: current.content, type: "note", projectId: current.projectId, tags: ["新", "外部"], isPinned: false
        )
        try expect(viewModel.commitPendingInlineChangesIfNeeded(), "应保存成功")
        let saved = try require(device.entries.fetchById("e-1"))
        try expect(saved.content == "我正在写" && saved.title == "再次更新的标题", "只应写回用户改过的字段")
        try expect(saved.tags == ["新", "外部"] && !saved.isPinned, "外部改过的标签与置顶不得被还原")
    }

    static func backupReasonsDoNotOverlap() throws {
        let device = try Device()
        let backups = Constants.backupDirectory(for: device.manager.databaseURL)
        try FileManager.default.createDirectory(at: backups, withIntermediateDirectories: true)
        let guardBackup = backups.appendingPathComponent("promptpanel-2020-01-01T00-00-00Z-sync-guard-ABCDEF12.sqlite")
        try Data("x".utf8).write(to: guardBackup)
        let maintenance = StorageMaintenanceService(
            dbQueue: device.manager.dbQueue,
            logRepository: LogRepository(dbQueue: device.manager.dbQueue),
            databaseURL: device.manager.databaseURL
        )
        // 刚生成过防丢备份，不应让普通同步备份误以为自己也刚备份过。
        try expect(try maintenance.createSyncSafetyBackupIfNeeded() != nil, "普通同步备份不应被防丢备份抑制")
        try expect(FileManager.default.fileExists(atPath: guardBackup.path), "清理普通同步备份不得删掉防丢备份")
    }

    static func unreadableStoreIsNotReplaced() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("PromptPanelReliability-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = directory.appendingPathComponent("promptpanel.db")
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
            try? FileManager.default.removeItem(at: directory)
        }
        do {
            let manager = try DatabaseManager(url: url)
            try manager.dbQueue.close()
        }
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: url.path)
        var threw = false
        do { _ = try DatabaseManager(url: url) } catch { threw = true }
        try expect(threw, "打不开数据库时应报错")
        try expect(FileManager.default.fileExists(atPath: url.path), "权限错误不等于损坏，原文件必须留在原处")
    }

    static func hashtagExtractionKeepsFormatting() throws {
        let result = HashtagExtractor.extract(from: "  if a  ==  b #todo\n\n    return #x1 done\n#only")
        try expect(result.text == "if a  ==  b\n\n    return done", "缩进与连续空格必须保留：\(result.text)")
        try expect(result.tags == ["todo", "x1", "only"], "标签解析错误：\(result.tags)")
        let mobile = HashtagExtractor.extract(from: "跟进 ＃PromptPanelAndroid #PromptPanelDesktop ＃123456789🌱成长")
        try expect(mobile.text == "跟进", "全角标签不应留在正文里")
        try expect(mobile.tags == ["PromptPanelAndroid", "PromptPanelDesktop", "123456789🌱成长"], "跨端保留完整的长标签")
        try expect(HashtagExtractor.extract(from: "a#b ## 标题 ＃＃ 小标题").tags.isEmpty, "词中井号与 Markdown 标题不是标签")
    }

    /// 与真实服务端联调：设置 `PROMPTPANEL_E2E_SYNC_URL` 后才运行，见 server/README.md。
    static func twoDevicesAgainstRealServer() async throws {
        guard let endpoint = ProcessInfo.processInfo.environment["PROMPTPANEL_E2E_SYNC_URL"], !endpoint.isEmpty else { return }
        let token = "e2e-\(UUID().uuidString.lowercased())"
        let mac = try Device()
        let laptop = try Device()
        _ = try mac.addEntries(12)
        _ = try await mac.sync.syncNow(endpoint: endpoint, apiKey: token)
        _ = try await laptop.sync.syncNow(endpoint: endpoint, apiKey: token)
        try expect(try laptop.entries.fetchAll().count == 12, "第二台设备应拉到全部词条")

        // 用户在 A 上清理大半，B 拉取后必须一致，且不能把它们推回去。
        for index in 1...9 { try mac.entries.delete(id: "e-\(index)") }
        _ = try await mac.sync.syncNow(endpoint: endpoint, apiKey: token)
        _ = try await laptop.sync.syncNow(endpoint: endpoint, apiKey: token)
        try expect(try laptop.entries.fetchAll().count == 3, "B 应接受已确认的删除")
        _ = try await mac.sync.syncNow(endpoint: endpoint, apiKey: token)
        try expect(try mac.entries.fetchAll().count == 3, "删除的词条不得复活")

        // 两边同时改同一条，最终一致，且两份文字都在历史里。
        let project = try require(mac.projects.fetchDefault()).id
        _ = try mac.entries.updateEditableFields(id: "e-10", title: "A", content: "A 写的", type: "prompt", projectId: project, tags: [], isPinned: false)
        let laptopProject = try require(laptop.entries.fetchById("e-10")).projectId
        // 时间戳精度是毫秒；错开一点，确保 B 的修改确实更晚，而不是同一毫秒的平局。
        try await Task.sleep(nanoseconds: 5_000_000)
        _ = try laptop.entries.updateEditableFields(id: "e-10", title: "B", content: "B 写的", type: "prompt", projectId: laptopProject, tags: [], isPinned: false)
        for _ in 0..<2 {
            _ = try await mac.sync.syncNow(endpoint: endpoint, apiKey: token)
            _ = try await laptop.sync.syncNow(endpoint: endpoint, apiKey: token)
        }
        for device in [mac, laptop] {
            let resolved = try require(device.entries.fetchById("e-10"))
            try expect(resolved.content == "B 写的", "较晚的修改应胜出，实际 \(resolved.content) \(resolved.updatedAt.timeIntervalSince1970)")
            let texts = try device.entries.fetchVersions(forEntryId: "e-10").map(\.content)
            try expect(texts.contains("A 写的") && texts.contains("B 写的"), "两份修改都应能找回")
        }
        // 强制推送后立刻编辑，新内容不能被云端抬高过的时间戳压回去。
        _ = try await mac.sync.syncNow(endpoint: endpoint, apiKey: token, actionMode: .forcePushLocal)
        _ = try mac.entries.updateEditableFields(id: "e-11", title: "刚改", content: "强推后马上写的", type: "prompt", projectId: project, tags: [], isPinned: false)
        _ = try await mac.sync.syncNow(endpoint: endpoint, apiKey: token)
        _ = try await laptop.sync.syncNow(endpoint: endpoint, apiKey: token)
        for device in [mac, laptop] {
            try expect(try device.entries.fetchById("e-11")?.content == "强推后马上写的", "强制推送后的编辑不得被还原")
        }
        let idle = try await laptop.sync.syncNow(endpoint: endpoint, apiKey: token, isAutoSync: true)
        try expect(idle.pushedChangesCount == 0, "收敛后不应继续互相推送")
    }
}

#if canImport(XCTest)
final class ReliabilityRegressionTests: XCTestCase {
    func testDeletionConfirmedByServerIsApplied() throws { try ReliabilityRegressionSuite.deletionConfirmedByServerIsApplied() }
    func testGradualDeletions() throws { try ReliabilityRegressionSuite.gradualDeletionsAreNotTreatedAsAnomaly() }
    func testMonotonicTimestamps() throws { try ReliabilityRegressionSuite.editsAlwaysOutrankPreviousTimestamp() }
    func testPinToggleKeepsNewerContent() throws { try ReliabilityRegressionSuite.pinToggleKeepsNewerContent() }
    func testStaleSheetSave() throws { try ReliabilityRegressionSuite.staleSheetSavePreservesConcurrentText() }
    func testEqualTimestampConflict() throws { try ReliabilityRegressionSuite.equalTimestampConflictConvergesToServer() }
    func testRemoteHistoryImport() throws { try ReliabilityRegressionSuite.remoteHistoryIsImportedWithoutDuplicates() }
    func testFileChannelCursor() async throws { try await ReliabilityRegressionSuite.fileChannelCursorAndAuthorization() }
    func testFileSyncDirectoryAliases() async throws { try await ReliabilityRegressionSuite.fileSyncDirectoryAliases() }
    func testConfirmedDeletionsReachThirdDevice() async throws { try await ReliabilityRegressionSuite.confirmedDeletionsReachThirdDeviceViaFile() }
    func testUnchangedRecords() throws { try ReliabilityRegressionSuite.unchangedRecordsAreNotReportedAsUpdated() }
    @MainActor func testExternalUpdatesReachIdleEditor() throws { try ReliabilityRegressionSuite.externalUpdatesReachIdleEditor() }
    func testBackupReasons() throws { try ReliabilityRegressionSuite.backupReasonsDoNotOverlap() }
    func testUnreadableStore() throws { try ReliabilityRegressionSuite.unreadableStoreIsNotReplaced() }
    func testHashtagExtraction() throws { try ReliabilityRegressionSuite.hashtagExtractionKeepsFormatting() }
    func testTwoDevicesAgainstRealServer() async throws { try await ReliabilityRegressionSuite.twoDevicesAgainstRealServer() }
}
#endif

#if canImport(Testing) && PROMPTPANEL_SWIFT_TESTING
@Suite(.serialized)
struct ReliabilityRegressionSwiftTestingSuite {
    @Test func deletionConfirmedByServerIsApplied() throws { try ReliabilityRegressionSuite.deletionConfirmedByServerIsApplied() }
    @Test func gradualDeletions() throws { try ReliabilityRegressionSuite.gradualDeletionsAreNotTreatedAsAnomaly() }
    @Test func monotonicTimestamps() throws { try ReliabilityRegressionSuite.editsAlwaysOutrankPreviousTimestamp() }
    @Test func pinToggleKeepsNewerContent() throws { try ReliabilityRegressionSuite.pinToggleKeepsNewerContent() }
    @Test func staleSheetSave() throws { try ReliabilityRegressionSuite.staleSheetSavePreservesConcurrentText() }
    @Test func equalTimestampConflict() throws { try ReliabilityRegressionSuite.equalTimestampConflictConvergesToServer() }
    @Test func remoteHistoryImport() throws { try ReliabilityRegressionSuite.remoteHistoryIsImportedWithoutDuplicates() }
    @Test func fileChannelCursor() async throws { try await ReliabilityRegressionSuite.fileChannelCursorAndAuthorization() }
    @Test func fileSyncDirectoryAliases() async throws { try await ReliabilityRegressionSuite.fileSyncDirectoryAliases() }
    @Test func confirmedDeletionsReachThirdDevice() async throws { try await ReliabilityRegressionSuite.confirmedDeletionsReachThirdDeviceViaFile() }
    @Test func unchangedRecords() throws { try ReliabilityRegressionSuite.unchangedRecordsAreNotReportedAsUpdated() }
    @Test @MainActor func externalUpdatesReachIdleEditor() throws { try ReliabilityRegressionSuite.externalUpdatesReachIdleEditor() }
    @Test func backupReasons() throws { try ReliabilityRegressionSuite.backupReasonsDoNotOverlap() }
    @Test func unreadableStore() throws { try ReliabilityRegressionSuite.unreadableStoreIsNotReplaced() }
    @Test func hashtagExtraction() throws { try ReliabilityRegressionSuite.hashtagExtractionKeepsFormatting() }
    @Test func twoDevicesAgainstRealServer() async throws { try await ReliabilityRegressionSuite.twoDevicesAgainstRealServer() }

    #if PROMPTPANEL_ANDROID_INTEROP
    // Invoked only by the isolated Android harness. Start with a fresh Mac
    // database at every step so that no assertion can pass from cached data.
    @Test func androidPeer() async throws {
        let env = ProcessInfo.processInfo.environment
        let step = try require(env["PP_PEER_STEP"])
        let runID = try require(env["PP_PEER_RUN"])
        let port = try require(env["PP_PEER_PORT"].flatMap(UInt16.init))
        try expect(runID.count == 32 && runID.allSatisfy(\.isHexDigit), "测试编号无效")
        let endpoint = "http://127.0.0.1:\(port)/v1/sync"
        let token = "interop-" + runID
        let mac = try Device()
        _ = try await mac.sync.syncNow(endpoint: endpoint, apiKey: token)
        let rows = try mac.entries.fetchAll().filter { $0.tags.contains("PromptPanelAndroid") }
        try expect(rows.count == 1, "应该只收到一条带测试标签的便签")
        let row = try require(rows.first)
        try expect(row.tags == ["PromptPanelAndroid", "PromptPanelDesktop", "123456789🌱成长"], "长标签跨端应保持完整")
        let title: String
        let body: String
        switch step {
        case "pairStart":
            try expect(row.title == "跨端原文" && row.content == "跨端原文", "手机改标题前的快照不符")
            title = row.title
            body = "电脑先改正文"
        case "pairBody":
            try expect(row.title == "手机先改标题" && row.content == "电脑先改正文", "手机标题和电脑正文应同时保留")
            title = "电脑再改标题"
            body = row.content
        case "pairTitle":
            try expect(row.title == "电脑再改标题" && row.content == "手机再改正文", "电脑标题和手机正文应同时保留")
            let history = try mac.entries.fetchVersions(forEntryId: row.id)
            for text in ["跨端原文", "电脑先改正文", "手机再改正文"] {
                try expect(history.contains { $0.content == text }, "历史缺少一版正文")
            }
            print("PASS Mac " + step)
            return
        default:
            throw ExpectationFailure(message: "未知联调步骤", line: #line)
        }
        _ = try mac.entries.updateEditableFields(id: row.id, title: title, content: body, type: row.type,
                                                 projectId: row.projectId, tags: row.tags, isPinned: row.isPinned)
        _ = try await mac.sync.syncNow(endpoint: endpoint, apiKey: token)
        print("PASS Mac " + step)
    }
    #endif
}
#endif
