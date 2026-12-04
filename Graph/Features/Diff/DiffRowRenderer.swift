import AppKit
import CoreText

/// What every row of one diff table shares.
struct DiffRowStyle: Equatable {
    var mode: DiffViewMode
    var wrap: Bool
    var metrics: DiffMetrics

    /// Character columns available to code when wrapping, for a table of the given width.
    func wrapColumns(width: CGFloat) -> Int {
        let code: CGFloat = if mode == .sideBySide {
            (width - metrics.connectorWidth) / 2 - metrics.gutterWidth - metrics.markerWidth
        } else {
            width - (mode == .blocks ? metrics.bracketWidth : 0) - 2 * metrics.gutterWidth - metrics.markerWidth
        }
        return max(8, Int((code - DiffMetrics.wrapTrailing) / DiffMetrics.charWidth))
    }

    func rowHeight(_ row: DiffRow, wrapColumns: Int) -> CGFloat {
        guard wrap else { return metrics.rowHeight }
        func height(_ cell: DiffCell?) -> CGFloat {
            guard let cell else { return 0 }
            return CGFloat(DiffWrap.lineCount(cell.text, width: wrapColumns)) * DiffMetrics.wrapLineHeight + 2
        }
        let content = mode == .sideBySide ? max(height(row.left), height(row.right)) : height(row.right ?? row.left)
        return max(metrics.rowHeight, content)
    }
}

/// The CoreText lines of one code cell, built when a recycled row first draws it and reused while it scrolls
/// horizontally. Memory is bounded by the number of on-screen rows.
struct DiffTextLayout {
    private struct Line {
        let text: CTLine
        let range: Range<Int>        // UTF-16 offsets into the cell's text
    }

    private let lines: [Line]
    private let emphasis: [Range<Int>]
    /// Columns skipped at the start (long lines only keep a window around what is visible).
    private let firstColumn: Int

    var lineCount: Int { lines.count }

    /// ASCII lines longer than this only get CoreText lines for a window around the visible columns.
    private static let windowingThreshold = 1_000
    private static let windowStep = 256

    /// First column of the window needed at `offset`, or `nil` when the whole line is laid out.
    static func window(for text: String, offset: CGFloat) -> Int? {
        guard text.utf8.count > windowingThreshold, text.utf8.count == text.utf16.count else { return nil }
        return max(0, Int(offset / DiffMetrics.charWidth) / windowStep - 1) * windowStep
    }

    /// - Parameters:
    ///   - wrapColumns: wrap at this many columns; `nil` for a single line.
    ///   - window: `window(for:offset:)` of this cell.
    ///   - visibleWidth: width of the code column, for sizing the window.
    init(cell: DiffCell, wrapColumns: Int?, window: Int?, visibleWidth: CGFloat) {
        let total = cell.text.utf16.count
        let ranges: [Range<Int>]
        if let wrapColumns {
            ranges = DiffWrap.lines(cell.text, width: wrapColumns)
            firstColumn = 0
        } else if let window {
            let length = Int(visibleWidth / DiffMetrics.charWidth) + 3 * Self.windowStep
            ranges = [min(window, total)..<min(window + length, total)]
            firstColumn = ranges[0].lowerBound
        } else {
            ranges = [0..<total]
            firstColumn = 0
        }

        let string = cell.text as NSString
        let spans = cell.syntax ?? []
        var spanIndex = 0
        // Resolved once per layout (rows drop their layouts when the appearance changes); a dynamic colour left in
        // the line would be resolved again on every draw.
        var colors: [SyntaxToken: NSColor] = [:]
        func resolved(_ token: SyntaxToken) -> NSColor? {
            if let color = colors[token] { return color }
            guard let color = Palette.syntaxNSColor(token) else { return nil }
            let concrete = color.usingColorSpace(.sRGB) ?? color
            colors[token] = concrete
            return concrete
        }
        lines = ranges.map { range in
            let text = NSMutableAttributedString(
                string: range.count == total ? cell.text : string.substring(with: NSRange(location: range.lowerBound, length: range.count)),
                attributes: [.font: DiffMetrics.nsCodeFont, .foregroundColor: NSColor.labelColor])
            while spanIndex < spans.count, spans[spanIndex].end <= range.lowerBound { spanIndex += 1 }
            var i = spanIndex
            while i < spans.count, spans[i].start < range.upperBound {
                let lo = max(spans[i].start, range.lowerBound), hi = min(spans[i].end, range.upperBound)
                if lo < hi, let color = resolved(spans[i].token) {
                    text.addAttribute(.foregroundColor, value: color, range: NSRange(location: lo - range.lowerBound, length: hi - lo))
                }
                i += 1
            }
            return Line(text: CTLineCreateWithAttributedString(text), range: range)
        }

        var emphasized: [Range<Int>] = []
        if let segments = cell.emphasis, segments.contains(where: \.emphasized) {
            var position = 0
            for segment in segments {
                let n = segment.text.utf16.count
                if segment.emphasized { emphasized.append(position..<min(position + n, total)) }
                position += n
            }
        }
        emphasis = emphasized
    }

