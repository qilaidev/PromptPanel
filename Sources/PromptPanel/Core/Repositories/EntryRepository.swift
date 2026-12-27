import Foundation
import GRDB

/// Data access layer for entries and their historical version snapshots.
final class EntryRepository: @unchecked Sendable {

    enum EditableFieldsUpdateResult: Equatable {
        case updated(Entry)
        case deletedOrMissing
    }

    /// 单调递增的更新时间：始终严格大于上一次的值。
    /// 同步按 `updatedAt` 决定胜负，如果本机时钟比另一台设备慢，直接写 `Date()` 会让刚做的修改输给旧数据。
    static func nextUpdatedAt(after previous: Date?, now: Date = Date()) -> Date {
        guard let previous else { return now }
        return max(now, previous.addingTimeInterval(0.001))
    }

    /// 与 `nextUpdatedAt` 等价的 SQL 片段，供批量 UPDATE 使用；需要依次绑定两次当前时间。
    static let nextUpdatedAtSQL = """
        CASE WHEN updated_at >= ?
             THEN COALESCE(strftime('%Y-%m-%d %H:%M:%f', updated_at, '+0.001 seconds'), updated_at)
             ELSE ? END
        """

    private static let basicHan: ClosedRange<UInt32> = 0x4E00...0x9FFF
    private static let punctuation = CharacterSet.punctuationCharacters
    private static let canPrefilterHan: Bool = {
        let locale = Locale.current
        return locale.collation.identifier == "standard"
            && ["zh", "en", "ja"].contains(locale.language.languageCode?.identifier ?? "")
    }()

    static let icontainsDatabaseFunction = DatabaseFunction("pp_icontains", argumentCount: 2, pure: true) { dbValues in
        guard let haystack = String.fromDatabaseValue(dbValues[0]),
              let needle = String.fromDatabaseValue(dbValues[1]) else {
            return false
        }
        guard !needle.isEmpty else { return true }
        // Reject obvious misses before invoking the locale-aware search on a
        // long body. A compatibility ideograph, combining mark or other script
        // can match a different scalar, so always let Foundation decide there.
        if canPrefilterHan, let required = needle.unicodeScalars.last, basicHan.contains(required.value) {
            let possible = haystack.unicodeScalars.contains { scalar in
                if scalar == required { return true }
                if scalar.isASCII || basicHan.contains(scalar.value) { return false }
                return !punctuation.contains(scalar)
            }
            if !possible { return false }
        }
        return haystack.localizedStandardContains(needle)
    }

    private let dbQueue: DatabaseQueue

    init(dbQueue: DatabaseQueue) {
        self.dbQueue = dbQueue
    }

    // MARK: - Read

    /// Fetch entries for a given project, respecting PRD sort order.
    func fetchByProject(_ projectId: String) throws -> [Entry] {
        try fetchByProjects([projectId])
    }

    func fetchByProjects(_ projectIds: [String], limit: Int? = nil) throws -> [Entry] {
        try search(query: "", projectIds: projectIds, limit: limit)
    }

    func fetchAll(excludeArchivedProjects: Bool = true, limit: Int? = nil) throws -> [Entry] {
        try searchAll(query: "", excludeArchivedProjects: excludeArchivedProjects, limit: limit)
    }

    func fetchMixed(currentProjectId: String, defaultProjectId: String, limit: Int? = nil) throws -> [Entry] {
        try search(query: "", currentProjectId: currentProjectId, defaultProjectId: defaultProjectId, limit: limit)
    }

    func search(
        query: String,
        currentProjectId: String,
        defaultProjectId: String,
        tag: String? = nil,
        limit: Int? = nil
    ) throws -> [Entry] {
        try search(
            query: query,
            projectIds: [currentProjectId, defaultProjectId],
            currentProjectId: currentProjectId,
            tag: tag,
            limit: limit
        )
    }

    func searchAll(
        query: String,
        tag: String? = nil,
        excludeArchivedProjects: Bool = true,
        limit: Int? = nil
    ) throws -> [Entry] {
        try rankedEntries(query: query, projectIds: nil, currentProjectId: nil, tag: tag,
                          excludeArchivedProjects: excludeArchivedProjects, limit: limit)
    }

