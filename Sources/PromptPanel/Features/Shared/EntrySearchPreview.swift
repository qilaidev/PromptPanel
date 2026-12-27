import Foundation
import SwiftUI

/// Keep a short piece of the original spelling, including composed characters.
struct EntryExcerpt: Equatable, Sendable {
    let before: String
    let match: String
    let after: String

    init?(_ string: String, matching term: String, lead: Int = 6) {
        guard !term.isEmpty,
              let hit = string.range(of: term, options: [.caseInsensitive, .diacriticInsensitive]) else { return nil }
        var start = string.index(hit.lowerBound, offsetBy: -lead, limitedBy: string.startIndex) ?? string.startIndex
        // Avoid dropping just a few letters of a short title or starting in the previous sentence.
        if string.index(start, offsetBy: -4, limitedBy: string.startIndex) == nil {
            start = string.startIndex
        } else {
            if let boundary = string[start..<hit.lowerBound].lastIndex(where: { $0.isNewline || "。！？".contains($0) }) {
                start = string.index(after: boundary)
            }
            while start < hit.lowerBound && (string[start].isWhitespace || "，、；".contains(string[start])) {
                string.formIndex(after: &start)
            }
        }
        let end = string.index(start, offsetBy: Entry.previewScanLimit, limitedBy: string.endIndex) ?? string.endIndex
        let prefix = String(string[start..<hit.lowerBound])
        let suffix = hit.upperBound < end ? String(string[hit.upperBound..<end]) : ""
        let left = Entry.makePreviewLine(from: prefix)
        let right = Entry.makePreviewLine(from: suffix)
        before = (start > string.startIndex ? "…" : "") + left + (!left.isEmpty && prefix.last?.isWhitespace == true ? " " : "")
        match = Entry.makePreviewLine(from: String(string[hit.lowerBound..<min(hit.upperBound, end)]))
        after = (suffix.first?.isWhitespace == true && !right.isEmpty ? " " : "") + right + (end < string.endIndex ? "…" : "")
    }

    var text: Text {
        let marked = Text(verbatim: match).fontWeight(.semibold).underline()
        return Text("\(Text(verbatim: before))\(marked)\(Text(verbatim: after))")
    }
}

struct EntrySearchPreview: Equatable, Sendable {
    var title: EntryExcerpt?
    var detail: EntryExcerpt?

    struct Query: Equatable, Sendable {
        let terms: [String]
        let tag: String?

        init(_ text: String = "", tag: String? = nil) {
            terms = text.split(whereSeparator: \.isWhitespace).map(String.init)
            self.tag = tag
        }

        var isEmpty: Bool { terms.isEmpty && tag == nil }

        // The reference library also supports unprefixed words in tags.
        func matchesReference(_ entry: Entry) -> Bool {
            if let tag, !entry.tags.contains(where: { $0.caseInsensitiveCompare(tag) == .orderedSame }) {
                return false
            }
            return terms.allSatisfy { term in
                entry.title.localizedCaseInsensitiveContains(term)
                    || entry.tags.contains { $0.localizedCaseInsensitiveContains(term) }
                    || entry.content.localizedCaseInsensitiveContains(term)
            }
        }

        nonisolated func loadPreview(for entry: Entry) async -> EntrySearchPreview {
            preview(for: entry)
        }

        func preview(for entry: Entry) -> EntrySearchPreview {
            var preview = EntrySearchPreview()
            var matchingTag: EntryExcerpt?
            let heading = entry.title.isEmpty ? entry.previewLine : entry.title
            for term in terms.prefix(8) {
                if Task.isCancelled { break }
                if let title = EntryExcerpt(heading, matching: term, lead: 10) {
                    if preview.title == nil { preview.title = title }
                } else if preview.detail == nil {
                    preview.detail = EntryExcerpt(entry.content, matching: term)
                    if preview.detail == nil, matchingTag == nil, tag == nil {
                        matchingTag = tagExcerpt(in: entry, term: term)
                    }
                }
                if preview.title != nil && preview.detail != nil { break }
            }
            if preview.detail == nil {
                if let tag, let exact = entry.tags.first(where: { $0.caseInsensitiveCompare(tag) == .orderedSame }) {
                    preview.detail = EntryExcerpt("#" + exact, matching: tag)
                } else {
                    preview.detail = matchingTag
                }
            }
            return preview
        }

        private func tagExcerpt(in entry: Entry, term: String) -> EntryExcerpt? {
            for tag in entry.tags {
                if let excerpt = EntryExcerpt("#" + tag, matching: term) { return excerpt }
            }
            return nil
        }
    }
}

/// Only the visible rows request an excerpt. Long bodies never block delivery of
/// the search results or a queued Return action. A stale task cannot update a new row.
struct EntrySearchRow<Content: View>: View {
    private struct Key: Equatable {
        let id: String
        let updatedAt: Date
        let query: EntrySearchPreview.Query
    }

    let entry: Entry
    let query: EntrySearchPreview.Query
    @ViewBuilder let content: (EntrySearchPreview) -> Content
    private let resolved = SwiftUI.State<(key: Key, preview: EntrySearchPreview)?>(initialValue: nil)

    var body: some View {
        if query.isEmpty {
            content(EntrySearchPreview())
        } else {
            let key = Key(id: entry.id, updatedAt: entry.updatedAt, query: query)
            let preview = resolved.wrappedValue.flatMap { $0.key == key ? $0.preview : nil }
            content(preview ?? EntrySearchPreview())
                .task(id: key) {
                    guard resolved.wrappedValue?.key != key else { return }
                    let preview = await query.loadPreview(for: entry)
                    guard !Task.isCancelled else { return }
                    resolved.wrappedValue = (key, preview)
                }
        }
    }
}
