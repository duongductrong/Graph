import SwiftUI
import AppKit

// MARK: - Public embeddable view

/// Embeddable diff (no history panel). Used by the Changes screen.
struct DiffContentView: View {
    let repo: GitRepository
    let source: DiffSource
    let refreshToken: String
    @State private var model: DiffViewModel

    /// - Parameters:
    ///   - hunkActions: when set, working-copy diffs show Stage / Unstage / Discard buttons per hunk and call this
    ///     with the action, the hunk and the file path.
    ///   - refreshToken: changing it reloads the diff in place (scroll position is kept).
    init(repo: GitRepository, source: DiffSource, refreshToken: String = "",
         hunkActions: ((HunkAction, HunkEntry, String) -> Void)? = nil) {
        self.repo = repo
        self.source = source
        self.refreshToken = refreshToken
        let m = DiffViewModel(repo: repo, source: source)
        m.hunkEditing = hunkActions != nil
        m.hunkHandler = hunkActions
        _model = State(initialValue: m)
    }

    var body: some View {
        DiffBody(model: model, embedded: true)
            .onChange(of: source) { _, s in model.setSource(s, repo: repo) }
            .onChange(of: repo.url) { _, _ in model.setSource(source, repo: repo) }
            .onChange(of: refreshToken) { _, _ in model.reloadSoon() }
    }
}

// MARK: - Metrics

struct DiffMetrics: Equatable {
    static let fontSize: CGFloat = CodeFont.size
    static let codeFont = CodeFont.line
    static let gutterFont = CodeFont.gutter
    static let charWidth: CGFloat = {
        let f = NSFont.monospacedSystemFont(ofSize: fontSize, weight: .regular)
        return ("M" as NSString).size(withAttributes: [.font: f]).width
    }()

    let rowHeight: CGFloat = 18
    let connectorWidth: CGFloat = 44
    let markerWidth: CGFloat = 14
    let bracketWidth: CGFloat = 16
    let gutterWidth: CGFloat

    init(document: DiffDocument) {
        let digits = max(3, String(document.maxLineNumber).count)
        gutterWidth = CGFloat(digits) * 7 + 12
    }

    static func color(_ kind: DiffChangeKind) -> Color {
        switch kind {
        case .added: Palette.addition
        case .deleted: Palette.deletion
        case .modified: Palette.modification
        }
    }
}

// MARK: - Body (breadcrumbs + content + bottom bar)

struct DiffBody: View {
    @Bindable var model: DiffViewModel
    var embedded: Bool
    @AppStorage(SyntaxSettings.enabledKey) private var syntaxEnabled = true

    var body: some View {
        VStack(spacing: 0) {
            DiffBreadcrumbBar(model: model)
            Divider()
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            Divider()
            DiffBottomBar(model: model, showsModePicker: embedded)
        }
        .background(Palette.surface)
        .task { model.start() }
        .onChange(of: syntaxEnabled) { _, _ in model.reload(keepPosition: true) }
    }

    @ViewBuilder
    private var content: some View {
        switch model.result {
        case nil:
            ProgressView().controlSize(.small)
        case .binary:
            ContentUnavailableView("Binary File", systemImage: "doc.zipper",
                                   description: Text("\(model.sideB.fileName) is a binary file and can't be compared as text."))
        case .notFound:
            ContentUnavailableView("File Not Found", systemImage: "questionmark.folder",
                                   description: Text("\(model.sideB.path) doesn't exist in either revision."))
        case .failed(let msg):
            ContentUnavailableView("Couldn't Load Diff", systemImage: "exclamationmark.triangle", description: Text(msg))
        case .document(let doc, let a, let b):
            if doc.sideBySide.rows.isEmpty {
                ContentUnavailableView(a.exists || b.exists ? "Empty File" : "No Content", systemImage: "doc",
                                       description: Text(emptyDescription(a: a, b: b)))
            } else {
                DiffRowsView(model: model, document: doc)
                    .overlay(alignment: .top) {
                        if doc.isIdentical {
                            Label("No differences between A and B", systemImage: "equal.circle")
                                .appFont(.control)
                                .padding(.horizontal, 12).padding(.vertical, 6)
                                .glassCapsule()
                                .padding(.top, 10)
                        }
                    }
                    .overlay(alignment: .topTrailing) {
                        if model.isLoading { ProgressView().controlSize(.small).padding(10) }
                    }
            }
        }
    }