    func search(
        query: String,
        projectIds: [String],
        currentProjectId: String? = nil,
        tag: String? = nil,
        excludeArchivedProjects: Bool = false,
        limit: Int? = nil
    ) throws -> [Entry] {
        guard !projectIds.isEmpty else { return [] }
        return try rankedEntries(query: query, projectIds: projectIds.uniqued(), currentProjectId: currentProjectId,
                                 tag: tag, excludeArchivedProjects: excludeArchivedProjects, limit: limit)
    }

    /// All scopes use the same search and ranking rules. The tag index has one
    /// row per (entry, normalized tag), so the join cannot duplicate results.
    private func rankedEntries(
        query: String,
        projectIds: [String]?,
        currentProjectId: String?,
        tag: String?,
        excludeArchivedProjects: Bool,
        limit: Int?
    ) throws -> [Entry] {
        // GRDB binds strings as NUL-terminated text. A pasted NUL must not turn a
        // literal search or exact tag into a match for just the preceding prefix.
        guard !query.utf8.contains(0), tag?.utf8.contains(0) != true else { return [] }
        var sql = "SELECT entries.*"
        var arguments = StatementArguments()
        if let currentProjectId {
            sql += ", CASE WHEN entries.project_id = ? THEN 0 ELSE 1 END AS project_priority"
            arguments += [currentProjectId]
        }
        sql += "\nFROM entries"
        if let tag = tag?.trimmingCharacters(in: .whitespacesAndNewlines), !tag.isEmpty {
            // A correlated EXISTS lets SQLite run pp_icontains on every body first.
            sql += "\nJOIN entry_tags AS selected_tag ON selected_tag.entry_id = entries.id AND selected_tag.tag_lower = ?"
            arguments += [tag.lowercased()]
        }
        sql += "\nWHERE entries.deleted_at IS NULL"
        if let projectIds {
            let placeholders = projectIds.map { _ in "?" }.joined(separator: ", ")
            sql += "\n  AND entries.project_id IN (\(placeholders))"
            arguments += StatementArguments(projectIds)
        }
        if excludeArchivedProjects {
            sql += "\n  AND entries.project_id IN (SELECT id FROM projects WHERE deleted_at IS NULL AND is_archived = 0)"
        }
        let tokens = query.split(whereSeparator: \.isWhitespace).map(String.init).uniqued()
        if !tokens.isEmpty {
            let predicate = try Self.makeSearchPredicate(tokens)
            sql += "\n  AND (\(predicate.sql))"
            arguments += predicate.arguments
        }
        sql += "\n" + EntryRanking.sqlOrderByClause(includeProjectPriority: currentProjectId != nil)
        arguments += [Date().timeIntervalSince1970]
        if let limit, limit > 0 {
            sql += "\nLIMIT ?"
            arguments += [limit]
        }
        return try dbQueue.read { db in
            try Entry.fetchAll(db, sql: sql, arguments: arguments)
        }
    }

    private static func makeSearchPredicate(_ tokens: [String]) throws -> (sql: String, arguments: StatementArguments) {
        var indexed: [String] = []
        var substrings: [String] = []
        for token in tokens {
            // Search actual tag values for characters escaped in stored JSON.
            let needsLiteral = token.unicodeScalars.contains { $0 == "\"" || $0 == "\\" }
            if token.unicodeScalars.count >= 3 && !needsLiteral {
                indexed.append("\"\(token)\"")
            } else {
                substrings.append(token)
            }
        }

        var clauses: [String] = []
        var arguments = StatementArguments()
        if !indexed.isEmpty {
            clauses.append("entries.rowid IN (SELECT rowid FROM entries_fts WHERE entries_fts MATCH ?)")
            arguments += [indexed.joined(separator: " ")]
        }
        if let first = substrings.first {
            // Keep the common single-term path direct. A pasted list must not
            // expand into an unbounded SQL expression or exceed the bind limit.
            let single = substrings.count == 1
            let term = single ? "?" : "term.value"
            let matches = """
                (pp_icontains(entries.title, \(term)) OR pp_icontains(entries.content, \(term)) OR EXISTS (
                    SELECT 1 FROM entry_tags AS t WHERE t.entry_id = entries.id AND pp_icontains(t.tag_lower, \(term))
                ))
                """
            if single {
                clauses.append(matches)
                arguments += [first, first, first]
            } else {
                clauses.append("NOT EXISTS (SELECT 1 FROM json_each(?) AS term WHERE NOT \(matches))")
                arguments += [String(decoding: try JSONEncoder().encode(substrings), as: UTF8.self)]
            }
        }
        return (clauses.joined(separator: " AND "), arguments)
    }

