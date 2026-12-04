import Foundation

/// A caret position inside a `DiffLayout`: row index plus UTF-16 character offset inside that cell's text.
struct DiffTextPosition: Comparable, Hashable, Sendable {
    let rowIndex: Int
    let column: Int

    static func < (lhs: DiffTextPosition, rhs: DiffTextPosition) -> Bool {
        if lhs.rowIndex != rhs.rowIndex { return lhs.rowIndex < rhs.rowIndex }
        return lhs.column < rhs.column
    }
}

/// Active text selection across one side of a side-by-side diff, or across rows of a unified/blocks diff.
struct DiffTextSelection: Equatable, Sendable {
    enum Scope: Equatable, Sendable {
        case sideBySide(DiffSearchSide)
        case unified
    }

    let scope: Scope
    let anchor: DiffTextPosition
    var head: DiffTextPosition

    var start: DiffTextPosition { min(anchor, head) }
    var end: DiffTextPosition { max(anchor, head) }
    var isEmpty: Bool { anchor == head }

    /// UTF-16 range highlighted on `rowIndex` for `side`, or `nil` if not selected.
    func range(forRow rowIndex: Int, side: DiffSearchSide, textLength: Int) -> Range<Int>? {
        guard !isEmpty else { return nil }
        if case .sideBySide(let allowed) = scope, allowed != side { return nil }
        let s = start, e = end
        guard rowIndex >= s.rowIndex, rowIndex <= e.rowIndex else { return nil }
        let lo = rowIndex == s.rowIndex ? min(max(0, s.column), textLength) : 0
        let hi = rowIndex == e.rowIndex ? min(max(0, e.column), textLength) : textLength
        guard lo < hi || (rowIndex > s.rowIndex && rowIndex < e.rowIndex && textLength == 0) else { return nil }
        return lo..<hi
    }

    /// Extracts the plain selected text from `layout` (excluding line numbers, markers, and the opposite pane).
    func extractText(from layout: DiffLayout) -> String {
        guard !isEmpty, !layout.rows.isEmpty else { return "" }
        let s = start, e = end
        let firstRow = max(0, min(s.rowIndex, layout.rows.count - 1))
        let lastRow = max(firstRow, min(e.rowIndex, layout.rows.count - 1))

        var pieces: [String] = []
        pieces.reserveCapacity(lastRow - firstRow + 1)

        for r in firstRow...lastRow {
            let row = layout.rows[r]
            let cell: DiffCell? = switch scope {
            case .sideBySide(.left): row.left
            case .sideBySide(.right): row.right
            case .unified: row.right ?? row.left
            }
            guard let cell else { continue }
            let ns = cell.text as NSString
            let len = ns.length
            let lo = r == s.rowIndex ? min(max(0, s.column), len) : 0
            let hi = r == e.rowIndex ? min(max(0, e.column), len) : len
            if lo <= hi {
                pieces.append(ns.substring(with: NSRange(location: lo, length: hi - lo)))
            }
        }
        return pieces.joined(separator: "\n")
    }

    /// Computes a double-click word range (UTF-16 offsets) around `column` in `text`.
    static func wordRange(at column: Int, in text: String) -> Range<Int> {
        let ns = text as NSString
        let len = ns.length
        guard len > 0 else { return 0..<0 }
        let idx = min(max(0, column), len - 1)
        let wordSet = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "_"))
        func isWord(_ i: Int) -> Bool {
            guard let scalar = UnicodeScalar(ns.character(at: i)) else { return false }
            return wordSet.contains(scalar)
        }
        let targetIsWord = isWord(idx)
        var lo = idx
        var hi = idx + 1
        if targetIsWord {
            while lo > 0 && isWord(lo - 1) { lo -= 1 }
            while hi < len && isWord(hi) { hi += 1 }
        } else {
            let ws = CharacterSet.whitespaces
            let isSpace = UnicodeScalar(ns.character(at: idx)).map { ws.contains($0) } ?? false
            if isSpace {
                while lo > 0, let s = UnicodeScalar(ns.character(at: lo - 1)), ws.contains(s) { lo -= 1 }
                while hi < len, let s = UnicodeScalar(ns.character(at: hi)), ws.contains(s) { hi += 1 }
            }
        }
        return lo..<hi
    }
}
