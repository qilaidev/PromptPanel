import Foundation

/// Derived from a single repository result. Filters can reuse the full order
/// without sorting again or changing which spelling of a tag is displayed.
struct LibraryEntryList {
    private static let topTagLimit = 8
    typealias SortMode = MainWindowViewModel.EntrySortMode
    typealias TagFacet = MainWindowViewModel.EntryTagFacet

    struct Options: Equatable {
        let sort: SortMode
        let kind: String?
        let tag: String?
        let hideCompleted: Bool

        func pruningUnavailableFilters(in entries: [Entry]) -> Self {
            let keepKind = kind != nil && entries.contains { Constants.EntryType.resolve($0.type).rawValue == kind }
            let keepTag = tag != nil && entries.contains(where: matchesTag)
            return .init(sort: sort, kind: keepKind ? kind : nil, tag: keepTag ? tag : nil, hideCompleted: hideCompleted)
        }

        func matches(_ entry: Entry) -> Bool {
            if let kind, Constants.EntryType.resolve(entry.type).rawValue != kind { return false }
            return matchesTag(entry)
        }

        func matchesTag(_ entry: Entry) -> Bool {
            guard let tag else { return true }
            return entry.tags.contains { $0.caseInsensitiveCompare(tag) == .orderedSame }
        }
    }

    let options: Options
    let order: [Int]
    let rows: [Entry]
    let indexById: [String: Int]
    let kinds: [Constants.EntryType]
    let kindCounts: [String: Int]
    let topTags: [TagFacet]
    let allTagsCount: Int
    let completedCount: Int

    init(entries: [Entry], options requested: Options, pruningFilters: Bool = false, reusingOrder: [Int]? = nil) {
        let options = pruningFilters ? requested.pruningUnavailableFilters(in: entries) : requested
        self.options = options
        let order = reusingOrder ?? entries.indices.sorted {
            Self.precedes(entries[$0], entries[$1], sort: options.sort)
        }
        self.order = order

        var kinds: [Constants.EntryType] = []
        var seenKinds = Set<String>()
        var kindCounts: [String: Int] = [:]
        var tagCounts: [String: Int] = [:]
        var tagNames: [String: String] = [:]
        if let tag = options.tag { tagNames[tag.lowercased()] = tag }
        var completedCount = 0
        var allTagsCount = 0
        var visibleCount = 0
        var visible = [Bool](repeating: false, count: entries.count)

        // Count each facet using the other active filter. Retain zero-count
        // options so the user can recover from an empty search.
        for (index, entry) in entries.enumerated() {
            let type = Constants.EntryType.resolve(entry.type)
            let matchesKind = options.kind == nil || options.kind == type.rawValue
            let matchesTag = options.matchesTag(entry)
            if entry.isCompleted && matchesKind && matchesTag { completedCount += 1 }
            let included = !options.hideCompleted || !entry.isCompleted
            visible[index] = included && matchesKind && matchesTag
            if visible[index] { visibleCount += 1 }
            if seenKinds.insert(type.rawValue).inserted { kinds.append(type) }
            if included && matchesTag { kindCounts[type.rawValue, default: 0] += 1 }
            if included && matchesKind { allTagsCount += 1 }
            for tag in entry.tags {
                let key = tag.lowercased()
                let label = tagNames[key] ?? tag
                tagNames[key] = label
                tagCounts[label, default: 0] += included && matchesKind ? 1 : 0
            }
        }

        if let selected = options.kind.flatMap(Constants.EntryType.init(rawValue:)),
           !seenKinds.contains(selected.rawValue) {
            kinds.append(selected)
        }
        var tags = tagCounts.sorted { lhs, rhs in
            if lhs.value != rhs.value { return lhs.value > rhs.value }
            return lhs.key.localizedCaseInsensitiveCompare(rhs.key) == .orderedAscending
        }.prefix(Self.topTagLimit).map { TagFacet(tag: $0.key, count: $0.value) }
        if let tag = options.tag, !tags.contains(where: { $0.tag == tag }) {
            tags.append(TagFacet(tag: tag, count: tagCounts[tag, default: 0]))
        }
        self.topTags = tags
        self.kinds = kinds
        self.kindCounts = kindCounts
        self.completedCount = completedCount
        self.allTagsCount = allTagsCount

        var rows: [Entry] = []
        var indexById: [String: Int] = [:]
        rows.reserveCapacity(visibleCount)
        indexById.reserveCapacity(visibleCount)
        for index in order where visible[index] {
            let entry = entries[index]
            indexById[entry.id] = rows.count
            rows.append(entry)
        }
        self.rows = rows
        self.indexById = indexById
    }

    private static func precedes(_ lhs: Entry, _ rhs: Entry, sort: SortMode) -> Bool {
        if lhs.isCompleted != rhs.isCompleted { return !lhs.isCompleted }
        if lhs.isPinned != rhs.isPinned { return lhs.isPinned }
        switch sort {
        case .uses:
            if lhs.useCount != rhs.useCount { return lhs.useCount > rhs.useCount }
        case .byLevel:
            // Within the same tier prefer recency over raw use count.
            let a = Constants.EntryLevel.resolve(useCount: lhs.useCount)
            let b = Constants.EntryLevel.resolve(useCount: rhs.useCount)
            if a != b { return a.rawValue > b.rawValue }
        case .alpha:
            let title = lhs.title.localizedCaseInsensitiveCompare(rhs.title)
            if title != .orderedSame { return title == .orderedAscending }
        case .recent:
            break
        }
        let a = lhs.lastUsedAt ?? lhs.updatedAt
        let b = rhs.lastUsedAt ?? rhs.updatedAt
        if a != b { return a > b }
        if sort != .alpha {
            let title = lhs.title.localizedCaseInsensitiveCompare(rhs.title)
            if title != .orderedSame { return title == .orderedAscending }
        }
        return lhs.id < rhs.id
    }
}
