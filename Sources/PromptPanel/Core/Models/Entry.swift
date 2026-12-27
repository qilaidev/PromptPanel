import Foundation
import GRDB
import os

/// Only visible rows need a preview. Copies share the memoized line until a
/// write replaces the text, including when a background task still holds a copy.
@propertyWrapper
struct EntryText: Encodable, Equatable, Sendable {
    private var preview = OSAllocatedUnfairLock<String?>(initialState: nil)
    var wrappedValue: String {
        didSet { preview = OSAllocatedUnfairLock(initialState: nil) }
    }

    init(wrappedValue: String) { self.wrappedValue = wrappedValue }

    var previewLine: String {
        preview.withLock { cached in
            if let cached { return cached }
            let line = Entry.makePreviewLine(from: wrappedValue)
            cached = line
            return line
        }
    }

    static func == (lhs: Self, rhs: Self) -> Bool { lhs.wrappedValue == rhs.wrappedValue }

    func encode(to encoder: Encoder) throws {
        try wrappedValue.encode(to: encoder)
    }
}

/// Represents an entry (prompt, snippet, todo, or scratchpad note) that can be quickly executed via the panel.
struct Entry: Identifiable, Codable, Equatable {
    var id: String
    var projectId: String
    var title: String
    @EntryText var content: String
    var type: String
    var isPinned: Bool
    var isCompleted: Bool
    var sortOrder: Int
    var useCount: Int
    var lastUsedAt: Date?
    var createdAt: Date
    var updatedAt: Date
    var deletedAt: Date?
    var sourceEntryId: String?
    /// Free-form short labels. Stored as JSON array of strings in the `tags` column.
    var tags: [String]
    var previewLine: String { _content.previewLine }

    init(
        id: String = UUID().uuidString,
        projectId: String,
        title: String,
        content: String,
        type: String = Constants.EntryType.prompt.rawValue,
        isPinned: Bool = false,
        isCompleted: Bool = false,
        sortOrder: Int = 0,
        useCount: Int = 0,
        lastUsedAt: Date? = nil,
        createdAt: Date = Date(),
        updatedAt: Date = Date(),
        deletedAt: Date? = nil,
        sourceEntryId: String? = nil,
        tags: [String] = []
    ) {
        self.id = id
        self.projectId = projectId
        self.title = title
        self.content = content
        self.type = type
        self.isPinned = isPinned
        self.isCompleted = isCompleted
        self.sortOrder = sortOrder
        self.useCount = useCount
        self.lastUsedAt = lastUsedAt
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.deletedAt = deletedAt
        self.sourceEntryId = sourceEntryId
        self.tags = Entry.normalizeTags(tags)
    }

    enum CodingKeys: String, CodingKey {
        case id
        case projectId = "project_id"
        case title
        case content
        case type
        case isPinned = "is_pinned"
        case isCompleted = "is_completed"
        case sortOrder = "sort_order"
        case useCount = "use_count"
        case lastUsedAt = "last_used_at"
        case createdAt = "created_at"
        case updatedAt = "updated_at"
        case deletedAt = "deleted_at"
        case sourceEntryId = "source_entry_id"
        case tags
    }

    private enum CamelCodingKeys: String, CodingKey {
        case projectId
        case isPinned
        case isCompleted
        case sortOrder
        case useCount
        case lastUsedAt
        case createdAt
        case updatedAt
        case deletedAt
        case sourceEntryId
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let camelContainer = try decoder.container(keyedBy: CamelCodingKeys.self)
        self.id = try container.decode(String.self, forKey: .id)

        let snakeUpdatedAt = try? container.decodeIfPresent(Date.self, forKey: .updatedAt)
        let camelUpdatedAt = try? camelContainer.decodeIfPresent(Date.self, forKey: .updatedAt)
        let preferCamel: Bool = {
            if let s = snakeUpdatedAt, let c = camelUpdatedAt {
                return c > s
            }
            return camelUpdatedAt != nil && snakeUpdatedAt == nil
        }()

        func resolveRequiredString(_ snakeKey: CodingKeys, _ camelKey: CamelCodingKeys) throws -> String {
            if preferCamel {
                if let val = try? camelContainer.decodeIfPresent(String.self, forKey: camelKey) {
                    return val
                }
                return try container.decode(String.self, forKey: snakeKey)
            } else {
                if let val = try? container.decodeIfPresent(String.self, forKey: snakeKey) {
                    return val
                }
                return try camelContainer.decode(String.self, forKey: camelKey)
            }
        }

        func resolveBool(_ snakeKey: CodingKeys, _ camelKey: CamelCodingKeys, default fallback: Bool = false) -> Bool {
            if preferCamel {
                return (try? camelContainer.decodeIfPresent(Bool.self, forKey: camelKey))
                    ?? (try? container.decodeIfPresent(Bool.self, forKey: snakeKey))
                    ?? fallback
            } else {
                return (try? container.decodeIfPresent(Bool.self, forKey: snakeKey))
                    ?? (try? camelContainer.decodeIfPresent(Bool.self, forKey: camelKey))
                    ?? fallback
            }
        }

