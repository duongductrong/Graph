import Foundation

/// The rows a diff table shows for one layout and set of expanded folds, with O(log n) lookup of a source row.
struct DiffItemList: Equatable {
    private(set) var items: [DiffDisplayItem] = []
    private var collapsible: [Range<Int>] = []

    init() {}

    init(layout: DiffLayout, expanded: Set<Int>) {
        items = layout.displayItems(expanded: expanded)
        collapsible = layout.collapsible
    }

    var count: Int { items.count }
    subscript(position: Int) -> DiffDisplayItem { items[position] }

    /// The source rows an item stands for.
    func rows(of item: DiffDisplayItem) -> Range<Int> {
        switch item {
        case .row(let i): i..<(i + 1)
        case .collapsed(let c): collapsible[c]
        }
    }

    /// Position of the item showing source row `row` (the row itself, or the fold hiding it).
    func position(ofRow row: Int) -> Int? {
        var lo = 0, hi = items.count - 1
        while lo <= hi {
            let mid = (lo + hi) / 2
            let range = rows(of: items[mid])
            if row < range.lowerBound { hi = mid - 1 }
            else if row >= range.upperBound { lo = mid + 1 }
            else { return mid }
        }
        return nil
    }
}

/// Line wrapping in a monospaced font, computed from character columns so a row's height can be known without
/// laying out any text, and so the drawn lines always agree with that height.
enum DiffWrap {
    /// Columns a scalar occupies: 0 for combining marks and joiners, 2 for East Asian wide characters and emoji.
    static func columns(of scalar: Unicode.Scalar) -> Int {
        let v = scalar.value
        if v < 0x300 { return 1 }
        switch v {
        case 0x300...0x36F, 0x200B...0x200F, 0x20D0...0x20FF, 0xFE00...0xFE0F, 0xFE20...0xFE2F, 0xE0100...0xE01EF:
            return 0
        case 0x1100...0x115F, 0x2E80...0xA4CF, 0xAC00...0xD7A3, 0xF900...0xFAFF, 0xFE30...0xFE4F,
             0xFF00...0xFF60, 0xFFE0...0xFFE6, 0x1F300...0x1F64F, 0x1F900...0x1F9FF, 0x20000...0x3FFFD:
            return 2
        default:
            return 1
        }
    }

    /// UTF-16 ranges of the visual lines of `text` wrapped at `width` columns, breaking after a space when possible.
    /// One space just past the edge stays on its line (it is invisible), so the word before it need not move down.
    static func lines(_ text: String, width: Int) -> [Range<Int>] {
        let width = max(2, width)
        // Every column takes at least one UTF-8 byte, so short lines need no scan.
        if text.utf8.count <= width { return [0..<text.utf16.count] }
        var out: [Range<Int>] = []
        walk(text, width: width) { out.append($0) }
        return out
    }

    /// `lines(_:width:).count`, without building the ranges (row heights ask for every row of a file).
    static func lineCount(_ text: String, width: Int) -> Int {
        let width = max(2, width)
        if text.utf8.count <= width { return 1 }
        var count = 0
        walk(text, width: width) { _ in count += 1 }
        return count
    }

    private static func walk(_ text: String, width: Int, line: (Range<Int>) -> Void) {
        // Source code is mostly ASCII, where bytes, UTF-16 units and columns are the same thing.
        let wasASCII: Bool? = text.utf8.withContiguousStorageIfAvailable { bytes in
            guard !bytes.contains(where: { $0 >= 0x80 }) else { return false }
            var start = 0
            while bytes.count - start > width {
                var end = start + width
                // Break after the last space that still fits; a longer word is cut at the edge.
                var i = end
                while i >= start, bytes[i] != 0x20 { i -= 1 }
                if i >= start { end = i + 1 }
                line(start..<end)
                start = end
                if start == bytes.count { return true }
            }
            line(start..<bytes.count)
            return true
        }
        if wasASCII == true { return }

        var offset = 0, start = 0, column = 0
        var breakOffset = 0, breakColumn = 0      // just after the last space of the current line
        for scalar in text.unicodeScalars {
            let w = columns(of: scalar)
            while column + w > width, offset > start, !(scalar == " " && column == width) {
                if breakOffset > start {
                    line(start..<breakOffset)
                    start = breakOffset
                    column -= breakColumn
                } else {
                    line(start..<offset)
                    start = offset
                    column = 0
                }
                breakOffset = start
                breakColumn = 0
            }
            offset += scalar.utf16.count
            column += w
            if scalar == " " { breakOffset = offset; breakColumn = column }
        }
        line(start..<offset)
    }
}