    /// Draws word emphasis, search highlights, text selection, then the text. `origin.x` is where column 0 goes.
    func draw(
        at origin: CGPoint,
        lineHeight: CGFloat,
        emphasisColor: NSColor,
        searchRanges: [(range: Range<Int>, isActive: Bool)] = [],
        selectionRange: Range<Int>? = nil,
        isSelectionFocused: Bool = true,
        in ctx: CGContext
    ) {
        let font = DiffMetrics.nsCodeFont
        let x = origin.x + CGFloat(firstColumn) * DiffMetrics.charWidth
        let hasSearch = !searchRanges.isEmpty
        let matchColor = hasSearch ? NSColor.systemYellow.withAlphaComponent(0.32) : nil
        let activeMatchColor = hasSearch ? NSColor.systemOrange.withAlphaComponent(0.55) : nil
        let selColor: NSColor? = selectionRange != nil
            ? (isSelectionFocused ? NSColor.selectedTextBackgroundColor : NSColor.unemphasizedSelectedTextBackgroundColor).withAlphaComponent(0.75)
            : nil

        func fillRange(_ range: Range<Int>, in line: Line, baseline: CGFloat, color: NSColor) {
            let lo = max(range.lowerBound, line.range.lowerBound)
            let hi = min(range.upperBound, line.range.upperBound)
            guard lo < hi else { return }
            let x0 = CTLineGetOffsetForStringIndex(line.text, lo - line.range.lowerBound, nil)
            let x1 = CTLineGetOffsetForStringIndex(line.text, hi - line.range.lowerBound, nil)
            ctx.setFillColor(color.cgColor)
            ctx.fill(CGRect(x: x + x0, y: baseline - font.ascender, width: max(1, x1 - x0), height: font.ascender - font.descender))
        }

        for (index, line) in lines.enumerated() {
            let baseline = CanvasText.baseline(font, top: origin.y + CGFloat(index) * lineHeight, height: lineHeight)
            for range in emphasis {
                fillRange(range, in: line, baseline: baseline, color: emphasisColor)
            }
            if hasSearch, let matchColor, let activeMatchColor {
                for match in searchRanges {
                    fillRange(match.range, in: line, baseline: baseline, color: match.isActive ? activeMatchColor : matchColor)
                }
            }
            if let selectionRange, let selColor {
                if selectionRange.isEmpty && line.range.isEmpty {
                    ctx.setFillColor(selColor.cgColor)
                    ctx.fill(CGRect(x: x, y: baseline - font.ascender, width: DiffMetrics.charWidth * 0.6, height: font.ascender - font.descender))
                } else {
                    fillRange(selectionRange, in: line, baseline: baseline, color: selColor)
                }
            }
            CanvasText.draw(line.text, x: x, baseline: baseline, in: ctx)
        }
    }

    /// Maps a point in code-column coordinates (where column 0 is at `origin.x`) to a UTF-16 offset in the cell text.
    func column(at point: CGPoint, origin: CGPoint, lineHeight: CGFloat) -> Int {
        guard !lines.isEmpty else { return 0 }
        let lineIdx = max(0, min(lines.count - 1, Int(floor((point.y - origin.y) / max(1, lineHeight)))))
        let line = lines[lineIdx]
        let x = origin.x + CGFloat(firstColumn) * DiffMetrics.charWidth
        let relX = point.x - x
        if relX <= 0 { return line.range.lowerBound }
        let localOffset = CTLineGetStringIndexForPosition(line.text, CGPoint(x: relX, y: 0))
        if localOffset == kCFNotFound { return line.range.upperBound }
        return max(line.range.lowerBound, min(line.range.upperBound, line.range.lowerBound + localOffset))
    }
}