    private func emptyDescription(a: DiffSideInfo, b: DiffSideInfo) -> String {
        if !a.exists { return "New empty file." }
        if !b.exists { return "Deleted empty file." }
        return "Both revisions of this file are empty."
    }
}

// MARK: - Rows

struct DiffRowsView: View {
    let model: DiffViewModel
    let document: DiffDocument

    var body: some View {
        let mode = model.mode
        let layout = mode == .sideBySide ? document.sideBySide : document.unified
        let items = layout.displayItems(expanded: model.expanded)
        let metrics = DiffMetrics(document: document)
        // Rows are width-agnostic (they fill whatever they are given) and `Equatable`: there is no `GeometryReader`
        // here, so resizing the pane (sidebar open / close, window drag) lays the visible rows out again but never
        // re-runs the body of this view or of its rows.
        ScrollViewReader { proxy in
            ScrollView(.vertical) {
                LazyVStack(spacing: 0) {
                    ForEach(items) { item in
                        itemView(item, layout: layout, mode: mode, metrics: metrics)
                    }
                }
                .padding(.bottom, 24)
            }
            .id(mode)
            .background(HorizontalWheelReader { dx in
                guard !model.wrapLines else { return }
                let maxOffset = maxHorizontalOffset(viewportWidth: viewport.width, mode: mode, metrics: metrics)
                model.horizontalOffset = min(maxOffset, max(0, model.horizontalOffset - dx))
            })
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { w in
                viewport.width = w
                let maxOffset = maxHorizontalOffset(viewportWidth: w, mode: mode, metrics: metrics)
                if model.horizontalOffset > maxOffset {
                    // Hop out of the layout pass before touching observable state.
                    Task { @MainActor in model.horizontalOffset = min(model.horizontalOffset, maxOffset) }
                }
            }
            .onChange(of: mode) { _, newMode in
                let maxOffset = maxHorizontalOffset(viewportWidth: viewport.width, mode: newMode, metrics: metrics)
                if model.horizontalOffset > maxOffset { model.horizontalOffset = maxOffset }
            }
            .onChange(of: model.scrollRequest) { _, _ in scroll(proxy, layout: layout) }
            .onAppear { scroll(proxy, layout: layout, animated: false) }
        }
    }

    /// The scroll view's live width. A plain reference: updating it must not invalidate the body.
    private final class Viewport { var width: CGFloat = 0 }
    @State private var viewport = Viewport()

    private func maxHorizontalOffset(viewportWidth: CGFloat, mode: DiffViewMode, metrics: DiffMetrics) -> CGFloat {
        let codeWidth: CGFloat
        if mode == .sideBySide {
            codeWidth = (viewportWidth - metrics.connectorWidth) / 2 - metrics.gutterWidth - metrics.markerWidth
        } else {
            codeWidth = viewportWidth - 2 * metrics.gutterWidth - metrics.markerWidth - metrics.bracketWidth
        }
        return max(0, CGFloat(document.maxLineLength) * DiffMetrics.charWidth + 40 - codeWidth)
    }