        func resolveInt(_ snakeKey: CodingKeys, _ camelKey: CamelCodingKeys, default fallback: Int = 0) -> Int {
            if preferCamel {
                return (try? camelContainer.decodeIfPresent(Int.self, forKey: camelKey))
                    ?? (try? container.decodeIfPresent(Int.self, forKey: snakeKey))
                    ?? fallback
            } else {
                return (try? container.decodeIfPresent(Int.self, forKey: snakeKey))
                    ?? (try? camelContainer.decodeIfPresent(Int.self, forKey: camelKey))
                    ?? fallback
            }
        }

        func resolveOptionalDate(_ snakeKey: CodingKeys, _ camelKey: CamelCodingKeys) -> Date? {
            if preferCamel {
                if camelContainer.contains(camelKey) {
                    return try? camelContainer.decodeIfPresent(Date.self, forKey: camelKey)
                }
                return try? container.decodeIfPresent(Date.self, forKey: snakeKey)
            } else {
                if container.contains(snakeKey) {
                    return try? container.decodeIfPresent(Date.self, forKey: snakeKey)
                }
                return try? camelContainer.decodeIfPresent(Date.self, forKey: camelKey)
            }
        }

        func resolveOptionalString(_ snakeKey: CodingKeys, _ camelKey: CamelCodingKeys) -> String? {
            if preferCamel {
                if camelContainer.contains(camelKey) {
                    return try? camelContainer.decodeIfPresent(String.self, forKey: camelKey)
                }
                return try? container.decodeIfPresent(String.self, forKey: snakeKey)
            } else {
                if container.contains(snakeKey) {
                    return try? container.decodeIfPresent(String.self, forKey: snakeKey)
                }
                return try? camelContainer.decodeIfPresent(String.self, forKey: camelKey)
            }
        }

        self.projectId = try resolveRequiredString(.projectId, .projectId)
        self.title = try container.decode(String.self, forKey: .title)
        self.content = try container.decode(String.self, forKey: .content)
        self.type = (try? container.decodeIfPresent(String.self, forKey: .type)) ?? Constants.EntryType.prompt.rawValue
        self.isPinned = resolveBool(.isPinned, .isPinned, default: false)
        self.isCompleted = resolveBool(.isCompleted, .isCompleted, default: false)
        self.sortOrder = resolveInt(.sortOrder, .sortOrder, default: 0)
        let snakeUse = (try? container.decodeIfPresent(Int.self, forKey: .useCount)) ?? 0
        let camelUse = (try? camelContainer.decodeIfPresent(Int.self, forKey: .useCount)) ?? 0
        self.useCount = max(snakeUse, camelUse)
        let snakeLastUsed = try? container.decodeIfPresent(Date.self, forKey: .lastUsedAt)
        let camelLastUsed = try? camelContainer.decodeIfPresent(Date.self, forKey: .lastUsedAt)
        if let s = snakeLastUsed, let c = camelLastUsed {
            self.lastUsedAt = max(s, c)
        } else {
            self.lastUsedAt = camelLastUsed ?? snakeLastUsed
        }
        if let createdAt = try? container.decodeIfPresent(Date.self, forKey: .createdAt) {
            self.createdAt = createdAt
        } else {
            self.createdAt = try camelContainer.decode(Date.self, forKey: .createdAt)
        }
        if let s = snakeUpdatedAt, let c = camelUpdatedAt {
            self.updatedAt = max(s, c)
        } else if let s = snakeUpdatedAt {
            self.updatedAt = s
        } else {
            self.updatedAt = try camelContainer.decode(Date.self, forKey: .updatedAt)
        }
        self.deletedAt = resolveOptionalDate(.deletedAt, .deletedAt)
        self.sourceEntryId = resolveOptionalString(.sourceEntryId, .sourceEntryId)
        self.tags = Entry.normalizeTags((try? container.decode([String].self, forKey: .tags)) ?? [])
    }

    /// How much of `content` a one-line preview is allowed to look at.
    /// Well past what fits in a single truncated row at any panel width.
    static let previewScanLimit = 240

    /// Skip an already visible heading or a title generated from the first 36
    /// (Mac) / 28 (Android) characters. Leave ordinary word prefixes alone.
    var listSummary: String {
        // Both lists already use the first line in place of a missing title.
        guard !title.isEmpty else { return "" }
        let previewLine = self.previewLine
        guard !previewLine.isEmpty else { return "" }
        let heading = Self.makePreviewLine(from: title)
        guard !heading.isEmpty, previewLine.hasPrefix(heading) else { return previewLine }
        if previewLine == heading { return "" }
        let firstLine = content.prefix(Self.previewScanLimit)
            .drop(while: \.isWhitespace)
            .prefix(while: { !$0.isNewline })
        guard Self.makePreviewLine(from: String(firstLine)) == heading
            || [28, 36].contains(title.prefix(37).count) else { return previewLine }
        return String(previewLine.dropFirst(heading.count).drop(while: \.isWhitespace))
    }