    /// Fetch a single entry by ID.
    func fetchById(_ id: String) throws -> Entry? {
        try dbQueue.read { db in
            try Entry
                .filter(Entry.Columns.id == id && Entry.Columns.deletedAt == nil)
                .fetchOne(db)
        }
    }

    /// Total active entry count per project.
    func entryCountByProject(excludeArchivedProjects: Bool = false) throws -> [String: Int] {
        try dbQueue.read { db in
            let archiveClause = excludeArchivedProjects
                ? " AND project_id IN (SELECT id FROM projects WHERE deleted_at IS NULL AND is_archived = 0)"
                : ""
            let rows = try Row.fetchAll(
                db,
                sql: "SELECT project_id, COUNT(*) AS count FROM entries WHERE deleted_at IS NULL\(archiveClause) GROUP BY project_id"
            )
            var result: [String: Int] = [:]
            for row in rows {
                let projectId: String = row["project_id"]
                let count: Int = row["count"]
                result[projectId] = count
            }
            return result
        }
    }

    // MARK: - Version History Read & Restore

    /// Fetch all historical versions of an entry, ordered from newest (`version_number DESC`) to oldest.
    func fetchVersions(forEntryId entryId: String) throws -> [EntryVersion] {
        try dbQueue.read { db in
            try EntryVersion
                .filter(EntryVersion.Columns.entryId == entryId)
                .order(EntryVersion.Columns.versionNumber.desc)
                .fetchAll(db)
        }
    }

    /// Autosave can advance the live text between snapshots. Keep it recoverable
    /// in the same transaction that replaces it, without duplicating a saved version.
    private static func preserveUnrecordedText(_ entry: Entry, note: String, in db: Database) throws {
        let matching = EntryVersion.filter(EntryVersion.Columns.entryId == entry.id
            && EntryVersion.Columns.title == entry.title
            && EntryVersion.Columns.content == entry.content)
        guard try matching.isEmpty(db) else { return }
        let last = try Int.fetchOne(db, sql: "SELECT MAX(version_number) FROM entry_versions WHERE entry_id = ?",
                                    arguments: [entry.id]) ?? 0
        try EntryVersion(entryId: entry.id, versionNumber: last + 1, title: entry.title, content: entry.content,
                         changeNote: note, createdAt: entry.updatedAt).insert(db)
    }

    /// Restore only a version belonging to the selected entry.
    @discardableResult
    func restoreVersion(versionId: String, forEntryId entryId: String) throws -> Entry {
        try dbQueue.write { db in
            guard let targetVersion = try EntryVersion.fetchOne(db, key: versionId),
                  targetVersion.entryId == entryId else {
                throw RepositoryError.notFound("EntryVersion \(versionId)")
            }
            guard var entry = try Entry.fetchOne(db, key: targetVersion.entryId), entry.deletedAt == nil else {
                throw RepositoryError.notFound("Entry \(targetVersion.entryId)")
            }

            try Self.preserveUnrecordedText(entry, note: "恢复前自动留存", in: db)
            let now = Self.nextUpdatedAt(after: entry.updatedAt)
            entry.title = targetVersion.title
            entry.content = targetVersion.content
            entry.updatedAt = now
            try entry.update(db)

            let currentMaxVersion = try Int.fetchOne(
                db,
                sql: "SELECT MAX(version_number) FROM entry_versions WHERE entry_id = ?",
                arguments: [entry.id]
            ) ?? 1
            let restoredSnapshot = EntryVersion(
                entryId: entry.id,
                versionNumber: currentMaxVersion + 1,
                title: entry.title,
                content: entry.content,
                changeNote: "恢复自 v\(targetVersion.versionNumber)",
                createdAt: now
            )
            try restoredSnapshot.insert(db)
            try Self.incrementLocalMutationSeq(in: db, now: now)
            return entry
        }
    }

