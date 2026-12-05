import Foundation

/// Memo for the filtered reflog. Held in `@State` as a plain reference: reading it never invalidates a view.
/// Filtering runs once per change of entries, action or query, not on every body pass.
@MainActor
final class ReflogListCache {
    private var entries: [ReflogEntry] = []
    private var kind: ReflogActionKind?
    private var query = ""
    private var filtered: [ReflogEntry] = []
    /// Lowercased searchable text per entry, built on the first search.
    private var haystacks: [String] = []
    /// Bumped on every rebuild.
    private(set) var version = 0

    func rows(of entries: [ReflogEntry], kind: ReflogActionKind?, query rawQuery: String) -> [ReflogEntry] {
        let query = rawQuery.trimmingCharacters(in: .whitespaces).lowercased()
        // Comparing an unchanged array against itself is O(1) (same storage).
        let entriesChanged = entries != self.entries
        guard entriesChanged || kind != self.kind || query != self.query else { return filtered }
        if entriesChanged {
            self.entries = entries
            haystacks = []
        }
        self.kind = kind
        self.query = query
        if !query.isEmpty, haystacks.isEmpty {
            haystacks = entries.map {
                [$0.sha, $0.selector, $0.action, $0.commitSubject, $0.authorName].joined(separator: "\u{1f}").lowercased()
            }
        }
        if kind == nil, query.isEmpty {
            filtered = entries
        } else {
            filtered = entries.indices.compactMap { i in
                if let kind, entries[i].kind != kind { return nil }
                if !query.isEmpty, !haystacks[i].contains(query) { return nil }
                return entries[i]
            }
        }
        version += 1
        return filtered
    }
}