/// Shared column geometry for `DiffRowRenderer` and hit-testing (text selection + gutter line selection).
struct DiffRowGeometry {
    let style: DiffRowStyle
    let width: CGFloat

    var metrics: DiffMetrics { style.metrics }

    var sideBySideLeftPane: CGRect {
        let paneWidth = floor((width - metrics.connectorWidth) / 2)
        return CGRect(x: 0, y: 0, width: paneWidth, height: 1)
    }

    var sideBySideRightPane: CGRect {
        let paneWidth = floor((width - metrics.connectorWidth) / 2)
        let rightX = paneWidth + metrics.connectorWidth
        return CGRect(x: rightX, y: 0, width: max(0, width - rightX), height: 1)
    }

    func sideBySideGutterRange(for side: DiffPaneSide) -> ClosedRange<CGFloat> {
        let pane = side == .a ? sideBySideLeftPane : sideBySideRightPane
        return pane.minX...(pane.minX + metrics.gutterWidth + metrics.markerWidth)
    }

    func sideBySideCodeMinX(for side: DiffPaneSide) -> CGFloat {
        let pane = side == .a ? sideBySideLeftPane : sideBySideRightPane
        return pane.minX + metrics.gutterWidth + metrics.markerWidth
    }

    var unifiedGutterEndX: CGFloat {
        let x: CGFloat = style.mode == .blocks ? metrics.bracketWidth : 0
        return x + 2 * metrics.gutterWidth + metrics.markerWidth
    }
}

/// Draws one diff row into a flipped context. A row only draws its own slice of its block, so rows can be
/// recycled freely and the shapes still join up.
@MainActor
struct DiffRowRenderer {
    let row: DiffRow
    let block: DiffBlock?
    let style: DiffRowStyle
    let isCurrent: Bool
    let horizontalOffset: CGFloat
    var searchMatches: [DiffSearchMatch] = []
    var activeMatch: DiffSearchMatch? = nil
    var selectionLeft: Range<Int>? = nil
    var selectionRight: Range<Int>? = nil
    var isSelectionFocused: Bool = true
    var isLineSelectedLeft: Bool = false
    var isLineSelectedRight: Bool = false

    /// Cached text layouts of the row's two sides, rebuilt only when their inputs change.
    final class TextCache {
        private struct Key: Equatable {
            let wrapColumns: Int?
            let window: Int?
            let width: CGFloat
        }
        private var entries: [DiffPaneSide: (Key, DiffTextLayout)] = [:]

        func removeAll() { entries.removeAll(keepingCapacity: true) }

        fileprivate func layout(_ side: DiffPaneSide, cell: DiffCell, wrapColumns: Int?, window: Int?,
                                width: CGFloat) -> DiffTextLayout {
            // Width only shapes the layout when a long line is windowed.
            let key = Key(wrapColumns: wrapColumns, window: window, width: window == nil ? 0 : width)
            if let entry = entries[side], entry.0 == key { return entry.1 }
            let layout = DiffTextLayout(cell: cell, wrapColumns: wrapColumns, window: window, visibleWidth: width)
            entries[side] = (key, layout)
            return layout
        }
    }

    private var metrics: DiffMetrics { style.metrics }

    func draw(in bounds: CGRect, cache: TextCache, ctx: CGContext) {
        // The same columns the row height was computed with.
        let columns = style.wrap ? style.wrapColumns(width: bounds.width) : nil
        if style.mode == .sideBySide { drawSideBySide(bounds, columns, cache, ctx) }
        else { drawUnified(bounds, columns, cache, ctx) }
    }

    // MARK: Side by side

    private func drawSideBySide(_ bounds: CGRect, _ columns: Int?, _ cache: TextCache, _ ctx: CGContext) {
        let paneWidth = floor((bounds.width - metrics.connectorWidth) / 2)
        let left = CGRect(x: 0, y: 0, width: paneWidth, height: bounds.height)
        let connector = CGRect(x: paneWidth, y: 0, width: metrics.connectorWidth, height: bounds.height)
        let right = CGRect(x: connector.maxX, y: 0, width: bounds.width - connector.maxX, height: bounds.height)
        drawPane(.a, cell: row.left, rect: left, columns, cache, ctx)
        drawConnector(connector, ctx)
        drawPane(.b, cell: row.right, rect: right, columns, cache, ctx)
    }