    // MARK: - Write

    /// Create a new entry and record its initial v1 version snapshot.
    func create(_ entry: Entry, changeNote: String = "初始版本") throws {
        try dbQueue.write { db in
            var entryToSave = entry
            entryToSave.deletedAt = nil
            entryToSave.tags = Entry.normalizeTags(entry.tags)
            try entryToSave.save(db)
            try Self.syncTagsIndex(entryId: entryToSave.id, tags: entryToSave.tags, in: db)
            let existingMaxVersion = try Int.fetchOne(
                db,
                sql: "SELECT COALESCE(MAX(version_number), 0) FROM entry_versions WHERE entry_id = ?",
                arguments: [entryToSave.id]
            ) ?? 0
            let initialVersion = EntryVersion(
                entryId: entryToSave.id,
                versionNumber: existingMaxVersion + 1,
                title: entryToSave.title,
                content: entryToSave.content,
                changeNote: changeNote,
                createdAt: entryToSave.createdAt
            )
            try initialVersion.insert(db)
            try Self.incrementLocalMutationSeq(in: db, now: entryToSave.updatedAt)
        }
        PPLogger.entry.debug("Entry created: \(entry.id)")
    }

    /// Update an existing entry. Automatically records a new `EntryVersion` if `recordVersion` is true and title or content changed.
    func update(_ entry: Entry, changeNote: String? = nil, recordVersion: Bool = true) throws {
        var updated = entry
        updated.tags = Entry.normalizeTags(entry.tags)
        try dbQueue.write { db in
            let previous = try Entry.fetchOne(db, key: entry.id)
            let now = Self.nextUpdatedAt(after: previous?.updatedAt)
            updated.updatedAt = now
            try updated.update(db)
            try Self.syncTagsIndex(entryId: updated.id, tags: updated.tags, in: db)
            try Self.incrementLocalMutationSeq(in: db, now: now)

            guard recordVersion else { return }

            let contentChanged = previous.map { $0.title != updated.title || $0.content != updated.content } ?? true
            if contentChanged {
                let existingMaxVersion = try Int.fetchOne(
                    db,
                    sql: "SELECT MAX(version_number) FROM entry_versions WHERE entry_id = ?",
                    arguments: [updated.id]
                )
                if existingMaxVersion == nil, let previous {
                    // Backfill v1 for an entry that pre-dated version tracking
                    let baseline = EntryVersion(
                        entryId: previous.id,
                        versionNumber: 1,
                        title: previous.title,
                        content: previous.content,
                        changeNote: "初始版本",
                        createdAt: previous.createdAt
                    )
                    try baseline.insert(db)
                }
                let nextVersionNumber = ((existingMaxVersion ?? (previous != nil ? 1 : 0)) + 1)
                let snapshot = EntryVersion(
                    entryId: updated.id,
                    versionNumber: nextVersionNumber,
                    title: updated.title,
                    content: updated.content,
                    changeNote: changeNote ?? "编辑保存",
                    createdAt: now
                )
                try snapshot.insert(db)
            }
        }
        PPLogger.entry.debug("Entry updated: \(entry.id)")
    }

