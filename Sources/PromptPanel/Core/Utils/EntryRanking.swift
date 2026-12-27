import Foundation
import GRDB

/// The quick panel uses the repository order as its shortcut order.
/// Each 90 days without use halves an entry's effective use count.
/// SQLite calls this Swift implementation even when built without math extensions.
enum EntryRanking {
    /// Days without use after which an entry counts for half as much.
    ///
    /// 90 days is tuned against a real library: it lets "19 uses, three months ago" stay
    /// ahead of "6 uses, today" — frequency still leads — while "500 uses, two years ago"
    /// finally drops below a prompt used a handful of times this week. Shorter half-lives
    /// (30 days) let a single recent use outrank months of accumulated usage, which is the
    /// complaint this replaced.
    static let halfLifeDays: Double = 90

    /// Score for an entry that has never been used. Zero, so it sorts below everything with
    /// any history and falls through to the `updated_at` tiebreaker.
    static let neverUsedScore: Double = 0

    /// Name of the SQL function that exposes `score` to `ORDER BY`.
    static let sqlFunctionName = "pp_frecency"

    static func score(useCount: Int, lastUsedAt: Date?, now: Date) -> Double {
        score(useCount: useCount, lastUsedAt: lastUsedAt, nowTimestamp: now.timeIntervalSince1970)
    }

    static func score(useCount: Int, lastUsedAt: Date?, nowTimestamp: TimeInterval) -> Double {
        guard useCount > 0, let lastUsedAt else {
            return neverUsedScore
        }
        // Future timestamps and clock drift must never amplify an entry’s use count.
        let ageDays = max((nowTimestamp - lastUsedAt.timeIntervalSince1970) / 86_400, 0)
        return Double(useCount) * pow(2, -ageDays / halfLifeDays)
    }

    /// `score` as a SQLite scalar function: `pp_frecency(use_count, last_used_at, now)`.
    ///
    /// `now` may be bound as an epoch `Double` (O(1) fast path, avoiding per-row ISO-8601
    /// string parsing) or a `Date`. Rows with `use_count <= 0` or `NULL last_used_at`
    /// short-circuit before parsing `last_used_at`.
    static let databaseFunction = DatabaseFunction(
        sqlFunctionName,
        argumentCount: 3,
        pure: true
    ) { values in
        let useCount = Int.fromDatabaseValue(values[0]) ?? 0
        guard useCount > 0, !values[1].isNull else {
            return neverUsedScore
        }
        guard let lastUsedAt = Date.fromDatabaseValue(values[1]) else {
            return neverUsedScore
        }
        if let nowTimestamp = Double.fromDatabaseValue(values[2]) {
            return score(useCount: useCount, lastUsedAt: lastUsedAt, nowTimestamp: nowTimestamp)
        }
        guard let now = Date.fromDatabaseValue(values[2]) else {
            return neverUsedScore
        }
        return score(useCount: useCount, lastUsedAt: lastUsedAt, now: now)
    }

    /// Append a single timestamp after the scope and search arguments.
    /// Manual sort_order is retained only for import/export compatibility.
    static func sqlOrderByClause(includeProjectPriority: Bool) -> String {
        let projectPriority = includeProjectPriority ? "\n    project_priority ASC," : ""
        return """
            ORDER BY
                entries.is_completed ASC,
                entries.is_pinned DESC,
                \(sqlFunctionName)(entries.use_count, entries.last_used_at, ?) DESC,
                entries.last_used_at DESC,
                entries.use_count DESC,\(projectPriority)
                entries.updated_at DESC,
                entries.id ASC
            """
    }
}
