import AppKit
import Combine
import Foundation
import GRDB
import KeyboardShortcuts
@testable import PromptPanel

#if canImport(XCTest)
import XCTest
#endif
#if canImport(Testing) && PROMPTPANEL_SWIFT_TESTING
import Testing
#endif

private struct TestAssertionError: LocalizedError {
    let message: String
    let file: StaticString
    let line: UInt

    var errorDescription: String? {
        "\(file):\(line): \(message)"
    }
}

private func check(
    _ condition: @autoclosure () throws -> Bool,
    _ message: @autoclosure () -> String = "Assertion failed",
    file: StaticString = #filePath,
    line: UInt = #line
) throws {
    guard try condition() else {
        let text = message()
        #if canImport(XCTest)
        XCTFail(text, file: file, line: line)
        #endif
        throw TestAssertionError(message: text, file: file, line: line)
    }
}

private func unwrap<T>(
    _ value: @autoclosure () throws -> T?,
    _ message: @autoclosure () -> String = "Expected non-nil value",
    file: StaticString = #filePath,
    line: UInt = #line
) throws -> T {
    guard let unwrapped = try value() else {
        let text = message()
        #if canImport(XCTest)
        XCTFail(text, file: file, line: line)
        #endif
        throw TestAssertionError(message: text, file: file, line: line)
    }
    return unwrapped
}

private final class SpyClipboardService: ClipboardWriting {
    var writtenTexts: [String] = []
    var shouldSucceed: Bool = true

    func writeText(_ text: String) -> Bool {
        guard shouldSucceed else { return false }
        writtenTexts.append(text)
        return true
    }
}

private final class SpyPasteService: PasteDispatching {
    var dispatchCount: Int = 0
    var result: PasteService.PasteDispatchResult = .dispatched

    func attemptPaste() -> PasteService.PasteDispatchResult {
        dispatchCount += 1
        return result
    }
}

@MainActor
private final class StubPermissionService: AccessibilityPermissionProviding {
    var isAccessibilityGranted: Bool = false
    func refresh() {}
}

@_cdecl("run_promptpanel_core_tests")
@MainActor
public func runPromptPanelCoreTestsFromC() -> Int32 {
    do {
        try CoreTestSuite.runAll()
        return 0
    } catch {
        fputs("Test failure: \(error.localizedDescription)\n", stderr)
        return 1
    }
}

@MainActor
public enum CoreTestSuite {
    public static func runAll() throws {
        try verifyDatabaseAndMigrations()
        try verifyProjectAndEntryRepositories()
        try verifyLibraryOrderingAndSelection()
        try verifySearchAndRanking()
        try verifySettingsAndWindowPlacement()
        try verifyExecuteAndVisibilityServices()
        try verifyKeyCommands()
        try verifyQuickPanelScopeSafetyAndCopyUsage()
        try verifyTransferAndStorageMaintenance()
        try verifyLibraryJSONImportRollback()
        try verifyManualBackupRetention()
        try verifyWorkspaceKindsArchiveVersionsAndCloning()
        try verifyReferenceWindowAndCloudSyncConflictPreservation()
        try verifyCloudSyncDataLossProtectionAndThrottledBackups()
        try verifyCompletedRankingCleanupAndArchivedExclusion()
        try verifyQuickPanelAllScopeCaptureFilterHoverAndPreview()
        try verifyMainWindowQuickJotAutoTitleCleanupAndDebouncedAutoSave()
        try runAsyncOnMainRunLoop { try await verifyHistorySelectionAsync() }
        try verifyMainWindowCombinedFiltersArchivedExclusionAndDraftSafety()
        try verifyPerformanceAndStabilityRegressions()
        try verifyGlobalHotkeysRepeatLastAndClipboardRestore()
    }