    @ViewBuilder
    private func itemView(_ item: DiffDisplayItem, layout: DiffLayout, mode: DiffViewMode, metrics: DiffMetrics) -> some View {
        switch item {
        case .row(let i):
            let row = layout.rows[i]
            let block = row.block.map { document.blocks[$0] }
            Group {
                if mode == .sideBySide {
                    SideBySideRowView(row: row, block: block, model: model, metrics: metrics).equatable()
                } else {
                    UnifiedRowView(row: row, block: block, model: model, metrics: metrics, blocksStyle: mode == .blocks).equatable()
                }
            }
            .overlay(alignment: .topTrailing) {
                if row.indexInBlock == 0, let b = row.block, let entry = model.hunkEntries[b] {
                    HunkActionBar(model: model, entry: entry)
                        .padding(.trailing, 16).padding(.top, 1)
                }
            }
        case .collapsed(let c):
            CollapsedLinesRow(count: layout.collapsible[c].count) {
                withAnimation(.snappy(duration: 0.2)) { _ = model.expanded.insert(c) }
            }
        }
    }

    private func scroll(_ proxy: ScrollViewProxy, layout: DiffLayout, animated: Bool = true) {
        guard document.blocks.indices.contains(model.currentChange) else { return }
        let b = document.blocks[model.currentChange]
        let start = model.mode == .sideBySide ? b.rows.lowerBound : b.unifiedRows.lowerBound
        let anchor = UnitPoint(x: 0, y: 0.3)
        if animated {
            withAnimation(.snappy(duration: 0.25)) { proxy.scrollTo(DiffDisplayItem.row(start), anchor: anchor) }
        } else {
            proxy.scrollTo(DiffDisplayItem.row(start), anchor: anchor)
        }
    }
}

/// Stage / Unstage / Discard buttons shown on the first row of a hunk.
struct HunkActionBar: View {
    let model: DiffViewModel
    let entry: HunkEntry

    var body: some View {
        HStack(spacing: 2) {
            if entry.hunk == nil {
                button("Stage File", symbol: "plus.circle", action: .stage, help: "Stage this new file")
            } else if model.isStagedSource {
                button("Unstage Hunk", symbol: "minus.circle", action: .unstage, help: "Remove this hunk from the index")
            } else {
                button("Stage Hunk", symbol: "plus.circle", action: .stage, help: "Add this hunk to the index")
                button("Discard Hunk", symbol: "arrow.uturn.backward", action: .discard, help: "Throw away this hunk's changes",
                       tint: Palette.deletion)
            }
        }
        .padding(.horizontal, 4)
        .frame(height: 16)
        .glassCapsule(interactive: true)
    }

    private func button(_ title: String, symbol: String, action: HunkAction, help: String, tint: Color? = nil) -> some View {
        Button { model.performHunk(action, entry) } label: {
            Label(title, systemImage: symbol)
                .appFont(.label, .medium)
                .padding(.horizontal, 4)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(tint ?? Palette.accent)
        .pointingHandCursor()
        .help(help)
    }
}

/// "⋯ 12 Unchanged Lines" pill.
struct CollapsedLinesRow: View {
    let count: Int
    let expand: () -> Void
    @State private var hover = false

    var body: some View {
        HStack(spacing: 10) {
            line
            Button(action: expand) {
                HStack(spacing: 5) {
                    Image(systemName: "ellipsis")
                    Text("\(count) Unchanged Lines")
                }
                .appFont(.caption, .medium)
                .foregroundStyle(hover ? .primary : .secondary)
                .padding(.horizontal, 10).padding(.vertical, 3)
                .glassCapsule(interactive: true)
            }
            .buttonStyle(.plain)
            .onHover { hover = $0 }
            .help("Show unchanged lines")
            line
        }
        .padding(.horizontal, 12)
        .frame(height: 28)
        .frame(maxWidth: .infinity)
    }