    private func drawPane(_ side: DiffPaneSide, cell: DiffCell?, rect: CGRect, _ columns: Int?, _ cache: TextCache,
                          _ ctx: CGContext) {
        guard rect.width > 0 else { return }
        ctx.saveGState()
        defer { ctx.restoreGState() }
        ctx.clip(to: rect)

        let color = block.map { DiffMetrics.nsColor($0.kind) }
        if let color, cell != nil {
            fill(rect, color.faded(isCurrent ? 0.24 : 0.12), ctx)
        } else if row.block != nil {
            fill(rect, NSColor.secondaryLabelColor.faded(0.03), ctx)
        }

        if let cell {
            let isLineSelected = (side == .a && isLineSelectedLeft) || (side == .b && isLineSelectedRight)
            if isLineSelected {
                fill(CGRect(x: rect.minX, y: 0, width: metrics.gutterWidth + metrics.markerWidth, height: rect.height),
                     NSColor.controlAccentColor.withAlphaComponent(0.24), ctx)
                fill(CGRect(x: rect.minX, y: 0, width: 3, height: rect.height), NSColor.controlAccentColor, ctx)
            }
            let codeX = rect.minX + metrics.gutterWidth + metrics.markerWidth
            let code = CGRect(x: codeX, y: 0, width: max(0, rect.maxX - codeX), height: rect.height)
            let height = drawCode(side, cell: cell, in: code, top: 0, columns: columns,
                                  emphasis: color?.faded(0.30) ?? .clear, cache, ctx)
            drawNumber(cell.number, trailing: rect.minX + metrics.gutterWidth, top: 0, height: height,
                       color: isLineSelected ? .controlAccentColor : (color ?? .tertiaryLabelColor), ctx)
            drawMarker(row.block == nil ? "" : Self.marker(row.kind), x: rect.minX + metrics.gutterWidth, top: 0, height: height,
                       color: isLineSelected ? .controlAccentColor : (color ?? .secondaryLabelColor), ctx)
        }

        guard let color, let block else { return }
        let sideCount = side == .a ? block.leftCount : block.rightCount
        let edge = color.faded(isCurrent ? 0.9 : 0.5)
        if row.indexInBlock == 0 {
            fill(CGRect(x: rect.minX, y: 0, width: rect.width, height: sideCount == 0 ? 1.5 : 1), edge, ctx)
        }
        if sideCount > 0, row.indexInBlock == sideCount - 1 {
            fill(CGRect(x: rect.minX, y: rect.height - 1, width: rect.width, height: 1), edge, ctx)
        }
    }

    /// The ribbon between panes: this row's slice of the block's curved shape.
    private func drawConnector(_ rect: CGRect, _ ctx: CGContext) {
        ctx.saveGState()
        defer { ctx.restoreGState() }
        ctx.clip(to: rect)
        if let block {
            let color = DiffMetrics.nsColor(block.kind)
            if style.wrap {
                fill(rect, color.faded(isCurrent ? 0.3 : 0.18), ctx)
            } else {
                let h = metrics.rowHeight
                let x0 = rect.minX, x1 = rect.maxX, mid = rect.midX
                let top = -CGFloat(row.indexInBlock) * h
                let lh = CGFloat(block.leftCount) * h
                let rh = CGFloat(block.rightCount) * h
                func curve(_ path: CGMutablePath) {
                    path.addCurve(to: CGPoint(x: x0, y: top + lh),
                                  control1: CGPoint(x: mid, y: top + rh), control2: CGPoint(x: mid, y: top + lh))
                }
                let shape = CGMutablePath()
                shape.move(to: CGPoint(x: x0, y: top))
                shape.addLine(to: CGPoint(x: x1, y: top))
                shape.addLine(to: CGPoint(x: x1, y: top + rh))
                curve(shape)
                shape.closeSubpath()
                ctx.setFillColor(color.faded(isCurrent ? 0.34 : 0.2).cgColor)
                ctx.addPath(shape)
                ctx.fillPath()
                let edges = CGMutablePath()
                edges.move(to: CGPoint(x: x0, y: top + 0.5))
                edges.addLine(to: CGPoint(x: x1, y: top + 0.5))
                edges.move(to: CGPoint(x: x1, y: top + rh))
                curve(edges)
                ctx.setStrokeColor(color.faded(isCurrent ? 0.95 : 0.6).cgColor)
                ctx.setLineWidth(1)
                ctx.addPath(edges)
                ctx.strokePath()
            }
        }
        let separator = NSColor.secondaryLabelColor.faded(0.15)
        fill(CGRect(x: rect.minX, y: 0, width: 1, height: rect.height), separator, ctx)
        fill(CGRect(x: rect.maxX - 1, y: 0, width: 1, height: rect.height), separator, ctx)
    }