    private static func makeTempDatabaseURL() -> URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent("PromptPanelTests-\(UUID().uuidString)", isDirectory: true)
            .appendingPathComponent("test.db")
    }

    private static func withTempDatabase(_ body: (DatabaseManager, URL) throws -> Void) throws {
        let dbURL = makeTempDatabaseURL()
        let rootDir = dbURL.deletingLastPathComponent()
        defer { try? FileManager.default.removeItem(at: rootDir) }
        let manager = try DatabaseManager(url: dbURL)
        try body(manager, dbURL)
    }

    private static func withTempDatabaseAsync(_ body: @MainActor (DatabaseManager, URL) async throws -> Void) async throws {
        let dbURL = makeTempDatabaseURL()
        let rootDir = dbURL.deletingLastPathComponent()
        defer { try? FileManager.default.removeItem(at: rootDir) }
        let manager = try DatabaseManager(url: dbURL)
        try await body(manager, dbURL)
    }

    private static func waitUntilAsync(
        timeout: TimeInterval = 1.5,
        _ condition: @MainActor () -> Bool
    ) async {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition() && Date() < deadline {
            try? await Task.sleep(nanoseconds: 5_000_000)
        }
    }

    private static func sleepMainActor(_ seconds: TimeInterval) async {
        let nanoseconds = UInt64(max(0, seconds) * 1_000_000_000)
        try? await Task.sleep(nanoseconds: nanoseconds)
    }

    private static func runAsyncOnMainRunLoop(
        _ operation: @escaping @MainActor () async throws -> Void
    ) throws {
        var outcome: Result<Void, Error>?
        Task { @MainActor in
            do {
                try await operation()
                outcome = .success(())
            } catch {
                outcome = .failure(error)
            }
        }
        let deadline = Date().addingTimeInterval(15)
        while outcome == nil && Date() < deadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.005))
        }
        switch outcome {
        case .success:
            return
        case .failure(let error):
            throw error
        case nil:
            throw TestAssertionError(
                message: "Timed out waiting for async main-actor test operation",
                file: #filePath,
                line: #line
            )
        }
    }

    static func verifyDatabaseAndMigrations() throws {
        try withTempDatabase { manager, dbURL in
            let projectRepo = ProjectRepository(dbQueue: manager.dbQueue)
            let settingsRepo = SettingsRepository(dbQueue: manager.dbQueue)

            let defaultProject = try unwrap(projectRepo.fetchDefault())
            try check(defaultProject.name == Constants.defaultProjectName)
            try check(defaultProject.isDefault)
            try check(try settingsRepo.getCurrentProjectId() == defaultProject.id)

            let resolution = AppDelegate.resolveCurrentProjectSelection(
                persistedCurrentProjectId: "missing-id",
                defaultProjectId: defaultProject.id,
                currentProjectExists: { _ in false }
            )
            try check(resolution.projectId == defaultProject.id)
            try check(resolution.needsPersistence)
            try check(FileManager.default.fileExists(atPath: dbURL.path))
        }

        // Verify corrupt store quarantine recovery
        let brokenURL = makeTempDatabaseURL()
        let brokenRoot = brokenURL.deletingLastPathComponent()
        defer { try? FileManager.default.removeItem(at: brokenRoot) }
        try FileManager.default.createDirectory(at: brokenRoot, withIntermediateDirectories: true)
        try Data("not-a-sqlite-db".utf8).write(to: brokenURL)

        let recoveredManager = try DatabaseManager(url: brokenURL)
        let recoveryReport = try unwrap(recoveredManager.launchRecoveryReport)
        try check(FileManager.default.fileExists(atPath: recoveryReport.quarantinedFilesDirectoryURL.path))
        let defaultProject = try unwrap(ProjectRepository(dbQueue: recoveredManager.dbQueue).fetchDefault())
        try check(defaultProject.isDefault)
    }

    static func verifyProjectAndEntryRepositories() throws {
        try withTempDatabase { manager, _ in
            let projectRepo = ProjectRepository(dbQueue: manager.dbQueue)
            let entryRepo = EntryRepository(dbQueue: manager.dbQueue)
            let defaultProject = try unwrap(projectRepo.fetchDefault())

            let workProject = Project(name: "后端研发")
            try projectRepo.create(workProject)
            try projectRepo.rename(id: workProject.id, newName: "核心研发")
            try check(try projectRepo.fetchById(workProject.id)?.name == "核心研发")

            var entry = Entry(
                projectId: workProject.id,
                title: "代码审查模板",
                content: "请重点检查：\n1. 边界条件\n2. 并发安全",
                type: Constants.EntryType.prompt.rawValue,
                isPinned: true,
                tags: ["review", "并发", "Review"]
            )
            try check(entry.tags == ["review", "并发"])
            try check(entry.previewLine == "请重点检查： 1. 边界条件 2. 并发安全")

            var note = Entry(projectId: workProject.id, title: "开发计划", content: "开发计划\n先补测试")
            try check(note.listSummary == "先补测试")
            try check(note.previewLine == "开发计划 先补测试", "列表摘要不应改写原预览")
            note.content = "开发计划"
            try check(note.listSummary.isEmpty)
            note.title = ""
            try check(note.listSummary.isEmpty, "标题已由正文代替时不应重复摘要")
            note.title = "开发  计划"
            note.content = "\n   开发\t计划  \r\n  先补测试\n再发布"
            try check(note.listSummary == "先补测试 再发布")
            note.content = "开发计划"
            note.title = "开发"
            try check(note.listSummary == "开发计划", "手写短标题不应截断正文中的同前缀词语")
            for length in [28, 36] {
                note.title = String(repeating: "文", count: length)
                note.content = note.title + "接下来的内容"
                try check(note.listSummary == "接下来的内容", "自动生成的 \(length) 字标题不应在摘要中重复")
            }

            let original = String(repeating: "前文👩🏽‍💻", count: 500) + "  保存  \n最小修复 步骤。"
            let emojiHeading = String(repeating: "👩🏽‍💻", count: 36)
            try check(Entry.deriveTitle(from: " \n\t\r\n  \(emojiHeading)标题 \t\n\(original)") == emojiHeading)
            try check(Entry.deriveTitle(from: " \r\n 第一行 \u{2028}\(original)") == "第一行")
            try check(Entry.deriveTitle(from: "\t\n", fallback: "空白") == "空白")
            let long = Entry(projectId: workProject.id, title: "代码审查", content: original, tags: ["Review"])
            var copy = long
            let encodedBeforePreview = try JSONEncoder().encode(copy)
            try check(copy.previewLine == String(original.prefix(Entry.previewScanLimit)))
            try check(copy == long && (try JSONDecoder().decode(Entry.self, from: encodedBeforePreview)) == long)
            let encoded = try unwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(copy)) as? [String: Any])
            try check(encoded["content"] as? String == original && encoded["previewLine"] == nil)
            copy.content = "修改副本\n保留原文"
            try check(copy.previewLine == "修改副本 保留原文" && long.previewLine == String(original.prefix(Entry.previewScanLimit)))
            let match = EntrySearchPreview.Query("代码 修复").preview(for: long)
            try check(match.title?.match == "代码")
            try check(match.detail?.match == "修复")
            try check(match.detail?.before.hasPrefix("…") == true && match.detail?.after == " 步骤。")
            try check(long.content == original && !long.previewLine.contains("修复"))
            let tag = EntrySearchPreview.Query("审查", tag: "review").preview(for: long)
            try check(tag.title?.match == "审查" && tag.detail?.match == "Review")
            try check(EntrySearchPreview.Query("review").preview(for: long).detail?.before == "#")
            try check(EntrySearchPreview.Query().preview(for: long) == EntrySearchPreview())
            let reference = EntrySearchPreview.Query("步骤 代码", tag: "review")
            try check(reference.preview(for: long).detail?.match == "步骤")
            try check(EntrySearchPreview.Query("Review 修复").preview(for: long).detail?.match == "修复")
            var similarTags = long
            similarTags.tags = ["reviewer", "Review"]
            let exact = try unwrap(EntrySearchPreview.Query(tag: "review").preview(for: similarTags).detail)
            try check(exact.before == "#" && exact.match == "Review" && exact.after.isEmpty)
            let multilingual = try unwrap(EntryExcerpt("🍎 Café 一行\n二行", matching: "cafe"))
            try check(multilingual.before == "🍎 " && multilingual.match == "Café" && multilingual.after == " 一行 二行")
            let heading = EntryExcerpt("Swift 并发与主线程检查", matching: "检查", lead: 10)
            try check(heading?.before == "Swift 并发与主线程")
            let body = EntryExcerpt("请按影响范围整理结果。\n\n优先检查新旧数据。", matching: "检查")
            try check(body?.before == "…优先" && body?.after == "新旧数据。")
            let longHit = String(repeating: "你", count: 1_200)
            try check(EntryExcerpt(longHit, matching: longHit)?.match.count == Entry.previewScanLimit)
            try check(QuickPanelViewModel.extractTagFilter(from: "正文 ＃审查").tag == "审查")

            try entryRepo.create(entry)
            let updatedAtBeforeExec = try unwrap(entryRepo.fetchById(entry.id)).updatedAt
            Thread.sleep(forTimeInterval: 0.02)
            try entryRepo.recordExecution(id: entry.id)

            let fetched = try unwrap(entryRepo.fetchById(entry.id))
            try check(fetched.useCount == 1)
            try check(fetched.lastUsedAt != nil)
            try check(
                abs(fetched.updatedAt.timeIntervalSince(updatedAtBeforeExec)) < 0.001,
                "recordExecution must not mutate updatedAt"
            )
            try check(fetched.previewLine == "请重点检查： 1. 边界条件 2. 并发安全")

            entry.content = "更新后的单行内容\n第二行"
            try check(entry.previewLine == "更新后的单行内容 第二行")
            try entryRepo.update(entry)

            let counts = try entryRepo.entryCountByProject()
            try check(counts[workProject.id] == 1)

            try projectRepo.migrateAndDelete(fromId: workProject.id, toId: defaultProject.id)
            try check(try projectRepo.fetchById(workProject.id) == nil)
            try check(try entryRepo.fetchById(entry.id)?.projectId == defaultProject.id)

            var searchable = long
            searchable.projectId = defaultProject.id
            try entryRepo.create(searchable)
            try check(try entryRepo.searchAll(query: "步骤 代码", tag: "review").map(\.id) == [long.id])
            try check(try entryRepo.searchAll(query: "Review 修复").map(\.id) == [long.id])
            try check(try entryRepo.searchAll(query: "代码", tag: "other").isEmpty)
            try check(try entryRepo.searchAll(query: "代码 缺少的词").isEmpty)
        }
    }

    static func verifyLibraryOrderingAndSelection() throws {
        let now = Date(timeIntervalSince1970: 1_750_000_000)
        func row(_ id: String, _ title: String, _ uses: Int, _ age: Double, pinned: Bool = false,
                 done: Bool = false, tags: [String] = ["Dev"]) -> Entry {
            let date = now.addingTimeInterval(-age * 86_400)
            return Entry(id: id, projectId: "p", title: title, content: "正文", type: "code",
                         isPinned: pinned, isCompleted: done, useCount: uses, lastUsedAt: date,
                         createdAt: date, updatedAt: date, tags: tags)
        }
        let entries = [
            row("b", "Echo", 11, 2),
            row("c", "charlie", 19, 5, tags: ["dev", "work"]),
            row("a2", "Alpha", 1, 0, tags: []),
            row("a1", "Alpha", 1, 0, tags: []),
            row("p", "Zulu", 0, 50, pinned: true),
            row("z", "A", 150, 0, pinned: true, done: true)
        ]
        let expected: [MainWindowViewModel.EntrySortMode: [String]] = [
            .uses: ["p", "c", "b", "a1", "a2", "z"],
            .byLevel: ["p", "b", "c", "a1", "a2", "z"],
            .recent: ["p", "a1", "a2", "b", "c", "z"],
            .alpha: ["p", "a1", "a2", "c", "b", "z"]
        ]
        for mode in MainWindowViewModel.EntrySortMode.allCases {
            let all = LibraryEntryList(entries: entries, options: .init(sort: mode, kind: nil, tag: nil, hideCompleted: false))
            try check(all.rows.map(\.id) == expected[mode], "排序错误 \(mode)")
            try check(all.topTags.first?.tag == "Dev" && all.topTags.first?.count == 4)
            let options = LibraryEntryList.Options(sort: mode, kind: "code", tag: "DEV", hideCompleted: true)
            let filtered = LibraryEntryList(entries: entries, options: options, reusingOrder: all.order)
            try check(filtered.rows == all.rows.filter { $0.tags.count > 0 && !$0.isCompleted })
            try check(filtered.completedCount == 1 && filtered.allTagsCount == 5)
            try check(filtered.kindCounts["code"] == 3 && filtered.topTags.first?.tag == "DEV")
            try check(filtered.indexById.count == filtered.rows.count && filtered.indexById["z"] == nil)
            for (index, entry) in filtered.rows.enumerated() {
                try check(filtered.indexById[entry.id] == index)
            }
        }

        // Test the actual SQL order used for keyboard shortcuts, including project priority,
        // equal ranks with different ids, and decay across two half-lives.
        try withTempDatabase { manager, _ in
            let projects = ProjectRepository(dbQueue: manager.dbQueue)
            let repo = EntryRepository(dbQueue: manager.dbQueue)
            let active = Project(id: "p", name: "Active")
            try projects.create(active)
            let shared = try unwrap(projects.fetchDefault())
            var other = row("0", "Shared", 6, 0)
            other.projectId = shared.id
            for entry in [other, row("a", "Older", 20, 180), row("c", "Today", 6, 0), row("b", "Today", 6, 0)] {
                try repo.create(entry)
            }
            for query in ["", "正文", "Dev"] {
                let mixed = try repo.search(query: query, currentProjectId: active.id, defaultProjectId: shared.id)
                try check(mixed.map(\.id) == ["b", "c", "0", "a"])
                try check(try repo.searchAll(query: query).map(\.id) == ["0", "b", "c", "a"])
            }
        }
    }

    static func verifySearchAndRanking() throws {
        try withTempDatabase { manager, _ in
            let projectRepo = ProjectRepository(dbQueue: manager.dbQueue)
            let entryRepo = EntryRepository(dbQueue: manager.dbQueue)
            let searchService = EntrySearchService(entryRepository: entryRepo)
            let defaultProject = try unwrap(projectRepo.fetchDefault())
            let activeProject = Project(name: "Active")
            try projectRepo.create(activeProject)

            let now = Date()
            let globalPinned = Entry(
                projectId: defaultProject.id,
                title: "Deploy Checklist",
                content: "Run release-readiness before tagging",
                isPinned: true,
                useCount: 2,
                lastUsedAt: now,
                tags: ["release", "ops"]
            )
            let projectRecent = Entry(
                projectId: activeProject.id,
                title: "Deploy Hotfix",
                content: "请重点检查并发安全与边界条件 (a+b)*c",
                isPinned: false,
                useCount: 10,
                lastUsedAt: now,
                tags: ["deploy", "并发安全"]
            )
            try entryRepo.create(globalPinned)
            try entryRepo.create(projectRecent)

            let browseResults = try searchService.search(
                query: "",
                currentProjectId: activeProject.id,
                defaultProjectId: defaultProject.id
            )
            try check(browseResults.count == 2)
            try check(browseResults.first?.id == globalPinned.id)

            // Mid-token CJK substring search ("安全" inside "并发安全", "检查" inside "请重点检查")
            let midTokenCjkResults = try searchService.search(
                query: "安全",
                currentProjectId: activeProject.id,
                defaultProjectId: defaultProject.id
            )
            try check(midTokenCjkResults.map(\.id) == [projectRecent.id])

            let multiTokenCjkResults = try searchService.search(
                query: "检查 条件",
                currentProjectId: activeProject.id,
                defaultProjectId: defaultProject.id
            )
            try check(multiTokenCjkResults.map(\.id) == [projectRecent.id])

            let specialCharResults = try searchService.search(
                query: "(a+b)*c",
                currentProjectId: activeProject.id,
                defaultProjectId: defaultProject.id
            )
            try check(specialCharResults.map(\.id) == [projectRecent.id])

            let allProjectSearchResults = try entryRepo.searchAll(query: "Deploy")
            try check(allProjectSearchResults.count == 2)

            let tagOnlySearchResults = try entryRepo.searchAll(query: "", tag: "ops")
            try check(tagOnlySearchResults.map(\.id) == [globalPinned.id])

            let caseInsensitiveTagResults = try entryRepo.searchAll(query: "", tag: "OPS")
            try check(caseInsensitiveTagResults.map(\.id) == [globalPinned.id])

            // Trigram FTS5 mid-word English & 3+ char CJK + mixed trigram & short CJK token search
            let midWordEnglishResults = try entryRepo.searchAll(query: "readines")
            try check(midWordEnglishResults.map(\.id) == [globalPinned.id])

            let trigramCjkResults = try entryRepo.searchAll(query: "发安全")
            try check(trigramCjkResults.map(\.id) == [projectRecent.id])

            let mixedTrigramAndShortResults = try entryRepo.searchAll(query: "Deploy 安全")
            try check(mixedTrigramAndShortResults.map(\.id) == [projectRecent.id])

            // Pre-LIMIT SQL #tag filter: 105 higher-ranked entries with another tag must not starve a matching #target-sql entry beyond row 100
            for idx in 0..<105 {
                let filler = Entry(
                    id: "filler-limit-\(idx)",
                    projectId: defaultProject.id,
                    title: "Deploy Filler \(idx)",
                    content: "Bulk deploy filler row \(idx)",
                    isPinned: true,
                    useCount: 500 + idx,
                    lastUsedAt: now,
                    tags: ["bulk"]
                )
                try entryRepo.create(filler)
            }
            let deepTaggedEntry = Entry(
                id: "deep-tagged-sql",
                projectId: activeProject.id,
                title: "Deploy SQL Migration",
                content: "Run schema check",
                isPinned: false,
                useCount: 0,
                tags: ["target-sql", "ci/cd"]
            )
            try entryRepo.create(deepTaggedEntry)

            let deepTagFiltered = try entryRepo.searchAll(query: "Deploy", tag: "TARGET-SQL")
            try check(
                deepTagFiltered.map(\.id) == [deepTaggedEntry.id],
                "SQL pre-limit #tag filter must find matching entry even when >100 higher-ranked entries match the text query"
            )
            let slashTagSearch = try entryRepo.searchAll(query: "ci/cd")
            try check(slashTagSearch.map(\.id) == [deepTaggedEntry.id])

            let mixed = try entryRepo.search(query: "Ru", currentProjectId: activeProject.id,
                                             defaultProjectId: defaultProject.id, tag: "TARGET-sql", limit: 1)
            try check(mixed.map(\.id) == [deepTaggedEntry.id])
            try check(try entryRepo.search(query: "", projectIds: [], tag: "ops").isEmpty)
            try check(try entryRepo.search(query: "", projectIds: [activeProject.id, activeProject.id],
                                           tag: "target-sql", limit: 1).map(\.id) == [deepTaggedEntry.id])
            try check(try entryRepo.searchAll(query: String(repeating: "Ru ", count: 1100), tag: "target-sql")
                .map(\.id) == [deepTaggedEntry.id], "重复关键词不应导致 SQL 表达式过深")

            // JSON syntax is not searchable content. Real punctuation in code or tags still matches.
            let punctuation = Entry(projectId: activeProject.id, title: "示例", content: "list[0]",
                                    tags: ["a\"b", "x,y", "c\\d"])
            try entryRepo.create(punctuation)
            for term in ["[", "]", ",", "\"", "a\"b", "c\\d", "x,y"] {
                try check(try entryRepo.searchAll(query: term).map(\.id) == [punctuation.id],
                          "仅匹配实际标题、正文和标签中的符号 \(term)")
            }
            try check(try entryRepo.searchAll(query: #"",""#).isEmpty)
            // The prefix before a pasted NUL really exists. A truncated bind would match it.
            try check(try entryRepo.searchAll(query: "list\u{0}missing").isEmpty)
            try check(try entryRepo.searchAll(query: "示例 \u{0}missing").isEmpty)
            try check(try entryRepo.searchAll(query: "", tag: "x,y\u{0}missing").isEmpty)

            let characters = (0..<1100).compactMap { UnicodeScalar(0x4E00 + $0).map(String.init) }
            let longQuery = characters.joined(separator: " ")
            let many = Entry(projectId: activeProject.id, title: "词表", content: characters.joined(), tags: ["many"])
            try entryRepo.create(many)
            try check(try entryRepo.searchAll(query: longQuery, tag: "many").map(\.id) == [many.id])
            try check(try entryRepo.searchAll(query: longQuery + " 空", tag: "many").isEmpty,
                      "长查询的末尾条件仍然生效")

            let migrationsApplied = try manager.dbQueue.read { db in
                try String.fetchAll(db, sql: "SELECT identifier FROM grdb_migrations")
            }
            try check(migrationsApplied.contains("v8_fts_trigram_and_narrow_update_trigger"))

            let parsed = QuickPanelViewModel.extractTagFilter(from: "#deploy   hotfix  ")
            try check(parsed.cleanedQuery == "hotfix")
            try check(parsed.tag == "deploy")
        }
    }

    static func verifySettingsAndWindowPlacement() throws {
        try withTempDatabase { manager, dbURL in
            let settingsRepo = SettingsRepository(dbQueue: manager.dbQueue)

            let sync = CloudSyncService(dbQueue: manager.dbQueue)
            let beforeDensity = try sync.pendingSyncState()
            let legacyKey = Constants.SettingsKey.panelCompactRows
            try check(try settingsRepo.getPanelDensity() == .standard)
            try check(try settingsRepo.getLibraryDensity() == .standard)
            try settingsRepo.setBool(legacyKey, value: false)
            try check(try settingsRepo.getPanelDensity() == .standard)
            try settingsRepo.set(legacyKey, value: "yes")
            try check(try settingsRepo.getPanelDensity() == .compact)
            try settingsRepo.set(Constants.SettingsKey.panelDensity, value: "unknown")
            try settingsRepo.set(Constants.SettingsKey.libraryDensity, value: "unknown")
            try check(try settingsRepo.getPanelDensity() == .compact, "面板新值无效时应沿用旧开关")
            try check(try settingsRepo.getLibraryDensity() == .standard, "内容库不应受面板旧开关影响")
            try settingsRepo.set(Constants.SettingsKey.panelDensity, value: ListDensity.detailed.rawValue)
            try check(try settingsRepo.getPanelDensity() == .detailed, "有效的新偏好应优先于旧开关")

            // A separate connection reads only committed values, as on the next launch.
            let reopened = try SettingsRepository(dbQueue: DatabaseQueue(path: dbURL.path))
            for panel in ListDensity.allCases {
                let previousLibrary = try reopened.getLibraryDensity()
                try settingsRepo.setPanelDensity(panel)
                try check(try reopened.getLibraryDensity() == previousLibrary)
                for library in ListDensity.allCases {
                    try settingsRepo.setLibraryDensity(library)
                    try check(try reopened.getPanelDensity() == panel)
                    try check(try reopened.getLibraryDensity() == library)
                    try check(try reopened.get(legacyKey) == (panel == .compact ? "1" : "0"))
                }
            }
            try check(try reopened.getAppPalette() == .mono)
            try settingsRepo.set(Constants.SettingsKey.appPalette, value: "unknown")
            try check(try reopened.getAppPalette() == .mono)
            for palette in AppPalette.allCases {
                try settingsRepo.setAppPalette(palette)
                for theme in AppTheme.allCases {
                    try settingsRepo.setAppTheme(theme)
                    try check(try reopened.getAppPalette() == palette)
                    try check(try reopened.getAppTheme() == theme)
                }
            }
            try settingsRepo.setPanelDensity(.detailed)
            try settingsRepo.setLibraryDensity(.compact)
            let restored = AppState()
            restored.loadPersistedState(
                currentProjectId: nil, defaultProjectId: nil,
                panelDensity: try reopened.getPanelDensity(),
                libraryDensity: try reopened.getLibraryDensity(),
                appPalette: try reopened.getAppPalette()
            )
            try check(restored.appPalette == .amber)
            try check(restored.panelDensity == .detailed && restored.libraryDensity == .compact)

            // If the legacy write fails, the new preference must roll back with it.
            try manager.dbQueue.write { db in
                try db.execute(sql: """
                    CREATE TEMP TRIGGER reject_legacy_density BEFORE UPDATE ON app_settings
                    WHEN NEW.key = 'panel_compact_rows'
                    BEGIN SELECT RAISE(ABORT, 'legacy write failed'); END
                    """)
            }
            do {
                try settingsRepo.setPanelDensity(.compact)
                try check(false, "应报告旧开关写入失败")
            } catch is DatabaseError {
                try check(try reopened.getPanelDensity() == .detailed)
                try check(try reopened.get(legacyKey) == "0")
            }
            let afterDensity = try sync.pendingSyncState()
            try check(afterDensity.localSeq == beforeDensity.localSeq)
            try check(afterDensity.pendingDelta == beforeDensity.pendingDelta)
            try check(afterDensity.hasUsageChanges == beforeDensity.hasUsageChanges)

            try settingsRepo.setPanelPinned(true)
            try check(try settingsRepo.isPanelPinned())

            try settingsRepo.setPanelContentSize(NSSize(width: 100, height: 9999))
            let clampedSize = try settingsRepo.getPanelContentSize()
            try check(clampedSize.width == Constants.panelMinContentSize.width)
            try check(clampedSize.height == Constants.panelMaxContentSize.height)

            try settingsRepo.setAppTheme(.dark)
            try check(try settingsRepo.getAppTheme() == .dark)

            // Auto-update setting defaults to false (opt-in) and persists toggles
            try check(try settingsRepo.isAutoUpdateEnabled() == false)
            try settingsRepo.setAutoUpdateEnabled(true)
            try check(try settingsRepo.isAutoUpdateEnabled() == true)
            try settingsRepo.setAutoUpdateEnabled(false)
            try check(try settingsRepo.isAutoUpdateEnabled() == false)

            // UpdaterService pure semver+build comparison, HTTPS + loopback URL policy & signature gate
            try check(UpdaterService.isNewerVersion(remoteVersion: "1.7.2", remoteBuild: 13, localVersion: "1.7.1", localBuild: 12))
            try check(UpdaterService.isNewerVersion(remoteVersion: "1.7.2", remoteBuild: 14, localVersion: "1.7.2", localBuild: 13))
            try check(!UpdaterService.isNewerVersion(remoteVersion: "1.7.2", remoteBuild: 13, localVersion: "1.7.2", localBuild: 13))
            try check(!UpdaterService.isNewerVersion(remoteVersion: "1.6.0", remoteBuild: 10, localVersion: "1.7.2", localBuild: 13))
            try check(
                UpdaterService.resolvedUpdateURL(fromSyncEndpoint: "https://sync.example.com:18787/v1/sync", forceRefresh: true)?.absoluteString
                    == "https://sync.example.com:18787/v1/update?force=1"
            )
            try check(
                UpdaterService.resolvedUpdateURL(fromSyncEndpoint: "http://127.0.0.1:18787/", forceRefresh: false)?.absoluteString
                    == "http://127.0.0.1:18787/v1/update"
            )
            try check(
                UpdaterService.resolvedUpdateURL(fromSyncEndpoint: "http://localhost:18787/v1/sync", forceRefresh: false)?.absoluteString
                    == "http://localhost:18787/v1/update"
            )
            try check(
                UpdaterService.resolvedUpdateURL(fromSyncEndpoint: "http://192.0.2.10:18787/", forceRefresh: false) == nil,
                "Non-loopback cleartext HTTP update URL must be rejected"
            )
            try check(UpdaterService.resolvedUpdateURL(fromSyncEndpoint: "/tmp/local-sync.json") == nil)

            let adHocConfig = UpdaterService.ConfigurationState(
                feedURL: nil,
                publicKey: nil,
                expectedTeamIdentifier: nil
            )
            try check(adHocConfig.isConfigured == false)
            try check(adHocConfig.canInstallBuiltInUpdates == false, "Ad-hoc builds without Developer ID TeamIdentifier must never replace app bundle in-place")
            let developerIDConfig = UpdaterService.ConfigurationState(
                feedURL: URL(string: "https://example.com/appcast.xml"),
                publicKey: "ed25519-pub-key",
                expectedTeamIdentifier: "TEAM123456"
            )
            try check(developerIDConfig.isConfigured == true)
            try check(developerIDConfig.canInstallBuiltInUpdates == true)

            let screen = NSRect(x: 0, y: 0, width: 1280, height: 800)
            let fitted = Constants.WindowPlacement.fittedSize(
                NSSize(width: 1600, height: 900),
                minimum: NSSize(width: 440, height: 320),
                in: screen
            )
            try check(fitted.width <= screen.width)
            try check(fitted.height <= screen.height)
        }
    }

    static func verifyExecuteAndVisibilityServices() throws {
        try check(
            !ExecuteService.isTargetApplicationRestoreMismatch(
                expectedBundleId: "com.apple.dt.Xcode",
                observedBundleId: "com.apple.dt.Xcode",
                ownBundleId: "com.promptpanel.app"
            )
        )
        try check(
            ExecuteService.isTargetApplicationRestoreMismatch(
                expectedBundleId: "com.apple.dt.Xcode",
                observedBundleId: "com.apple.Safari",
                ownBundleId: "com.promptpanel.app"
            )
        )

        let coordinator = PanelVisibilityCoordinator()
        try check(coordinator.toggleAction() == .show)
        try check(coordinator.beginShow())
        coordinator.finishShow()
        try check(coordinator.state == .visible)
        try check(coordinator.toggleAction() == .hide)
        try check(coordinator.beginHide())
        coordinator.finishHide()
        try check(coordinator.state == .hidden)

        try check(
            PanelService.desiredActivationPolicy(isPanelVisible: true, isMainWindowVisible: false) == .accessory
        )
        try check(
            PanelService.desiredActivationPolicy(isPanelVisible: true, isMainWindowVisible: true) == .regular
        )
        try check(
            PanelService.desiredActivationPolicy(isPanelVisible: false, isMainWindowVisible: false) == .accessory
        )

        let app = NSApplication.shared
        let delegate = AppDelegate()
        try check(!delegate.applicationShouldSaveApplicationState(app))
        try check(!delegate.applicationShouldRestoreApplicationState(app))
        delegate.setupMainMenu()
        try check(app.mainMenu?.items.count == 3)
        let appSubmenuItems = app.mainMenu?.items.first?.submenu?.items ?? []
        try check(appSubmenuItems.contains(where: { $0.keyEquivalent == "," }))
        let editSubmenuItems = app.mainMenu?.items.dropFirst().first?.submenu?.items ?? []
        try check(editSubmenuItems.contains(where: { $0.keyEquivalent == "v" }))
        try check(editSubmenuItems.contains(where: { $0.keyEquivalent == "a" }))
    }

    static func verifyKeyCommands() throws {
        try check(
            QuickPanelViewModel.panelKeyCommand(
                modifierFlags: [.command],
                charactersIgnoringModifiers: ","
            ) == .openPreferences
        )
        try check(
            QuickPanelViewModel.panelKeyCommand(
                keyCode: 53,
                modifierFlags: [],
                charactersIgnoringModifiers: "\u{1b}"
            ) == .closePanel
        )
        try check(
            QuickPanelViewModel.panelKeyCommand(
                modifierFlags: [.command],
                charactersIgnoringModifiers: "3"
            ) == .executeEntry(number: 3)
        )
        try check(
            QuickPanelViewModel.panelKeyCommand(
                modifierFlags: [.command],
                charactersIgnoringModifiers: "c"
            ) == .copySelection
        )
        try check(
            QuickPanelViewModel.panelKeyCommand(
                modifierFlags: [.command],
                charactersIgnoringModifiers: "p"
            ) == .togglePin
        )

        try check(
            MainWindowViewModel.mainWindowKeyCommand(
                modifierFlags: [.command],
                charactersIgnoringModifiers: "f"
            ) == .focusSearch
        )
        try check(
            MainWindowViewModel.mainWindowKeyCommand(
                modifierFlags: [.command, .shift],
                charactersIgnoringModifiers: "C"
            ) == .copySelectedEntry
        )
        try check(
            MainWindowViewModel.mainWindowKeyCommand(
                modifierFlags: [.command],
                charactersIgnoringModifiers: "e"
            ) == .editSelectedEntry
        )
        try check(
            MainWindowViewModel.mainWindowKeyCommand(
                modifierFlags: [.command],
                charactersIgnoringModifiers: "n"
            ) == .createNewEntry
        )
        try check(
            MainWindowViewModel.mainWindowKeyCommand(
                modifierFlags: [.command],
                charactersIgnoringModifiers: "s"
            ) == .saveInlineDraft
        )
        try check(
            MainWindowViewModel.mainWindowKeyCommand(
                modifierFlags: [.command],
                charactersIgnoringModifiers: ","
            ) == .openSettings
        )
        try check(
            QuickPanelViewModel.panelKeyCommand(
                keyCode: 45,
                modifierFlags: [.command],
                charactersIgnoringModifiers: "n"
            ) == .quickCreateEntry
        )
        try check(
            MainWindowViewModel.mainWindowKeyCommand(
                keyCode: 126,
                modifierFlags: [],
                charactersIgnoringModifiers: nil
            ) == .moveSelectionUp
        )
        try check(
            MainWindowViewModel.mainWindowKeyCommand(
                keyCode: 125,
                modifierFlags: [],
                charactersIgnoringModifiers: nil
            ) == .moveSelectionDown
        )

        let textView = NSTextView(frame: NSRect(x: 0, y: 0, width: 200, height: 24))
        textView.string = "搜索关键词"
        textView.setSelectedRange(NSRange(location: 0, length: 0))
        try check(MainWindowViewModel.shouldAllowArrowKeyNavigation(firstResponder: textView))

        textView.setSelectedRange(NSRange(location: 0, length: 2))
        try check(!MainWindowViewModel.shouldAllowArrowKeyNavigation(firstResponder: textView))

        textView.setSelectedRange(NSRange(location: 0, length: 0))
        textView.setMarkedText("pinyin", selectedRange: NSRange(location: 0, length: 6), replacementRange: NSRange(location: 0, length: 0))
        try check(!MainWindowViewModel.shouldAllowArrowKeyNavigation(firstResponder: textView))
        textView.unmarkText()
        try check(MainWindowViewModel.shouldAllowArrowKeyNavigation(firstResponder: textView))

        // Multi-line non-field-editor NSTextView should not have arrow keys swallowed
        textView.isFieldEditor = false
        textView.string = "第一行\n第二行"
        try check(!MainWindowViewModel.shouldAllowArrowKeyNavigation(firstResponder: textView))

        // Even single-line content inside a scroll-view-backed TextEditor should not have arrow keys swallowed
        let scrollView = NSScrollView(frame: NSRect(x: 0, y: 0, width: 200, height: 100))
        let editorTextView = NSTextView(frame: NSRect(x: 0, y: 0, width: 200, height: 100))
        editorTextView.isFieldEditor = false
        editorTextView.string = "单行正文但处于多行编辑器容器内"
        scrollView.documentView = editorTextView
        try check(!MainWindowViewModel.shouldAllowArrowKeyNavigation(firstResponder: editorTextView))
    }

    static func verifyQuickPanelScopeSafetyAndCopyUsage() throws {
        try runAsyncOnMainRunLoop {
            try await verifyQuickPanelScopeSafetyAndCopyUsageAsync()
        }
    }

    static func verifyQuickPanelScopeSafetyAndCopyUsageAsync() async throws {
        try await withTempDatabaseAsync { manager, _ in
            let projectRepo = ProjectRepository(dbQueue: manager.dbQueue)
            let entryRepo = EntryRepository(dbQueue: manager.dbQueue)
            let settingsRepo = SettingsRepository(dbQueue: manager.dbQueue)
            let logRepo = LogRepository(dbQueue: manager.dbQueue)
            let defaultProject = try unwrap(projectRepo.fetchDefault())

            let appState = AppState()
            appState.loadPersistedState(currentProjectId: defaultProject.id, defaultProjectId: defaultProject.id)

            let entryA = Entry(projectId: defaultProject.id, title: "Alpha", content: "Alpha body", useCount: 10, lastUsedAt: Date())
            let entryB = Entry(projectId: defaultProject.id, title: "Beta", content: "Beta body", useCount: 5, lastUsedAt: Date())
            try entryRepo.create(entryA)
            try entryRepo.create(entryB)

            let spyClipboard = SpyClipboardService()
            let spyPaste = SpyPasteService()
            let stubPermission = StubPermissionService()
            let executeService = ExecuteService(
                clipboardService: spyClipboard,
                pasteService: spyPaste,
                entryRepository: entryRepo,
                logRepository: logRepo,
                permissionService: stubPermission,
                targetApplicationProvider: { nil },
                currentFrontApplicationProvider: { nil }
            )

            var didClosePanel = false
            let viewModel = QuickPanelViewModel(
                appState: appState,
                projectRepository: projectRepo,
                entryRepository: entryRepo,
                settingsRepository: settingsRepo,
                searchService: EntrySearchService(entryRepository: entryRepo),
                executeService: executeService,
                clipboardService: spyClipboard,
                permissionService: PermissionService(),
                onClosePanel: { didClosePanel = true }
            )

            viewModel.prepareForPresentation()
            await waitUntilAsync(timeout: 1.5) {
                !viewModel.isScopeSearchInFlight && viewModel.entries.count == 2
            }
            try check(viewModel.entries.count == 2)

            // Trigger a scope change and verify in-flight guard blocks stale pointer clicks
            // while deferring keyboard shortcut ⌘1 to the new search results.
            viewModel.query = "Beta"
            try check(viewModel.isScopeSearchInFlight)
            viewModel.executeEntry(at: 0, triggerSource: .pointerClick)
            try check(spyClipboard.writtenTexts.isEmpty)

            _ = viewModel.handlePanelKeyCommand(.executeEntry(number: 1))
            await waitUntilAsync(timeout: 1.5) {
                !viewModel.isScopeSearchInFlight
            }
            try check(viewModel.entries.map(\.id) == [entryB.id])
            try check(spyClipboard.writtenTexts == ["Beta body"])

            // Verify ⌘C copySelectionOnly uses ClipboardService and increments useCount
            didClosePanel = false
            viewModel.copySelectionOnly()
            try check(spyClipboard.writtenTexts.last == "Beta body")
            try check(didClosePanel)
            let updatedBeta = try unwrap(entryRepo.fetchById(entryB.id))
            try check(updatedBeta.useCount >= 6)

            // Equal-timestamp sync resolution may replace text without changing ranking fields.
            viewModel.query = "Alpha"
            await waitUntilAsync { !viewModel.isScopeSearchInFlight }
            try check(viewModel.selectedEntry?.content == "Alpha body")
            try await manager.dbQueue.write { db in
                try db.execute(sql: "UPDATE entries SET content = ? WHERE id = ?", arguments: ["新正文", entryA.id])
            }
            viewModel.query = "新正文"
            await waitUntilAsync { !viewModel.isScopeSearchInFlight }
            try check(viewModel.selectedEntry?.content == "新正文", "同一时间戳的同步修改必须更新面板正文")

            let copies = spyClipboard.writtenTexts
            viewModel.query = "Beta"
            _ = viewModel.handlePanelKeyCommand(.executeEntry(number: 1))
            viewModel.activeKindFilter = .prompt
            await waitUntilAsync { !viewModel.isScopeSearchInFlight }
            try check(spyClipboard.writtenTexts == copies, "切换类型后不得执行上一组结果的编号")
            viewModel.activeKindFilter = .all

            // Verify global search fallback when current project + default project have no match
            let otherProject = Project(id: "proj-other", name: "后端专项", groupKind: .project)
            let archivedProject = Project(id: "proj-archived", name: "归档老项目", groupKind: .project, isArchived: true)
            try projectRepo.create(otherProject)
            try projectRepo.create(archivedProject)
            let crossProjectEntry = Entry(
                id: "entry-cross",
                projectId: otherProject.id,
                title: "Kubernetes 部署排障",
                content: "kubectl describe pod",
                tags: ["k8s"]
            )
            let archivedEntry = Entry(
                id: "entry-archived-only",
                projectId: archivedProject.id,
                title: "Kubernetes 归档旧方案",
                content: "legacy k8s",
                tags: ["k8s"]
            )
            try entryRepo.create(crossProjectEntry)
            try entryRepo.create(archivedEntry)

            viewModel.query = "Kubernetes"
            await waitUntilAsync(timeout: 1.5) {
                !viewModel.isScopeSearchInFlight
            }
            try check(viewModel.isShowingGlobalFallback)
            try check(viewModel.entries.map(\.id) == [crossProjectEntry.id])

            // Verify ⌘N quickCreateEntryFromPanel creates an entry directly from the non-matching query
            viewModel.query = "快速记录新想法 #idea"
            await waitUntilAsync(timeout: 1.5) {
                !viewModel.isScopeSearchInFlight
            }
            try check(viewModel.entries.isEmpty)
            _ = viewModel.handlePanelKeyCommand(.quickCreateEntry)
            await waitUntilAsync(timeout: 1.5) {
                !viewModel.isScopeSearchInFlight && viewModel.query.isEmpty
            }
            let createdFromPanel = try entryRepo.fetchByProject(defaultProject.id).first(where: { $0.content.contains("快速记录新想法") })
            try check(createdFromPanel != nil)
        }
    }

    static func verifyTransferAndStorageMaintenance() throws {
        try withTempDatabase { manager, dbURL in
            let projectRepo = ProjectRepository(dbQueue: manager.dbQueue)
            let entryRepo = EntryRepository(dbQueue: manager.dbQueue)
            let logRepo = LogRepository(dbQueue: manager.dbQueue)
            let maintenance = StorageMaintenanceService(
                dbQueue: manager.dbQueue,
                logRepository: logRepo,
                databaseURL: dbURL
            )
            let transfer = LibraryTransferService(
                projectRepository: projectRepo,
                entryRepository: entryRepo,
                storageMaintenanceService: maintenance
            )

            let defaultProject = try unwrap(projectRepo.fetchDefault())
            try entryRepo.create(
                Entry(
                    id: "md-entry-1",
                    projectId: defaultProject.id,
                    title: "导出测试词条",
                    content: "  Indented First Line\n  ```\n  nested code\n  ```\nSecond Line",
                    tags: ["export", "code review"]
                )
            )

            let exportURL = dbURL.deletingLastPathComponent().appendingPathComponent("export.json")
            _ = try transfer.exportJSON(to: exportURL)
            try check(FileManager.default.fileExists(atPath: exportURL.path))

            let mdURL = dbURL.deletingLastPathComponent().appendingPathComponent("export.md")
            _ = try transfer.exportMarkdown(to: mdURL)
            try check(FileManager.default.fileExists(atPath: mdURL.path))

            // Verify Markdown round-trip preserves leading indentation, indented fences, and multi-word tags
            try entryRepo.delete(id: "md-entry-1")
            _ = try transfer.importMarkdown(from: mdURL)
            let roundTripped = try unwrap(entryRepo.fetchById("md-entry-1"))
            try check(roundTripped.content == "  Indented First Line\n  ```\n  nested code\n  ```\nSecond Line")
            try check(roundTripped.tags == ["export", "code review"])

            // Pre-import safety backup should not block subsequent automatic launch backup
            let snapshotAfterImport = try maintenance.performLaunchMaintenance()
            try check(snapshotAfterImport.backupCount >= 2)
        }
    }

    static func verifyLibraryJSONImportRollback() throws {
        try withTempDatabase { manager, dbURL in
            let projectRepo = ProjectRepository(dbQueue: manager.dbQueue)
            let entryRepo = EntryRepository(dbQueue: manager.dbQueue)
            let logRepo = LogRepository(dbQueue: manager.dbQueue)
            let maintenance = StorageMaintenanceService(
                dbQueue: manager.dbQueue,
                logRepository: logRepo,
                databaseURL: dbURL
            )
            let transfer = LibraryTransferService(
                projectRepository: projectRepo,
                entryRepository: entryRepo,
                storageMaintenanceService: maintenance
            )

            try manager.dbQueue.write { db in
                try db.execute(sql: """
                    CREATE TRIGGER fail_test_entry_import
                    BEFORE INSERT ON entries
                    WHEN new.id = 'entry-fail'
                    BEGIN
                        SELECT RAISE(ABORT, 'forced import failure');
                    END
                    """)
            }

            let importedProject = Project(id: "project-rollback", name: "Rollback Project")
            let failingEntry = Entry(
                id: "entry-fail",
                projectId: importedProject.id,
                title: "Should Fail",
                content: "Blocked by trigger"
            )
            let payload = PromptPanelLibraryExport(
                formatVersion: PromptPanelLibraryExport.currentFormatVersion,
                exportedAt: Date(),
                projects: [importedProject],
                entries: [failingEntry]
            )
            let importURL = dbURL.deletingLastPathComponent().appendingPathComponent("rollback-import.json")
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .iso8601
            try encoder.encode(payload).write(to: importURL)

            var didThrow = false
            do {
                _ = try transfer.importJSON(from: importURL)
            } catch {
                didThrow = true
            }
            try check(didThrow, "Expected importJSON to fail and roll back when trigger aborts")
            try check(try projectRepo.fetchById(importedProject.id) == nil, "Rollback project must not remain after failed import")
            try check(try entryRepo.fetchById(failingEntry.id) == nil)
        }
    }

    static func verifyManualBackupRetention() throws {
        try withTempDatabase { manager, dbURL in
            let logRepo = LogRepository(dbQueue: manager.dbQueue)
            let maintenance = StorageMaintenanceService(
                dbQueue: manager.dbQueue,
                logRepository: logRepo,
                databaseURL: dbURL
            )

            let backupTarget = Constants.automaticBackupRetentionCount + 2
            for _ in 0..<backupTarget {
                _ = try maintenance.createManualBackup()
            }

            let snapshot = try maintenance.healthSnapshot()
            try check(snapshot.backupCount == backupTarget)
            try check(snapshot.latestBackupURL != nil)
        }
    }

    static func verifyWorkspaceKindsArchiveVersionsAndCloning() throws {
        try withTempDatabase { manager, _ in
            let projectRepo = ProjectRepository(dbQueue: manager.dbQueue)
            let entryRepo = EntryRepository(dbQueue: manager.dbQueue)

            let defaultProject = try unwrap(projectRepo.fetchDefault())
            try check(defaultProject.groupKind == .category)
            try check(defaultProject.isSystemProtected)

            let inboxProject = try unwrap(projectRepo.fetchInbox())
            try check(inboxProject.groupKind == .inbox)
            try check(inboxProject.name == Constants.inboxProjectName)
            try check(inboxProject.isSystemProtected)

            // Create a reusable category and an active project
            let videoCategory = Project(name: "视频制作", groupKind: .category)
            let clientProject = Project(name: "客户端重构项目", groupKind: .project)
            try projectRepo.create(videoCategory)
            try projectRepo.create(clientProject)

            // Archive and unarchive project
            try projectRepo.setArchived(id: clientProject.id, isArchived: true)
            let activeOnly = try projectRepo.fetchAll(includeArchived: false)
            try check(!activeOnly.contains(where: { $0.id == clientProject.id }))
            let allWithArchived = try projectRepo.fetchAll(includeArchived: true)
            try check(allWithArchived.first(where: { $0.id == clientProject.id })?.isArchived == true)

            try projectRepo.setArchived(id: clientProject.id, isArchived: false)
            try check(try projectRepo.fetchById(clientProject.id)?.isArchived == false)

            // Version history lifecycle: v1 -> v2 -> restore v1 (creates v3)
            var prompt = Entry(
                projectId: videoCategory.id,
                title: "分镜生成提示词 v1",
                content: "请生成 5 个镜头的分镜脚本",
                type: Constants.EntryType.prompt.rawValue
            )
            try entryRepo.create(prompt)

            var versions = try entryRepo.fetchVersions(forEntryId: prompt.id)
            try check(versions.count == 1)
            try check(versions.first?.versionNumber == 1)

            prompt.title = "分镜生成提示词 v2"
            prompt.content = "请生成 8 个镜头的电影感分镜脚本，包含运镜说明"
            try entryRepo.update(prompt, changeNote: "扩充镜头要求")

            versions = try entryRepo.fetchVersions(forEntryId: prompt.id)
            try check(versions.count == 2)
            try check(versions.first?.versionNumber == 2)
            try check(versions.first?.changeNote == "扩充镜头要求")

            let v1 = try unwrap(versions.last)
            do {
                try entryRepo.restoreVersion(versionId: v1.id, forEntryId: "other-entry")
                try check(false, "历史恢复必须在事务中校验词条归属")
            } catch RepositoryError.notFound {}
            let restored = try entryRepo.restoreVersion(versionId: v1.id, forEntryId: prompt.id)
            try check(restored.title == "分镜生成提示词 v1")
            try check(restored.content == "请生成 5 个镜头的分镜脚本")

            versions = try entryRepo.fetchVersions(forEntryId: prompt.id)
            try check(versions.count == 3)
            try check(versions.first?.versionNumber == 3)

            var autosaved = restored
            autosaved.content = "快照间隔内的最后一次修改"
            try entryRepo.update(autosaved, recordVersion: false)
            try entryRepo.restoreVersion(versionId: v1.id, forEntryId: prompt.id)
            let afterRestore = try entryRepo.fetchVersions(forEntryId: prompt.id)
            try check(afterRestore.map(\.versionNumber) == [5, 4, 3, 2, 1] && afterRestore[1].content == autosaved.content,
                      "恢复前应保留尚未生成历史快照的自动保存内容")

            // Clone from reusable category into a specific project
            let cloned = try entryRepo.cloneEntry(id: prompt.id, toProjectId: clientProject.id)
            try check(cloned.projectId == clientProject.id)
            try check(cloned.sourceEntryId == prompt.id)
            try check(cloned.content == restored.content)
            let clonedVersions = try entryRepo.fetchVersions(forEntryId: cloned.id)
            try check(clonedVersions.count == 1)

            // Todo completion state in Inbox without polluting version history
            let todoEntry = Entry(
                projectId: inboxProject.id,
                title: "整理手机端云同步字段",
                content: "待办：确认软删除与版本冲突合并策略",
                type: Constants.EntryType.todo.rawValue
            )
            try entryRepo.create(todoEntry)
            try entryRepo.setCompleted(id: todoEntry.id, isCompleted: true)
            let updatedTodo = try unwrap(entryRepo.fetchById(todoEntry.id))
            try check(updatedTodo.isCompleted)
            try check(try entryRepo.fetchVersions(forEntryId: todoEntry.id).count == 1)
        }
    }

    static func verifyReferenceWindowAndCloudSyncConflictPreservation() throws {
        try runAsyncOnMainRunLoop {
            try await verifyReferenceWindowAndCloudSyncConflictPreservationAsync()
        }
    }

    static func verifyReferenceWindowAndCloudSyncConflictPreservationAsync() async throws {
        // 1. Verify Cmd+Shift+N resolves to .openReferenceWindow
        let cmdShiftN = MainWindowViewModel.mainWindowKeyCommand(
            modifierFlags: [.command, .shift],
            charactersIgnoringModifiers: "N"
        )
        try check(cmdShiftN == .openReferenceWindow)

        // 2. Verify CloudSyncService bidirectional sync & Conflict-to-Version-History preservation
        try await withTempDatabaseAsync { macManager, macDBURL in
            try await withTempDatabaseAsync { mobileSimManager, _ in
                let macProjectRepo = ProjectRepository(dbQueue: macManager.dbQueue)
                let macEntryRepo = EntryRepository(dbQueue: macManager.dbQueue)
                let macSyncService = CloudSyncService(dbQueue: macManager.dbQueue)

                let mobileEntryRepo = EntryRepository(dbQueue: mobileSimManager.dbQueue)
                let mobileSyncService = CloudSyncService(dbQueue: mobileSimManager.dbQueue)

                let devCategory = Project(id: "cat-dev", name: "开发类", groupKind: .category)
                try macProjectRepo.create(devCategory)

                let sharedEntryId = "shared-entry-1"
                let baseDate = Date(timeIntervalSince1970: 1_710_000_000)
                let macInitialEntry = Entry(
                    id: sharedEntryId,
                    projectId: devCategory.id,
                    title: "Swift 并发检查清单",
                    content: "Mac 初始版本内容：检查 Sendable 与 MainActor",
                    type: Constants.EntryType.prompt.rawValue,
                    useCount: 3,
                    lastUsedAt: baseDate,
                    createdAt: baseDate,
                    updatedAt: baseDate
                )
                try macEntryRepo.create(macInitialEntry, changeNote: "Mac 初始创建")

                let sharedSyncFileURL = macDBURL
                    .deletingLastPathComponent()
                    .appendingPathComponent("PromptPanel-SharedSync.json")

                // Step A: Mac syncs to shared file
                let initialMacSync = try await macSyncService.syncNow(
                    endpoint: sharedSyncFileURL.path,
                    apiKey: ""
                )
                try check(FileManager.default.fileExists(atPath: sharedSyncFileURL.path))
                try check(initialMacSync.conflictsPreservedInVersions == 0)

                // Step A2: Regression test — pasting/executing an entry on Mac (later wall-clock time) must NOT bump updatedAt
                // and must NEVER overwrite a newer remote edit from Mobile during LWW merge, while still merging useCount & lastUsedAt!
                _ = try await mobileSyncService.syncNow(endpoint: sharedSyncFileURL.path, apiKey: "")
                var mobileFirstEdit = try unwrap(mobileEntryRepo.fetchById(sharedEntryId))
                mobileFirstEdit.content = "手机端先行编辑的新正文（不得被 Mac 随后的粘贴动作覆盖）"
                mobileFirstEdit.updatedAt = baseDate.addingTimeInterval(60)
                let mobileFirstEditSnapshot = mobileFirstEdit
                try await mobileSimManager.dbQueue.write { db in
                    try mobileFirstEditSnapshot.update(db)
                }
                _ = try await mobileSyncService.syncNow(endpoint: sharedSyncFileURL.path, apiKey: "")

                // Mac executes/pastes the stale entry NOW (wall-clock >> baseDate + 60s)
                try macEntryRepo.recordExecution(id: sharedEntryId)
                try macEntryRepo.recordExecution(id: sharedEntryId)
                let macAfterPaste = try unwrap(macEntryRepo.fetchById(sharedEntryId))
                try check(macAfterPaste.useCount == 5)
                try check(abs(macAfterPaste.updatedAt.timeIntervalSince(baseDate)) < 0.001)

                _ = try await macSyncService.syncNow(endpoint: sharedSyncFileURL.path, apiKey: "")
                let macAfterPasteSync = try unwrap(macEntryRepo.fetchById(sharedEntryId))
                try check(
                    macAfterPasteSync.content == "手机端先行编辑的新正文（不得被 Mac 随后的粘贴动作覆盖）",
                    "Local paste/execution must never overwrite newer remote content edit"
                )
                try check(macAfterPasteSync.useCount == 5, "Higher local useCount must survive remote content win")

                // Equal updatedAt usage merge: Mobile executes the same version without editing content
                _ = try await mobileSyncService.syncNow(endpoint: sharedSyncFileURL.path, apiKey: "")
                try mobileEntryRepo.recordExecution(id: sharedEntryId)
                try mobileEntryRepo.recordExecution(id: sharedEntryId)
                try check(try unwrap(mobileEntryRepo.fetchById(sharedEntryId)).useCount == 7)
                _ = try await mobileSyncService.syncNow(endpoint: sharedSyncFileURL.path, apiKey: "")
                _ = try await macSyncService.syncNow(endpoint: sharedSyncFileURL.path, apiKey: "")
                try check(
                    try unwrap(macEntryRepo.fetchById(sharedEntryId)).useCount == 7,
                    "useCount must merge monotonically even when remoteEntry.updatedAt == localEntry.updatedAt"
                )

                // Step B: Mobile edits the same entry with a newer timestamp (+300s),
                // while Mac ALSO edits the same entry locally (+100s) before syncing!
                var mobileEdited = try unwrap(mobileEntryRepo.fetchById(sharedEntryId))
                mobileEdited.content = "手机端修改后的新内容：增加 CloudSync 冲突自动留存测试"
                mobileEdited.useCount = 8
                mobileEdited.updatedAt = baseDate.addingTimeInterval(300)
                let mobileEditedSnapshot = mobileEdited
                try await mobileSimManager.dbQueue.write { db in
                    try mobileEditedSnapshot.update(db)
                }

                // Mobile pushes its newer edit to shared file
                _ = try await mobileSyncService.syncNow(endpoint: sharedSyncFileURL.path, apiKey: "")

                // Meanwhile on Mac, the user had made an offline local edit at +100s (older than mobile's +300s)
                var macOfflineEdited = try unwrap(macEntryRepo.fetchById(sharedEntryId))
                macOfflineEdited.content = "Mac 离线期间修改的本地内容（不应丢失）"
                macOfflineEdited.updatedAt = baseDate.addingTimeInterval(100)
                let macOfflineEditedSnapshot = macOfflineEdited
                try await macManager.dbQueue.write { db in
                    // Simulate un-snapshotted or local divergent state before sync
                    try macOfflineEditedSnapshot.update(db)
                }

                // Step C: Mac syncs with shared file -> Mobile's +300s wins as current Entry,
                // AND Mac's +100s content is automatically preserved in entry_versions!
                let conflictSyncSummary = try await macSyncService.syncNow(
                    endpoint: sharedSyncFileURL.path,
                    apiKey: ""
                )
                try check(conflictSyncSummary.entriesUpdated == 1)
                try check(conflictSyncSummary.conflictsPreservedInVersions == 1)

                let finalMacEntry = try unwrap(macEntryRepo.fetchById(sharedEntryId))
                try check(finalMacEntry.content == "手机端修改后的新内容：增加 CloudSync 冲突自动留存测试")
                try check(finalMacEntry.useCount == 8)

                let allMacVersions = try macEntryRepo.fetchVersions(forEntryId: sharedEntryId)
                try check(allMacVersions.contains(where: { $0.content == "Mac 离线期间修改的本地内容（不应丢失）" }))
                try check(allMacVersions.contains(where: { $0.content == "手机端修改后的新内容：增加 CloudSync 冲突自动留存测试" }))

                // Step D: Verify camelCase + fractional-seconds payload from Mobile/Python server decodes & preserves older incoming conflict
                let mobileCamelJSON = """
                {
                  "schemaVersion": 2,
                  "deviceId": "mobile-flutter-test",
                  "exportedAt": "2024-03-09T16:10:00.123456Z",
                  "projects": [
                    {
                      "id": "cat-dev",
                      "name": "开发类",
                      "isDefault": false,
                      "groupKindRaw": "category",
                      "isArchived": false,
                      "createdAt": "2024-03-09T16:00:00.000Z",
                      "updatedAt": "2024-03-09T16:00:00.000Z"
                    }
                  ],
                  "entries": [
                    {
                      "id": "shared-entry-1",
                      "projectId": "cat-dev",
                      "title": "Swift 并发检查清单",
                      "content": "另一台手机在稍早时间点的离线修改版本（同样不应丢失）",
                      "type": "prompt",
                      "isPinned": false,
                      "isCompleted": true,
                      "sortOrder": 0,
                      "useCount": 9,
                      "lastUsedAt": "2024-03-09T16:03:00.500Z",
                      "createdAt": "2024-03-09T16:00:00.000Z",
                      "updatedAt": "2024-03-09T16:02:00.250Z",
                      "tags": ["swift", "concurrency"]
                    }
                  ],
                  "versions": []
                }
                """.data(using: .utf8)!
                let decodedMobileEnvelope = try CloudSyncService.makeDecoder().decode(CloudSyncEnvelope.self, from: mobileCamelJSON)
                let camelMergeSummary = try macSyncService.mergeRemoteEnvelope(decodedMobileEnvelope)
                try check(camelMergeSummary.conflictsPreservedInVersions == 1)
                let macVersionsAfterCamelMerge = try macEntryRepo.fetchVersions(forEntryId: sharedEntryId)
                try check(macVersionsAfterCamelMerge.contains(where: { $0.content == "另一台手机在稍早时间点的离线修改版本（同样不应丢失）" }))
                try check(try unwrap(macEntryRepo.fetchById(sharedEntryId)).useCount == 9)
                let macDefaultProjects = try macProjectRepo.fetchAll(includeArchived: true).filter(\.isDefault)
                try check(macDefaultProjects.count == 1, "CloudSync must not duplicate default projects across devices")

                // Step D2: Verify mixed snake_case + camelCase JSON (Android mutating camelCase on a Mac-originated snake_case record) picks newer camelCase
                let macDefaultId = macDefaultProjects[0].id
                let mixedPhoneEditJSON = """
                {
                  "schemaVersion": 2,
                  "deviceId": "android-mixed-case-client",
                  "exportedAt": "2030-01-01T12:00:00.000Z",
                  "projects": [],
                  "entries": [
                    {
                      "id": "\(sharedEntryId)",
                      "project_id": "\(macDefaultId)",
                      "projectId": "\(macDefaultId)",
                      "title": "手机上最新改动的标题",
                      "content": "手机上修改了便签，携带旧 updated_at 与新 updatedAt 时必须正常同步到电脑",
                      "type": "note",
                      "is_pinned": false,
                      "isPinned": true,
                      "is_completed": false,
                      "isCompleted": true,
                      "sort_order": 0,
                      "use_count": 9,
                      "useCount": 12,
                      "created_at": "2024-03-09T16:00:00.000Z",
                      "updated_at": "2024-03-09T16:00:00.000Z",
                      "updatedAt": "2030-01-01T12:00:00.000Z",
                      "tags": ["mobile", "synced"]
                    }
                  ],
                  "versions": []
                }
                """.data(using: .utf8)!
                let decodedMixedEnvelope = try CloudSyncService.makeDecoder().decode(CloudSyncEnvelope.self, from: mixedPhoneEditJSON)
                let mixedMergeSummary = try macSyncService.mergeRemoteEnvelope(decodedMixedEnvelope)
                try check(mixedMergeSummary.entriesUpdated == 1, "Newer camelCase updatedAt must win over stale snake_case updated_at")
                let syncedFromMixedPhone = try unwrap(macEntryRepo.fetchById(sharedEntryId))
                try check(syncedFromMixedPhone.title == "手机上最新改动的标题")
                try check(syncedFromMixedPhone.content == "手机上修改了便签，携带旧 updated_at 与新 updatedAt 时必须正常同步到电脑")
                try check(syncedFromMixedPhone.isCompleted == true)
                try check(syncedFromMixedPhone.isPinned == true)
                try check(syncedFromMixedPhone.useCount == 12)

                // Step E: Verify soft-delete tombstones prevent resurrection across CloudSync
                try macEntryRepo.delete(id: sharedEntryId)
                try check(try macEntryRepo.fetchById(sharedEntryId) == nil)
                _ = try await macSyncService.syncNow(endpoint: sharedSyncFileURL.path, apiKey: "")
                try check(try macEntryRepo.fetchById(sharedEntryId) == nil, "Soft-deleted entry must not resurrect on sync")
                _ = try await mobileSyncService.syncNow(endpoint: sharedSyncFileURL.path, apiKey: "")
                try check(try mobileEntryRepo.fetchById(sharedEntryId) == nil, "Soft-delete tombstone must propagate to peer device")

                // Step F: Verify subpath health check URL resolution & HTTPS transport enforcement
                try check(CloudSyncService.resolvedHealthPath(from: "") == "/v1/health")
                try check(CloudSyncService.resolvedHealthPath(from: "/v1/sync") == "/v1/health")
                try check(CloudSyncService.resolvedHealthPath(from: "/promptpanel/v1/sync") == "/promptpanel/v1/health")
                try check(CloudSyncService.resolvedHealthPath(from: "/api/sync") == "/api/v1/health")

                try check(CloudSyncService.isAllowedRemoteHTTPURL(URL(string: "https://sync.example.com/v1/sync")!))
                try check(CloudSyncService.isAllowedRemoteHTTPURL(URL(string: "http://127.0.0.1:18787/v1/sync")!))
                try check(CloudSyncService.isAllowedRemoteHTTPURL(URL(string: "http://localhost:18787/v1/sync")!))
                try check(!CloudSyncService.isAllowedRemoteHTTPURL(URL(string: "http://192.0.2.10:18787/v1/sync")!))
                try check(!CloudSyncService.isAllowedRemoteHTTPURL(URL(string: "http://sync.example.com/v1/sync")!))

                var rejectedCleartextSync = false
                do {
                    _ = try await macSyncService.syncNow(endpoint: "http://192.0.2.10:18787/v1/sync", apiKey: "")
                } catch let error as CloudSyncError {
                    if case .invalidEndpoint = error {
                        rejectedCleartextSync = true
                    }
                }
                try check(rejectedCleartextSync, "Non-loopback cleartext HTTP sync endpoint must be rejected")

                // Step G: Verify AES-256-GCM+Gzip (HKDF-SHA256) envelope encryption & Keychain/marker token isolation
                let testToken = "pp_live_secret_token_2026_aead_verify"
                let sealedPayload = try CloudSyncCrypto.sealEnvelopeData(mobileCamelJSON, apiKey: testToken)
                let sealedString = String(data: sealedPayload, encoding: .utf8) ?? ""
                try check(sealedString.contains("\"cipher\":\"aes-256-gcm+gzip\""))
                try check(!sealedString.contains("Swift 并发检查清单"), "Plaintext entry title must never appear in AES-256-GCM ciphertext")
                let openedPayload = try CloudSyncCrypto.openEnvelopeData(sealedPayload, apiKey: testToken)
                try check(openedPayload == mobileCamelJSON)

                var wrongKeyThrew = false
                do {
                    _ = try CloudSyncCrypto.openEnvelopeData(sealedPayload, apiKey: "pp_live_wrong_token_000000000000")
                } catch {
                    wrongKeyThrew = true
                }
                try check(wrongKeyThrew, "AES-256-GCM authentication tag must reject wrong token")

                let macSettingsRepo = SettingsRepository(dbQueue: macManager.dbQueue)
                try macSettingsRepo.setCloudSyncApiKey(testToken)
                let rawStoredKey = try await macManager.dbQueue.read { db in
                    try String.fetchOne(db, sql: "SELECT value FROM app_settings WHERE key = ?", arguments: [Constants.SettingsKey.cloudSyncApiKey])
                }
                try check(
                    rawStoredKey == SettingsRepository.keychainStoredMarker,
                    "SQLite app_settings must only store keychain:v1 marker so database backups never leak sync tokens"
                )
                try check(try macSettingsRepo.getCloudSyncApiKey() == testToken)

                // Legacy enc:v2: rows in app_settings must transparently decrypt, migrate to secret store, and scrub SQLite to keychain:v1
                let legacyToken = "pp_live_legacy_migrated_token_2025"
                let legacyEncoded = try SettingsRepository.makeLegacyEncryptedApiKeyForMigrationTest(legacyToken)
                try macSettingsRepo.set(Constants.SettingsKey.cloudSyncApiKey, value: legacyEncoded)
                try check(try macSettingsRepo.getCloudSyncApiKey() == legacyToken)
                let scrubbedKey = try await macManager.dbQueue.read { db in
                    try String.fetchOne(db, sql: "SELECT value FROM app_settings WHERE key = ?", arguments: [Constants.SettingsKey.cloudSyncApiKey])
                }
                try check(scrubbedKey == SettingsRepository.keychainStoredMarker, "Legacy enc:v2: ciphertext must be scrubbed after migration")
            }
        }
    }

    static func verifyCloudSyncDataLossProtectionAndThrottledBackups() throws {
        try runAsyncOnMainRunLoop {
            try await verifyCloudSyncDataLossProtectionAndThrottledBackupsAsync()
        }
    }

    static func verifyCloudSyncDataLossProtectionAndThrottledBackupsAsync() async throws {
        try await withTempDatabaseAsync { manager, dbURL in
            let projectRepo = ProjectRepository(dbQueue: manager.dbQueue)
            let entryRepo = EntryRepository(dbQueue: manager.dbQueue)
            let logRepo = LogRepository(dbQueue: manager.dbQueue)
            let maintenance = StorageMaintenanceService(
                dbQueue: manager.dbQueue,
                logRepository: logRepo,
                databaseURL: dbURL
            )
            let syncService = CloudSyncService(
                dbQueue: manager.dbQueue,
                storageMaintenanceService: maintenance
            )

            // 1. Verify high-frequency sync backup throttling:
            // Repeated calls within the throttle window must only create 1 sync backup and 1 sync-guard backup
            let firstSyncBackup = try maintenance.createSyncSafetyBackupIfNeeded(isGuardTrigger: false)
            try check(firstSyncBackup != nil)
            for _ in 0..<5 {
                let throttled = try maintenance.createSyncSafetyBackupIfNeeded(isGuardTrigger: false)
                try check(throttled == nil, "Throttled routine sync backup must not duplicate within minimum interval")
            }

            let firstGuardBackup = try maintenance.createSyncSafetyBackupIfNeeded(isGuardTrigger: true)
            try check(firstGuardBackup != nil)
            let secondGuardBackup = try maintenance.createSyncSafetyBackupIfNeeded(isGuardTrigger: true)
            try check(secondGuardBackup == nil, "Throttled guard backup must not duplicate within minimum interval")

            // Sync backups must not prevent launch maintenance from creating a launch backup
            let launchSnapshot = try maintenance.performLaunchMaintenance()
            try check(launchSnapshot.backupCount == 3)

            // 2. Verify strict envelope validation rejects non-envelope gateway JSON
            let invalidGatewayJSON = #"{"status":"ok","message":"gateway proxy response"}"#.data(using: .utf8)!
            var gatewayDecodeFailed = false
            do {
                _ = try CloudSyncService.makeDecoder().decode(CloudSyncEnvelope.self, from: invalidGatewayJSON)
            } catch {
                gatewayDecodeFailed = true
            }
            try check(gatewayDecodeFailed, "Non-envelope JSON must be rejected instead of decoding as an empty sync envelope")

            // 3. Seed 4 active entries in a custom project and sync to shared file
            let baseTime = Date(timeIntervalSince1970: 1_720_000_000)
            let teamProject = Project(
                id: "proj-team",
                name: "核心词库项目",
                groupKind: .project,
                createdAt: baseTime,
                updatedAt: baseTime
            )
            try projectRepo.create(teamProject)

            for i in 1...4 {
                let entry = Entry(
                    id: "protected-entry-\(i)",
                    projectId: teamProject.id,
                    title: "关键提示词 \(i)",
                    content: "核心业务内容 \(i) — 绝不能因云端异常而丢失",
                    createdAt: baseTime,
                    updatedAt: baseTime
                )
                try entryRepo.create(entry)
            }

            let syncFileURL = dbURL.deletingLastPathComponent().appendingPathComponent("CloudSync-GuardTest.json")
            _ = try await syncService.syncNow(endpoint: syncFileURL.path, apiKey: "")

            // 4. Simulate cloud mass-tombstone disaster: remote marks the project and all 4 entries as deleted with a newer timestamp!
            let disasterTime = baseTime.addingTimeInterval(600)
            var poisonedProject = teamProject
            poisonedProject.deletedAt = disasterTime
            poisonedProject.updatedAt = disasterTime

            let poisonedEntries: [Entry] = (1...4).map { i in
                Entry(
                    id: "protected-entry-\(i)",
                    projectId: teamProject.id,
                    title: "关键提示词 \(i)",
                    content: "核心业务内容 \(i) — 绝不能因云端异常而丢失",
                    createdAt: baseTime,
                    updatedAt: disasterTime,
                    deletedAt: disasterTime
                )
            }
            let poisonedEnvelope = CloudSyncEnvelope(
                deviceId: "poisoned-cloud",
                exportedAt: disasterTime,
                projects: [poisonedProject],
                entries: poisonedEntries,
                versions: []
            )
            try CloudSyncService.makeEncoder().encode(poisonedEnvelope).write(to: syncFileURL, options: .atomic)

            // Sync against the poisoned cloud file: circuit breaker must block the mass wipe and heal the cloud file!
            let guardSummary = try await syncService.syncNow(endpoint: syncFileURL.path, apiKey: "")
            try check(guardSummary.protectedEntriesCount == 4, "Circuit breaker must protect all 4 active entries from mass deletion")
            try check(guardSummary.protectedProjectsCount >= 1, "Circuit breaker must protect the parent project from deletion")

            for i in 1...4 {
                let localEntry = try unwrap(entryRepo.fetchById("protected-entry-\(i)"))
                try check(localEntry.deletedAt == nil)
                try check(localEntry.projectId == teamProject.id)
            }
            try check(try projectRepo.fetchById(teamProject.id) != nil)

            // Verify the cloud file itself was healed by the local push
            let healedCloudData = try Data(contentsOf: syncFileURL)
            let healedCloudEnvelope = try CloudSyncService.makeDecoder().decode(CloudSyncEnvelope.self, from: healedCloudData)
            let healedActiveIds = Set(healedCloudEnvelope.entries.filter { $0.deletedAt == nil }.map(\.id))
            for i in 1...4 {
                try check(healedActiveIds.contains("protected-entry-\(i)"), "Cloud sync file must be re-healed with active local entries")
            }

            // 5. Simulate complete cloud wipe (empty envelope on cloud) -> local must preserve all data and re-seed cloud
            let wipedEnvelope = CloudSyncEnvelope(
                deviceId: "wiped-cloud-server",
                exportedAt: disasterTime.addingTimeInterval(1200),
                projects: [],
                entries: [],
                versions: []
            )
            try CloudSyncService.makeEncoder().encode(wipedEnvelope).write(to: syncFileURL, options: .atomic)
            _ = try await syncService.syncNow(endpoint: syncFileURL.path, apiKey: "")
            try check(try entryRepo.fetchByProject(teamProject.id).count == 4, "Local entries must survive an empty cloud reset")

            let reseededCloudData = try Data(contentsOf: syncFileURL)
            let reseededEnvelope = try CloudSyncService.makeDecoder().decode(CloudSyncEnvelope.self, from: reseededCloudData)
            try check(reseededEnvelope.entries.filter { $0.deletedAt == nil }.count >= 4, "Empty cloud must be re-seeded from local library")

            // 6. Verify manual soft-delete recovery (`recoverDeletedAndSync`)
            try entryRepo.delete(id: "protected-entry-1")
            try check(try entryRepo.fetchById("protected-entry-1") == nil)
            let recoveryResult = try await syncService.recoverDeletedAndSync(endpoint: syncFileURL.path, apiKey: "")
            try check(recoveryResult.entriesRestored >= 1)
            try check(try entryRepo.fetchById("protected-entry-1") != nil, "Soft-deleted entry must be restored by recoverDeletedAndSync")
        }
    }

    static func verifyCompletedRankingCleanupAndArchivedExclusion() throws {
        try withTempDatabase { manager, _ in
            let projectRepo = ProjectRepository(dbQueue: manager.dbQueue)
            let entryRepo = EntryRepository(dbQueue: manager.dbQueue)
            let inbox = try unwrap(projectRepo.fetchInbox())
            let activeProject = Project(id: "proj-active-rank", name: "活跃项目", groupKind: .project)
            let archivedProject = Project(id: "proj-archived-rank", name: "归档项目", groupKind: .project, isArchived: true)
            try projectRepo.create(activeProject)
            try projectRepo.create(archivedProject)

            let oldDate = Date(timeIntervalSinceNow: -86_400)
            let now = Date()

            // Unfinished entry is unpinned and older; completed entry is pinned, heavily used, and updated right now!
            let unfinishedTodo = Entry(
                id: "todo-open",
                projectId: inbox.id,
                title: "未完成待办",
                content: "必须排在前面",
                type: Constants.EntryType.todo.rawValue,
                isPinned: false,
                isCompleted: false,
                useCount: 0,
                createdAt: oldDate,
                updatedAt: oldDate
            )
            let completedPinnedNote = Entry(
                id: "note-done-pinned",
                projectId: inbox.id,
                title: "已完成置顶便签",
                content: "即便置顶且刚更新也应下沉",
                type: Constants.EntryType.note.rawValue,
                isPinned: true,
                isCompleted: true,
                useCount: 50,
                lastUsedAt: now,
                createdAt: oldDate,
                updatedAt: now
            )
            let activeCompleted = Entry(
                id: "active-done",
                projectId: activeProject.id,
                title: "活跃项目已完成项",
                content: "active completed",
                type: Constants.EntryType.todo.rawValue,
                isCompleted: true
            )
            let archivedEntry = Entry(
                id: "archived-note",
                projectId: archivedProject.id,
                title: "归档项目词条",
                content: "archived body",
                type: Constants.EntryType.note.rawValue,
                isCompleted: false
            )

            try entryRepo.create(completedPinnedNote)
            try entryRepo.create(unfinishedTodo)
            try entryRepo.create(activeCompleted)
            try entryRepo.create(archivedEntry)

            // Unfinished always ranks before completed, even if pinned and newer.
            let inboxFetched = try entryRepo.fetchByProject(inbox.id)
            try check(inboxFetched.map(\.id) == [unfinishedTodo.id, completedPinnedNote.id])

            // Toggle unfinishedTodo to completed -> updatedAt = now; add a new unfinished item and verify ranking
            let secondUnfinished = Entry(
                id: "todo-open-2",
                projectId: inbox.id,
                title: "第二条未完成",
                content: "保持在顶部",
                type: Constants.EntryType.todo.rawValue,
                createdAt: oldDate,
                updatedAt: oldDate
            )
            try entryRepo.create(secondUnfinished)
            try entryRepo.setCompleted(id: unfinishedTodo.id, isCompleted: true)

            let reFetchedInbox = try entryRepo.fetchByProject(inbox.id)
            try check(reFetchedInbox.first?.id == secondUnfinished.id, "Toggling completion must sink item below unfinished entries")
            let panelSorted = try EntrySearchService(entryRepository: entryRepo).search(
                query: "", currentProjectId: inbox.id, defaultProjectId: projectRepo.fetchDefault()?.id
            )
            try check(panelSorted.map(\.id) == reFetchedInbox.map(\.id))

            // 2. fetchAll(excludeArchivedProjects:)
            let allIncludingArchived = try entryRepo.fetchAll(excludeArchivedProjects: false)
            try check(allIncludingArchived.contains(where: { $0.id == archivedEntry.id }))
            let nonArchivedOnly = try entryRepo.fetchAll(excludeArchivedProjects: true)
            try check(!nonArchivedOnly.contains(where: { $0.id == archivedEntry.id }))
            try check(nonArchivedOnly.contains(where: { $0.id == secondUnfinished.id }))

            // 3. deleteCompleted(ids:) only touches the listed ids, and only when they are completed
            let scopedDeleted = try entryRepo.deleteCompleted(ids: try entryRepo.fetchByProject(inbox.id).map(\.id))
            try check(scopedDeleted == 2, "Expected 2 completed entries soft-deleted in inbox")
            try check(try entryRepo.fetchByProject(inbox.id).map(\.id) == [secondUnfinished.id])
            try check(try entryRepo.fetchById(activeCompleted.id) != nil, "Completed entry in another project must remain untouched")

            let globalDeleted = try entryRepo.deleteCompleted(ids: [activeCompleted.id])
            try check(globalDeleted == 1, "Expected remaining 1 completed entry soft-deleted globally")
            try check(try entryRepo.fetchById(activeCompleted.id) == nil)
        }
    }

    static func verifyQuickPanelAllScopeCaptureFilterHoverAndPreview() throws {
        try runAsyncOnMainRunLoop {
            try await verifyQuickPanelAllScopeCaptureFilterHoverAndPreviewAsync()
        }
    }

    static func verifyQuickPanelAllScopeCaptureFilterHoverAndPreviewAsync() async throws {
        try await withTempDatabaseAsync { manager, _ in
            let projectRepo = ProjectRepository(dbQueue: manager.dbQueue)
            let entryRepo = EntryRepository(dbQueue: manager.dbQueue)
            let settingsRepo = SettingsRepository(dbQueue: manager.dbQueue)
            let logRepo = LogRepository(dbQueue: manager.dbQueue)
            let defaultProject = try unwrap(projectRepo.fetchDefault())
            let inboxProject = try unwrap(projectRepo.fetchInbox())

            let projectAlpha = Project(id: "proj-alpha", name: "前端工程", groupKind: .project)
            let archivedProject = Project(id: "proj-old", name: "归档老工程", groupKind: .project, isArchived: true)
            try projectRepo.create(projectAlpha)
            try projectRepo.create(archivedProject)

            let promptEntry = Entry(
                id: "qp-prompt",
                projectId: defaultProject.id,
                title: "系统架构评审 Prompt",
                content: "请评审以下微服务边界与容错方案",
                type: Constants.EntryType.prompt.rawValue
            )
            let codeEntry = Entry(
                id: "qp-code",
                projectId: projectAlpha.id,
                title: "Debounce Hook",
                content: "function useDebounce(value, delay) { return value; }",
                type: Constants.EntryType.code.rawValue
            )
            let archivedSecret = Entry(
                id: "qp-archived",
                projectId: archivedProject.id,
                title: "Debounce Legacy",
                content: "archived legacy snippet",
                type: Constants.EntryType.code.rawValue
            )
            try entryRepo.create(promptEntry)
            try entryRepo.create(codeEntry)
            try entryRepo.create(archivedSecret)

            let appState = AppState()
            appState.loadPersistedState(currentProjectId: defaultProject.id, defaultProjectId: defaultProject.id)

            let spyClipboard = SpyClipboardService()
            let spyPaste = SpyPasteService()
            let stubPermission = StubPermissionService()
            let executeService = ExecuteService(
                clipboardService: spyClipboard,
                pasteService: spyPaste,
                entryRepository: entryRepo,
                logRepository: logRepo,
                permissionService: stubPermission,
                targetApplicationProvider: { nil },
                currentFrontApplicationProvider: { nil }
            )

            var panelCloseCount = 0
            let viewModel = QuickPanelViewModel(
                appState: appState,
                projectRepository: projectRepo,
                entryRepository: entryRepo,
                settingsRepository: settingsRepo,
                searchService: EntrySearchService(entryRepository: entryRepo),
                executeService: executeService,
                clipboardService: spyClipboard,
                permissionService: PermissionService(),
                onClosePanel: { panelCloseCount += 1 }
            )
            var mockClipboardText: String? = "剪贴板临时灵感\n第二行补充 #clip"
            viewModel.clipboardTextProvider = { mockClipboardText }

            viewModel.prepareForPresentation()
            viewModel.handleSearchFieldFocus(
                PanelFocusResult(token: viewModel.focusToken, succeeded: true, attempt: 1)
            )
            await waitUntilAsync(timeout: 1.0) {
                viewModel.isExecutionReady && !viewModel.isScopeSearchInFlight
            }

            // 1. All-projects scope ("__all_projects__") browse & search excludes archived projects and preserves persisted project ID
            viewModel.activateScope(QuickPanelViewModel.allProjectsScopeId)
            await waitUntilAsync(timeout: 1.5) { !viewModel.isScopeSearchInFlight }
            try check(viewModel.isAllProjectsScope)
            try check(!viewModel.isShowingGlobalFallback)
            try check(try settingsRepo.getCurrentProjectId() == defaultProject.id)
            try check(viewModel.entries.contains(where: { $0.id == promptEntry.id }))
            try check(viewModel.entries.contains(where: { $0.id == codeEntry.id }))
            try check(!viewModel.entries.contains(where: { $0.id == archivedSecret.id }))

            viewModel.query = "Debounce"
            await waitUntilAsync(timeout: 1.5) { !viewModel.isScopeSearchInFlight }
            try check(viewModel.entries.map(\.id) == [codeEntry.id])
            viewModel.query = ""
            await waitUntilAsync(timeout: 1.5) { !viewModel.isScopeSearchInFlight }

            // 2. Tab / Shift+Tab scope cycling (`cycleScope`)
            let scopes = viewModel.availableScopeIds
            try check(scopes.first == QuickPanelViewModel.allProjectsScopeId)
            try check(scopes.contains(inboxProject.id))
            try check(scopes.contains(projectAlpha.id))
            viewModel.activateScope(scopes[0])
            await waitUntilAsync(timeout: 1.5) { !viewModel.isScopeSearchInFlight }
            viewModel.cycleScope(1)
            try check(viewModel.currentProjectId == scopes[1])
            viewModel.cycleScope(-1)
            try check(viewModel.currentProjectId == scopes[0])
            viewModel.cycleScope(-1)
            try check(viewModel.currentProjectId == scopes.last)

            // 3. Quick-capture prefixes (`; `, `n `, `t `, `todo:`) enter capture mode and save on Enter without pasting old entries
            viewModel.activateScope(projectAlpha.id)
            await waitUntilAsync(timeout: 1.5) { !viewModel.isScopeSearchInFlight }
            let clipboardWritesBeforeCapture = spyClipboard.writtenTexts.count

            try check(QuickPanelViewModel.parseQuickCapture(from: "n 会议纪要 #sync")?.type == .note)
            try check(QuickPanelViewModel.parseQuickCapture(from: "todo: 修复样式细节 #ui")?.type == .todo)
            viewModel.query = "\tToDo：   首行 #QA\n" + String(repeating: "长正文👋\n", count: 300)
            try check(viewModel.quickCaptureDraft?.title == "首行" && viewModel.quickCaptureDraft?.tags == ["QA"])
            try check(viewModel.quickCaptureDraft?.matchedPrefix == "ToDo：")
            viewModel.query = "普通查询"
            try check(viewModel.quickCaptureDraft == nil)

            viewModel.query = "; 周五发版检查清单 #release #mac"
            try check(viewModel.isQuickCaptureMode)
            let noteDraft = try unwrap(viewModel.quickCaptureDraft)
            try check(noteDraft.type == .note)
            try check(noteDraft.tags == ["release", "mac"])
            viewModel.executeSelection(triggerSource: .keyboardSubmit)
            await waitUntilAsync(timeout: 1.5) { !viewModel.isScopeSearchInFlight }
            try check(spyClipboard.writtenTexts.count == clipboardWritesBeforeCapture, "Enter in quick-capture mode must save note, not execute/copy stale entry")
            try check(viewModel.query.isEmpty && viewModel.quickCaptureDraft == nil)
            try check(viewModel.currentProjectId == projectAlpha.id, "Quick capture into inbox must keep current project scope unchanged")
            let savedQuickNote = try unwrap(
                entryRepo.fetchByProject(inboxProject.id).first(where: { $0.content.contains("周五发版检查清单") })
            )
            try check(savedQuickNote.type == Constants.EntryType.note.rawValue)
            try check(savedQuickNote.tags == ["release", "mac"])

            viewModel.query = "t 补充回归单测 #qa"
            try check(viewModel.quickCaptureDraft?.type == .todo)
            viewModel.executeSelection(triggerSource: .keyboardSubmit)
            await waitUntilAsync(timeout: 1.5) { !viewModel.isScopeSearchInFlight }
            let savedQuickTodo = try unwrap(
                entryRepo.fetchByProject(inboxProject.id).first(where: { $0.content.contains("补充回归单测") })
            )
            try check(savedQuickTodo.type == Constants.EntryType.todo.rawValue)
            try check(savedQuickTodo.tags == ["qa"])

            // 3b. One-click direct typing mode (`startQuickCapture(type:)`) enters `; ` / `t `, closes overlays, bumps focusToken, and preserves body on mode switch
            viewModel.isScopeDropdownOpen = true
            viewModel.isPreviewPresented = true
            let tokenBeforeStartCapture = viewModel.focusToken
            viewModel.startQuickCapture(type: .note)
            try check(viewModel.query == "; ")
            try check(!viewModel.isScopeDropdownOpen)
            try check(!viewModel.isPreviewPresented)
            try check(viewModel.focusToken == tokenBeforeStartCapture + 1)
            try check(viewModel.quickCaptureDraft?.type == .note)
            try check(viewModel.quickCaptureDraft?.hasContent == false)

            // A shortcut on an empty draft must never save unrelated clipboard text.
            let beforeEmptyShortcut = try entryRepo.fetchByProject(inboxProject.id).count
            _ = viewModel.handlePanelKeyCommand(.quickCreateTodo)
            try check(try entryRepo.fetchByProject(inboxProject.id).count == beforeEmptyShortcut, "Blank draft saved clipboard")
            try check(viewModel.quickCaptureDraft?.type == .todo)
            try check(viewModel.quickCaptureDraft?.hasContent == false)
            viewModel.query = ""
            _ = viewModel.handlePanelKeyCommand(.quickCreateNote)
            try check(viewModel.quickCaptureDraft?.type == .note)
            try check(try entryRepo.fetchByProject(inboxProject.id).count == beforeEmptyShortcut)

            viewModel.query = "; 一键写便签直接切换类型 #ux"
            let tokenBeforeSwitchToTodo = viewModel.focusToken
            viewModel.startQuickCapture(type: .todo)
            try check(viewModel.query == "t 一键写便签直接切换类型 #ux")
            try check(viewModel.focusToken == tokenBeforeSwitchToTodo + 1)
            try check(viewModel.quickCaptureDraft?.type == .todo)
            viewModel.executeSelection(force: true, triggerSource: .pointerClick)
            await waitUntilAsync(timeout: 1.5) { !viewModel.isScopeSearchInFlight }
            let savedDirectCapture = try unwrap(
                entryRepo.fetchByProject(inboxProject.id).first(where: { $0.content.contains("一键写便签直接切换类型") })
            )
            try check(savedDirectCapture.type == Constants.EntryType.todo.rawValue)
            try check(savedDirectCapture.tags == ["ux"])

            // 4. Shift+Enter (.quickCreateNote) & Option+Enter (.quickCreateTodo) key commands + clipboard quick-note
            try check(
                QuickPanelViewModel.panelKeyCommand(
                    keyCode: 36,
                    modifierFlags: [.shift],
                    charactersIgnoringModifiers: "\r"
                ) == .quickCreateNote
            )
            try check(
                QuickPanelViewModel.panelKeyCommand(
                    keyCode: 36,
                    modifierFlags: [.option],
                    charactersIgnoringModifiers: "\r"
                ) == .quickCreateTodo
            )
            try check(
                QuickPanelViewModel.panelKeyCommand(
                    modifierFlags: [.command],
                    charactersIgnoringModifiers: "y"
                ) == .togglePreview
            )

            viewModel.query = "快捷键直存便签 #fast"
            _ = viewModel.handlePanelKeyCommand(.quickCreateNote)
            await waitUntilAsync(timeout: 1.5) { !viewModel.isScopeSearchInFlight }
            try check(
                try entryRepo.fetchByProject(inboxProject.id).contains(where: {
                    $0.content == "快捷键直存便签" && $0.type == Constants.EntryType.note.rawValue && $0.tags == ["fast"]
                })
            )

            viewModel.query = "快捷键直存待办 #next"
            _ = viewModel.handlePanelKeyCommand(.quickCreateTodo)
            await waitUntilAsync(timeout: 1.5) { !viewModel.isScopeSearchInFlight }
            try check(
                try entryRepo.fetchByProject(inboxProject.id).contains(where: {
                    $0.content == "快捷键直存待办" && $0.type == Constants.EntryType.todo.rawValue && $0.tags == ["next"]
                })
            )

            viewModel.quickCreateNoteFromClipboard()
            await waitUntilAsync(timeout: 1.5) { !viewModel.isScopeSearchInFlight }
            try check(
                try entryRepo.fetchByProject(inboxProject.id).contains(where: {
                    $0.title == "剪贴板临时灵感" && $0.type == Constants.EntryType.note.rawValue
                })
            )
            mockClipboardText = nil
            viewModel.refreshClipboardState()
            try check(!viewModel.hasClipboardText)

            // 5. Kind filter (`activeKindFilter`) + smart `defaultQuickCreateType`
            viewModel.activateScope(QuickPanelViewModel.allProjectsScopeId)
            await waitUntilAsync(timeout: 1.5) { !viewModel.isScopeSearchInFlight }
            let totalUnfiltered = viewModel.unfilteredEntries.count
            try check(totalUnfiltered >= 5)

            viewModel.activeKindFilter = .code
            try check(viewModel.entries.allSatisfy { $0.type == Constants.EntryType.code.rawValue })
            try check(viewModel.defaultQuickCreateType == .code)

            viewModel.activeKindFilter = .todo
            try check(viewModel.defaultQuickCreateType == .todo)

            viewModel.activeKindFilter = .noteAndTodo
            try check(viewModel.entries.allSatisfy {
                $0.type == Constants.EntryType.note.rawValue || $0.type == Constants.EntryType.todo.rawValue
            })
            try check(viewModel.defaultQuickCreateType == .note)

            viewModel.activeKindFilter = .all
            try check(viewModel.entries.count == totalUnfiltered)

            // 6. Deterministic keyboard selection scroll revision (pointer selection never triggers scroll jumps)
            try check(viewModel.entries.count >= 3)
            let revisionBeforePointerSelect = viewModel.scrollSelectionRevision
            viewModel.selectEntry(at: 2)
            try check(viewModel.selectedIndex == 2, "Pointer selection should update selectedIndex")
            try check(
                viewModel.scrollSelectionRevision == revisionBeforePointerSelect,
                "Pointer selection must not increment scrollSelectionRevision"
            )

            viewModel.moveSelection(.up)
            try check(viewModel.selectedIndex == 1)
            try check(viewModel.scrollSelectionRevision == revisionBeforePointerSelect + 1)

            viewModel.moveSelection(.down)
            try check(viewModel.selectedIndex == 2)
            try check(viewModel.scrollSelectionRevision == revisionBeforePointerSelect + 2)

            viewModel.selectEntry(at: 0)
            try check(viewModel.selectedIndex == 0)
            try check(viewModel.scrollSelectionRevision == revisionBeforePointerSelect + 2)

            // 7. Full-text preview (`⌘Y`) & layered `Esc` dismissal (preview -> scope dropdown -> panel)
            try check(!viewModel.isPreviewPresented)
            _ = viewModel.handlePanelKeyCommand(.togglePreview)
            try check(viewModel.isPreviewPresented)

            viewModel.isScopeDropdownOpen = true
            _ = viewModel.handlePanelKeyCommand(.closePanel) // Esc #1 closes preview first
            try check(!viewModel.isPreviewPresented)
            try check(viewModel.isScopeDropdownOpen)
            try check(panelCloseCount == 0)

            _ = viewModel.handlePanelKeyCommand(.closePanel) // Esc #2 closes scope dropdown
            try check(!viewModel.isScopeDropdownOpen)
            try check(panelCloseCount == 0)

            _ = viewModel.handlePanelKeyCommand(.closePanel) // Esc #3 closes panel
            try check(panelCloseCount == 1)

            viewModel.query = "; 还没写完 #work"
            viewModel.handleEscape()
            viewModel.prepareForPresentation()
            try check(viewModel.query == "; 还没写完 #work")
            viewModel.query = "普通搜索"
            viewModel.handleEscape()
            try check(viewModel.query.isEmpty)

            // 8. Chinese IME (`hasMarkedText()`) guard prevents swallowing Esc / Return / Shift+Enter / Option+Enter during Pinyin composition
            let imeTextView = NSTextView(frame: NSRect(x: 0, y: 0, width: 240, height: 28))
            imeTextView.setMarkedText(
                "zhongwen",
                selectedRange: NSRange(location: 8, length: 0),
                replacementRange: NSRange(location: NSNotFound, length: 0)
            )
            try check(imeTextView.hasMarkedText())
            try check(AppDelegate.shouldDeferPanelCommandForActiveMarkedText(.closePanel, firstResponder: imeTextView))
            try check(AppDelegate.shouldDeferPanelCommandForActiveMarkedText(.quickCreateNote, firstResponder: imeTextView))
            try check(AppDelegate.shouldDeferPanelCommandForActiveMarkedText(.quickCreateTodo, firstResponder: imeTextView))

            var searchText = ""
            let searchCoordinator = KeyAwareSearchField.Coordinator(
                text: .init(get: { searchText }, set: { searchText = $0 })
            )
            var didTriggerEscape = false
            var didTriggerSubmit = false
            searchCoordinator.onEscape = { didTriggerEscape = true }
            searchCoordinator.onSubmit = { didTriggerSubmit = true }
            let dummyField = PromptSearchField()
            try check(
                !searchCoordinator.control(
                    dummyField,
                    textView: imeTextView,
                    doCommandBy: #selector(NSResponder.cancelOperation(_:))
                )
            )
            try check(
                !searchCoordinator.control(
                    dummyField,
                    textView: imeTextView,
                    doCommandBy: #selector(NSResponder.insertNewline(_:))
                )
            )
            try check(!didTriggerEscape && !didTriggerSubmit)

            imeTextView.unmarkText()
            try check(!imeTextView.hasMarkedText())
            try check(!AppDelegate.shouldDeferPanelCommandForActiveMarkedText(.closePanel, firstResponder: imeTextView))
            try check(
                searchCoordinator.control(
                    dummyField,
                    textView: imeTextView,
                    doCommandBy: #selector(NSResponder.cancelOperation(_:))
                )
            )
            try check(didTriggerEscape)
        }
    }

    static func verifyMainWindowQuickJotAutoTitleCleanupAndDebouncedAutoSave() throws {
        try runAsyncOnMainRunLoop {
            try await verifyMainWindowQuickJotAutoTitleCleanupAndDebouncedAutoSaveAsync()
        }
    }

    static func verifyMainWindowQuickJotAutoTitleCleanupAndDebouncedAutoSaveAsync() async throws {
        try await withTempDatabaseAsync { manager, dbURL in
            let projectRepo = ProjectRepository(dbQueue: manager.dbQueue)
            let entryRepo = EntryRepository(dbQueue: manager.dbQueue)
            let settingsRepo = SettingsRepository(dbQueue: manager.dbQueue)
            let logRepo = LogRepository(dbQueue: manager.dbQueue)
            let maintenance = StorageMaintenanceService(
                dbQueue: manager.dbQueue,
                logRepository: logRepo,
                databaseURL: dbURL
            )
            let defaultProject = try unwrap(projectRepo.fetchDefault())
            let inboxProject = try unwrap(projectRepo.fetchInbox())
            let featureProject = Project(id: "proj-feature", name: "客户端专项", groupKind: .project)
            try projectRepo.create(featureProject)

            let appState = AppState()
            appState.loadPersistedState(currentProjectId: defaultProject.id, defaultProjectId: defaultProject.id)

            let viewModel = MainWindowViewModel(
                appState: appState,
                projectRepository: projectRepo,
                entryRepository: entryRepo,
                settingsRepository: settingsRepo,
                logRepository: logRepo,
                permissionService: PermissionService(),
                loginItemService: LoginItemService(),
                storageMaintenanceService: maintenance,
                cloudSyncService: CloudSyncService(dbQueue: manager.dbQueue),
                updaterService: UpdaterService(),
                launchRecoveryReport: nil
            )
            defer { viewModel.cancelPendingBackgroundTasks() }

            viewModel.load()
            await waitUntilAsync(timeout: 1.5) { !viewModel.projects.isEmpty }
            await sleepMainActor(0.06)

            // 1. Inline Quick Jot (`submitQuickCapture`) in All Projects routes to `builtin-inbox` with #tags & auto-title
            viewModel.selectedProjectId = MainWindowViewModel.allProjectsSelection
            await sleepMainActor(0.06)
            viewModel.quickCaptureText = "记录线上压测结论\n峰值 QPS 稳定在 4200 #perf #report"
            let createdNote = try unwrap(viewModel.submitQuickCapture(type: .note))
            try check(createdNote.projectId == inboxProject.id)
            try check(createdNote.type == Constants.EntryType.note.rawValue)
            try check(createdNote.title == "记录线上压测结论")
            try check(createdNote.tags == ["perf", "report"])
            try check(viewModel.quickCaptureText.isEmpty)

            let createdTodo = try unwrap(
                viewModel.submitQuickCapture(text: "跟进压测监控告警阈值 #ops", type: .todo)
            )
            try check(createdTodo.projectId == inboxProject.id)
            try check(createdTodo.type == Constants.EntryType.todo.rawValue)
            try check(createdTodo.tags == ["ops"])

            // 2. EntryEditorSheet blank-title auto-derivation + `.note` default when in `builtin-inbox`
            viewModel.selectedProjectId = inboxProject.id
            await waitUntilAsync(timeout: 1.5) { viewModel.entries.count >= 2 }
            viewModel.startCreateEntry()
            let draftInInbox = try unwrap(viewModel.entryDraft)
            try check(draftInInbox.projectId == inboxProject.id)
            try check(draftInInbox.type == Constants.EntryType.note.rawValue, "Creating entry in Inbox must default to .note")

            viewModel.entryDraft?.title = "   "
            viewModel.entryDraft?.content = "   \n第一行自动生成标题测试内容\n第二行详细描述"
            try check(viewModel.saveEntryDraft())
            let autoTitledEntry = try unwrap(
                entryRepo.fetchByProject(inboxProject.id).first(where: { $0.title == "第一行自动生成标题测试内容" })
            )
            try check(autoTitledEntry.type == Constants.EntryType.note.rawValue)

            // 2b. Creating entry while filtered to `.todo` in Inbox defaults to `.todo`, and mobile QR pairing bundle validates cleanly
            viewModel.entryKindFilter = Constants.EntryType.todo.rawValue
            viewModel.startCreateEntry()
            try check(viewModel.entryDraft?.type == Constants.EntryType.todo.rawValue, "Creating entry while filtered to .todo must default to .todo")
            viewModel.entryDraft = nil
            viewModel.entryKindFilter = nil

            // Testing a draft must not replace the saved target or enable uploads.
            let draftURL = dbURL.deletingLastPathComponent().appendingPathComponent("draft-sync.json")
            viewModel.cloudSyncEndpoint = draftURL.path
            viewModel.testCloudSyncConnection()
            await waitUntilAsync { viewModel.bannerMessage?.contains("draft-sync.json") == true }
            try check(viewModel.bannerMessage?.contains("draft-sync.json") == true)
            try check(viewModel.hasUnsavedCloudSyncConfig && viewModel.savedCloudSyncEndpoint.isEmpty)
            try check(try settingsRepo.getCloudSyncEndpoint().isEmpty)
            try check(!FileManager.default.fileExists(atPath: draftURL.path))
            viewModel.setCloudSyncEnabled(true)
            try check(!viewModel.cloudSyncEnabled)
            viewModel.syncCloudNow()
            try check(viewModel.savedCloudSyncEndpoint.isEmpty, "Header sync must not save a draft")
            viewModel.cloudSyncEndpoint = "http://127.0.0.1:8787/v1/sync"
            try check(viewModel.mobileSyncEndpointWarning != nil, "Loopback endpoint must warn when pairing mobile")
            viewModel.cloudSyncEndpoint = "https://sync.example.com/v1/sync"
            let pairingKey = UUID().uuidString
            viewModel.cloudSyncApiKey = pairingKey
            let bundleJSON = try unwrap(viewModel.makeMobileSyncBundleJSON())
            try check(viewModel.mobileSyncEndpointWarning == nil)
            try check(bundleJSON.contains("\"endpoint\":\"https://sync.example.com/v1/sync\"") || bundleJSON.contains("\"endpoint\":\"https:\\/\\/sync.example.com\\/v1\\/sync\""))
            try check(bundleJSON.contains(pairingKey))
            try check(bundleJSON.contains("\"autoSync\":true"))
            try check(viewModel.saveCloudSyncSettings(showBanner: false))
            viewModel.cloudSyncEndpoint = "https://other.example/v1/sync"
            viewModel.testCloudSyncConnection()
            try check(viewModel.bannerMessage?.contains("服务地址已更换") == true)
            try check(try settingsRepo.getCloudSyncEndpoint() == "https://sync.example.com/v1/sync")
            viewModel.cloudSyncEndpoint = viewModel.savedCloudSyncEndpoint

            // 3. Completed entries sink below unfinished entries in MainWindowViewModel + hideCompletedEntries + clearCompletedEntriesInVisibleScope
            viewModel.togglePin(createdTodo) // Pin the todo, then mark it completed -> must STILL sink below unfinished entries!
            viewModel.toggleEntryCompleted(try unwrap(entryRepo.fetchById(createdTodo.id)))
            await waitUntilAsync(timeout: 1.5) { viewModel.completedEntryCount == 1 }

            try check(viewModel.completedEntryCount == 1)
            try check(viewModel.displayedEntries.last?.id == createdTodo.id, "Completed pinned entry must sink below unfinished entries")

            viewModel.hideCompletedEntries = true
            try check(!viewModel.displayedEntries.contains(where: { $0.id == createdTodo.id }))
            viewModel.hideCompletedEntries = false
            try check(viewModel.displayedEntries.contains(where: { $0.id == createdTodo.id }))

            viewModel.requestClearCompletedEntries()
            try check(viewModel.pendingClearCompletedIds == [createdTodo.id])
            try check(try entryRepo.fetchById(createdTodo.id) != nil, "Nothing may be deleted before the user confirms")
            let clearedCount = viewModel.confirmClearCompletedEntries()
            try check(clearedCount == 1)
            try check(try entryRepo.fetchById(createdTodo.id) == nil)
            try check(try entryRepo.fetchById(createdNote.id) != nil)
            await waitUntilAsync(timeout: 1.5) { viewModel.completedEntryCount == 0 }

            // 4. Debounced inline auto-save (900ms) + zero-data-loss flush on entry switch
            viewModel.selectedEntryId = createdNote.id
            await waitUntilAsync(timeout: 1.5) { viewModel.inlineDraftEntryId == createdNote.id }
            try check(viewModel.inlineDraftEntryId == createdNote.id)

            viewModel.inlineDraftContent = "   "
            try check(viewModel.inlineAutoSaveState == .invalid, "Blank inline content must mark auto-save state .invalid without overwriting DB")

            viewModel.inlineDraftTitle = ""
            viewModel.inlineDraftContent = "自动保存首行新标题\n已通过 900ms 防抖自动落盘"
            try check(viewModel.inlineAutoSaveState == .pending)

            await waitUntilAsync(timeout: 2.0) { viewModel.inlineAutoSaveState == .saved }
            try check(viewModel.inlineAutoSaveState == .saved)
            let autoSavedFromDB = try unwrap(entryRepo.fetchById(createdNote.id))
            try check(autoSavedFromDB.title == "自动保存首行新标题")
            try check(autoSavedFromDB.content == "自动保存首行新标题\n已通过 900ms 防抖自动落盘")

            // 4b. Mid-typing trailing spaces / tag separators must NOT be clobbered when auto-save posts .entriesDidChange
            viewModel.inlineDraftTitle = "Project "
            viewModel.inlineDraftTagsText = "alpha, "
            viewModel.inlineDraftContent = "正文同步更新以触发防抖保存"
            try check(viewModel.inlineAutoSaveState == .pending)
            await waitUntilAsync(timeout: 2.0) { viewModel.inlineAutoSaveState == .saved }
            await sleepMainActor(0.1) // allow .entriesDidChange -> refreshDisplayedEntries() to settle
            try check(viewModel.inlineDraftTitle == "Project ", "Trailing space in title must survive auto-save refresh mid-typing")
            try check(viewModel.inlineDraftTagsText == "alpha, ", "Trailing separator in tags must survive auto-save refresh mid-typing")
            let midTypingSaved = try unwrap(entryRepo.fetchById(createdNote.id))
            try check(midTypingSaved.title == "Project")
            try check(midTypingSaved.tags == ["alpha"])

            // 4c. Toolbar mutations during 900ms debounce window must flush pending inline edits first (never overwrite with stale entry)
            let staleEntrySnapshot = try unwrap(entryRepo.fetchById(createdNote.id))
            viewModel.inlineDraftTitle = "防抖期内工具栏操作标题"
            viewModel.inlineDraftContent = "防抖期内点击置顶/类型/克隆/完成都不应丢失这段新正文"
            viewModel.inlineDraftTagsText = "debounce, safe"
            try check(viewModel.inlineAutoSaveState == .pending)
            viewModel.togglePin(staleEntrySnapshot)
            let afterPin = try unwrap(entryRepo.fetchById(createdNote.id))
            try check(afterPin.isPinned)
            try check(afterPin.title == "防抖期内工具栏操作标题")
            try check(afterPin.content == "防抖期内点击置顶/类型/克隆/完成都不应丢失这段新正文")
            try check(afterPin.tags == ["debounce", "safe"])

            viewModel.inlineDraftContent = "防抖期内克隆与改类型正文"
            try check(viewModel.inlineAutoSaveState == .pending)
            let clonedDuringDebounce = try unwrap(viewModel.cloneEntry(staleEntrySnapshot, toProjectId: featureProject.id))
            try check(clonedDuringDebounce.content == "防抖期内克隆与改类型正文")

            viewModel.inlineDraftContent = "防抖期内切换类型正文"
            try check(viewModel.inlineAutoSaveState == .pending)
            viewModel.updateEntryType(staleEntrySnapshot, toType: Constants.EntryType.todo.rawValue)
            let afterTypeChange = try unwrap(entryRepo.fetchById(createdNote.id))
            try check(afterTypeChange.type == Constants.EntryType.todo.rawValue)
            try check(afterTypeChange.content == "防抖期内切换类型正文")

            // Edit again and switch selection BEFORE 900ms elapses -> must flush immediately without losing edits!
            viewModel.inlineDraftContent = "切换词条前尚未到 900ms 的修改内容"
            try check(viewModel.inlineAutoSaveState == .pending)
            viewModel.selectedEntryId = autoTitledEntry.id
            let flushedOnSwitch = try unwrap(entryRepo.fetchById(createdNote.id))
            try check(flushedOnSwitch.content == "切换词条前尚未到 900ms 的修改内容", "Switching entries must immediately flush pending inline edits")

            // 5. Context cycling (`cycleCurrentProject`), drag-and-drop move (`moveEntries`), and Tray clipboard quick-note helper
            let initialContextId = viewModel.currentProjectId
            viewModel.cycleCurrentProject(step: 1)
            try check(viewModel.currentProjectId != initialContextId)

            let movedCount = viewModel.moveEntries(withIds: [autoTitledEntry.id], toProjectId: featureProject.id)
            try check(movedCount == 1)
            try check(try entryRepo.fetchById(autoTitledEntry.id)?.projectId == featureProject.id)

            let traySaved = try unwrap(
                AppDelegate.saveQuickNoteFromClipboard(
                    clipboardText: "#include <stdio.h>\n    int  x;  // #tray\n",
                    projectRepository: projectRepo,
                    entryRepository: entryRepo
                )
            )
            try check(traySaved.projectId == inboxProject.id)
            try check(traySaved.type == Constants.EntryType.note.rawValue)
            try check(
                traySaved.content == "#include <stdio.h>\n    int  x;  // #tray\n" && traySaved.tags.isEmpty,
                "Clipboard text must be stored verbatim, without stripping hashtags or whitespace"
            )
            try check(
                try AppDelegate.saveQuickNoteFromClipboard(
                    clipboardText: "   \n  ",
                    projectRepository: projectRepo,
                    entryRepository: entryRepo
                ) == nil
            )
        }
    }

    static func verifyPerformanceAndStabilityRegressions() throws {
        try runAsyncOnMainRunLoop {
            try await verifyPerformanceAndStabilityRegressionsAsync()
        }
    }

    static func verifyPerformanceAndStabilityRegressionsAsync() async throws {
        try await withTempDatabaseAsync { manager, dbURL in
            let projectRepo = ProjectRepository(dbQueue: manager.dbQueue)
            let entryRepo = EntryRepository(dbQueue: manager.dbQueue)
            let settingsRepo = SettingsRepository(dbQueue: manager.dbQueue)
            let logRepo = LogRepository(dbQueue: manager.dbQueue)
            let maintenance = StorageMaintenanceService(
                dbQueue: manager.dbQueue,
                logRepository: logRepo,
                databaseURL: dbURL
            )
            let defaultProject = try unwrap(projectRepo.fetchDefault())
            let inboxProject = try unwrap(projectRepo.fetchInbox())
            let projectBeta = Project(id: "proj-beta", name: "性能稳定专项", groupKind: .project)
            try projectRepo.create(projectBeta)

            let e1 = Entry(projectId: defaultProject.id, title: "条目一", content: "正文一", type: Constants.EntryType.prompt.rawValue)
            let e2 = Entry(projectId: defaultProject.id, title: "条目二", content: "正文二", type: Constants.EntryType.code.rawValue)
            let e3 = Entry(projectId: defaultProject.id, title: "条目三", content: "正文三", type: Constants.EntryType.note.rawValue)
            try entryRepo.create(e1)
            try entryRepo.create(e2)
            try entryRepo.create(e3)

            let appState = AppState()
            appState.loadPersistedState(currentProjectId: defaultProject.id, defaultProjectId: defaultProject.id)

            let spyClipboard = SpyClipboardService()
            let spyPaste = SpyPasteService()
            let stubPermission = StubPermissionService()
            let executeService = ExecuteService(
                clipboardService: spyClipboard,
                pasteService: spyPaste,
                entryRepository: entryRepo,
                logRepository: logRepo,
                permissionService: stubPermission,
                targetApplicationProvider: { nil },
                currentFrontApplicationProvider: { nil }
            )

            let panelVM = QuickPanelViewModel(
                appState: appState,
                projectRepository: projectRepo,
                entryRepository: entryRepo,
                settingsRepository: settingsRepo,
                searchService: EntrySearchService(entryRepository: entryRepo),
                executeService: executeService,
                clipboardService: spyClipboard,
                permissionService: PermissionService(),
                onClosePanel: {}
            )

            let mainVM = MainWindowViewModel(
                appState: appState,
                projectRepository: projectRepo,
                entryRepository: entryRepo,
                settingsRepository: settingsRepo,
                logRepository: logRepo,
                permissionService: PermissionService(),
                loginItemService: LoginItemService(),
                storageMaintenanceService: maintenance,
                updaterService: UpdaterService(),
                launchRecoveryReport: nil
            )
            defer { mainVM.cancelPendingBackgroundTasks() }

            mainVM.load()
            panelVM.prepareForPresentation()
            await waitUntilAsync(timeout: 1.5) {
                !panelVM.isScopeSearchInFlight && panelVM.entries.count == 3 && mainVM.entries.count == 3
            }

            // 1. QuickPanelViewModel: synchronous race-free project scope persistence on `.currentProjectDidChange`
            var persistedIdSeenDuringNotification: String?
            let projectChangeCancellable = NotificationCenter.default.publisher(for: .currentProjectDidChange)
                .sink { _ in
                    persistedIdSeenDuringNotification = try? settingsRepo.getCurrentProjectId()
                }
            defer { projectChangeCancellable.cancel() }

            panelVM.activateScope(projectBeta.id)
            try check(persistedIdSeenDuringNotification == projectBeta.id, "SQLite currentProjectId must already be updated when .currentProjectDidChange fires")
            try check(try settingsRepo.getCurrentProjectId() == projectBeta.id)
            try check(appState.currentProjectId == projectBeta.id)
            try check(mainVM.currentProjectId == projectBeta.id, "MainWindowViewModel must stay synchronized on panel scope switch")

            panelVM.activateScope(defaultProject.id)
            await waitUntilAsync(timeout: 1.5) { !panelVM.isScopeSearchInFlight && panelVM.entries.count == 3 }

            // 2. QuickPanelViewModel: `scrollSelectionRevision` increments ONLY on keyboard navigation, never on pointer selection
            let basePanelScrollRev = panelVM.scrollSelectionRevision
            panelVM.selectEntry(at: 1)
            try check(panelVM.selectedIndex == 1)
            try check(panelVM.scrollSelectionRevision == basePanelScrollRev, "Pointer selectEntry(at:) must not increment scrollSelectionRevision")
            let selectedPanelId = try unwrap(panelVM.selectedEntry?.id)
            panelVM.setPanelDensity(.compact)
            try check(appState.panelDensity == .compact && mainVM.panelDensity == .compact)
            try check(try settingsRepo.getPanelDensity() == .compact)
            try check(panelVM.selectedEntry?.id == selectedPanelId && panelVM.selectedIndex == 1)
            try check(panelVM.displayIndex(forEntryId: selectedPanelId) == 1, "切换密度应保留快捷键对应的词条序号")
            try check(panelVM.scrollSelectionRevision == basePanelScrollRev)
            panelVM.moveSelection(.down)
            try check(panelVM.selectedIndex == 2)
            try check(panelVM.scrollSelectionRevision == basePanelScrollRev + 1)
            panelVM.moveSelection(.up)
            try check(panelVM.selectedIndex == 1)
            try check(panelVM.scrollSelectionRevision == basePanelScrollRev + 2)

            // 3. MainWindowViewModel: clicking a row (`selectedEntryId = ...`) does NOT increment `programmaticScrollRevision`, while keyboard navigation does
            mainVM.selectedProjectId = defaultProject.id
            await waitUntilAsync(timeout: 1.5) { mainVM.displayedEntries.count == 3 }
            let firstEntry = mainVM.displayedEntries[0]
            let secondEntry = mainVM.displayedEntries[1]

            let baseLibraryScrollRev = mainVM.programmaticScrollRevision
            mainVM.selectedEntryId = firstEntry.id
            try check(mainVM.programmaticScrollRevision == baseLibraryScrollRev, "Clicking an EntryListRow must not increment programmaticScrollRevision")
            mainVM.selectedEntryId = secondEntry.id
            try check(mainVM.programmaticScrollRevision == baseLibraryScrollRev)
            mainVM.setPanelDensity(.detailed)
            mainVM.setLibraryDensity(.compact)
            try check(appState.panelDensity == .detailed && appState.libraryDensity == .compact)
            try check(mainVM.panelDensity == .detailed && mainVM.libraryDensity == .compact)
            try check(try settingsRepo.getPanelDensity() == .detailed)
            try check(try settingsRepo.getLibraryDensity() == .compact)
            try check(mainVM.selectedEntryId == secondEntry.id && mainVM.programmaticScrollRevision == baseLibraryScrollRev)
            try check(panelVM.selectedEntry?.id == selectedPanelId && panelVM.scrollSelectionRevision == basePanelScrollRev + 2)
            try check(mainVM.moveSelection(delta: -1))
            try check(mainVM.selectedEntryId == firstEntry.id)
            try check(mainVM.programmaticScrollRevision == baseLibraryScrollRev + 1, "Keyboard arrow selection must increment programmaticScrollRevision")

            // 4. InlineEditorSession isolation: keystrokes fire ZERO `MainWindowViewModel.objectWillChange` events
            var mainVMWillChangeCount = 0
            var inlineSessionWillChangeCount = 0
            let mainVMCancellable = mainVM.objectWillChange.sink { _ in
                mainVMWillChangeCount += 1
            }
            let inlineSessionCancellable = mainVM.inlineSession.objectWillChange.sink { _ in
                inlineSessionWillChangeCount += 1
            }
            defer {
                mainVMCancellable.cancel()
                inlineSessionCancellable.cancel()
            }

            mainVM.inlineDraftTitle = "高频输入标题 A"
            mainVM.inlineDraftContent = "高频输入正文第一段"
            mainVM.inlineDraftContent = "高频输入正文第一段 + 第二段"
            mainVM.inlineDraftTagsText = "perf, isolated"

            try check(mainVMWillChangeCount == 0, "Inline keystrokes must emit 0 MainWindowViewModel.objectWillChange events")
            try check(inlineSessionWillChangeCount > 0, "InlineEditorSession must publish local draft updates to PreviewPane")
            try check(mainVM.inlineAutoSaveState == .pending)

            // 5. Consecutive inline auto-saves on the same entry coalesce `EntryVersion` snapshots (1 instead of N) & update `entries` in place
            let versionsBefore = try entryRepo.fetchVersions(forEntryId: firstEntry.id).count
            mainVM.flushPendingInlineChangesIfNeeded()
            try check(mainVM.inlineAutoSaveState == .saved)

            mainVM.inlineDraftContent = "连续第二次内联自动保存"
            mainVM.flushPendingInlineChangesIfNeeded()
            mainVM.inlineDraftContent = "连续第三次内联自动保存"
            mainVM.flushPendingInlineChangesIfNeeded()

            let versionsAfterAutoSaves = try entryRepo.fetchVersions(forEntryId: firstEntry.id)
            try check(
                versionsAfterAutoSaves.count == versionsBefore + 1,
                "Rapid consecutive inline auto-saves on the same entry must coalesce into 1 EntryVersion snapshot"
            )
            let updatedInMemory = try unwrap(mainVM.entries.first(where: { $0.id == firstEntry.id }))
            try check(updatedInMemory.title == "高频输入标题 A")
            try check(updatedInMemory.content == "连续第三次内联自动保存")
            try check(updatedInMemory.tags == ["perf", "isolated"])

            // Explicit manual save (`⌘S` / `commitInlineChanges`) still records a fresh `EntryVersion`
            mainVM.inlineDraftContent = "显式手动保存版本内容"
            let latestEntry = try unwrap(entryRepo.fetchById(firstEntry.id))
            try check(mainVM.commitInlineChanges(for: latestEntry))
            let versionsAfterExplicitSave = try entryRepo.fetchVersions(forEntryId: firstEntry.id)
            try check(versionsAfterExplicitSave.count == versionsBefore + 2, "Explicit manual save must still record a version snapshot")

            // 6. SQLite composite indexes, single-transaction batch move & archived-aware completed cleanup
            let indexNames = try await manager.dbQueue.read { db in
                try String.fetchAll(db, sql: "SELECT name FROM sqlite_master WHERE type = 'index'")
            }
            try check(indexNames.contains("idx_entries_active_project_rank"), "Expected composite index idx_entries_active_project_rank")
            try check(indexNames.contains("idx_entries_active_rank"), "Expected composite index idx_entries_active_rank")
            try check(indexNames.contains("idx_projects_active_kind"), "Expected composite index idx_projects_active_kind")

            let batchMoved = mainVM.moveEntries(withIds: [e1.id, e2.id], toProjectId: projectBeta.id)
            try check(batchMoved == 2, "Batch moveEntries must move both entries in one transaction")
            try check(try entryRepo.fetchById(e1.id)?.projectId == projectBeta.id)
            try check(try entryRepo.fetchById(e2.id)?.projectId == projectBeta.id)
            _ = mainVM.moveEntries(withIds: [e1.id, e2.id], toProjectId: defaultProject.id)

            let archivedProj = Project(id: "proj-archived-perf", name: "归档保护测试", groupKind: .project, isArchived: true)
            try projectRepo.create(archivedProj)
            let archivedDone = Entry(
                id: "archived-done-item",
                projectId: archivedProj.id,
                title: "归档已完成项",
                content: "不可被全库清理误删",
                type: Constants.EntryType.todo.rawValue,
                isCompleted: true
            )
            let activeDone = Entry(
                id: "active-done-item",
                projectId: inboxProject.id,
                title: "活跃已完成项",
                content: "应被单条 SQL 清理",
                type: Constants.EntryType.todo.rawValue,
                isCompleted: true
            )
            try entryRepo.create(archivedDone)
            try entryRepo.create(activeDone)
            let cleanedActiveOnly = try entryRepo.deleteCompleted(ids: try entryRepo.fetchAll(excludeArchivedProjects: true).map(\.id))
            try check(cleanedActiveOnly == 1)
            try check(try entryRepo.fetchById(activeDone.id) == nil)
            try check(try entryRepo.fetchById(archivedDone.id) != nil, "Archived completed entry must remain untouched")

            // 7. QuickPanelViewModel O(1) kindFilterCounts & pin/complete transient status without version bloat
            panelVM.activateScope(defaultProject.id)
            await waitUntilAsync(timeout: 1.5) { !panelVM.isScopeSearchInFlight && panelVM.unfilteredEntries.count == 3 }
            try check(panelVM.countForFilter(.all) == 3)
            try check(panelVM.countForFilter(.prompt) == 1)
            try check(panelVM.countForFilter(.code) == 1)
            try check(panelVM.countForFilter(.note) == 1)
            try check(panelVM.countForFilter(.noteAndTodo) == 1)
            try check(panelVM.countForFilter(.reply) == 0)

            let e3VersionsBeforePin = try entryRepo.fetchVersions(forEntryId: e3.id).count
            panelVM.toggleEntryPinned(e3)
            try check(panelVM.statusMessage?.contains("已置顶") == true)
            let e3VersionsAfterPin = try entryRepo.fetchVersions(forEntryId: e3.id).count
            try check(e3VersionsAfterPin == e3VersionsBeforePin, "Toggling pin must not create redundant EntryVersion snapshots")
            panelVM.toggleEntryCompleted(e3)
            try check(panelVM.statusMessage?.contains("已标记为完成") == true)

            // 8. CloudSyncService & UpdaterService friendly Chinese error diagnostics & HTML gateway protection
            let htmlGatewayData = Data("<!DOCTYPE html><html><head><title>502 Bad Gateway</title></head><body>nginx</body></html>".utf8)
            try check(CloudSyncService.looksLikeHTMLPayload(htmlGatewayData))
            let htmlPayloadMsg = CloudSyncService.friendlyPayloadErrorMessage(
                for: htmlGatewayData,
                underlyingError: NSError(domain: "Test", code: 1)
            )
            try check(htmlPayloadMsg.contains("网页"), "HTML payload must produce a clear Chinese diagnostic")

            let offlineError = NSError(domain: NSURLErrorDomain, code: URLError.notConnectedToInternet.rawValue)
            try check(CloudSyncService.friendlyNetworkErrorMessage(for: offlineError).contains("网络未连接"))
            try check(UpdaterService.friendlyUpdateErrorMessage(for: offlineError).contains("网络未连接"))
            try check(CloudSyncService.friendlyHTTPErrorMessage(statusCode: 502, responseData: htmlGatewayData).contains("502"))
            try check(UpdaterService.friendlyUpdateHTTPErrorMessage(statusCode: 429).contains("429"))

            let corruptSyncFile = dbURL.deletingLastPathComponent().appendingPathComponent("corrupt-html-sync.json")
            try htmlGatewayData.write(to: corruptSyncFile, options: .atomic)
            let syncService = CloudSyncService(dbQueue: manager.dbQueue, storageMaintenanceService: maintenance)
            var caughtFriendlyHTMLSyncError = false
            do {
                _ = try await syncService.syncNow(endpoint: corruptSyncFile.path, apiKey: "")
            } catch let error as CloudSyncError {
                caughtFriendlyHTMLSyncError = error.localizedDescription.contains("网页")
            }
            try check(caughtFriendlyHTMLSyncError, "Syncing against an HTML file must surface a clear Chinese message")
            try check(CloudSyncError.syncInProgress.localizedDescription.contains("正在进行中"))

            mainVM.load()
            let targetsExcludingDefault = mainVM.targetProjects(excluding: defaultProject.id)
            try check(!targetsExcludingDefault.contains(where: { $0.id == defaultProject.id }))
            try check(!targetsExcludingDefault.contains(where: { $0.id == archivedProj.id }))
            try check(targetsExcludingDefault.contains(where: { $0.id == projectBeta.id }))
        }
    }

    // MARK: - Data, Sync & Security Regression Suites

    static func verifyCloudSyncFastPollAndMutationInvalidationAsync() async throws {
        final class MockSyncProtocol: URLProtocol, @unchecked Sendable {
            static let lock = NSLock()
            nonisolated(unsafe) static var handler: ((URLRequest) throws -> (HTTPURLResponse, Data))?

            static func setHandler(_ newHandler: ((URLRequest) throws -> (HTTPURLResponse, Data))?) {
                lock.lock()
                handler = newHandler
                lock.unlock()
            }

            override class func canInit(with request: URLRequest) -> Bool { true }
            override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

            override func startLoading() {
                Self.lock.lock()
                let currentHandler = Self.handler
                Self.lock.unlock()
                guard let currentHandler else {
                    client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse))
                    return
                }
                do {
                    let (response, data) = try currentHandler(request)
                    client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
                    client?.urlProtocol(self, didLoad: data)
                    client?.urlProtocolDidFinishLoading(self)
                } catch {
                    client?.urlProtocol(self, didFailWithError: error)
                }
            }

            override func stopLoading() {}
        }

        try await withTempDatabaseAsync { manager, _ in
            let projectRepo = ProjectRepository(dbQueue: manager.dbQueue)
            let entryRepo = EntryRepository(dbQueue: manager.dbQueue)
            let defaultProject = try unwrap(projectRepo.fetchDefault())

            let config = URLSessionConfiguration.ephemeral
            config.protocolClasses = [MockSyncProtocol.self]
            let mockSession = URLSession(configuration: config)
            let syncService = CloudSyncService(dbQueue: manager.dbQueue, urlSession: mockSession)

            var recordedRequests: [(method: String, url: String, body: Data?)] = []
            let nextRevision = 1
            let returnUnchangedOnMatchingRevision = true

            MockSyncProtocol.setHandler { request in
                let method = request.httpMethod ?? "GET"
                let url = request.url ?? URL(string: "https://sync.example.com/v1/sync")!
                var bodyData = request.httpBody
                if bodyData == nil, let stream = request.httpBodyStream {
                    stream.open()
                    defer { stream.close() }
                    var buffer = [UInt8](repeating: 0, count: 4096)
                    var data = Data()
                    while stream.hasBytesAvailable {
                        let read = stream.read(&buffer, maxLength: buffer.count)
                        if read > 0 { data.append(buffer, count: read) } else { break }
                    }
                    bodyData = data
                }
                recordedRequests.append((method: method, url: url.absoluteString, body: bodyData))

                let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: ["Content-Type": "application/json"])!
                if url.path == "/v1/health" {
                    return (response, Data(#"{"authenticated":false}"#.utf8))
                }
                if url.path == "/wrong/v1/health" {
                    return (response, Data("{}".utf8))
                }
                if method == "GET" {
                    let comps = URLComponents(url: url, resolvingAgainstBaseURL: false)
                    let sinceRev = comps?.queryItems?.first(where: { $0.name == "since_revision" })?.value.flatMap(Int.init)
                    if returnUnchangedOnMatchingRevision, let sinceRev, sinceRev == nextRevision {
                        let json = """
                        {"schemaVersion":2,"unchanged":true,"revision":\(nextRevision),"projects":[],"entries":[],"versions":[]}
                        """
                        return (response, Data(json.utf8))
                    }
                    let json = """
                    {"schemaVersion":2,"deviceId":"srv","exportedAt":"2026-11-18T00:00:00.000Z","revision":\(nextRevision),"projects":[],"entries":[],"versions":[]}
                    """
                    return (response, Data(json.utf8))
                } else {
                    let json = """
                    {"schemaVersion":2,"deviceId":"srv","exportedAt":"2026-11-18T00:00:00.000Z","revision":\(nextRevision),"projects":[],"entries":[],"versions":[]}
                    """
                    return (response, Data(json.utf8))
                }
            }
            defer {
                MockSyncProtocol.setHandler(nil)
            }

            let endpoint = "https://sync.example.com/v1/sync"
            let token = "test-sync-token-123456"

            // The server returns HTTP 200 even when a supplied token is rejected.
            let health = try await syncService.testConnection(endpoint: endpoint, apiKey: token)
            try check(health.isReachable && !health.authenticated && health.summaryText.contains("未通过鉴权"))
            do {
                _ = try await syncService.testConnection(endpoint: "https://sync.example.com/wrong/v1/sync", apiKey: token)
                try check(false, "An unrelated JSON response cannot establish authentication")
            } catch CloudSyncError.invalidPayload { }
            try check(recordedRequests.map(\.method) == ["GET", "GET"])
            recordedRequests.removeAll()

            // 1. Initial sync: full GET + POST
            _ = try await syncService.syncNow(endpoint: endpoint, apiKey: token)
            try check(recordedRequests.count == 2)
            try check(recordedRequests[0].method == "GET" && !recordedRequests[0].url.contains("since_revision"))
            try check(recordedRequests[1].method == "POST")

            // 2. Idle poll: sends since_revision=1, server returns unchanged=true -> skips POST
            recordedRequests.removeAll()
            let idleSummary = try await syncService.syncNow(endpoint: endpoint, apiKey: token)
            try check(!idleSummary.hasAnyLocalMutation)
            try check(recordedRequests.count == 1, "Unchanged fast-poll must skip POST /v1/sync")
            try check(recordedRequests[0].method == "GET" && recordedRequests[0].url.contains("since_revision=1"))

            // 3. Local mutation invalidates fingerprint -> full GET without since_revision + POST
            recordedRequests.removeAll()
            try entryRepo.create(Entry(projectId: defaultProject.id, title: "New Prompt", content: "Hello"))
            _ = try await syncService.syncNow(endpoint: endpoint, apiKey: token)
            try check(recordedRequests.count == 2)
            try check(!recordedRequests[0].url.contains("since_revision"), "Local mutation must invalidate fast-poll fingerprint")

            // 4. Bulk delete >= 3 completed todos arms allowMassDelete on next POST
            for idx in 1...3 {
                let todo = Entry(projectId: defaultProject.id, title: "Todo \(idx)", content: "Done \(idx)", type: Constants.EntryType.todo.rawValue)
                try entryRepo.create(todo)
                try entryRepo.setCompleted(id: todo.id, isCompleted: true)
            }
            let deletedTodos = try entryRepo.deleteCompleted(ids: try entryRepo.fetchAll().map(\.id))
            try check(deletedTodos == 3)
            recordedRequests.removeAll()
            _ = try await syncService.syncNow(endpoint: endpoint, apiKey: token)
            try check(recordedRequests.count == 2)
            if let postBody = recordedRequests[1].body {
                let opened = try CloudSyncCrypto.openEnvelopeData(postBody, apiKey: token)
                let obj = try JSONSerialization.jsonObject(with: opened) as? [String: Any]
                try check((obj?["allowMassDelete"] as? Bool) == true, "Deleting >=3 completed todos must arm allowMassDelete: true on next sync")
            } else {
                try check(false, "Expected POST body")
            }
        }
    }

    static func verifyOrphanProjectIdHealingTimestampBump() throws {
        try withTempDatabase { manager, _ in
            let projectRepo = ProjectRepository(dbQueue: manager.dbQueue)
            let entryRepo = EntryRepository(dbQueue: manager.dbQueue)
            let defaultProject = try unwrap(projectRepo.fetchDefault())
            let syncService = CloudSyncService(dbQueue: manager.dbQueue)

            let remoteTime = Date(timeIntervalSince1970: 1_700_000_000)
            let healTime = Date(timeIntervalSince1970: 1_700_000_100)
            let orphanEntry = Entry(
                id: "orphan-entry-1",
                projectId: "non-existent-project-xyz",
                title: "Orphan",
                content: "Needs healing",
                type: Constants.EntryType.prompt.rawValue,
                createdAt: remoteTime,
                updatedAt: remoteTime
            )
            let envelope = CloudSyncEnvelope(
                deviceId: "remote-device",
                exportedAt: remoteTime,
                projects: [],
                entries: [orphanEntry],
                versions: []
            )
            _ = try syncService.mergeRemoteEnvelope(envelope, syncedAt: healTime)
            let healed = try unwrap(try entryRepo.fetchById(orphanEntry.id))
            try check(healed.projectId == defaultProject.id)
            try check(healed.updatedAt > remoteTime, "Healed orphan entry must bump updatedAt so it pushes back to server")
        }
    }

    static func verifyLibraryTransferFractionalSecondsRoundTrip() throws {
        let subSecondDate = Date(timeIntervalSince1970: 1_700_000_123.456)
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("pp-transfer-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }
        let exportURL = tempDir.appendingPathComponent("library.json")

        try withTempDatabase { manager, dbURL in
            let projectRepo = ProjectRepository(dbQueue: manager.dbQueue)
            let entryRepo = EntryRepository(dbQueue: manager.dbQueue)
            let maintenance = StorageMaintenanceService(dbQueue: manager.dbQueue, logRepository: LogRepository(dbQueue: manager.dbQueue), databaseURL: dbURL)
            let transfer = LibraryTransferService(projectRepository: projectRepo, entryRepository: entryRepo, storageMaintenanceService: maintenance)
            let defaultProj = try unwrap(projectRepo.fetchDefault())
            let entry = Entry(projectId: defaultProj.id, title: "Precise", content: "Timestamp")
            try entryRepo.create(entry)
            try manager.dbQueue.write { db in
                try db.execute(sql: "UPDATE entries SET updated_at = ? WHERE id = ?", arguments: [subSecondDate, entry.id])
            }
            try transfer.exportJSON(to: exportURL)
            let exportedText = try String(contentsOf: exportURL, encoding: .utf8)
            try check(exportedText.contains(".456Z"), "LibraryTransferService must emit fractional-second ISO8601 timestamps")
        }

        try withTempDatabase { manager2, dbURL2 in
            let projectRepo2 = ProjectRepository(dbQueue: manager2.dbQueue)
            let entryRepo2 = EntryRepository(dbQueue: manager2.dbQueue)
            let maintenance2 = StorageMaintenanceService(dbQueue: manager2.dbQueue, logRepository: LogRepository(dbQueue: manager2.dbQueue), databaseURL: dbURL2)
            let transfer2 = LibraryTransferService(projectRepository: projectRepo2, entryRepository: entryRepo2, storageMaintenanceService: maintenance2)
            _ = try unwrap(projectRepo2.fetchDefault())
            let summary = try transfer2.importJSON(from: exportURL)
            try check(summary.entriesCreated == 1)
            let imported = try unwrap(try entryRepo2.fetchAll().first(where: { $0.title == "Precise" }))
            try check(abs(imported.updatedAt.timeIntervalSince(subSecondDate)) < 0.002)
        }
    }

    static func verifyEntryRepositoryLimitAndUnicodeShortTokenSearch() throws {
        try withTempDatabase { manager, _ in
            let projectRepo = ProjectRepository(dbQueue: manager.dbQueue)
            let entryRepo = EntryRepository(dbQueue: manager.dbQueue)
            let defaultProj = try unwrap(projectRepo.fetchDefault())

            try entryRepo.create(Entry(projectId: defaultProj.id, title: "Prompt 1", content: "Body 1"))
            try entryRepo.create(Entry(projectId: defaultProj.id, title: "Prompt 2", content: "Body 2"))
            try entryRepo.create(Entry(projectId: defaultProj.id, title: "Café Menu", content: "Espresso"))
            try entryRepo.create(Entry(projectId: defaultProj.id, title: "Übung", content: "Deutsch"))
            try entryRepo.create(Entry(projectId: defaultProj.id, title: "中文提示词", content: "测试内容"))

            try check(try entryRepo.fetchByProjects([defaultProj.id], limit: 2).count == 2)
            try check(try entryRepo.fetchAll(limit: 3).count == 3)
            try check(try entryRepo.fetchMixed(currentProjectId: defaultProj.id, defaultProjectId: defaultProj.id, limit: 2).count == 2)

            let umlautMatches = try entryRepo.searchAll(query: "ü")
            try check(umlautMatches.contains(where: { $0.title == "Übung" }))
            let accentMatches = try entryRepo.searchAll(query: "É")
            try check(accentMatches.contains(where: { $0.title == "Café Menu" }))
            let cjkMatches = try entryRepo.search(query: "中", projectIds: [defaultProj.id])
            try check(cjkMatches.contains(where: { $0.title == "中文提示词" }))

            // Fast rejection of Han misses must agree with Foundation, including
            // compatibility characters, variation selectors and mixed scripts.
            try manager.dbQueue.read { db in
                let texts = ["普通文字，句末。", "ABC，测试", "👩🏽‍💻 结果", "A神B", "神",
                             "e\u{301}中", "中\u{FE00}文", "中\u{200B}文", "aＣ中", "Café", "神経", "伽"]
                for text in texts {
                    for term in ["普通", "中", "中文", "c中", "神", "仮", "果", "语", "é", "A"] {
                        let actual = try Bool.fetchOne(db, sql: "SELECT pp_icontains(?, ?)", arguments: [text, term])
                        try check(actual == text.localizedStandardContains(term), "短词匹配不一致 \(text) / \(term)")
                    }
                }
            }
        }
    }

    static func verifyUpdaterRedirectDowngradeRejectionAsync() async throws {
        final class MockRedirectProtocol: URLProtocol, @unchecked Sendable {
            override class func canInit(with request: URLRequest) -> Bool { true }
            override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

            override func startLoading() {
                let url = request.url ?? URL(string: "https://updates.example.com/latest")!
                let redirectResponse = HTTPURLResponse(
                    url: url,
                    statusCode: 302,
                    httpVersion: nil,
                    headerFields: ["Location": "http://localhost:18787/evil.zip"]
                )!
                let targetRequest = URLRequest(url: URL(string: "http://localhost:18787/evil.zip")!)
                client?.urlProtocol(self, wasRedirectedTo: targetRequest, redirectResponse: redirectResponse)
                client?.urlProtocolDidFinishLoading(self)
            }

            override func stopLoading() {}
        }

        try check(!UpdaterService.shouldAllowHTTPRedirect(
            from: URL(string: "https://github.com/qilaidev/PromptPanel/releases"),
            to: URL(string: "http://localhost:8080/update.zip")
        ))
        try check(!UpdaterService.shouldAllowHTTPRedirect(
            from: URL(string: "https://github.com/qilaidev/PromptPanel/releases"),
            to: URL(string: "http://evil.example.com/update.zip")
        ))
        try check(UpdaterService.shouldAllowHTTPRedirect(
            from: URL(string: "https://github.com/qilaidev/PromptPanel/releases"),
            to: URL(string: "https://objects.githubusercontent.com/update.zip")
        ))

        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [MockRedirectProtocol.self]
        let session = UpdaterService.makeSecureURLSession(configuration: config)
        var rejected = false
        do {
            _ = try await UpdaterService.performGET(
                url: URL(string: "https://updates.example.com/latest")!,
                timeout: 5.0,
                session: session
            )
        } catch {
            rejected = true
        }
        try check(rejected, "HTTPS->HTTP redirect downgrade to localhost must be rejected")
    }

    static func verifyCrossLayerEndToEndSyncAsync() async throws {
        let testFileURL = URL(fileURLWithPath: #filePath)
        let repoRoot = testFileURL
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let serverScript = repoRoot.appendingPathComponent("server/promptpanel_sync_server.py")
        guard FileManager.default.fileExists(atPath: serverScript.path) else {
            return
        }

        // Resolve python3 with cryptography available
        let checkPy = Process()
        checkPy.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        checkPy.arguments = ["python3", "-c", "import cryptography"]
        checkPy.standardOutput = FileHandle.nullDevice
        checkPy.standardError = FileHandle.nullDevice
        try checkPy.run()
        checkPy.waitUntilExit()
        guard checkPy.terminationStatus == 0 else {
            return
        }

        // Find a free localhost port via Python socket
        let portProcess = Process()
        portProcess.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        portProcess.arguments = ["python3", "-c", "import socket; s=socket.socket(); s.bind(('127.0.0.1', 0)); print(s.getsockname()[1]); s.close()"]
        let portPipe = Pipe()
        portProcess.standardOutput = portPipe
        try portProcess.run()
        portProcess.waitUntilExit()
        let portStr = String(data: portPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let port = Int(portStr) ?? 0
        try check(port > 0, "Failed to allocate free localhost port for E2E sync test")

        let serverDataDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("PromptPanelE2EServer-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: serverDataDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: serverDataDir) }

        let token = "e2e-cross-layer-token-123456"
        let serverProcess = Process()
        serverProcess.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        serverProcess.arguments = ["python3", serverScript.path]
        var env = ProcessInfo.processInfo.environment
        env["PP_SYNC_HOST"] = "127.0.0.1"
        env["PP_SYNC_PORT"] = "\(port)"
        env["PP_SYNC_DATA_DIR"] = serverDataDir.path
        env["PP_SYNC_ALLOWED_TOKENS"] = token
        serverProcess.environment = env
        serverProcess.standardOutput = FileHandle.nullDevice
        serverProcess.standardError = FileHandle.nullDevice
        try serverProcess.run()
        defer {
            if serverProcess.isRunning {
                serverProcess.terminate()
                serverProcess.waitUntilExit()
            }
        }

        let healthURL = URL(string: "http://127.0.0.1:\(port)/health")!
        var serverReady = false
        for _ in 0..<50 {
            if let (_, resp) = try? await URLSession.shared.data(from: healthURL),
               (resp as? HTTPURLResponse)?.statusCode == 200 {
                serverReady = true
                break
            }
            try await Task.sleep(nanoseconds: 100_000_000)
        }
        try check(serverReady, "Real promptpanel_sync_server.py must become healthy on 127.0.0.1:\(port)")

        let endpoint = "http://127.0.0.1:\(port)/v1/sync"
        try await withTempDatabaseAsync { manager, _ in
            let projectRepo = ProjectRepository(dbQueue: manager.dbQueue)
            let entryRepo = EntryRepository(dbQueue: manager.dbQueue)
            let defaultProject = try unwrap(projectRepo.fetchDefault())
            let syncService = CloudSyncService(dbQueue: manager.dbQueue)

            let e1 = Entry(
                projectId: defaultProject.id,
                title: "E2E Prompt 1",
                content: "Mac original content",
                updatedAt: Date(timeIntervalSince1970: 1_760_000_000.0)
            )
            let e2 = Entry(
                projectId: defaultProject.id,
                title: "E2E Prompt 2",
                content: "Whole second content",
                updatedAt: Date(timeIntervalSince1970: 1_760_000_100.0)
            )
            let e3 = Entry(projectId: defaultProject.id, title: "E2E Delete 1", content: "d1")
            let e4 = Entry(projectId: defaultProject.id, title: "E2E Delete 2", content: "d2")
            let e5 = Entry(projectId: defaultProject.id, title: "E2E Delete 3", content: "d3")
            try entryRepo.create(e1)
            try entryRepo.create(e2)
            try entryRepo.create(e3)
            try entryRepo.create(e4)
            try entryRepo.create(e5)

            // 1. Initial sync -> server assigns revision >= 1
            _ = try await syncService.syncNow(endpoint: endpoint, apiKey: token)
            let rev1 = try await manager.dbQueue.read { db in
                try String.fetchOne(db, sql: "SELECT value FROM sync_metadata WHERE key = 'last_synced_revision'")
            }
            try check(rev1 != nil && (Int(rev1 ?? "") ?? 0) >= 1, "Initial sync must record server revision")

            // 2. Immediate second sync -> O(1) since_revision fast-poll
            let idleSummary = try await syncService.syncNow(endpoint: endpoint, apiKey: token)
            try check(!idleSummary.hasAnyLocalMutation, "Idle fast-poll must have no local mutations")

            // 3. Simulate Android client updating e1.useCount without bumping updatedAt, and e2 with .999Z LWW
            var getReq = URLRequest(url: URL(string: endpoint)!)
            getReq.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
            let (rawEnv, _) = try await URLSession.shared.data(for: getReq)
            var jsonObj = try unwrap(JSONSerialization.jsonObject(with: rawEnv) as? [String: Any])
            var entriesArr = try unwrap(jsonObj["entries"] as? [[String: Any]])
            for idx in entriesArr.indices {
                let id = entriesArr[idx]["id"] as? String
                if id == e1.id {
                    entriesArr[idx]["useCount"] = 42
                    entriesArr[idx]["lastUsedAt"] = "2026-11-18T05:00:00.999Z"
                    // Keep updatedAt older than Mac's edit
                    entriesArr[idx]["updatedAt"] = "2020-01-01T00:00:00.000Z"
                } else if id == e2.id {
                    entriesArr[idx]["content"] = "Android .999Z winner"
                    entriesArr[idx]["updatedAt"] = "2026-11-18T06:00:00.999Z"
                }
            }
            jsonObj["entries"] = entriesArr
            jsonObj["deviceId"] = "android-e2e"
            var postReq = URLRequest(url: URL(string: endpoint)!)
            postReq.httpMethod = "POST"
            postReq.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
            postReq.setValue("application/json", forHTTPHeaderField: "Content-Type")
            postReq.httpBody = try JSONSerialization.data(withJSONObject: jsonObj)
            let (_, postResp) = try await URLSession.shared.data(for: postReq)
            try check((postResp as? HTTPURLResponse)?.statusCode == 200)

            // 4. Mac syncs -> merges Android useCount=42 without clobbering Mac text, and accepts .999Z LWW
            let mergeSummary = try await syncService.syncNow(endpoint: endpoint, apiKey: token)
            try check(mergeSummary.hasAnyLocalMutation)
            let fetchedE1 = try unwrap(entryRepo.fetchById(e1.id))
            try check(fetchedE1.useCount == 42, "Android copy useCount must merge monotonically")
            try check(fetchedE1.content == "Mac original content", "Older Android updatedAt must not clobber Mac content")
            let fetchedE2 = try unwrap(entryRepo.fetchById(e2.id))
            try check(fetchedE2.content == "Android .999Z winner", "Sub-second .999Z timestamp must win LWW")

            // 5. Bulk delete >= 3 entries with armAllowMassDeleteForNextSync -> no mass-delete protection rollback
            try entryRepo.delete(id: e3.id)
            try entryRepo.delete(id: e4.id)
            try entryRepo.delete(id: e5.id)
            syncService.armAllowMassDeleteForNextSync()
            let massDeleteSummary = try await syncService.syncNow(endpoint: endpoint, apiKey: token)
            try check(massDeleteSummary.totalProtectedCount == 0, "allowMassDelete must permit >= 3 intentional deletions")
        }
    }
}

#if canImport(XCTest)
@MainActor
final class PromptPanelTests: XCTestCase {
    func testDatabaseAndMigrations() throws {
        try CoreTestSuite.verifyDatabaseAndMigrations()
    }

    func testProjectAndEntryRepositories() throws {
        try CoreTestSuite.verifyProjectAndEntryRepositories()
    }

    func testLibraryOrderingAndSelection() throws {
        try CoreTestSuite.verifyLibraryOrderingAndSelection()
    }

    func testSearchAndRanking() throws {
        try CoreTestSuite.verifySearchAndRanking()
    }

    func testSettingsAndWindowPlacement() throws {
        try CoreTestSuite.verifySettingsAndWindowPlacement()
    }

    func testExecuteAndVisibilityServices() throws {
        try CoreTestSuite.verifyExecuteAndVisibilityServices()
    }

    func testKeyCommands() throws {
        try CoreTestSuite.verifyKeyCommands()
    }

    func testQuickPanelClearsResultsWhileAsyncSearchIsPending() throws {
        try CoreTestSuite.verifyQuickPanelScopeSafetyAndCopyUsage()
    }

    func testTransferAndStorageMaintenance() throws {
        try CoreTestSuite.verifyTransferAndStorageMaintenance()
    }

    func testLibraryJSONImportRollsBackPartialWritesWhenEntryInsertFails() throws {
        try CoreTestSuite.verifyLibraryJSONImportRollback()
    }

    func testStorageMaintenanceKeepsManualBackupsBeyondAutomaticRetention() throws {
        try CoreTestSuite.verifyManualBackupRetention()
    }

    func testWorkspaceKindsArchiveVersionsAndCloning() throws {
        try CoreTestSuite.verifyWorkspaceKindsArchiveVersionsAndCloning()
    }

    func testReferenceWindowAndCloudSyncConflictPreservation() throws {
        try CoreTestSuite.verifyReferenceWindowAndCloudSyncConflictPreservation()
    }

    func testCloudSyncDataLossProtectionAndThrottledBackups() throws {
        try CoreTestSuite.verifyCloudSyncDataLossProtectionAndThrottledBackups()
    }

    func testCompletedRankingCleanupAndArchivedExclusion() throws {
        try CoreTestSuite.verifyCompletedRankingCleanupAndArchivedExclusion()
    }

    func testQuickPanelAllScopeCaptureFilterHoverAndPreview() throws {
        try CoreTestSuite.verifyQuickPanelAllScopeCaptureFilterHoverAndPreview()
    }

    func testMainWindowQuickJotAutoTitleCleanupAndDebouncedAutoSave() throws {
        try CoreTestSuite.verifyMainWindowQuickJotAutoTitleCleanupAndDebouncedAutoSave()
    }

    func testPerformanceAndStabilityRegressions() throws {
        try CoreTestSuite.verifyPerformanceAndStabilityRegressions()
    }

    func testGlobalHotkeysRepeatLastAndClipboardRestore() throws {
        try CoreTestSuite.verifyGlobalHotkeysRepeatLastAndClipboardRestore()
    }

    func testCtrlCIsolationAndPinnedCopyExpansion() throws {
        try CoreTestSuite.verifyCtrlCIsolationAndPinnedCopyExpansion()
    }

    func testEntryTagsIndexEditableFieldsAndProjectGuards() throws {
        try CoreTestSuite.verifyEntryTagsIndexEditableFieldsAndProjectGuards()
    }

    func testHistorySelection() async throws {
        try await CoreTestSuite.verifyHistorySelectionAsync()
    }

    func testMainWindowCombinedFiltersArchivedExclusionAndDraftSafety() throws {
        try CoreTestSuite.verifyMainWindowCombinedFiltersArchivedExclusionAndDraftSafety()
    }

    func testCloudSyncActionModesReportAndTrashRestore() throws {
        try CoreTestSuite.verifyCloudSyncActionModesReportAndTrashRestore()
    }
}
#else
@MainActor
enum PromptPanelTests {
    static func runAll() throws {
        try CoreTestSuite.runAll()
    }
}
#endif

#if canImport(Testing) && PROMPTPANEL_SWIFT_TESTING
@Suite(.serialized)
@MainActor
struct PromptPanelSwiftTestingSuite {
    @Test func databaseAndMigrations() throws {
        try CoreTestSuite.verifyDatabaseAndMigrations()
    }

    @Test func projectAndEntryRepositories() throws {
        try CoreTestSuite.verifyProjectAndEntryRepositories()
    }

    @Test func libraryOrderingAndSelection() throws {
        try CoreTestSuite.verifyLibraryOrderingAndSelection()
    }

    @Test func searchAndRanking() throws {
        try CoreTestSuite.verifySearchAndRanking()
    }

    @Test func settingsAndWindowPlacement() throws {
        try CoreTestSuite.verifySettingsAndWindowPlacement()
    }

    @Test func executeAndVisibilityServices() throws {
        try CoreTestSuite.verifyExecuteAndVisibilityServices()
    }

    @Test func keyCommands() throws {
        try CoreTestSuite.verifyKeyCommands()
    }

    @Test func quickPanelScopeSafetyAndCopyUsage() async throws {
        try await CoreTestSuite.verifyQuickPanelScopeSafetyAndCopyUsageAsync()
    }

    @Test func transferAndStorageMaintenance() throws {
        try CoreTestSuite.verifyTransferAndStorageMaintenance()
    }

    @Test func libraryJSONImportRollback() throws {
        try CoreTestSuite.verifyLibraryJSONImportRollback()
    }

    @Test func manualBackupRetention() throws {
        try CoreTestSuite.verifyManualBackupRetention()
    }

    @Test func workspaceKindsArchiveVersionsAndCloning() throws {
        try CoreTestSuite.verifyWorkspaceKindsArchiveVersionsAndCloning()
    }

    @Test func referenceWindowAndCloudSyncConflictPreservation() async throws {
        try await CoreTestSuite.verifyReferenceWindowAndCloudSyncConflictPreservationAsync()
    }

    @Test func cloudSyncDataLossProtectionAndThrottledBackups() async throws {
        try await CoreTestSuite.verifyCloudSyncDataLossProtectionAndThrottledBackupsAsync()
    }

    @Test func completedRankingCleanupAndArchivedExclusion() throws {
        try CoreTestSuite.verifyCompletedRankingCleanupAndArchivedExclusion()
    }

    @Test func quickPanelAllScopeCaptureFilterHoverAndPreview() async throws {
        try await CoreTestSuite.verifyQuickPanelAllScopeCaptureFilterHoverAndPreviewAsync()
    }

    @Test func mainWindowQuickJotAutoTitleCleanupAndDebouncedAutoSave() async throws {
        try await CoreTestSuite.verifyMainWindowQuickJotAutoTitleCleanupAndDebouncedAutoSaveAsync()
    }

    @Test func performanceAndStabilityRegressions() async throws {
        try await CoreTestSuite.verifyPerformanceAndStabilityRegressionsAsync()
    }

    @Test func cloudSyncFastPollAndMutationInvalidation() async throws {
        try await CoreTestSuite.verifyCloudSyncFastPollAndMutationInvalidationAsync()
    }

    @Test func orphanProjectIdHealingTimestampBump() throws {
        try CoreTestSuite.verifyOrphanProjectIdHealingTimestampBump()
    }

    @Test func libraryTransferFractionalSecondsRoundTrip() throws {
        try CoreTestSuite.verifyLibraryTransferFractionalSecondsRoundTrip()
    }

    @Test func entryRepositoryLimitAndUnicodeShortTokenSearch() throws {
        try CoreTestSuite.verifyEntryRepositoryLimitAndUnicodeShortTokenSearch()
    }

    @Test func updaterRedirectDowngradeRejection() async throws {
        try await CoreTestSuite.verifyUpdaterRedirectDowngradeRejectionAsync()
    }

    @Test func crossLayerEndToEndSync() async throws {
        try await CoreTestSuite.verifyCrossLayerEndToEndSyncAsync()
    }

    @Test func globalHotkeysRepeatLastAndClipboardRestore() async throws {
        try await CoreTestSuite.verifyGlobalHotkeysRepeatLastAndClipboardRestoreAsync()
    }

    @Test func ctrlCIsolationAndPinnedCopyExpansion() async throws {
        try await CoreTestSuite.verifyCtrlCIsolationAndPinnedCopyExpansionAsync()
    }

    @Test func entryTagsIndexEditableFieldsAndProjectGuards() throws {
        try CoreTestSuite.verifyEntryTagsIndexEditableFieldsAndProjectGuards()
    }

    @Test func historySelection() async throws {
        try await CoreTestSuite.verifyHistorySelectionAsync()
    }

    @Test func mainWindowCombinedFiltersArchivedExclusionAndDraftSafety() async throws {
        try await CoreTestSuite.verifyMainWindowCombinedFiltersArchivedExclusionAndDraftSafetyAsync()
    }

    @Test func cloudSyncActionModesReportAndTrashRestore() async throws {
        try await CoreTestSuite.verifyCloudSyncActionModesReportAndTrashRestoreAsync()
    }

    @Test func secretStorePersistenceAccessDeniedSafetyAndMirrorSubpath() throws {
        try CoreTestSuite.verifySecretStorePersistenceAccessDeniedSafetyAndMirrorSubpath()
    }
}
#endif


// MARK: - Global hotkeys, repeat-last and clipboard restore

private final class SnapshottingClipboardSpy: ClipboardWriting, ClipboardSnapshotting {
    var current: String? = "user-copied"
    var changeCount = 1
    var transientWrites: [String] = []
    var plainWrites: [String] = []

    func writeText(_ text: String) -> Bool {
        plainWrites.append(text)
        current = text
        changeCount += 1
        return true
    }

    func captureSnapshot() -> ClipboardSnapshot? {
        guard let current else { return nil }
        return ClipboardSnapshot(items: [[.string: Data(current.utf8)]])
    }

    func writeTransientText(_ text: String) -> Int? {
        transientWrites.append(text)
        current = text
        changeCount += 1
        return changeCount
    }

    func restore(_ snapshot: ClipboardSnapshot, ifChangeCountIs expectedChangeCount: Int) -> Bool {
        guard changeCount == expectedChangeCount,
              let data = snapshot.items.first?[.string] else { return false }
        current = String(decoding: data, as: UTF8.self)
        changeCount += 1
        return true
    }
}

extension CoreTestSuite {
    static func verifyGlobalHotkeysRepeatLastAndClipboardRestore() throws {
        try runAsyncOnMainRunLoop {
            try await verifyGlobalHotkeysRepeatLastAndClipboardRestoreAsync()
        }
    }

    static func verifyGlobalHotkeysRepeatLastAndClipboardRestoreAsync() async throws {
        // Storage names: unique, bounded, and the legacy toggle name is kept.
        let allNames = GlobalHotkeyAction.allShortcutNames.map(\.rawValue)
        try check(allNames.count == GlobalHotkeyAction.allCases.count * GlobalHotkeyAction.maxBindings)
        try check(Set(allNames).count == allNames.count, "every hotkey slot needs its own storage name")
        try check(GlobalHotkeyAction.togglePanel.shortcutNames.first?.rawValue == "togglePanel",
                  "slot 0 must keep the legacy name so existing bindings survive")
        try check(GlobalHotkeyAction.owner(of: GlobalHotkeyAction.quickTodo.shortcutNames[2]) == .quickTodo)

        // Conflict detection runs against an injected store, not real UserDefaults.
        let optionTwo = KeyboardShortcuts.Shortcut(.two, modifiers: [.option])
        let optionSpace = KeyboardShortcuts.Shortcut(.space, modifiers: [.option])
        let toggleAlias = GlobalHotkeyAction.togglePanel.shortcutNames[1]
        let store: [String: KeyboardShortcuts.Shortcut] = [
            "togglePanel": optionTwo,
            toggleAlias.rawValue: optionSpace,
        ]
        let lookup: (KeyboardShortcuts.Name) -> KeyboardShortcuts.Shortcut? = { store[$0.rawValue] }
        try check(GlobalHotkeyAction.togglePanel.boundShortcuts(lookup: lookup).count == 2,
                  "one action can hold several shortcuts at once")
        try check(GlobalHotkeyAction.conflict(for: optionTwo, excluding: GlobalHotkeyAction.quickNote.shortcutNames[0], lookup: lookup) == .togglePanel)
        try check(GlobalHotkeyAction.conflict(for: optionTwo, excluding: .togglePanel, lookup: lookup) == nil,
                  "re-recording a slot's own shortcut is not a conflict")

        try await withTempDatabaseAsync { manager, _ in
            let projectRepo = ProjectRepository(dbQueue: manager.dbQueue)
            let entryRepo = EntryRepository(dbQueue: manager.dbQueue)
            let logRepo = LogRepository(dbQueue: manager.dbQueue)
            let project = try unwrap(projectRepo.fetchDefault())

            // Repeat-last: newest non-failed execution of a still-existing entry.
            try check(try AppDelegate.lastExecutedEntry(logRepository: logRepo, entryRepository: entryRepo) == nil)
            let older = Entry(projectId: project.id, title: "Older", content: "older body")
            let failed = Entry(projectId: project.id, title: "Failed", content: "failed body")
            try entryRepo.create(older)
            try entryRepo.create(failed)
            try logRepo.record(ExecutionLog(entryId: older.id, projectId: project.id, hasAccessibility: true, clipboardSuccess: true, pasteAttempted: true, pasteSuccess: true, result: "success", createdAt: Date(timeIntervalSinceNow: -60)))
            try logRepo.record(ExecutionLog(entryId: failed.id, projectId: project.id, hasAccessibility: true, clipboardSuccess: false, pasteAttempted: false, pasteSuccess: false, result: "failed", createdAt: Date()))
            try check(try AppDelegate.lastExecutedEntry(logRepository: logRepo, entryRepository: entryRepo)?.id == older.id,
                      "failed executions must not become the repeat target")
            try entryRepo.delete(id: older.id)
            try check(try AppDelegate.lastExecutedEntry(logRepository: logRepo, entryRepository: entryRepo) == nil,
                      "deleted entries are never re-pasted")

            // Clipboard restore after a dispatched paste.
            let clipboard = SnapshottingClipboardSpy()
            let paste = SpyPasteService()
            let permission = StubPermissionService()
            permission.isAccessibilityGranted = true
            let entry = Entry(projectId: project.id, title: "Paste me", content: "entry body")
            try entryRepo.create(entry)
            let service = ExecuteService(
                clipboardService: clipboard,
                pasteService: paste,
                entryRepository: entryRepo,
                logRepository: logRepo,
                permissionService: permission,
                targetApplicationProvider: { nil },
                currentFrontApplicationProvider: { "com.example.editor" },
                restoreClipboardEnabled: { true }
            )
            service.executeInPlace(entry: entry, currentProjectId: project.id)
            try check(clipboard.transientWrites == ["entry body"], "entry is written as a transient item")
            await waitUntilAsync(timeout: 2) { clipboard.current == "user-copied" }
            try check(paste.dispatchCount == 1)
            try check(clipboard.current == "user-copied", "previous clipboard comes back after the paste")
            let logs = try logRepo.fetchRecent(limit: 1)
            try check(logs.first?.triggerSource == Constants.ExecutionTrigger.globalHotkey.rawValue)

            // A clipboard-only fallback keeps the entry on the clipboard for ⌘V.
            permission.isAccessibilityGranted = false
            clipboard.current = "user-copied-2"
            service.executeInPlace(entry: entry, currentProjectId: project.id)
            await sleepMainActor(0.9)
            try check(clipboard.current == "entry body", "no restore when the paste never happened")
        }

        try await verifyExecutionPlaceholdersAndTerminalGuardAsync()
    }

    static func verifyExecutionPlaceholdersAndTerminalGuardAsync() async throws {
        let fixedDate = Date(timeIntervalSince1970: 1_760_000_000)
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = .current
        formatter.dateFormat = "yyyy-MM-dd"
        let expectedFixedDate = formatter.string(from: fixedDate)
        let expectedTodayDate = formatter.string(from: Date())

        // 1. Pure resolveContent: case-insensitive {{clipboard}} + {{date}}, lazy clipboard read, no double-expansion.
        let templateContent = "请排查以下报错：\n{{clipboard}}\n补充：{{CLIPBOARD}} ({{Date}} / {{date}})"
        let templateEntry = Entry(projectId: "proj-test", title: "Template", content: templateContent)
        var clipboardReadCount = 0
        func readClipboard(_ value: String?) -> String? {
            clipboardReadCount += 1
            return value
        }
        let expanded = ExecuteService.resolveContent(
            for: templateEntry,
            clipboardText: readClipboard("NullPointerException at line 42"),
            now: fixedDate,
            targetBundleId: "com.example.editor"
        )
        try check(
            expanded == "请排查以下报错：\nNullPointerException at line 42\n补充：NullPointerException at line 42 (\(expectedFixedDate) / \(expectedFixedDate))"
        )
        try check(clipboardReadCount == 1, "clipboardText autoclosure must be evaluated at most once per execution")
        try check(templateEntry.content == templateContent, "resolveContent must not mutate Entry.content")

        // No {{clipboard}} placeholder -> clipboard provider should not be read at all.
        clipboardReadCount = 0
        let dateOnlyEntry = Entry(projectId: "proj-test", title: "Date Only", content: "Report {{DATE}}")
        let dateOnlyExpanded = ExecuteService.resolveContent(
            for: dateOnlyEntry,
            clipboardText: readClipboard("unused"),
            now: fixedDate,
            targetBundleId: "com.example.editor"
        )
        try check(dateOnlyExpanded == "Report \(expectedFixedDate)")
        try check(clipboardReadCount == 0, "clipboardText must stay unread when {{clipboard}} is absent")

        // Literal {{date}} inside clipboard text must not be re-expanded.
        let nestedPlaceholderExpanded = ExecuteService.resolveContent(
            for: Entry(projectId: "proj-test", title: "Literal", content: "Paste: {{clipboard}}"),
            clipboardText: "echo {{date}}",
            now: fixedDate,
            targetBundleId: "com.example.editor"
        )
        try check(nestedPlaceholderExpanded == "Paste: echo {{date}}")

        // Nil clipboard expands {{clipboard}} to empty string.
        let nilClipboardExpanded = ExecuteService.resolveContent(
            for: Entry(projectId: "proj-test", title: "Empty", content: "A{{clipboard}}B"),
            clipboardText: nil,
            now: fixedDate,
            targetBundleId: "com.example.editor"
        )
        try check(nilClipboardExpanded == "AB")

        // 2. Terminal multiline / trailing-newline safety guard.
        let multilineEntry = Entry(
            projectId: "proj-test",
            title: "Shell",
            content: "git status\necho done\r\n",
            type: Constants.EntryType.prompt.rawValue
        )
        let codeEntry = Entry(
            projectId: "proj-test",
            title: "Code",
            content: "ls -la\n",
            type: Constants.EntryType.code.rawValue
        )
        try check(
            ExecuteService.resolveContent(
                for: multilineEntry,
                clipboardText: nil,
                now: fixedDate,
                targetBundleId: "com.mitchellh.ghostty"
            ) == "git status\necho done",
            "Ghostty must strip trailing CRLF while preserving internal newlines"
        )
        try check(
            ExecuteService.resolveContent(
                for: codeEntry,
                clipboardText: nil,
                now: fixedDate,
                targetBundleId: "com.apple.Terminal"
            ) == "ls -la",
            "Terminal.app must strip trailing newline on code entries"
        )
        try check(
            ExecuteService.resolveContent(
                for: multilineEntry,
                clipboardText: nil,
                now: fixedDate,
                targetBundleId: "com.example.editor"
            ) == "git status\necho done\r\n",
            "Non-terminal targets must preserve trailing newlines"
        )

        // 3. End-to-end ExecuteService: {{clipboard}} + {{date}} + restoreClipboardEnabled + terminal guard.
        try await withTempDatabaseAsync { manager, _ in
            let projectRepo = ProjectRepository(dbQueue: manager.dbQueue)
            let entryRepo = EntryRepository(dbQueue: manager.dbQueue)
            let logRepo = LogRepository(dbQueue: manager.dbQueue)
            let project = try unwrap(projectRepo.fetchDefault())

            let storedTemplate = Entry(
                projectId: project.id,
                title: "Error Triage",
                content: "请排查以下报错：\n{{clipboard}}\n校验：{{CLIPBOARD}} @ {{date}}"
            )
            let storedShell = Entry(
                projectId: project.id,
                title: "Deploy Cmd",
                content: "cd /tmp\nls -la\r\n",
                type: Constants.EntryType.code.rawValue
            )
            try entryRepo.create(storedTemplate)
            try entryRepo.create(storedShell)

            let clipboard = SnapshottingClipboardSpy()
            clipboard.current = "user-copied"
            let paste = SpyPasteService()
            let permission = StubPermissionService()
            permission.isAccessibilityGranted = true
            var activeTargetBundleId = "com.example.editor"

            let service = ExecuteService(
                clipboardService: clipboard,
                pasteService: paste,
                entryRepository: entryRepo,
                logRepository: logRepo,
                permissionService: permission,
                targetApplicationProvider: { activeTargetBundleId },
                currentFrontApplicationProvider: { activeTargetBundleId },
                restoreClipboardEnabled: { true },
                clipboardTextProvider: { clipboard.current }
            )

            service.executeInPlace(entry: storedTemplate, currentProjectId: project.id)
            let expectedExpanded = "请排查以下报错：\nuser-copied\n校验：user-copied @ \(expectedTodayDate)"
            try check(
                clipboard.transientWrites == [expectedExpanded],
                "transient pasteboard write must contain expanded {{clipboard}} and {{date}}"
            )
            await waitUntilAsync(timeout: 2) { paste.dispatchCount == 1 && clipboard.current == "user-copied" }
            try check(paste.dispatchCount == 1)
            try check(
                clipboard.current == "user-copied",
                "original clipboard text must be restored even when {{clipboard}} expanded it during paste"
            )
            let persistedTemplate = try unwrap(entryRepo.fetchById(storedTemplate.id))
            try check(
                persistedTemplate.content == storedTemplate.content,
                "stored Entry.content in SQLite must never be mutated by runtime placeholder expansion"
            )

            // Terminal target strips trailing \r\n end-to-end.
            activeTargetBundleId = "com.mitchellh.ghostty"
            service.execute(entry: storedShell, currentProjectId: project.id, triggerSource: .keyboardSubmit)
            try check(
                clipboard.transientWrites.last == "cd /tmp\nls -la",
                "terminal target must stage multiline commands without trailing newline"
            )
            await waitUntilAsync(timeout: 2) { paste.dispatchCount == 2 && clipboard.current == "user-copied" }
            try check(paste.dispatchCount == 2)

            // Non-terminal target preserves trailing \r\n end-to-end.
            activeTargetBundleId = "com.example.editor"
            service.execute(entry: storedShell, currentProjectId: project.id, triggerSource: .keyboardSubmit)
            try check(
                clipboard.transientWrites.last == "cd /tmp\nls -la\r\n",
                "non-terminal target must preserve trailing newline"
            )
            await waitUntilAsync(timeout: 2) { paste.dispatchCount == 3 && clipboard.current == "user-copied" }
            try check(paste.dispatchCount == 3)
        }
    }

    // MARK: - Phase 2 Regression & New Feature Suites

    static func verifyCtrlCIsolationAndPinnedCopyExpansion() throws {
        try runAsyncOnMainRunLoop {
            try await verifyCtrlCIsolationAndPinnedCopyExpansionAsync()
        }
    }

    static func verifyCtrlCIsolationAndPinnedCopyExpansionAsync() async throws {
        // 1. HotkeyService dangerous/reserved shortcut validation + persistence sanitization.
        let ctrlC = KeyboardShortcuts.Shortcut(.c, modifiers: [.control])
        let ctrlD = KeyboardShortcuts.Shortcut(.d, modifiers: [.control])
        let ctrlZ = KeyboardShortcuts.Shortcut(.z, modifiers: [.control])
        let ctrlBackslash = KeyboardShortcuts.Shortcut(.backslash, modifiers: [.control])
        let cmdC = KeyboardShortcuts.Shortcut(.c, modifiers: [.command])
        let cmdV = KeyboardShortcuts.Shortcut(.v, modifiers: [.command])
        let safeOptCmdK = KeyboardShortcuts.Shortcut(.k, modifiers: [.command, .option])

        try check(HotkeyService.isDangerousOrReservedShortcut(ctrlC))
        try check(HotkeyService.dangerousShortcutReason(for: ctrlC) != nil)
        try check(HotkeyService.isDangerousOrReservedShortcut(ctrlD))
        try check(HotkeyService.isDangerousOrReservedShortcut(ctrlZ))
        try check(HotkeyService.isDangerousOrReservedShortcut(ctrlBackslash))
        try check(HotkeyService.isDangerousOrReservedShortcut(cmdC))
        try check(HotkeyService.isDangerousOrReservedShortcut(cmdV))
        try check(!HotkeyService.isDangerousOrReservedShortcut(safeOptCmdK))

        let testSlotName = KeyboardShortcuts.Name("quickNote")
        let previousSlotShortcut = KeyboardShortcuts.getShortcut(for: testSlotName)
        defer { KeyboardShortcuts.setShortcut(previousSlotShortcut, for: testSlotName) }
        KeyboardShortcuts.setShortcut(ctrlC, for: testSlotName)
        try check(KeyboardShortcuts.getShortcut(for: testSlotName) == ctrlC)

        let sanitizerService = HotkeyService(onTogglePanel: {})
        sanitizerService.sanitizeDangerousStoredShortcuts()
        try check(
            KeyboardShortcuts.getShortcut(for: testSlotName) == nil,
            "Dangerous Ctrl+C shortcut persisted in UserDefaults must be purged on sanitization"
        )

        // 2. Panel and main window key command isolation against Ctrl+C + non-Latin keyCode mapping.
        try check(
            QuickPanelViewModel.panelKeyCommand(
                keyCode: 8,
                modifierFlags: [.control],
                charactersIgnoringModifiers: "c"
            ) == nil,
            "Ctrl+C must never resolve to quick panel copySelection"
        )
        try check(
            QuickPanelViewModel.panelKeyCommand(
                keyCode: 8,
                modifierFlags: [.command, .control],
                charactersIgnoringModifiers: "c"
            ) == nil
        )
        try check(
            QuickPanelViewModel.panelKeyCommand(
                keyCode: 8,
                modifierFlags: [.command],
                charactersIgnoringModifiers: "я"
            ) == .copySelection,
            "Cmd+C by virtual keyCode must still match under non-Latin IME layouts"
        )
        try check(
            MainWindowViewModel.mainWindowKeyCommand(
                keyCode: 8,
                modifierFlags: [.control],
                charactersIgnoringModifiers: "c"
            ) == nil,
            "Ctrl+C must never resolve to main window command"
        )
        try check(
            MainWindowViewModel.mainWindowKeyCommand(
                keyCode: 8,
                modifierFlags: [.control, .shift],
                charactersIgnoringModifiers: "C"
            ) == nil
        )
        try check(
            MainWindowViewModel.mainWindowKeyCommand(
                keyCode: 8,
                modifierFlags: [.command, .shift],
                charactersIgnoringModifiers: "с"
            ) == .copySelectedEntry
        )

        // 3. QuickPanelViewModel.copySelectionOnly expands {{clipboard}}/{{date}}, logs execution,
        //    and respects appState.isPanelPinned == true without dismissing the panel.
        try await withTempDatabaseAsync { manager, _ in
            let projectRepo = ProjectRepository(dbQueue: manager.dbQueue)
            let entryRepo = EntryRepository(dbQueue: manager.dbQueue)
            let settingsRepo = SettingsRepository(dbQueue: manager.dbQueue)
            let logRepo = LogRepository(dbQueue: manager.dbQueue)
            let defaultProject = try unwrap(projectRepo.fetchDefault())

            let entry = Entry(
                projectId: defaultProject.id,
                title: "Pinned Copy Template",
                content: "Check {{clipboard}} @ {{date}}"
            )
            try entryRepo.create(entry)

            let appState = AppState()
            appState.loadPersistedState(
                currentProjectId: defaultProject.id,
                defaultProjectId: defaultProject.id,
                isPanelPinned: true
            )
            let clipboard = SnapshottingClipboardSpy()
            clipboard.current = "ERR-42"
            let executeService = ExecuteService(
                clipboardService: clipboard,
                pasteService: SpyPasteService(),
                entryRepository: entryRepo,
                logRepository: logRepo,
                permissionService: StubPermissionService(),
                targetApplicationProvider: { "com.example.editor" },
                currentFrontApplicationProvider: { "com.example.editor" },
                restoreClipboardEnabled: { false },
                clipboardTextProvider: { clipboard.current }
            )
            var closeCount = 0
            let panelVM = QuickPanelViewModel(
                appState: appState,
                projectRepository: projectRepo,
                entryRepository: entryRepo,
                settingsRepository: settingsRepo,
                searchService: EntrySearchService(entryRepository: entryRepo),
                executeService: executeService,
                clipboardService: clipboard,
                permissionService: PermissionService(),
                onClosePanel: { closeCount += 1 }
            )
            panelVM.prepareForPresentation()
            await waitUntilAsync(timeout: 1.5) {
                !panelVM.isScopeSearchInFlight && panelVM.entries.contains(where: { $0.id == entry.id })
            }

            let dateFormatter = DateFormatter()
            dateFormatter.locale = Locale(identifier: "en_US_POSIX")
            dateFormatter.timeZone = .current
            dateFormatter.dateFormat = "yyyy-MM-dd"
            let today = dateFormatter.string(from: Date())

            panelVM.copySelectionOnly()
            try check(clipboard.current == "Check ERR-42 @ \(today)")
            try check(closeCount == 0, "Pinned panel must stay open on copySelectionOnly")
            let logs = try logRepo.fetchRecent(limit: 10)
            try check(logs.first?.result == Constants.ExecutionResult.clipboardOnly.rawValue)

            appState.isPanelPinned = false
            panelVM.copySelectionOnly()
            try check(closeCount == 1, "Unpinned panel should close on copySelectionOnly")
        }
    }

    static func verifyEntryTagsIndexEditableFieldsAndProjectGuards() throws {
        try withTempDatabase { manager, _ in
            let projectRepo = ProjectRepository(dbQueue: manager.dbQueue)
            let entryRepo = EntryRepository(dbQueue: manager.dbQueue)
            let defaultProject = try unwrap(projectRepo.fetchDefault())
            let inboxProject = try unwrap(projectRepo.fetchInbox())

            let activeProj = Project(name: "ActiveApp", groupKind: .project)
            let archivedProj = Project(name: "ArchivedApp", groupKind: .project, isArchived: true)
            try projectRepo.create(activeProj)
            try projectRepo.create(archivedProj)

            // Active targets include inboxProject & defaultProject and exclude archivedProj.
            let activeTargets = try projectRepo.fetchActiveTargetProjects()
            try check(activeTargets.contains(where: { $0.id == inboxProject.id }))
            try check(activeTargets.contains(where: { $0.id == defaultProject.id }))
            try check(activeTargets.contains(where: { $0.id == activeProj.id }))
            try check(!activeTargets.contains(where: { $0.id == archivedProj.id }))

            // Duplicate, empty, system rename, and archived migration guards.
            do {
                try projectRepo.create(Project(name: "  activeapp  ", groupKind: .project))
                try check(false, "Expected duplicateProjectName error on create")
            } catch RepositoryError.duplicateProjectName {}

            do {
                try projectRepo.create(Project(name: "   ", groupKind: .project))
                try check(false, "Expected emptyProjectName error on create")
            } catch RepositoryError.emptyProjectName {}

            do {
                try projectRepo.rename(id: defaultProject.id, newName: "Renamed Default")
                try check(false, "Expected cannotRenameSystemProject error")
            } catch RepositoryError.cannotRenameSystemProject {}

            let entry = Entry(
                projectId: activeProj.id,
                title: "Docker Run",
                content: "docker ps",
                tags: ["Docker", "Ops"]
            )
            try entryRepo.create(entry)
            try entryRepo.recordExecution(id: entry.id)
            try entryRepo.recordExecution(id: entry.id)

            // entry_tags table synced on create.
            let initialIndexedTags = try manager.dbQueue.read { db in
                try String.fetchAll(
                    db,
                    sql: "SELECT tag_lower FROM entry_tags WHERE entry_id = ? ORDER BY tag_lower ASC",
                    arguments: [entry.id]
                )
            }
            try check(initialIndexedTags == ["docker", "ops"])
            try check(entryRepo.searchAll(query: "", tag: "DOCKER").map(\.id) == [entry.id])

            // updateEditableFields preserves concurrent useCount / lastUsedAt and updates entry_tags.
            let updateOutcome = try entryRepo.updateEditableFields(
                id: entry.id,
                title: "K8s Pods",
                content: "kubectl get pods",
                type: Constants.EntryType.code.rawValue,
                projectId: activeProj.id,
                tags: ["K8s"],
                isPinned: true,
                isCompleted: false
            )
            guard case .updated(let updated) = updateOutcome else {
                try check(false, "Expected .updated result")
                return
            }
            try check(updated.useCount == 2, "updateEditableFields must preserve concurrent useCount")
            try check(updated.lastUsedAt != nil, "updateEditableFields must preserve lastUsedAt")
            try check(entryRepo.searchAll(query: "", tag: "docker").isEmpty)
            try check(entryRepo.searchAll(query: "", tag: "K8S").map(\.id) == [entry.id])

            // Cannot migrate entries into an archived project.
            do {
                try projectRepo.migrateAndDelete(fromId: activeProj.id, toId: archivedProj.id)
                try check(false, "Expected cannotMigrateToArchivedProject error")
            } catch RepositoryError.cannotMigrateToArchivedProject {}

            // Soft-deleted entry returns .deletedOrMissing and stays tombstoned.
            try entryRepo.delete(id: entry.id)
            let deletedOutcome = try entryRepo.updateEditableFields(
                id: entry.id,
                title: "Resurrection Attempt",
                content: "should not revive",
                type: Constants.EntryType.prompt.rawValue,
                projectId: activeProj.id,
                tags: [],
                isPinned: false,
                isCompleted: false
            )
            try check(deletedOutcome == .deletedOrMissing)
            try check(try entryRepo.fetchById(entry.id) == nil)
        }
    }

    static func verifyHistorySelectionAsync() async throws {
        try await withTempDatabaseAsync { manager, url in
            let projects = ProjectRepository(dbQueue: manager.dbQueue)
            let entryRepo = EntryRepository(dbQueue: manager.dbQueue)
            let logs = LogRepository(dbQueue: manager.dbQueue)
            let project = try unwrap(projects.fetchDefault())
            let first = Entry(projectId: project.id, title: "第一条", content: "先选中")
            let second = Entry(projectId: project.id, title: "第二条", content: "再选中")
            try entryRepo.create(first)
            try entryRepo.create(second)
            let viewModel = MainWindowViewModel(
                appState: AppState(), projectRepository: projects, entryRepository: entryRepo,
                settingsRepository: SettingsRepository(dbQueue: manager.dbQueue),
                logRepository: logs, permissionService: PermissionService(), loginItemService: LoginItemService(),
                storageMaintenanceService: StorageMaintenanceService(dbQueue: manager.dbQueue, logRepository: logs, databaseURL: url),
                updaterService: UpdaterService(), launchRecoveryReport: nil
            )
            defer { viewModel.cancelPendingBackgroundTasks() }
            viewModel.load()
            await waitUntilAsync { viewModel.displayedEntries.count == 2 }
            viewModel.selectedEntryId = first.id
            viewModel.refreshSelectedEntryVersions(immediate: true)
            await waitUntilAsync { viewModel.selectedEntryVersions.first?.entryId == first.id }
            let oldVersion = try unwrap(viewModel.selectedEntryVersions.first)
            viewModel.isShowingVersionPopover = true
            viewModel.selectedEntryId = second.id
            let showedStaleHistory = !viewModel.selectedEntryVersions.isEmpty || viewModel.isShowingVersionPopover
            viewModel.restoreEntryVersion(oldVersion)
            try check(try entryRepo.fetchVersions(forEntryId: first.id).count == 1,
                      "切换词条后旧的历史操作不能改写上一条")
            try check(!showedStaleHistory && viewModel.selectedEntryId == second.id,
                      "切换后应立即收起并清空旧词条历史")
            await waitUntilAsync { viewModel.selectedEntryVersions.first?.entryId == second.id }
            try check(viewModel.selectedEntryVersions.map(\.entryId) == [second.id])
            let firstVersion = try unwrap(viewModel.selectedEntryVersions.first)
            viewModel.inlineDraftContent = "编辑区尚未保存的内容"
            viewModel.restoreEntryVersion(firstVersion)
            let history = try entryRepo.fetchVersions(forEntryId: second.id)
            try check(history.contains { $0.content == "编辑区尚未保存的内容" })
            try check(try entryRepo.fetchById(second.id)?.content == second.content)
            try check(viewModel.inlineDraftContent == second.content)

            // A user can return to the editor while a debounced query is pending.
            // The invalid edit vetoes moving to a different result, even then.
            viewModel.entrySearchText = first.title
            viewModel.inlineDraftContent = " \n"
            await waitUntilAsync {
                viewModel.bannerMessage?.contains("内容不能为空") == true || viewModel.selectedEntry?.id == first.id
            }
            try check(viewModel.selectedEntry?.id == second.id && viewModel.inlineDraftEntryId == second.id,
                      "异步搜索不能让选中的词条和未保存编辑分属两条记录")
            try check(viewModel.inlineDraftContent == " \n" && viewModel.inlineAutoSaveState == .invalid)
            viewModel.inlineDraftContent = second.content
            await waitUntilAsync { viewModel.selectedEntry?.id == first.id }
            try check(viewModel.selectedEntry?.id == first.id && viewModel.inlineDraftContent == first.content)

            // Saving this edit makes the selected row match a query that used to be empty.
            viewModel.entrySearchText = "新正文"
            viewModel.inlineDraftContent = "新正文"
            await waitUntilAsync { viewModel.resultQuery.terms == ["新正文"] }
            try check(viewModel.resultQuery.terms == ["新正文"] && viewModel.selectedEntry?.id == first.id)
            try check(viewModel.displayedEntries.first?.content == "新正文" && viewModel.inlineDraftContent == "新正文")
            try check(try entryRepo.fetchById(first.id)?.content == "新正文")

            // Saving after the query has settled must also refresh membership.
            viewModel.inlineDraftContent = "换掉命中词"
            try check(viewModel.commitPendingInlineChangesIfNeeded())
            await waitUntilAsync { viewModel.displayedEntries.isEmpty }
            try check(viewModel.displayedEntries.isEmpty && viewModel.selectedEntryId == nil,
                      "保存后不再匹配的词条应从搜索结果移除")
            try check(try entryRepo.fetchById(first.id)?.content == "换掉命中词")
        }
    }

    static func verifyMainWindowCombinedFiltersArchivedExclusionAndDraftSafety() throws {
        try runAsyncOnMainRunLoop {
            try await verifyMainWindowCombinedFiltersArchivedExclusionAndDraftSafetyAsync()
        }
    }

    static func verifyMainWindowCombinedFiltersArchivedExclusionAndDraftSafetyAsync() async throws {
        try await withTempDatabaseAsync { manager, rootDBURL in
            let projectRepo = ProjectRepository(dbQueue: manager.dbQueue)
            let entryRepo = EntryRepository(dbQueue: manager.dbQueue)
            let settingsRepo = SettingsRepository(dbQueue: manager.dbQueue)
            let logRepo = LogRepository(dbQueue: manager.dbQueue)
            let defaultProject = try unwrap(projectRepo.fetchDefault())
            let inboxProject = try unwrap(projectRepo.fetchInbox())

            let activeProj = Project(name: "ActiveProj", groupKind: .project)
            let emptyProj = Project(name: "EmptyProj", groupKind: .project)
            let archivedProj = Project(name: "ArchivedProj", groupKind: .project, isArchived: true)
            try projectRepo.create(activeProj)
            try projectRepo.create(emptyProj)
            try projectRepo.create(archivedProj)

            let codeAlpha = Entry(
                projectId: activeProj.id,
                title: "Build Script",
                content: "swift build",
                type: Constants.EntryType.code.rawValue,
                tags: ["alpha"]
            )
            let promptAlpha = Entry(
                projectId: activeProj.id,
                title: "Prompt Alpha",
                content: "explain code",
                type: Constants.EntryType.prompt.rawValue,
                tags: ["alpha"]
            )
            let archivedEntry = Entry(
                projectId: archivedProj.id,
                title: "Legacy Archived",
                content: "old script",
                type: Constants.EntryType.code.rawValue,
                tags: ["alpha"]
            )
            try entryRepo.create(codeAlpha)
            try entryRepo.create(promptAlpha)
            try entryRepo.create(archivedEntry)

            let appState = AppState()
            appState.loadPersistedState(currentProjectId: defaultProject.id, defaultProjectId: defaultProject.id)
            let storageMaintenance = StorageMaintenanceService(
                dbQueue: manager.dbQueue,
                logRepository: logRepo,
                databaseURL: rootDBURL
            )
            var copiedDraft: String?
            let viewModel = MainWindowViewModel(
                appState: appState,
                projectRepository: projectRepo,
                entryRepository: entryRepo,
                settingsRepository: settingsRepo,
                logRepository: logRepo,
                permissionService: PermissionService(),
                loginItemService: LoginItemService(),
                storageMaintenanceService: storageMaintenance,
                updaterService: UpdaterService(configurationState: UpdaterService.ConfigurationState(
                    feedURL: nil,
                    publicKey: nil,
                    expectedTeamIdentifier: nil
                )),
                launchRecoveryReport: nil,
                onCopyEntry: { entry in copiedDraft = entry.content; return true }
            )
            defer { viewModel.cancelPendingBackgroundTasks() }

            viewModel.load()
            await waitUntilAsync(timeout: 1.5) {
                viewModel.totalEntryCount == 2 && viewModel.displayedEntries.count == 2
            }
            // All-projects view and totalEntryCount must exclude archived project entries.
            try check(viewModel.totalEntryCount == 2)
            try check(!viewModel.displayedEntries.contains(where: { $0.id == archivedEntry.id }))
            try check(viewModel.targetProjects(excluding: activeProj.id).contains(where: { $0.id == inboxProject.id }))
            try check(!viewModel.targetProjects(excluding: activeProj.id).contains(where: { $0.id == archivedProj.id }))

            // An archived source can outlive the picker until its change notification reaches the view.
            viewModel.referenceSourceProjectId = archivedProj.id
            viewModel.referenceSearchText = "Legacy"
            viewModel.refreshReferenceEntries(immediate: true)
            await waitUntilAsync { viewModel.referenceResultQuery.terms == ["Legacy"] }
            try check(viewModel.referenceResultQuery.terms == ["Legacy"] && viewModel.referenceEntries.isEmpty,
                      "参考窗口不能从刚归档的来源读取词条")
            viewModel.referenceSourceProjectId = activeProj.id
            viewModel.referenceSearchText = "Legacy"
            viewModel.refreshReferenceEntries(immediate: true)
            viewModel.referenceSearchText = "Script sw ＃Alpha"
            viewModel.refreshReferenceEntries(immediate: true)
            await waitUntilAsync { viewModel.referenceResultQuery.terms == ["Script", "sw"] }
            try check(viewModel.referenceEntries.map(\.id) == [codeAlpha.id])

            // Filters and order may change after the request captured its options.
            viewModel.entrySearchText = "unmatched"
            viewModel.entrySearchText = "alpha"
            viewModel.entrySortMode = .alpha
            viewModel.toggleEntryKindFilter(.prompt)
            await waitUntilAsync { viewModel.resultQuery.terms == ["alpha"] }
            try check(viewModel.displayedEntries.map(\.id) == [promptAlpha.id] && viewModel.selectedEntry?.id == promptAlpha.id)
            viewModel.clearEntryFilters()
            try check(viewModel.displayedEntries.map(\.id) == [codeAlpha.id, promptAlpha.id])
            try check(viewModel.moveSelection(delta: -1) && viewModel.selectedEntry?.id == codeAlpha.id)
            try check(viewModel.moveSelection(delta: 1) && viewModel.selectedEntry?.id == promptAlpha.id)
            viewModel.entrySearchText = ""
            viewModel.entrySortMode = .uses
            await waitUntilAsync { viewModel.resultQuery.isEmpty }
            try check(viewModel.selectedEntry?.id == promptAlpha.id)

            viewModel.setAppPalette(.pine)
            try check(appState.appPalette == .pine && viewModel.appPalette == .pine)
            try check(try settingsRepo.getAppPalette() == .pine)
            // Combined Kind + Tag filtering must not clear each other.
            try check(viewModel.topTags.first?.count == 2)
            viewModel.toggleEntryKindFilter(.code)
            try check(viewModel.topTags.first?.count == 1)
            viewModel.toggleEntryTagFilter("alpha")
            try check(viewModel.entryKindFilter == Constants.EntryType.code.rawValue)
            try check(viewModel.entryTagFilter == "alpha")
            try check(viewModel.displayedEntries.map(\.id) == [codeAlpha.id])

            try check(viewModel.allTagsEntryCount == 1)
            try check(viewModel.entryCount(forKind: .prompt) == 1)
            viewModel.entrySearchText = "Prompt Alpha"
            await waitUntilAsync(timeout: 1.5) { viewModel.resultQuery.terms == ["Prompt", "Alpha"] }
            try check(viewModel.displayedEntries.isEmpty && viewModel.selectedEntry == nil)
            try check(viewModel.entryKindFilter == Constants.EntryType.code.rawValue && viewModel.entryTagFilter == "alpha")
            try check(viewModel.availableEntryKinds.contains(.code) && viewModel.entryCount(forKind: .code) == 0)
            try check(viewModel.allTagsEntryCount == 0 && viewModel.topTags.first?.count == 0)
            viewModel.entrySearchText = "nothingMatches"
            await waitUntilAsync(timeout: 1.5) { viewModel.resultQuery.terms == ["nothingMatches"] }
            try check(viewModel.topTags.first?.tag == "alpha" && viewModel.topTags.first?.count == 0)
            viewModel.entrySearchText = "Prompt Alpha"
            await waitUntilAsync(timeout: 1.5) { viewModel.resultQuery.terms == ["Prompt", "Alpha"] }
            viewModel.clearEntryFilters()
            try check(viewModel.entrySearchText == "Prompt Alpha" && viewModel.displayedEntries.map(\.id) == [promptAlpha.id])
            viewModel.entrySearchText = ""
            await waitUntilAsync(timeout: 1.5) { viewModel.displayedEntries.count == 2 }
            viewModel.toggleEntryKindFilter(.code)
            viewModel.toggleEntryTagFilter("alpha")
            try check(viewModel.displayedEntries.map(\.id) == [codeAlpha.id])

            // A data refresh queued after a project switch must preserve the
            // switch's request to clear filters absent from the target project.
            viewModel.selectedProjectId = emptyProj.id
            NotificationCenter.default.post(name: .entriesDidChange, object: nil)
            await waitUntilAsync(timeout: 1.5) {
                viewModel.entryKindFilter == nil && viewModel.entryTagFilter == nil
            }
            try check(viewModel.entryKindFilter == nil && viewModel.entryTagFilter == nil)

            // Dirty invalid draft prevents silent group/tab switch rollback loss.
            viewModel.selectedProjectId = activeProj.id
            await waitUntilAsync(timeout: 1.5) { viewModel.displayedEntries.count == 2 }
            // Creation can straddle a millisecond, so recency need not select the code row.
            viewModel.selectedEntryId = codeAlpha.id
            try check(viewModel.selectedEntry?.id == codeAlpha.id && viewModel.inlineDraftEntryId == codeAlpha.id)
            viewModel.inlineDraftContent = "   "
            viewModel.selectedProjectId = defaultProject.id
            try check(
                viewModel.selectedProjectId == activeProj.id,
                "Invalid blank draft must revert project switch instead of discarding edits"
            )
            try check(viewModel.inlineDraftContent == "   ")
            viewModel.toggleEntryKindFilter(.prompt)
            try check(viewModel.inlineDraftContent == "   ", "A filter must not replace an invalid draft")
            try check(viewModel.entryKindFilter == nil && viewModel.selectedEntry?.id == codeAlpha.id)
            viewModel.entrySearchText = "Prompt Alpha"
            try check(viewModel.entrySearchText.isEmpty && viewModel.inlineDraftEntryId == codeAlpha.id)
            viewModel.startEditEntry(codeAlpha)
            try check(viewModel.entryDraft == nil, "Editing again must not load the old saved body over a draft")
            viewModel.copyEntryContent(codeAlpha)
            try check(copiedDraft == nil, "Copying an empty draft must not substitute the previously saved text")
            viewModel.updateEntryProject(codeAlpha, toProjectId: inboxProject.id)
            try check(viewModel.moveEntries(withIds: [codeAlpha.id], toProjectId: inboxProject.id) == 0)
            try check(viewModel.moveEntries(withIds: [codeAlpha.id, promptAlpha.id], toProjectId: inboxProject.id) == 0)
            try check(try entryRepo.fetchById(codeAlpha.id)?.projectId == activeProj.id)
            try check(try entryRepo.fetchById(promptAlpha.id)?.projectId == activeProj.id)
            viewModel.startRenameProject(emptyProj)
            try check(viewModel.projectDraft?.existingProject?.id == emptyProj.id)
            try check(viewModel.selectedProjectId == activeProj.id)
            viewModel.projectDraft = nil
            viewModel.selectedTab = .settings
            try check(
                viewModel.selectedTab == .library,
                "Invalid blank draft must revert tab switch instead of leaving unsaved edits behind"
            )
            viewModel.inlineDraftContent = codeAlpha.content

            viewModel.quickCapturePreferInbox = true
            viewModel.toggleEntryKindFilter(.code)
            let beforeCapture = viewModel.selectedEntryId
            let beforeScroll = viewModel.programmaticScrollRevision
            let captured = try unwrap(viewModel.submitQuickCapture(text: "跨分组速记", type: .note))
            try check(captured.projectId == inboxProject.id)
            try check(viewModel.selectedEntryId == beforeCapture && viewModel.programmaticScrollRevision == beforeScroll)
            try check(viewModel.entryKindFilter == Constants.EntryType.code.rawValue)
            let preview = "    保留缩进\n第二行\n"
            viewModel.createQuickEntryFromClipboard(intoProjectId: inboxProject.id, type: .todo, preview: preview)
            try check(try entryRepo.fetchByProject(inboxProject.id).contains(where: { $0.content == preview }))
            try check(viewModel.selectedEntryId == beforeCapture)
            viewModel.createQuickEntryFromClipboard(intoProjectId: archivedProj.id, preview: preview)
            try check(try !entryRepo.fetchByProject(archivedProj.id).contains(where: { $0.content == preview }))
            viewModel.clearEntryFilters()
            viewModel.quickCapturePreferInbox = false
            viewModel.entrySearchText = "Build Script"
            await waitUntilAsync(timeout: 1.5) { viewModel.displayedEntries.count == 1 }
            let unrelated = try unwrap(viewModel.submitQuickCapture(text: "不匹配搜索的新词条", type: .note))
            try check(!viewModel.displayedEntries.contains(where: { $0.id == unrelated.id }))
            try check(viewModel.selectedEntryId == beforeCapture)

            // Right-click empty project deletion prompts confirmation without mutating selectedProjectId.
            viewModel.requestDeleteProject(emptyProj)
            try check(viewModel.selectedProjectId == activeProj.id)
            try check(viewModel.deleteProjectState?.project.id == emptyProj.id)
            try check(viewModel.deleteProjectState?.entryCount == 0)
            try check(viewModel.confirmDeleteProject())
            try check(try projectRepo.fetchById(emptyProj.id) == nil)

            // Unknown imported types use the same display fallback in counts and results.
            let imported = Entry(projectId: activeProj.id, title: "FutureKind", content: "example", type: "future")
            try entryRepo.create(imported)
            viewModel.entrySearchText = "FutureKind"
            await waitUntilAsync(timeout: 1.5) { viewModel.resultQuery.terms == ["FutureKind"] }
            try check(viewModel.entryCount(forKind: .prompt) == 1)
            viewModel.toggleEntryKindFilter(.prompt)
            try check(viewModel.allTagsEntryCount == 1)
            try check(viewModel.displayedEntries.map(\.id) == [imported.id])
            try check(try entryRepo.fetchById(imported.id)?.type == "future")
        }
    }

    static func verifyCloudSyncActionModesReportAndTrashRestore() throws {
        try runAsyncOnMainRunLoop {
            try await verifyCloudSyncActionModesReportAndTrashRestoreAsync()
        }
    }

    static func verifyCloudSyncActionModesReportAndTrashRestoreAsync() async throws {
        final class MockActionSyncProtocol: URLProtocol, @unchecked Sendable {
            static let lock = NSLock()
            nonisolated(unsafe) static var handler: ((URLRequest) throws -> (HTTPURLResponse, Data))?

            static func setHandler(_ newHandler: ((URLRequest) throws -> (HTTPURLResponse, Data))?) {
                lock.lock()
                handler = newHandler
                lock.unlock()
            }

            override class func canInit(with request: URLRequest) -> Bool { true }
            override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

            override func startLoading() {
                Self.lock.lock()
                let current = Self.handler
                Self.lock.unlock()
                guard let current else {
                    client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse))
                    return
                }
                do {
                    let (response, data) = try current(request)
                    client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
                    client?.urlProtocol(self, didLoad: data)
                    client?.urlProtocolDidFinishLoading(self)
                } catch {
                    client?.urlProtocol(self, didFailWithError: error)
                }
            }

            override func stopLoading() {}
        }

        try await withTempDatabaseAsync { manager, _ in
            let projectRepo = ProjectRepository(dbQueue: manager.dbQueue)
            let entryRepo = EntryRepository(dbQueue: manager.dbQueue)
            let defaultProject = try unwrap(projectRepo.fetchDefault())

            let deletedGroup = Project(id: "proj-deleted-remote-orphan", name: "已删分组", groupKind: .project)
            try projectRepo.create(deletedGroup)
            try projectRepo.delete(id: deletedGroup.id)

            let localEntry = Entry(
                id: "entry-local-1",
                projectId: defaultProject.id,
                title: "Local Prompt",
                content: "local body",
                tags: ["syncTag"]
            )
            try entryRepo.create(localEntry)

            // Verify recordExecution marks usage_dirty without advancing local_mutation_seq.
            let seqBeforeExec = try await manager.dbQueue.read { db in
                try String.fetchOne(db, sql: "SELECT value FROM sync_metadata WHERE key = 'local_mutation_seq'")
            }.flatMap(Int.init) ?? 0
            try entryRepo.recordExecution(id: localEntry.id)
            let seqAfterExec = try await manager.dbQueue.read { db in
                try String.fetchOne(db, sql: "SELECT value FROM sync_metadata WHERE key = 'local_mutation_seq'")
            }.flatMap(Int.init) ?? 0
            try check(seqAfterExec == seqBeforeExec, "recordExecution must not bump local_mutation_seq")

            let config = URLSessionConfiguration.ephemeral
            config.protocolClasses = [MockActionSyncProtocol.self]
            let mockSession = URLSession(configuration: config)
            let syncService = CloudSyncService(dbQueue: manager.dbQueue, urlSession: mockSession)

            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .iso8601
            let remoteOnlyEntry = Entry(
                id: "entry-remote-2",
                projectId: defaultProject.id,
                title: "Remote Prompt",
                content: "remote body",
                tags: ["cloud"]
            )
            let remoteOrphanEntry = Entry(
                id: "entry-remote-orphan",
                projectId: deletedGroup.id,
                title: "Orphan From Deleted Project",
                content: "orphan body"
            )

            var serverRevision = 3
            var postPayloads: [[String: Any]] = []
            MockActionSyncProtocol.setHandler { request in
                let method = request.httpMethod ?? "GET"
                let url = request.url ?? URL(string: "https://sync.example.com/v1/sync")!
                if method == "GET" {
                    let remotePayload: [String: Any] = [
                        "formatVersion": 1,
                        "serverRevision": serverRevision,
                        "projects": [],
                        "entries": [
                            [
                                "id": remoteOnlyEntry.id,
                                "projectId": defaultProject.id,
                                "title": remoteOnlyEntry.title,
                                "content": remoteOnlyEntry.content,
                                "type": remoteOnlyEntry.type,
                                "isPinned": false,
                                "isCompleted": false,
                                "sortOrder": 0,
                                "useCount": 0,
                                "createdAt": ISO8601DateFormatter().string(from: remoteOnlyEntry.createdAt),
                                "updatedAt": ISO8601DateFormatter().string(from: remoteOnlyEntry.updatedAt),
                                "tags": ["cloud"]
                            ],
                            [
                                "id": remoteOrphanEntry.id,
                                "projectId": deletedGroup.id,
                                "title": remoteOrphanEntry.title,
                                "content": remoteOrphanEntry.content,
                                "type": remoteOrphanEntry.type,
                                "isPinned": false,
                                "isCompleted": false,
                                "sortOrder": 0,
                                "useCount": 0,
                                "createdAt": ISO8601DateFormatter().string(from: remoteOrphanEntry.createdAt),
                                "updatedAt": ISO8601DateFormatter().string(from: remoteOrphanEntry.updatedAt),
                                "tags": []
                            ]
                        ],
                        "versions": []
                    ]
                    let data = try JSONSerialization.data(withJSONObject: remotePayload)
                    let resp = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: ["Content-Type": "application/json"])!
                    return (resp, data)
                }

                var bodyData = request.httpBody
                if bodyData == nil, let stream = request.httpBodyStream {
                    stream.open()
                    defer { stream.close() }
                    var buf = [UInt8](repeating: 0, count: 4096)
                    var acc = Data()
                    while stream.hasBytesAvailable {
                        let n = stream.read(&buf, maxLength: buf.count)
                        if n > 0 { acc.append(buf, count: n) } else { break }
                    }
                    bodyData = acc
                }
                if let bodyData {
                    let decryptedData = (try? CloudSyncCrypto.openEnvelopeData(bodyData, apiKey: "pp_test_token_123456")) ?? bodyData
                    if let json = try? JSONSerialization.jsonObject(with: decryptedData) as? [String: Any] {
                        postPayloads.append(json)
                    }
                }
                serverRevision += 1
                let ack: [String: Any] = [
                    "ok": true,
                    "serverRevision": serverRevision,
                    "stats": ["projectsCreated": 0, "projectsUpdated": 0, "entriesCreated": 1, "entriesUpdated": 0]
                ]
                let data = try JSONSerialization.data(withJSONObject: ack)
                let resp = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: ["Content-Type": "application/json"])!
                return (resp, data)
            }
            defer { MockActionSyncProtocol.setHandler(nil) }

            // 1. .pullOnly pulls remote + migrates orphan without reviving soft-deleted project or pushing local.
            let pullReport = try await syncService.syncWithReport(
                endpoint: "https://sync.example.com/v1/sync",
                apiKey: "pp_test_token_123456",
                actionMode: .pullOnly
            )
            try check(pullReport.actionMode == .pullOnly)
            try check(pullReport.direction == .pulledOnly)
            try check(postPayloads.isEmpty, ".pullOnly must never POST to server")
            try check(pullReport.orphansMigrated >= 1)
            try check(try projectRepo.fetchById(deletedGroup.id) == nil, "Orphan merge must not resurrect deleted project")
            let healedOrphan = try unwrap(entryRepo.fetchById(remoteOrphanEntry.id))
            try check(healedOrphan.projectId == defaultProject.id)

            // 2. .smartBidirectional pushes pending local changes and emits CloudSyncReport.
            let smartReport = try await syncService.syncWithReport(
                endpoint: "https://sync.example.com/v1/sync",
                apiKey: "pp_test_token_123456",
                actionMode: .smartBidirectional
            )
            try check(smartReport.actionMode == .smartBidirectional)
            try check(postPayloads.count == 1)
            let pendingAfterSmart = try syncService.pendingSyncState()
            try check(!pendingAfterSmart.hasPendingLocalChanges)

            // 3. .forcePushLocal sends forceOverwrite = true and reports .forcedLocalOverwrite.
            let forceReport = try await syncService.syncWithReport(
                endpoint: "https://sync.example.com/v1/sync",
                apiKey: "pp_test_token_123456",
                actionMode: .forcePushLocal,
                forceFullSync: true
            )
            try check(forceReport.direction == .forcedLocalOverwrite)
            try check((postPayloads.last?["forceOverwrite"] as? Bool) == true)

            // 4. Soft-delete trash listing + per-entry restore + entry_tags index restoration.
            try entryRepo.delete(id: localEntry.id)
            let trashItems = try syncService.fetchRecentSoftDeletedEntries(withinDays: 30)
            try check(trashItems.contains(where: { $0.id == localEntry.id }))
            try check(try entryRepo.searchAll(query: "", tag: "synctag").isEmpty)

            let seqBeforeRestore = try syncService.pendingSyncState().localSeq
            let restoredCount = try syncService.restoreSoftDeletedEntries(ids: [localEntry.id])
            try check(restoredCount == 1)
            try check(try entryRepo.fetchById(localEntry.id)?.deletedAt == nil)
            try check(try syncService.pendingSyncState().localSeq > seqBeforeRestore)
            try check(try entryRepo.searchAll(query: "", tag: "synctag").map(\.id) == [localEntry.id])
        }
    }

    private final class StubAccessDeniedSecretStore: CloudSyncSecretStoring, @unchecked Sendable {
        var deleteCallCount = 0
        var rejectWrites = false
        var savedSecrets: [String] = []
        var status: CloudSyncSecretLoadStatus

        init(status: CloudSyncSecretLoadStatus) {
            self.status = status
        }

        func loadSecret() throws -> String? {
            if case .loaded(let value) = status { return value }
            return nil
        }

        func loadSecretStatus() throws -> CloudSyncSecretLoadStatus {
            status
        }

        func saveSecret(_ secret: String) throws {
            if rejectWrites { throw CocoaError(.fileWriteNoPermission) }
            savedSecrets.append(secret)
            status = .loaded(secret)
        }

        func deleteSecret() throws {
            deleteCallCount += 1
            status = .missing
        }
    }

    static func verifySecretStorePersistenceAccessDeniedSafetyAndMirrorSubpath() throws {
        // 1. EncryptedFileCloudSyncSecretStore encrypts at rest, enforces 0600, and round-trips across instances.
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("PromptPanelSecretStore-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }
        let secretURL = tempDir.appendingPathComponent(".cloudsync.secret")
        let token = "pp_live_secret_file_roundtrip_2026_v1"

        let writerStore = EncryptedFileCloudSyncSecretStore(fileURL: secretURL, keyMaterial: "test-machine-uuid|tester")
        try check(try writerStore.loadSecretStatus() == .missing)
        try writerStore.saveSecret(token)
        let rawOnDisk = try String(contentsOf: secretURL, encoding: .utf8)
        try check(!rawOnDisk.contains(token), "Encrypted secret file must never store plaintext token")
        let perms = (try FileManager.default.attributesOfItem(atPath: secretURL.path)[.posixPermissions] as? NSNumber)?.intValue
        try check(perms == Constants.secureFilePermissions, "Secret file permissions must be 0600")

        let readerStore = EncryptedFileCloudSyncSecretStore(fileURL: secretURL, keyMaterial: "test-machine-uuid|tester")
        try check(try readerStore.loadSecretStatus() == .loaded(token))

        // 2. CodeSignAwareCloudSyncSecretStore (ad-hoc mode) migrates readable legacy Keychain item to file,
        //    and surfaces .accessDenied rather than silently reporting .missing when Keychain ACL denies access.
        let deniedKeychain = StubAccessDeniedSecretStore(status: .accessDenied)
        let emptyFileURL = tempDir.appendingPathComponent(".cloudsync-denied.secret")
        let emptyFileStore = EncryptedFileCloudSyncSecretStore(fileURL: emptyFileURL, keyMaterial: "test-machine-uuid|tester")
        let adHocDenied = CodeSignAwareCloudSyncSecretStore(
            prefersKeychain: false,
            keychainStore: deniedKeychain,
            fileStore: emptyFileStore
        )
        try check(try adHocDenied.loadSecretStatus() == .accessDenied)

        let readableKeychain = StubAccessDeniedSecretStore(status: .loaded(token))
        let migratedFileURL = tempDir.appendingPathComponent(".cloudsync-migrated.secret")
        let migratedFileStore = EncryptedFileCloudSyncSecretStore(fileURL: migratedFileURL, keyMaterial: "test-machine-uuid|tester")
        let adHocMigrate = CodeSignAwareCloudSyncSecretStore(
            prefersKeychain: false,
            keychainStore: readableKeychain,
            fileStore: migratedFileStore
        )
        try check(try adHocMigrate.loadSecretStatus() == .loaded(token))
        try check(try migratedFileStore.loadSecretStatus() == .loaded(token), "Readable legacy Keychain token must migrate into encrypted file store")

        // 3. MainWindowViewModel must NOT wipe a Keychain-locked token when saving unrelated sync settings.
        try withTempDatabase { manager, _ in
            let lockedStore = StubAccessDeniedSecretStore(status: .accessDenied)
            let settingsRepo = SettingsRepository(dbQueue: manager.dbQueue, secretStore: lockedStore)
            try settingsRepo.set(Constants.SettingsKey.cloudSyncApiKey, value: SettingsRepository.keychainStoredMarker)
            try settingsRepo.setCloudSyncEndpoint("https://sync.example.com/v1/sync")
            try settingsRepo.setCloudSyncEnabled(true)

            let appState = AppState()
            let projectRepo = ProjectRepository(dbQueue: manager.dbQueue)
            let entryRepo = EntryRepository(dbQueue: manager.dbQueue)
            let logRepo = LogRepository(dbQueue: manager.dbQueue)
            let maintenance = StorageMaintenanceService(dbQueue: manager.dbQueue, logRepository: logRepo, databaseURL: manager.databaseURL)
            let syncService = CloudSyncService(dbQueue: manager.dbQueue, storageMaintenanceService: maintenance)
            let vm = MainWindowViewModel(
                appState: appState,
                projectRepository: projectRepo,
                entryRepository: entryRepo,
                settingsRepository: settingsRepo,
                logRepository: logRepo,
                permissionService: PermissionService(),
                loginItemService: LoginItemService(),
                storageMaintenanceService: maintenance,
                cloudSyncService: syncService,
                updaterService: UpdaterService(configurationState: .init(feedURL: nil, publicKey: nil, expectedTeamIdentifier: nil)),
                launchRecoveryReport: nil
            )

            try check(vm.isCloudSyncSecretAccessDenied, "ViewModel must flag Keychain accessDenied state")
            try check(vm.isSyncAuthPaused, "Auto sync must pause when Keychain denies access")

            // Saving settings without entering a new token must NOT delete the locked credential.
            vm.saveCloudSyncSettings(showBanner: false)
            try check(lockedStore.deleteCallCount == 0, "Saving settings while secret is accessDenied must never delete the stored credential")
            try check(try settingsRepo.get(Constants.SettingsKey.cloudSyncApiKey) == SettingsRepository.keychainStoredMarker)
            vm.cloudSyncEndpoint = "https://other.example/v1/sync"
            try check(!vm.saveCloudSyncSettings(showBanner: false))
            try check(try settingsRepo.getCloudSyncEndpoint() == "https://sync.example.com/v1/sync")
            lockedStore.rejectWrites = true
            let replacementKey = UUID().uuidString
            vm.cloudSyncApiKey = replacementKey
            try check(!vm.saveCloudSyncSettings(showBanner: false))
            try check(vm.isCloudSyncSecretAccessDenied)
            try check(try settingsRepo.getCloudSyncEndpoint() == "https://sync.example.com/v1/sync")
            try check(try settingsRepo.getCloudSyncApiKeyStatus() == .accessDenied)
            vm.cloudSyncEndpoint = vm.savedCloudSyncEndpoint

            // Entering a new token clears the accessDenied guard and saves into the secret store.
            lockedStore.rejectWrites = false
            try check(vm.saveCloudSyncSettings(showBanner: false))
            try check(!vm.isCloudSyncSecretAccessDenied)
            try check(lockedStore.savedSecrets.last == replacementKey)

            // Cleartext non-loopback HTTP endpoint must immediately surface client-side validation error.
            vm.cloudSyncEndpoint = "http://192.0.2.9:18787/v1/sync"
            try check(vm.cloudSyncEndpointValidationError != nil)
            vm.cloudSyncEndpoint = "https://sync.example.com/promptpanel-sync/v1/sync"
            try check(vm.cloudSyncEndpointValidationError == nil)
        }

        // 4. UpdaterService reverse-proxy subpath resolution must preserve subpath prefix on mirrorPath downloads.
        let rootUpdateURL = URL(string: "https://sync.example.com/v1/update")!
        try check(
            UpdaterService.resolvedMirrorDownloadURL(fromUpdateURL: rootUpdateURL, mirrorPath: "/v1/update/download/macos.zip")?.absoluteString
                == "https://sync.example.com/v1/update/download/macos.zip"
        )
        let subpathUpdateURL = URL(string: "https://sync.example.com/promptpanel-sync/v1/update?force=1")!
        try check(
            UpdaterService.resolvedMirrorDownloadURL(fromUpdateURL: subpathUpdateURL, mirrorPath: "/v1/update/download/macos.zip")?.absoluteString
                == "https://sync.example.com/promptpanel-sync/v1/update/download/macos.zip",
            "Mirror download URL must preserve reverse-proxy subpath prefix"
        )
    }
}