    private var line: some View {
        Rectangle().fill(Color.secondary.opacity(0.18)).frame(height: 1)
    }
}

enum DiffPaneSide { case a, b }

/// Attributed code text: syntax colours (foreground) combined with word-level emphasis (background).
private func codeText(_ cell: DiffCell, emphasisColor: Color) -> Text {
    let segs = cell.emphasis.flatMap { $0.contains(where: \.emphasized) ? $0 : nil }
    let spans = cell.syntax.flatMap { $0.isEmpty ? nil : $0 }
    guard segs != nil || spans != nil else { return Text(verbatim: cell.text) }

    let u = Array(cell.text.utf16)
    // Cut points: every span / segment boundary (UTF-16 offsets).
    var cuts: Set<Int> = [0, u.count]
    for sp in spans ?? [] { cuts.insert(min(sp.start, u.count)); cuts.insert(min(sp.end, u.count)) }
    var emphRanges: [Range<Int>] = []
    if let segs {
        var pos = 0
        for seg in segs {
            let n = seg.text.utf16.count
            if seg.emphasized { emphRanges.append(pos..<min(pos + n, u.count)) }
            pos += n
            cuts.insert(min(pos, u.count))
        }
    }
    let sorted = cuts.sorted()
    var spanIdx = 0, emphIdx = 0
    var out = AttributedString()
    for i in 0..<(sorted.count - 1) {
        let lo = sorted[i], hi = sorted[i + 1]
        guard lo < hi else { continue }
        var part = AttributedString(String(decoding: u[lo..<hi], as: UTF16.self))
        while let sp = spans, spanIdx < sp.count, sp[spanIdx].end <= lo { spanIdx += 1 }
        if let sp = spans, spanIdx < sp.count, sp[spanIdx].start <= lo, let color = Palette.syntax(sp[spanIdx].token) {
            part.foregroundColor = color
        }
        while emphIdx < emphRanges.count, emphRanges[emphIdx].upperBound <= lo { emphIdx += 1 }
        if emphIdx < emphRanges.count, emphRanges[emphIdx].lowerBound <= lo { part.backgroundColor = emphasisColor }
        out += part
    }
    return Text(out)
}

/// The attributed code of one cell. `Equatable` so SwiftUI never re-diffs (character by character) or rebuilds
/// the attributed string unless the cell itself changed.
private struct CodeText: View, Equatable {
    let cell: DiffCell
    let emphasisColor: Color

    var body: some View { codeText(cell, emphasisColor: emphasisColor) }
}

/// Code text that is clipped and horizontally offset (no wrap) or wrapping.
/// The horizontal offset is read here (not in the row) so a scroll tick only re-runs this tiny body;
/// the `CodeText` inside is skipped.
private struct CodeLine: View {
    let cell: DiffCell
    let emphasisColor: Color
    let model: DiffViewModel
    let wrap: Bool

    var body: some View {
        let text = CodeText(cell: cell, emphasisColor: emphasisColor).equatable()
        if wrap {
            text.font(DiffMetrics.codeFont)
                .fixedSize(horizontal: false, vertical: true)
                .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, 1)
                .padding(.trailing, 6)
        } else {
            Color.clear
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .overlay(alignment: .leading) {
                    text.font(DiffMetrics.codeFont)
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                        .offset(x: -model.horizontalOffset)
                }
                .clipped()
        }
    }
}

struct SideBySideRowView: View {
    let row: DiffRow
    let block: DiffBlock?
    let model: DiffViewModel
    let metrics: DiffMetrics

    var body: some View {
        let isCurrent = row.block != nil && row.block == model.currentChange
        let wrap = model.wrapLines
        HStack(spacing: 0) {
            pane(.a, cell: row.left, isCurrent: isCurrent, wrap: wrap)
            DiffConnectorCell(row: row, block: block, isCurrent: isCurrent, wrap: wrap, metrics: metrics)
                .frame(width: metrics.connectorWidth)
                .frame(maxHeight: .infinity)
            pane(.b, cell: row.right, isCurrent: isCurrent, wrap: wrap)
        }
        .frame(maxWidth: .infinity)
        .frame(minHeight: metrics.rowHeight)
        .frame(height: wrap ? nil : metrics.rowHeight)
        .fixedSize(horizontal: false, vertical: wrap)
    }