    /// Atomically update only user-editable fields on the latest persisted row,
    /// preserving execution stats (`useCount`, `lastUsedAt`), `sortOrder`, `createdAt`, `deletedAt`, and `sourceEntryId`.
    /// `isCompleted == nil` 表示保持数据库中的现值。
    /// 传入 `expectedUpdatedAt`（打开编辑时看到的版本）后，如果期间该词条已被别处改过，
    /// 会先把那份内容存进历史版本再覆盖，保证任何一方的文字都找得回来。
    /// Returns `.deletedOrMissing` if the row no longer exists or was soft-deleted (locally or via sync).
    func updateEditableFields(
        id: String,
        title: String,
        content: String,
        type: String,
        projectId: String,
        tags: [String],
        isPinned: Bool,
        isCompleted: Bool? = nil,
        changeNote: String? = nil,
        recordVersion: Bool = true,
        expectedUpdatedAt: Date? = nil
    ) throws -> EditableFieldsUpdateResult {
        try dbQueue.write { db in
            guard let previous = try Entry.fetchOne(db, key: id), previous.deletedAt == nil else {
                return .deletedOrMissing
            }
            if projectId != previous.projectId {
                guard let targetProject = try Project.fetchOne(db, key: projectId),
                      targetProject.deletedAt == nil else {
                    throw RepositoryError.notFound("Project \(projectId)")
                }
            }

            let now = Self.nextUpdatedAt(after: previous.updatedAt)
            var updated = previous
            updated.title = title
            updated.content = content
            updated.type = Constants.EntryType.resolve(type).rawValue
            updated.projectId = projectId
            updated.tags = Entry.normalizeTags(tags)
            updated.isPinned = isPinned
            updated.isCompleted = isCompleted ?? previous.isCompleted
            updated.updatedAt = now

            try updated.update(db)
            try Self.syncTagsIndex(entryId: updated.id, tags: updated.tags, in: db)
            try Self.incrementLocalMutationSeq(in: db, now: now)

            if let expectedUpdatedAt,
               previous.updatedAt.timeIntervalSince(expectedUpdatedAt) > 0.0005,
               previous.title != updated.title || previous.content != updated.content {
                try Self.preserveUnrecordedText(previous, note: "并发修改自动留存", in: db)
            }

            if recordVersion && (previous.title != updated.title || previous.content != updated.content) {
                let existingMaxVersion = try Int.fetchOne(
                    db,
                    sql: "SELECT MAX(version_number) FROM entry_versions WHERE entry_id = ?",
                    arguments: [updated.id]
                )
                if existingMaxVersion == nil {
                    let baseline = EntryVersion(
                        entryId: previous.id,
                        versionNumber: 1,
                        title: previous.title,
                        content: previous.content,
                        changeNote: "初始版本",
                        createdAt: previous.createdAt
                    )
                    try baseline.insert(db)
                }
                let nextVersionNumber = (existingMaxVersion ?? 1) + 1
                let snapshot = EntryVersion(
                    entryId: updated.id,
                    versionNumber: nextVersionNumber,
                    title: updated.title,
                    content: updated.content,
                    changeNote: changeNote ?? "编辑保存",
                    createdAt: now
                )
                try snapshot.insert(db)
            }

            return .updated(updated)
        }
    }

    /// Clone an existing entry (e.g. from a reusable Category) into a target Project as an independent copy.
    @discardableResult
    func cloneEntry(
        id: String,
        toProjectId targetProjectId: String,
        titleOverride: String? = nil
    ) throws -> Entry {
        try dbQueue.write { db in
            guard let source = try Entry.fetchOne(db, key: id), source.deletedAt == nil else {
                throw RepositoryError.notFound("Entry \(id)")
            }
            guard let targetProject = try Project.fetchOne(db, key: targetProjectId), targetProject.deletedAt == nil else {
                throw RepositoryError.notFound("Project \(targetProjectId)")
            }

            let now = Date()
            let cloned = Entry(
                projectId: targetProject.id,
                title: titleOverride ?? source.title,
                content: source.content,
                type: source.type,
                isPinned: false,
                isCompleted: false,
                sortOrder: 0,
                useCount: 0,
                lastUsedAt: nil,
                createdAt: now,
                updatedAt: now,
                sourceEntryId: source.id,
                tags: source.tags
            )
            try cloned.insert(db)
            try Self.syncTagsIndex(entryId: cloned.id, tags: cloned.tags, in: db)

            let initialVersion = EntryVersion(
                entryId: cloned.id,
                versionNumber: 1,
                title: cloned.title,
                content: cloned.content,
                changeNote: "克隆自「\(source.title)」",
                createdAt: now
            )
            try initialVersion.insert(db)
            try Self.incrementLocalMutationSeq(in: db, now: now)
            return cloned
        }
    }

    /// Toggle or set completion state for a Todo / Scratchpad entry.
    func setCompleted(id: String, isCompleted: Bool) throws {
        try updateColumn("is_completed", value: isCompleted, id: id)
    }