    /// Only the first nonblank line is needed, even for a large paste.
    static func deriveTitle(from content: String, fallback: String = "未命名词条") -> String {
        guard let start = content.rangeOfCharacter(from: CharacterSet.whitespacesAndNewlines.inverted)?.lowerBound else {
            return String(fallback.prefix(36))
        }
        let end = content.rangeOfCharacter(from: .newlines, range: start..<content.endIndex)?.lowerBound
            ?? content.endIndex
        let firstLine = content[start..<end].trimmingCharacters(in: .whitespacesAndNewlines)
        return String(firstLine.prefix(36))
    }

    static func makePreviewLine(from content: String) -> String {
        var out = ""
        out.reserveCapacity(min(content.utf8.count, Entry.previewScanLimit))
        var pendingSpace = false
        for character in content.prefix(Entry.previewScanLimit) {
            if character.isWhitespace || character.isNewline {
                pendingSpace = !out.isEmpty
                continue
            }
            if pendingSpace {
                out.append(" ")
                pendingSpace = false
            }
            out.append(character)
        }
        return out
    }

    static func normalizeTags(_ tags: [String]) -> [String] {
        var seen = Set<String>()
        var out: [String] = []
        for raw in tags {
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            if seen.insert(trimmed.lowercased()).inserted {
                out.append(trimmed)
            }
        }
        return out
    }
}

// MARK: - GRDB Conformance (custom encoding so [String] <-> JSON in SQLite)

extension Entry: FetchableRecord, PersistableRecord {
    static let databaseTableName = "entries"

    enum Columns: String, ColumnExpression {
        case id
        case projectId = "project_id"
        case title
        case content
        case type
        case isPinned = "is_pinned"
        case isCompleted = "is_completed"
        case sortOrder = "sort_order"
        case useCount = "use_count"
        case lastUsedAt = "last_used_at"
        case createdAt = "created_at"
        case updatedAt = "updated_at"
        case deletedAt = "deleted_at"
        case sourceEntryId = "source_entry_id"
        case tags
    }

    init(row: Row) throws {
        self.id = row["id"]
        self.projectId = row["project_id"]
        self.title = row["title"]
        self.content = row["content"]
        self.type = row["type"]
        self.isPinned = row["is_pinned"]
        self.isCompleted = row["is_completed"] ?? false
        self.sortOrder = row["sort_order"]
        self.useCount = row["use_count"]
        self.lastUsedAt = row["last_used_at"]
        self.createdAt = row["created_at"]
        self.updatedAt = row["updated_at"]
        self.deletedAt = row["deleted_at"]
        self.sourceEntryId = row["source_entry_id"]
        self.tags = EntryTagsCodec.decode(row["tags"])
    }

    func encode(to container: inout PersistenceContainer) throws {
        container["id"] = id
        container["project_id"] = projectId
        container["title"] = title
        container["content"] = content
        container["type"] = type
        container["is_pinned"] = isPinned
        container["is_completed"] = isCompleted
        container["sort_order"] = sortOrder
        container["use_count"] = useCount
        container["last_used_at"] = lastUsedAt
        container["created_at"] = createdAt
        container["updated_at"] = updatedAt
        container["deleted_at"] = deletedAt
        container["source_entry_id"] = sourceEntryId
        container["tags"] = EntryTagsCodec.encode(tags)
    }
}

/// JSON <-> `[String]` codec for the `entries.tags` column.
/// Malformed JSON falls back to an empty list so a single bad row cannot crash the app.
enum EntryTagsCodec {
    private static let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.withoutEscapingSlashes]
        return encoder
    }()
    private static let decoder = JSONDecoder()
    private static let lock = NSLock()

    static func encode(_ tags: [String]) -> String {
        let normalized = Entry.normalizeTags(tags)
        lock.lock()
        defer { lock.unlock() }
        guard let data = try? encoder.encode(normalized),
              let string = String(data: data, encoding: .utf8) else {
            return "[]"
        }
        return string
    }

    static func decode(_ raw: String?) -> [String] {
        guard let raw else {
            return []
        }
        if raw.isEmpty || raw == "[]" {
            return []
        }
        guard let data = raw.data(using: .utf8) else {
            return []
        }
        lock.lock()
        let decoded = try? decoder.decode([String].self, from: data)
        lock.unlock()
        guard let decoded else {
            return []
        }
        return Entry.normalizeTags(decoded)
    }
}