    private func pane(_ side: DiffPaneSide, cell: DiffCell?, isCurrent: Bool, wrap: Bool) -> some View {
        let color = block.map { DiffMetrics.color($0.kind) }
        let sideCount = block.map { side == .a ? $0.leftCount : $0.rightCount } ?? 0
        let marker: String = {
            guard row.block != nil, cell != nil else { return "" }
            switch row.kind {
            case .modified: return "~"
            case .added: return "+"
            case .deleted: return "−"
            case .unchanged: return ""
            }
        }()
        return HStack(spacing: 0) {
            Text(cell.map { String($0.number) } ?? "")
                .font(DiffMetrics.gutterFont)
                .foregroundStyle(color.map { AnyShapeStyle($0) } ?? AnyShapeStyle(.tertiary))
                .frame(width: metrics.gutterWidth, alignment: .trailing)
            Text(marker)
                .appFont(.caption, .bold, design: .monospaced)
                .foregroundStyle(color ?? .secondary)
                .frame(width: metrics.markerWidth)
            if let cell {
                CodeLine(cell: cell, emphasisColor: (color ?? .clear).opacity(0.30), model: model, wrap: wrap)
            } else {
                Spacer(minLength: 0)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background {
            if let color, cell != nil {
                color.opacity(isCurrent ? 0.24 : 0.12)
            } else if row.block != nil {
                Color.secondary.opacity(0.03)
            }
        }
        .overlay(alignment: .top) {
            if let color, row.indexInBlock == 0 {
                color.opacity(isCurrent ? 0.9 : 0.5).frame(height: sideCount == 0 ? 1.5 : 1)
            }
        }
        .overlay(alignment: .bottom) {
            if let color, sideCount > 0, row.indexInBlock == sideCount - 1 {
                color.opacity(isCurrent ? 0.9 : 0.5).frame(height: 1)
            }
        }
        .clipped()
    }
}

/// A row only depends on its data and on the model properties it reads (tracked by Observation), never on
/// the width, so `.equatable()` lets SwiftUI skip it while the pane is being resized.
extension SideBySideRowView: Equatable {
    static func == (l: Self, r: Self) -> Bool {
        l.row == r.row && l.block == r.block && l.metrics == r.metrics && l.model === r.model
    }
}

/// The ribbon between panes: each row draws its slice of the block's curved shape.
struct DiffConnectorCell: View {
    let row: DiffRow
    let block: DiffBlock?
    let isCurrent: Bool
    let wrap: Bool
    let metrics: DiffMetrics

    var body: some View {
        Canvas { ctx, size in
            guard let block else { return }
            let color = DiffMetrics.color(block.kind)
            if wrap {
                ctx.fill(Path(CGRect(origin: .zero, size: size)), with: .color(color.opacity(isCurrent ? 0.3 : 0.18)))
                return
            }
            let h = metrics.rowHeight
            let w = size.width
            let top = -CGFloat(row.indexInBlock) * h
            let lh = CGFloat(block.leftCount) * h
            let rh = CGFloat(block.rightCount) * h
            var shape = Path()
            shape.move(to: CGPoint(x: 0, y: top))
            shape.addLine(to: CGPoint(x: w, y: top))
            shape.addLine(to: CGPoint(x: w, y: top + rh))
            shape.addCurve(to: CGPoint(x: 0, y: top + lh),
                           control1: CGPoint(x: w * 0.5, y: top + rh),
                           control2: CGPoint(x: w * 0.5, y: top + lh))
            shape.closeSubpath()
            ctx.fill(shape, with: .color(color.opacity(isCurrent ? 0.34 : 0.2)))
            var edges = Path()
            edges.move(to: CGPoint(x: 0, y: top + 0.5))
            edges.addLine(to: CGPoint(x: w, y: top + 0.5))
            edges.move(to: CGPoint(x: w, y: top + rh))
            edges.addCurve(to: CGPoint(x: 0, y: top + lh),
                           control1: CGPoint(x: w * 0.5, y: top + rh),
                           control2: CGPoint(x: w * 0.5, y: top + lh))
            ctx.stroke(edges, with: .color(color.opacity(isCurrent ? 0.95 : 0.6)), lineWidth: 1)
        }
        .overlay(alignment: .leading) { Color.secondary.opacity(0.15).frame(width: 1) }
        .overlay(alignment: .trailing) { Color.secondary.opacity(0.15).frame(width: 1) }
        .clipped()
    }
}

/// Single-column row (unified and blocks modes).
struct UnifiedRowView: View {
    let row: DiffRow
    let block: DiffBlock?
    let model: DiffViewModel
    let metrics: DiffMetrics
    let blocksStyle: Bool

    var body: some View {
        let isCurrent = row.block != nil && row.block == model.currentChange
        let wrap = model.wrapLines
        let lineColor: Color? = row.kind == .deleted ? Palette.deletion : (row.kind == .added ? Palette.addition : nil)
        let tint: Color? = blocksStyle ? block.map { DiffMetrics.color($0.kind) } : lineColor
        let cell = row.right ?? row.left
        HStack(spacing: 0) {
            if blocksStyle {
                BlockBracket(row: row, block: block, isCurrent: isCurrent)
                    .frame(width: metrics.bracketWidth)
                    .frame(maxHeight: .infinity)
            }
            Text(row.left.map { String($0.number) } ?? "")
                .font(DiffMetrics.gutterFont)
                .foregroundStyle(row.kind == .deleted ? AnyShapeStyle(Palette.deletion) : AnyShapeStyle(.tertiary))
                .frame(width: metrics.gutterWidth, alignment: .trailing)
            Text(row.right.map { String($0.number) } ?? "")
                .font(DiffMetrics.gutterFont)
                .foregroundStyle(row.kind == .added ? AnyShapeStyle(Palette.addition) : AnyShapeStyle(.tertiary))
                .frame(width: metrics.gutterWidth, alignment: .trailing)
            Text(row.kind == .added ? "+" : (row.kind == .deleted ? "−" : ""))
                .appFont(.caption, .bold, design: .monospaced)
                .foregroundStyle(lineColor ?? .secondary)
                .frame(width: metrics.markerWidth)
            if let cell {
                CodeLine(cell: cell, emphasisColor: (lineColor ?? .clear).opacity(0.32), model: model, wrap: wrap)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .frame(minHeight: metrics.rowHeight)
        .frame(height: wrap ? nil : metrics.rowHeight)
        .fixedSize(horizontal: false, vertical: wrap)
        .background {
            if let tint { tint.opacity(isCurrent ? 0.24 : 0.12) }
        }
        .overlay(alignment: .top) {
            if blocksStyle, let tint, row.indexInBlock == 0 { tint.opacity(0.5).frame(height: 1) }
        }
        .overlay(alignment: .bottom) {
            if blocksStyle, let tint, let block, row.indexInBlock == block.leftCount + block.rightCount - 1 {
                tint.opacity(0.5).frame(height: 1)
            }
        }
        .clipped()
    }
}

extension UnifiedRowView: Equatable {
    static func == (l: Self, r: Self) -> Bool {
        l.row == r.row && l.block == r.block && l.metrics == r.metrics && l.model === r.model && l.blocksStyle == r.blocksStyle
    }
}

/// Bracket in blocks mode linking a block's A part (top) to its B part (bottom).
struct BlockBracket: View {
    let row: DiffRow
    let block: DiffBlock?
    let isCurrent: Bool

    var body: some View {
        Canvas { ctx, size in
            guard let block else { return }
            let total = block.leftCount + block.rightCount
            let i = row.indexInBlock
            let x = size.width * 0.55
            let isA = i < block.leftCount
            let color = isA ? Palette.deletion : Palette.addition
            let opacity = isCurrent ? 1.0 : 0.75
            var p = Path()
            let y0: CGFloat = i == 0 ? size.height * 0.5 : 0
            let y1: CGFloat = i == total - 1 ? size.height * 0.5 : size.height
            if i == 0 {
                p.move(to: CGPoint(x: size.width, y: y0))
                p.addQuadCurve(to: CGPoint(x: x, y: y0 + 5), control: CGPoint(x: x, y: y0))
            } else {
                p.move(to: CGPoint(x: x, y: y0))
            }
            if i == total - 1 {
                p.addLine(to: CGPoint(x: x, y: y1 - 5))
                p.addQuadCurve(to: CGPoint(x: size.width, y: y1), control: CGPoint(x: x, y: y1))
            } else {
                p.addLine(to: CGPoint(x: x, y: y1))
            }
            ctx.stroke(p, with: .color(color.opacity(opacity)), style: StrokeStyle(lineWidth: 2, lineCap: .round))
            // Junction between the A and B halves of a modified block.
            if block.kind == .modified, i == block.leftCount {
                let r: CGFloat = 3
                ctx.fill(Path(ellipseIn: CGRect(x: x - r, y: -r, width: 2 * r, height: 2 * r)),
                         with: .color(Palette.modification))
            }
        }
    }
}

// MARK: - Breadcrumbs

struct DiffBreadcrumbBar: View {
    let model: DiffViewModel

    var body: some View {
        HStack(spacing: 0) {
            crumb(label: "A", side: model.sideA, info: model.infoA, active: false)
            Divider()
            crumb(label: "B", side: model.sideB, info: model.infoB, active: true)
        }
        .frame(height: 30)
        .background(Palette.surface)
    }

    private func crumb(label: String, side: DiffSide, info: DiffSideInfo?, active: Bool) -> some View {
        HStack(spacing: 7) {
            SideMarker(label: label, active: true, color: active ? Palette.accent : Color.secondary)
            Text(pathText(side))
                .lineLimit(1)
                .truncationMode(.head)
                .help("\(side.path) — \(side.revision.label)")
            if let info, !info.exists {
                Text(label == "A" ? "Not present (new file)" : "Not present (deleted)")
                    .appFont(.micro, .medium)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 6).padding(.vertical, 1)
                    .background(Color.secondary.opacity(0.12), in: Capsule())
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 10)
        .frame(maxWidth: .infinity)
    }

    private func pathText(_ side: DiffSide) -> AttributedString {
        var s = AttributedString()
        let comps = side.path.split(separator: "/").map(String.init)
        for (i, c) in comps.enumerated() {
            var part = AttributedString(c)
            if i == comps.count - 1 {
                part.font = .system(size: 12, weight: .semibold)
            } else {
                part.font = .system(size: 12)
                part.foregroundColor = .secondary
            }
            s += part
            if i < comps.count - 1 {
                var sep = AttributedString("  ›  ")
                sep.font = .system(size: 10)
                sep.foregroundColor = Color.secondary.opacity(0.6)
                s += sep
            }
        }
        var rev = AttributedString("  (\(side.revision.label))")
        rev.font = .system(size: 11, design: .monospaced)
        rev.foregroundColor = .secondary
        s += rev
        return s
    }
}

// MARK: - Bottom bar

struct DiffBottomBar: View {
    @Bindable var model: DiffViewModel
    var showsModePicker: Bool

    var body: some View {
        HStack(spacing: 8) {
            Toggle(isOn: $model.ignoreWhitespace) {
                Image(systemName: "text.word.spacing")
            }
            .toggleStyle(.button)
            .keyboardShortcut("i", modifiers: [.command, .option])
            .help("Ignore Whitespace (⌥⌘I)")
            Toggle(isOn: $model.wrapLines) {
                Image(systemName: "text.alignleft")
            }
            .toggleStyle(.button)
            .keyboardShortcut("w", modifiers: [.command, .option])
            .help("Wrap Lines (⌥⌘W)")
            Button { model.expandAll() } label: { Image(systemName: "rectangle.expand.vertical") }
                .help("Show All Unchanged Lines")
            Button { model.collapseAll() } label: { Image(systemName: "rectangle.compress.vertical") }
                .help("Collapse Unchanged Lines")
            if showsModePicker {
                Picker("Layout", selection: $model.mode) {
                    ForEach(DiffViewMode.allCases) { m in
                        Image(systemName: m.symbol).help(m.title).tag(m)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
            }
            Spacer()
            if showsModePicker, model.document != nil {
                Text(model.subtitle)
                    .appFont(.micro)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Divider().frame(height: 14)
            }
            Text(model.changeCount == 0 ? "No Changes" : "Change \(model.currentChange + 1) of \(model.changeCount)")
                .appFont(.detail).monospacedDigit()
                .foregroundStyle(.secondary)
            ControlGroup {
                Button { model.previousChange() } label: { Image(systemName: "chevron.up") }
                    .keyboardShortcut(.upArrow, modifiers: .option)
                    .help(showsModePicker ? "Previous Change (⌥↑)" : "Previous Change (⌥↑ / ⌘↑)")
                    .disabled(model.currentChange <= 0)
                Button { model.nextChange() } label: { Image(systemName: "chevron.down") }
                    .keyboardShortcut(.downArrow, modifiers: .option)
                    .help(showsModePicker ? "Next Change (⌥↓)" : "Next Change (⌥↓ / ⌘↓)")
                    .disabled(model.currentChange >= model.changeCount - 1)
            }
            .fixedSize()
        }
        .controlSize(.small)
        .buttonStyle(.borderless)
        .padding(.horizontal, 10)
        .frame(height: 32)
        .background(Palette.surface)
        .background {
            // Alternate ⌘↑ / ⌘↓ shortcuts in standalone DiffWindow only (avoid hijacking TextEditor cursor keys in ChangesView).
            if !showsModePicker {
                Group {
                    Button("") { model.previousChange() }.keyboardShortcut(.upArrow, modifiers: .command)
                    Button("") { model.nextChange() }.keyboardShortcut(.downArrow, modifiers: .command)
                }
                .opacity(0)
                .frame(width: 0, height: 0)
                .accessibilityHidden(true)
            }
        }
    }
}

// MARK: - Horizontal scrolling

/// Captures horizontal scroll-wheel/trackpad deltas over its frame (both panes scroll together).
struct HorizontalWheelReader: NSViewRepresentable {
    var onDelta: (CGFloat) -> Void

    func makeNSView(context: Context) -> WheelView {
        let v = WheelView()
        v.onDelta = onDelta
        return v
    }

    func updateNSView(_ nsView: WheelView, context: Context) {
        nsView.onDelta = onDelta
    }

    static func dismantleNSView(_ nsView: WheelView, coordinator: ()) {
        nsView.removeMonitor()
    }

    final class WheelView: NSView {
        var onDelta: ((CGFloat) -> Void)?
        private var monitor: Any?

        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            removeMonitor()
            guard window != nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
                guard let self, let window = self.window, event.window === window else { return event }
                let p = self.convert(event.locationInWindow, from: nil)
                guard self.bounds.contains(p) else { return event }
                let dx = event.scrollingDeltaX, dy = event.scrollingDeltaY
                if abs(dx) > abs(dy), dx != 0 {
                    self.onDelta?(event.hasPreciseScrollingDeltas ? dx : dx * 8)
                    return nil
                }
                return event
            }
        }

        func removeMonitor() {
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
        }

        deinit { if let monitor { NSEvent.removeMonitor(monitor) } }
    }
}