    private static func marker(_ kind: DiffRowKind) -> String {
        switch kind {
        case .modified: "~"
        case .added: "+"
        case .deleted: "−"
        case .unchanged: ""
        }
    }

    // MARK: Unified and blocks

    private func drawUnified(_ bounds: CGRect, _ columns: Int?, _ cache: TextCache, _ ctx: CGContext) {
        let blocksStyle = style.mode == .blocks
        let lineColor: NSColor? = row.kind == .deleted ? Palette.deletionNS : (row.kind == .added ? Palette.additionNS : nil)
        let tint: NSColor? = blocksStyle ? block.map { DiffMetrics.nsColor($0.kind) } : lineColor
        if let tint { fill(bounds, tint.faded(isCurrent ? 0.24 : 0.12), ctx) }

        var x: CGFloat = 0
        if blocksStyle {
            drawBracket(CGRect(x: 0, y: 0, width: metrics.bracketWidth, height: bounds.height), ctx)
            x = metrics.bracketWidth
        }
        let codeX = x + 2 * metrics.gutterWidth + metrics.markerWidth
        let isLineSelected = (row.kind == .deleted && isLineSelectedLeft) || (row.kind == .added && isLineSelectedRight)
        if isLineSelected {
            fill(CGRect(x: x, y: 0, width: codeX - x, height: bounds.height),
                 NSColor.controlAccentColor.withAlphaComponent(0.24), ctx)
            fill(CGRect(x: x, y: 0, width: 3, height: bounds.height), NSColor.controlAccentColor, ctx)
        }
        var height = bounds.height, top: CGFloat = 0
        if let cell = row.right ?? row.left {
            let code = CGRect(x: codeX, y: 0, width: max(0, bounds.width - codeX), height: bounds.height)
            if let columns {
                height = CGFloat(DiffWrap.lineCount(cell.text, width: columns)) * DiffMetrics.wrapLineHeight + 2
                top = max(0, floor((bounds.height - height) / 2))
            }
            drawCode(row.right != nil ? .b : .a, cell: cell, in: code, top: top, columns: columns,
                     emphasis: lineColor?.faded(0.32) ?? .clear, cache, ctx)
        }
        if let left = row.left {
            drawNumber(left.number, trailing: x + metrics.gutterWidth, top: top, height: height,
                       color: row.kind == .deleted ? Palette.deletionNS : .tertiaryLabelColor, ctx)
        }
        if let right = row.right {
            drawNumber(right.number, trailing: x + 2 * metrics.gutterWidth, top: top, height: height,
                       color: row.kind == .added ? Palette.additionNS : .tertiaryLabelColor, ctx)
        }
        drawMarker(row.kind == .added ? "+" : (row.kind == .deleted ? "−" : ""), x: x + 2 * metrics.gutterWidth,
                   top: top, height: height, color: lineColor ?? .secondaryLabelColor, ctx)

        if blocksStyle, let tint, let block {
            if row.indexInBlock == 0 { fill(CGRect(x: 0, y: 0, width: bounds.width, height: 1), tint.faded(0.5), ctx) }
            if row.indexInBlock == block.leftCount + block.rightCount - 1 {
                fill(CGRect(x: 0, y: bounds.height - 1, width: bounds.width, height: 1), tint.faded(0.5), ctx)
            }
        }
    }