    /// 只改置顶列。调用方手里的 `Entry` 可能已过期，整行写回会覆盖别处刚保存的正文。
    func setPinned(id: String, isPinned: Bool) throws {
        try updateColumn("is_pinned", value: isPinned, id: id)
    }

    /// 只改类型列，理由同 `setPinned`。
    func setType(id: String, type: String) throws {
        try updateColumn("type", value: Constants.EntryType.resolve(type).rawValue, id: id)
    }

    /// `column` 只接受本文件内的字面量，不得传入外部输入。
    private func updateColumn(_ column: String, value: some DatabaseValueConvertible, id: String) throws {
        try dbQueue.write { db in
            let now = Date()
            try db.execute(
                sql: """
                    UPDATE entries
                    SET \(column) = ?,
                        updated_at = \(Self.nextUpdatedAtSQL)
                    WHERE id = ? AND deleted_at IS NULL
                    """,
                arguments: [value, now, now, id]
            )
            try Self.requireChangedRow(in: db, entity: "Entry \(id)")
            try Self.incrementLocalMutationSeq(in: db, now: now)
        }
        PPLogger.entry.debug("Entry \(id) updated column \(column)")
    }

    /// 软删除指定的已完成词条，返回实际删除的数量。
    /// 调用方传入界面上确实展示给用户的 id；这里再次核对完成状态，避免确认期间被改回未完成的词条遭误删。
    @discardableResult
    func deleteCompleted(ids: [String]) throws -> Int {
        let uniqueIds = ids.uniqued()
        guard !uniqueIds.isEmpty else { return 0 }
        let deletedCount = try dbQueue.write { db -> Int in
            let now = Date()
            var count = 0
            // SQLite 单条语句的绑定参数有上限，分批执行。
            for start in stride(from: 0, to: uniqueIds.count, by: 500) {
                let batch = Array(uniqueIds[start..<min(start + 500, uniqueIds.count)])
                let placeholders = batch.map { _ in "?" }.joined(separator: ", ")
                try db.execute(
                    sql: """
                        UPDATE entries
                        SET deleted_at = ?,
                            updated_at = \(Self.nextUpdatedAtSQL)
                        WHERE deleted_at IS NULL
                          AND is_completed = 1
                          AND id IN (\(placeholders))
                        """,
                    arguments: [now, now, now] + StatementArguments(batch)
                )
                count += db.changesCount
            }
            if count > 0 {
                try Self.recordUserDeletes(count: count, in: db, now: now)
                try Self.incrementLocalMutationSeq(in: db, now: now)
            }
            return count
        }
        PPLogger.entry.debug("Soft-deleted \(deletedCount) completed entries")
        return deletedCount
    }

    /// Batch-move multiple entries to a target project in a single atomic transaction.
    @discardableResult
    func moveEntries(ids: [String], toProjectId targetProjectId: String) throws -> Int {
        let uniqueIds = ids.uniqued()
        guard !uniqueIds.isEmpty else { return 0 }
        let movedCount = try dbQueue.write { db -> Int in
            guard let targetProject = try Project.fetchOne(db, key: targetProjectId),
                  targetProject.deletedAt == nil else {
                throw RepositoryError.notFound("Project \(targetProjectId)")
            }
            let now = Date()
            let placeholders = uniqueIds.map { _ in "?" }.joined(separator: ", ")
            var arguments: StatementArguments = [targetProject.id, now, now, targetProject.id]
            arguments += StatementArguments(uniqueIds)
            try db.execute(
                sql: """
                    UPDATE entries
                    SET project_id = ?,
                        updated_at = \(Self.nextUpdatedAtSQL)
                    WHERE deleted_at IS NULL
                      AND project_id != ?
                      AND id IN (\(placeholders))
                    """,
                arguments: arguments
            )
            let count = db.changesCount
            if count > 0 {
                try Self.incrementLocalMutationSeq(in: db, now: now)
            }
            return count
        }
        PPLogger.entry.debug("Batch-moved \(movedCount) entries to project: \(targetProjectId)")
        return movedCount
    }

