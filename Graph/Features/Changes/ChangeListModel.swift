import Foundation

enum ChangeSection: Hashable, Sendable {
    case staged, unstaged

    var title: String { self == .staged ? "Staged" : "Unstaged" }
    var actionTitle: String { self == .staged ? "Unstage All" : "Stage All" }
    var actionHelp: String { self == .staged ? "Unstage All (⇧⌘U)" : "Stage All (⇧⌘A)" }
}

enum ChangeListRow: Equatable, Sendable {
    case header(ChangeSection, count: Int)
    case file(FileChange)

    /// Stable across status changes; two lists with the same identities only differ in row content.
    var identity: String {
        switch self {
        case .header(let s, _): s == .staged ? "header:staged" : "header:unstaged"
        case .file(let c): c.id
        }
    }
}

/// Flat, index-addressable projection of the staged and unstaged files. Built once per status change, so every
/// lookup the screen makes (selection, active file, key handlers, menus) is O(1) per file instead of O(files).
struct ChangeListIndex: Sendable {
    let rows: [ChangeListRow]
    private let rowByID: [String: Int]

    init(staged: [FileChange] = [], unstaged: [FileChange] = []) {
        var rows: [ChangeListRow] = []
        rows.reserveCapacity(staged.count + unstaged.count + 2)
        var rowByID: [String: Int] = [:]
        rowByID.reserveCapacity(staged.count + unstaged.count)
        for (section, files) in [(ChangeSection.staged, staged), (.unstaged, unstaged)] where !files.isEmpty {
            rows.append(.header(section, count: files.count))
            for file in files {
                if rowByID[file.id] == nil { rowByID[file.id] = rows.count }
                rows.append(.file(file))
            }
        }
        self.rows = rows
        self.rowByID = rowByID
    }

    func row(of id: String) -> Int? { rowByID[id] }

    func change(atRow row: Int) -> FileChange? {
        guard rows.indices.contains(row), case .file(let c) = rows[row] else { return nil }
        return c
    }

    func change(_ id: String) -> FileChange? { rowByID[id].flatMap { change(atRow: $0) } }

    func rowIndexes<S: Sequence>(of ids: S) -> IndexSet where S.Element == String {
        var out = IndexSet()
        for id in ids { if let r = rowByID[id] { out.insert(r) } }
        return out
    }

    /// The files behind `ids`, in list order.
    func changes<S: Sequence>(_ ids: S) -> [FileChange] where S.Element == String {
        rowIndexes(of: ids).compactMap { change(atRow: $0) }
    }

    var firstFileID: String? {
        for row in rows { if case .file(let c) = row { return c.id } }
        return nil
    }

    func hasSameStructure(as other: ChangeListIndex) -> Bool {
        rows.count == other.rows.count && zip(rows, other.rows).allSatisfy { $0.identity == $1.identity }
    }

    /// Selection and active file after a status change: files that moved between the sections are followed,
    /// files that disappeared are dropped, and the first file is picked when nothing is left to show.
    func reconciled(selection: Set<String>, activeID: String?) -> (selection: Set<String>, activeID: String?) {
        func flipped(_ id: String) -> String { (id.hasPrefix("S:") ? "W:" : "S:") + id.dropFirst(2) }
        var next = Set<String>()
        for id in selection {
            if rowByID[id] != nil { next.insert(id); continue }
            if rowByID[flipped(id)] != nil { next.insert(flipped(id)) }
        }
        var active = activeID
        if let a = activeID, rowByID[a] == nil {
            active = rowByID[flipped(a)] != nil ? flipped(a) : changes(next).first?.id
        }
        if next.isEmpty, active == nil, let first = firstFileID {
            next = [first]
            active = first
        }
        return (next, active)
    }
}

/// Memo for `ChangeListIndex`. Held in `@State` as a plain reference: reading it never invalidates a view.
/// Comparing an unchanged array against itself is O(1) (same storage), so a hit costs nothing.
@MainActor
final class ChangeListCache {
    private var staged: [FileChange] = []
    private var unstaged: [FileChange] = []
    private var index = ChangeListIndex()
    /// Bumped on every rebuild.
    private(set) var version = 0

    func index(staged: [FileChange], unstaged: [FileChange]) -> ChangeListIndex {
        if staged != self.staged || unstaged != self.unstaged {
            self.staged = staged
            self.unstaged = unstaged
            index = ChangeListIndex(staged: staged, unstaged: unstaged)
            version += 1
        }
        return index
    }
}