    /// Bracket in blocks mode linking a block's A part (top) to its B part (bottom).
    private func drawBracket(_ rect: CGRect, _ ctx: CGContext) {
        guard let block else { return }
        ctx.saveGState()
        defer { ctx.restoreGState() }
        ctx.clip(to: rect)
        let total = block.leftCount + block.rightCount
        let i = row.indexInBlock
        let x = rect.minX + rect.width * 0.55
        let color = i < block.leftCount ? Palette.deletionNS : Palette.additionNS
        let y0: CGFloat = i == 0 ? rect.height * 0.5 : 0
        let y1: CGFloat = i == total - 1 ? rect.height * 0.5 : rect.height
        let path = CGMutablePath()
        if i == 0 {
            path.move(to: CGPoint(x: rect.maxX, y: y0))
            path.addQuadCurve(to: CGPoint(x: x, y: y0 + 5), control: CGPoint(x: x, y: y0))
        } else {
            path.move(to: CGPoint(x: x, y: y0))
        }
        if i == total - 1 {
            path.addLine(to: CGPoint(x: x, y: y1 - 5))
            path.addQuadCurve(to: CGPoint(x: rect.maxX, y: y1), control: CGPoint(x: x, y: y1))
        } else {
            path.addLine(to: CGPoint(x: x, y: y1))
        }
        ctx.setStrokeColor(color.faded(isCurrent ? 1 : 0.75).cgColor)
        ctx.setLineWidth(2)
        ctx.setLineCap(.round)
        ctx.addPath(path)
        ctx.strokePath()
        // Junction between the A and B halves of a modified block.
        if block.kind == .modified, i == block.leftCount {
            ctx.setFillColor(Palette.modificationNS.cgColor)
            ctx.fillEllipse(in: CGRect(x: x - 3, y: -3, width: 6, height: 6))
        }
    }

    // MARK: Pieces

    /// Draws a cell's code into `rect`, clipped. Returns the height of the text block.
    @discardableResult
    private func drawCode(_ side: DiffPaneSide, cell: DiffCell, in rect: CGRect, top: CGFloat, columns: Int?,
                          emphasis: NSColor, _ cache: TextCache, _ ctx: CGContext) -> CGFloat {
        let window = columns != nil ? nil : DiffTextLayout.window(for: cell.text, offset: horizontalOffset)
        let layout = cache.layout(side, cell: cell, wrapColumns: columns, window: window, width: rect.width)
        ctx.saveGState()
        defer { ctx.restoreGState() }
        ctx.clip(to: rect)
        let searchSide: DiffSearchSide = side == .a ? .left : .right
        let sideMatches: [(range: Range<Int>, isActive: Bool)] = searchMatches.isEmpty
            ? []
            : searchMatches.compactMap { m in
                guard m.side == searchSide else { return nil }
                return (m.range, m == activeMatch)
            }
        let selRange = side == .a ? selectionLeft : selectionRight
        if columns != nil {
            layout.draw(at: CGPoint(x: rect.minX, y: top + 1), lineHeight: DiffMetrics.wrapLineHeight,
                        emphasisColor: emphasis, searchRanges: sideMatches,
                        selectionRange: selRange, isSelectionFocused: isSelectionFocused, in: ctx)
            return CGFloat(layout.lineCount) * DiffMetrics.wrapLineHeight + 2
        }
        layout.draw(at: CGPoint(x: rect.minX - horizontalOffset, y: 0), lineHeight: metrics.rowHeight,
                    emphasisColor: emphasis, searchRanges: sideMatches,
                    selectionRange: selRange, isSelectionFocused: isSelectionFocused, in: ctx)
        return metrics.rowHeight
    }

    private func drawNumber(_ number: Int, trailing: CGFloat, top: CGFloat, height: CGFloat, color: NSColor, _ ctx: CGContext) {
        let line = CanvasText.line(String(number), font: DiffMetrics.nsGutterFont, color: color)
        CanvasText.draw(line, x: trailing - CanvasText.width(line),
                        baseline: CanvasText.baseline(DiffMetrics.nsGutterFont, top: top, height: height), in: ctx)
    }

    private func drawMarker(_ marker: String, x: CGFloat, top: CGFloat, height: CGFloat, color: NSColor, _ ctx: CGContext) {
        guard !marker.isEmpty else { return }
        let line = CanvasText.line(marker, font: DiffMetrics.nsMarkerFont, color: color)
        CanvasText.draw(line, x: x + (metrics.markerWidth - CanvasText.width(line)) / 2,
                        baseline: CanvasText.baseline(DiffMetrics.nsMarkerFont, top: top, height: height), in: ctx)
    }

    private func fill(_ rect: CGRect, _ color: NSColor, _ ctx: CGContext) {
        ctx.setFillColor(color.cgColor)
        ctx.fill(rect)
    }
}