    /// Soft-delete an entry by ID so cloud sync propagates a tombstone instead of resurrecting it.
    func delete(id: String) throws {
        try dbQueue.write { db in
            guard var entry = try Entry.fetchOne(db, key: id), entry.deletedAt == nil else {
                throw RepositoryError.notFound("Entry \(id)")
            }
            let now = Self.nextUpdatedAt(after: entry.updatedAt)
            entry.deletedAt = now
            entry.updatedAt = now
            try entry.update(db)
            try Self.recordUserDeletes(count: 1, in: db, now: now)
            try Self.incrementLocalMutationSeq(in: db, now: now)
        }
        PPLogger.entry.debug("Entry soft-deleted: \(id)")
    }

    /// Record an execution: increment use_count and set last_used_at without bumping updated_at,
    /// so routine usage/pasting never overwrites newer remote content edits during LWW cloud sync.
    func recordExecution(id: String) throws {
        try dbQueue.write { db in
            let now = Date()
            try db.execute(
                sql: """
                    UPDATE entries
                    SET use_count = use_count + 1,
                        last_used_at = ?
                    WHERE id = ? AND deleted_at IS NULL
                    """,
                arguments: [now, id]
            )
            try Self.requireChangedRow(in: db, entity: "Entry \(id)")
            try Self.markUsageDirty(in: db, now: now)
        }
        PPLogger.entry.debug("Execution recorded for entry: \(id)")
    }

    static func syncTagsIndex(entryId: String, tags: [String], in db: Database) throws {
        try db.execute(sql: "DELETE FROM entry_tags WHERE entry_id = ?", arguments: [entryId])
        var seen = Set<String>()
        for raw in tags {
            let lower = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            guard !lower.isEmpty, seen.insert(lower).inserted else { continue }
            try db.execute(
                sql: "INSERT OR IGNORE INTO entry_tags (entry_id, tag_lower) VALUES (?, ?)",
                arguments: [entryId, lower]
            )
        }
    }

    static func incrementLocalMutationSeq(in db: Database, now: Date = Date()) throws {
        let currentRaw = try String.fetchOne(
            db,
            sql: "SELECT value FROM sync_metadata WHERE key = 'local_mutation_seq'"
        )
        let current = currentRaw.flatMap(Int.init) ?? 0
        try db.execute(
            sql: "INSERT OR REPLACE INTO sync_metadata (key, value, updated_at) VALUES ('local_mutation_seq', ?, ?)",
            arguments: [String(current + 1), now]
        )
    }

    /// `usage_dirty` 存的是递增计数而不是布尔值：同步只在计数与发送前一致时才清零，
    /// 这样请求途中发生的使用记录不会被误清。`0` 或缺失表示没有待同步的使用数据。
    static func markUsageDirty(in db: Database, now: Date = Date()) throws {
        let current = try String.fetchOne(
            db,
            sql: "SELECT value FROM sync_metadata WHERE key = 'usage_dirty'"
        ).flatMap(Int.init) ?? 0
        try db.execute(
            sql: "INSERT OR REPLACE INTO sync_metadata (key, value, updated_at) VALUES ('usage_dirty', ?, ?)",
            arguments: [String(current + 1), now]
        )
    }

    private static func recordUserDeletes(count: Int, in db: Database, now: Date = Date()) throws {
        guard count > 0 else { return }
        let currentRaw = try String.fetchOne(
            db,
            sql: "SELECT value FROM sync_metadata WHERE key = 'pending_user_delete_count'"
        )
        let current = currentRaw.flatMap(Int.init) ?? 0
        let nextCount = current + count
        try db.execute(
            sql: "INSERT OR REPLACE INTO sync_metadata (key, value, updated_at) VALUES ('pending_user_delete_count', ?, ?)",
            arguments: [String(nextCount), now]
        )
        if count >= 3 || nextCount >= 3 {
            try db.execute(
                sql: "INSERT OR REPLACE INTO sync_metadata (key, value, updated_at) VALUES ('pending_allow_mass_delete', '1', ?)",
                arguments: [now]
            )
        }
    }

    private static func requireChangedRow(in db: Database, entity: String) throws {
        guard db.changesCount > 0 else {
            throw RepositoryError.notFound(entity)
        }
    }
}

private extension Array where Element: Hashable {
    func uniqued() -> [Element] {
        var seen = Set<Element>()
        return filter { seen.insert($0).inserted }
    }
}
