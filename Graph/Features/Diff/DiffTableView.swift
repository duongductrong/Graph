import SwiftUI
import AppKit

/// Everything the diff table renders, captured on each SwiftUI update.
struct DiffTableSnapshot {
    let document: DiffDocument
    /// `DiffViewModel.resultVersion`: changes whenever `document` or `hunkEntries` were replaced.
    let version: Int
    let mode: DiffViewMode
    let expanded: Set<Int>
    let wrap: Bool
    let horizontalOffset: CGFloat
    let currentChange: Int
    let scrollRequest: Int
    let hunkEntries: [Int: HunkEntry]

    var layout: DiffLayout { mode == .sideBySide ? document.sideBySide : document.unified }
    var style: DiffRowStyle { DiffRowStyle(mode: mode, wrap: wrap, metrics: DiffMetrics(document: document)) }
}

/// Virtualized diff rows. An `NSTableView` recycles a viewport-sized pool of cells that draw with CoreText, so
/// scrolling, panning, resizing and jumping between changes cost O(visible rows) however long the file is.
struct DiffTableView: NSViewRepresentable {
    let snapshot: DiffTableSnapshot
    let model: DiffViewModel

    func makeCoordinator() -> Coordinator { Coordinator(snapshot: snapshot, model: model) }

    func makeNSView(context: Context) -> NSScrollView {
        let scrollView = NSScrollView()
        scrollView.drawsBackground = false
        scrollView.borderType = .noBorder
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.automaticallyAdjustsContentInsets = false
        scrollView.contentInsets = NSEdgeInsets(top: 0, left: 0, bottom: Coordinator.bottomPadding, right: 0)
        scrollView.contentView.drawsBackground = false

        let table = DiffNSTableView()
        table.style = .plain
        table.headerView = nil
        table.backgroundColor = .clear
        table.intercellSpacing = .zero
        table.gridStyleMask = []
        table.selectionHighlightStyle = .none
        table.focusRingType = .none
        table.refusesFirstResponder = true
        table.allowsColumnResizing = false
        table.columnAutoresizingStyle = .uniformColumnAutoresizingStyle
        table.setAccessibilityLabel("Diff")
        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("DiffColumn"))
        column.resizingMask = .autoresizingMask
        table.addTableColumn(column)

        scrollView.documentView = table
        table.sizeLastColumnToFit()
        context.coordinator.attach(table, scrollView: scrollView)
        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        context.coordinator.apply(snapshot, model: model)
    }

    /// Takes whatever it is offered. Without this SwiftUI asks AppKit for a fitting size on every resize.
    func sizeThatFits(_ proposal: ProposedViewSize, nsView: NSScrollView, context: Context) -> CGSize? {
        proposal.replacingUnspecifiedDimensions()
    }

    static func dismantleNSView(_ scrollView: NSScrollView, coordinator: Coordinator) {
        coordinator.detach()
    }

    // MARK: Coordinator

    @MainActor
    final class Coordinator: NSObject, NSTableViewDataSource, NSTableViewDelegate {
        static let bottomPadding: CGFloat = 24

        private(set) var snapshot: DiffTableSnapshot
        private(set) var items = DiffItemList()
        private var style: DiffRowStyle
        private var model: DiffViewModel
        private weak var table: NSTableView?
        private weak var scrollView: NSScrollView?
        private var observer: NSObjectProtocol?
        /// Columns the wrapped row heights were computed for.
        private var wrapColumns = 0
        /// A jump to the current change waiting for the view to get a size.
        private var pendingScroll: Bool?
        private var widthUpdateScheduled = false
        /// Re-measures the off-screen rows once a resize settles.
        private var reheightTask: Task<Void, Never>?

        init(snapshot: DiffTableSnapshot, model: DiffViewModel) {
            self.snapshot = snapshot
            self.style = snapshot.style
            self.model = model
            self.items = DiffItemList(layout: snapshot.layout, expanded: snapshot.expanded)
        }

        func attach(_ table: NSTableView, scrollView: NSScrollView) {
            self.table = table
            self.scrollView = scrollView
            wrapColumns = style.wrapColumns(width: table.bounds.width)
            table.dataSource = self
            table.delegate = self
            table.reloadData()
            // The initial position is the current change, once there is a viewport to place it in.
            pendingScroll = false
            scrollView.contentView.postsFrameChangedNotifications = true
            observer = NotificationCenter.default.addObserver(
                forName: NSView.frameDidChangeNotification, object: scrollView.contentView, queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated { self?.scheduleSizeUpdate() }
            }
            scheduleSizeUpdate()
        }

        func detach() {
            reheightTask?.cancel()
            if let observer { NotificationCenter.default.removeObserver(observer) }
            observer = nil
        }

        func apply(_ new: DiffTableSnapshot, model: DiffViewModel) {
            let old = snapshot
            let modelChanged = model !== self.model
            self.model = model
            snapshot = new
            guard table != nil else { return }

            let newDocument = modelChanged || old.version != new.version
            if newDocument || old.mode != new.mode || old.wrap != new.wrap { style = new.style }

            if old.mode != new.mode {
                rebuildItems()
                reload()
                pendingScroll = false
                scheduleSizeUpdate()
            } else if newDocument {
                // The scroll position stays put (staging a hunk reloads in place). When only colours arrived,
                // the rows are the same and repainting the visible ones is enough.
                let previous = items
                rebuildItems()
                if previous == items, !new.wrap, !modelChanged { refreshVisibleRows() }
                else { reload() }
            } else if old.expanded != new.expanded {
                updateFolds(from: old.expanded)
            } else if old.wrap != new.wrap {
                let anchor = topAnchor()
                reload()
                restore(anchor)
            } else if old.horizontalOffset != new.horizontalOffset || old.currentChange != new.currentChange {
                refreshVisibleRows()
            }

            if old.scrollRequest != new.scrollRequest { scrollToCurrentChange(animated: true) }
        }

        private func rebuildItems() {
            items = DiffItemList(layout: snapshot.layout, expanded: snapshot.expanded)
        }

        private func reload() {
            guard let table else { return }
            reheightTask?.cancel()
            wrapColumns = style.wrapColumns(width: table.bounds.width)
            table.reloadData()
        }

        /// Reconfigures the rows that exist; cells whose inputs did not change do not redraw.
        private func refreshVisibleRows() {
            table?.enumerateAvailableRowViews { [weak self] rowView, position in
                guard let self, position < self.items.count else { return }
                switch rowView.view(atColumn: 0) {
                case let cell as DiffCodeCellView: self.configure(cell, at: position)
                case let cell as DiffFoldCellView: self.configure(cell, at: position)
                default: break
                }
            }
        }

        private func updateFolds(from old: Set<Int>) {
            guard let table else { return }
            let opened = snapshot.expanded.subtracting(old)
            // One fold opened: splice its rows in, which leaves everything above exactly where it is.
            if opened.count == 1, old.isSubset(of: snapshot.expanded), let fold = opened.first,
               let position = items.items.firstIndex(of: .collapsed(fold)) {
                let before = items.count
                rebuildItems()
                let inserted = items.count - before + 1
                table.beginUpdates()
                table.removeRows(at: IndexSet(integer: position), withAnimation: [])
                table.insertRows(at: IndexSet(integersIn: position..<(position + inserted)),
                                 withAnimation: inserted <= 200 ? .effectFade : [])
                table.endUpdates()
            } else {
                let anchor = topAnchor()
                rebuildItems()
                reload()
                restore(anchor)
            }
        }

        // MARK: Data source

        func numberOfRows(in tableView: NSTableView) -> Int { items.count }

        func tableView(_ tableView: NSTableView, heightOfRow position: Int) -> CGFloat {
            switch items[position] {
            case .collapsed: DiffMetrics.foldHeight
            case .row(let i): style.rowHeight(snapshot.layout.rows[i], wrapColumns: wrapColumns)
            }
        }

        func tableView(_ tableView: NSTableView, shouldSelectRow row: Int) -> Bool { false }

        func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? {
            tableView.makeView(withIdentifier: DiffTableRowView.reuseIdentifier, owner: nil) as? NSTableRowView
                ?? DiffTableRowView()
        }

        func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row position: Int) -> NSView? {
            switch items[position] {
            case .collapsed:
                let cell = tableView.makeView(withIdentifier: DiffFoldCellView.reuseIdentifier, owner: nil) as? DiffFoldCellView
                    ?? DiffFoldCellView()
                configure(cell, at: position)
                return cell
            case .row:
                let cell = tableView.makeView(withIdentifier: DiffCodeCellView.reuseIdentifier, owner: nil) as? DiffCodeCellView
                    ?? DiffCodeCellView()
                configure(cell, at: position)
                return cell
            }
        }

        private func configure(_ cell: DiffFoldCellView, at position: Int) {
            guard case .collapsed(let fold) = items[position] else { return }
            let count = snapshot.layout.collapsible[fold].count
            cell.configure(fold: fold, count: count) { [weak self] in
                _ = self?.model.expanded.insert(fold)
            }
        }

        private func configure(_ cell: DiffCodeCellView, at position: Int) {
            guard case .row(let i) = items[position] else { return }
            let row = snapshot.layout.rows[i]
            let block = row.block.map { snapshot.document.blocks[$0] }
            let hunk = row.indexInBlock == 0 ? row.block.flatMap { snapshot.hunkEntries[$0] } : nil
            cell.configure(DiffCodeCellView.Content(row: row, block: block, style: style,
                                                    isCurrent: row.block != nil && row.block == snapshot.currentChange,
                                                    horizontalOffset: snapshot.wrap ? 0 : snapshot.horizontalOffset),
                           hunk: hunk, model: model)
        }

        // MARK: Sizing

        /// Width changes arrive during layout; the table is only touched after that pass.
        private func scheduleSizeUpdate() {
            guard !widthUpdateScheduled else { return }
            widthUpdateScheduled = true
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.widthUpdateScheduled = false
                self.sizeDidChange()
            }
        }

        private func sizeDidChange() {
            guard let table, let scrollView, scrollView.contentView.bounds.width > 1 else { return }
            if snapshot.wrap {
                // Rows only change height when a whole column is gained or lost.
                let columns = style.wrapColumns(width: table.bounds.width)
                if columns != wrapColumns {
                    wrapColumns = columns
                    // A drag changes the width every frame: re-measure what is on screen now, the rest once it settles.
                    let visible = table.rows(in: table.visibleRect)
                    let lower = max(0, visible.location - 20), upper = min(items.count, NSMaxRange(visible) + 20)
                    if lower < upper { reheight(IndexSet(integersIn: lower..<upper)) }
                    reheightTask?.cancel()
                    reheightTask = Task { [weak self] in
                        try? await Task.sleep(for: .milliseconds(120))
                        guard !Task.isCancelled, let self else { return }
                        self.reheight(IndexSet(integersIn: 0..<self.items.count))
                    }
                }
            }
            if let animated = pendingScroll, scrollView.contentView.bounds.height > 1 {
                pendingScroll = nil
                scrollToCurrentChange(animated: animated)
            }
        }

        /// Asks for new heights, keeping the line at the top of the viewport where it is.
        private func reheight(_ positions: IndexSet) {
            guard let table else { return }
            let anchor = topAnchor()
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0
                table.noteHeightOfRows(withIndexesChanged: positions)
            }
            restore(anchor)
        }

        // MARK: Scrolling

        private func scrollToCurrentChange(animated: Bool) {
            guard let table, let scrollView, snapshot.document.blocks.indices.contains(snapshot.currentChange) else { return }
            guard scrollView.contentView.bounds.height > 1 else {
                pendingScroll = animated
                return
            }
            let block = snapshot.document.blocks[snapshot.currentChange]
            let first = snapshot.mode == .sideBySide ? block.rows.lowerBound : block.unifiedRows.lowerBound
            guard let position = items.position(ofRow: first), position < table.numberOfRows else { return }
            let rect = table.rect(ofRow: position)
            // The change lands a little under a third of the way down.
            scroll(to: rect.minY + 0.3 * rect.height - 0.3 * scrollView.contentView.bounds.height, animated: animated)
        }

        private func scroll(to y: CGFloat, animated: Bool) {
            guard let table, let scrollView, table.numberOfRows > 0 else { return }
            let clip = scrollView.contentView
            let height = table.rect(ofRow: table.numberOfRows - 1).maxY + Self.bottomPadding
            let target = NSPoint(x: 0, y: min(max(0, y), max(0, height - clip.bounds.height)))
            guard abs(target.y - clip.bounds.origin.y) > 0.5 else { return }
            if animated {
                NSAnimationContext.runAnimationGroup { context in
                    context.duration = 0.25
                    context.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                    clip.animator().setBoundsOrigin(target)
                } completionHandler: { [weak scrollView] in
                    MainActor.assumeIsolated {
                        if let scrollView { scrollView.reflectScrolledClipView(scrollView.contentView) }
                    }
                }
            } else {
                clip.scroll(to: target)
                scrollView.reflectScrolledClipView(clip)
            }
        }

        private struct Anchor {
            let row: Int
            let offset: CGFloat
        }

        /// The source row at the top of the viewport and how far into it the viewport starts.
        private func topAnchor() -> Anchor? {
            guard let table, let scrollView else { return nil }
            let top = scrollView.contentView.bounds.minY
            let position = table.row(at: NSPoint(x: 1, y: max(0, top) + 0.5))
            guard position >= 0, position < items.count else { return nil }
            return Anchor(row: items.rows(of: items[position]).lowerBound, offset: top - table.rect(ofRow: position).minY)
        }

        private func restore(_ anchor: Anchor?) {
            guard let table, let anchor, let position = items.position(ofRow: anchor.row),
                  position < table.numberOfRows else { return }
            let rect = table.rect(ofRow: position)
            scroll(to: rect.minY + min(anchor.offset, rect.height), animated: false)
        }
    }
}

// MARK: - AppKit views

final class DiffNSTableView: NSTableView {
    override var isOpaque: Bool { false }

    /// Lets the SwiftUI buttons inside rows (hunk actions, folds) take clicks directly.
    override func validateProposedFirstResponder(_ responder: NSResponder, for event: NSEvent?) -> Bool { true }
}

final class DiffTableRowView: NSTableRowView {
    static let reuseIdentifier = NSUserInterfaceItemIdentifier("DiffRowView")

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        identifier = Self.reuseIdentifier
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override var isOpaque: Bool { false }
    override func drawBackground(in dirtyRect: NSRect) {}
    override func drawSelection(in dirtyRect: NSRect) {}
    override func drawSeparator(in dirtyRect: NSRect) {}
}

/// One recycled line of code, drawn with CoreText. Only hunk-start rows carry a (SwiftUI) action bar.
final class DiffCodeCellView: NSView {
    static let reuseIdentifier = NSUserInterfaceItemIdentifier("DiffCodeCell")

    struct Content: Equatable {
        var row: DiffRow
        var block: DiffBlock?
        var style: DiffRowStyle
        var isCurrent: Bool
        var horizontalOffset: CGFloat
    }

    private(set) var content: Content?
    private let cache = DiffRowRenderer.TextCache()
    private var hunkBar: HunkActionBarView?
    private(set) var hunk: HunkEntry?
    private weak var hunkModel: DiffViewModel?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        identifier = Self.reuseIdentifier
        wantsLayer = true
        layerContentsRedrawPolicy = .onSetNeedsDisplay
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override var isFlipped: Bool { true }
    override var isOpaque: Bool { false }

    func configure(_ content: Content, hunk: HunkEntry?, model: DiffViewModel) {
        if self.content != content {
            if self.content?.row != content.row || self.content?.style != content.style { cache.removeAll() }
            self.content = content
            needsDisplay = true
        }
        if let hunk {
            let bar = hunkBar ?? {
                let bar = HunkActionBarView()
                bar.perform = { [weak self] action in
                    guard let self, let hunk = self.hunk else { return }
                    self.hunkModel?.performHunk(action, hunk)
                }
                addSubview(bar)
                hunkBar = bar
                return bar
            }()
            let kind = HunkActionBarView.Kind(entry: hunk, stagedSource: model.isStagedSource)
            if bar.kind != kind || bar.isHidden { needsLayout = true }
            bar.configure(kind)
            bar.isHidden = false
            hunkModel = model
            self.hunk = hunk
        } else {
            hunkBar?.isHidden = true
            self.hunk = nil
        }
    }

    override func layout() {
        super.layout()
        guard let hunkBar, !hunkBar.isHidden, let kind = hunkBar.kind else { return }
        let size = HunkActionBarView.size(for: kind)
        hunkBar.frame = CGRect(x: max(0, bounds.width - size.width - Spacing.huge), y: 1, width: size.width, height: size.height)
    }

    override func setFrameSize(_ newSize: NSSize) {
        let changed = newSize != frame.size
        super.setFrameSize(newSize)
        if changed {
            needsLayout = true
            needsDisplay = true
        }
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        cache.removeAll()        // the text colours are baked into the CoreText lines
        needsDisplay = true
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let content, let ctx = NSGraphicsContext.current?.cgContext else { return }
        ctx.saveGState()
        ctx.clip(to: bounds)
        DiffRowRenderer(row: content.row, block: content.block, style: content.style, isCurrent: content.isCurrent,
                        horizontalOffset: content.horizontalOffset)
            .draw(in: bounds, cache: cache, ctx: ctx)
        ctx.restoreGState()
    }

    // MARK: Accessibility

    private var showsHunk: Bool { hunkBar?.isHidden == false }

    override func isAccessibilityElement() -> Bool { !showsHunk }
    override func accessibilityRole() -> NSAccessibility.Role? { showsHunk ? .group : .staticText }
    override func accessibilityValue() -> Any? { accessibilityText }
    override func accessibilityLabel() -> String? { accessibilityText }

    private var accessibilityText: String? {
        guard let row = content?.row else { return nil }
        var parts: [String] = []
        if let left = row.left, row.kind != .unchanged {
            parts.append("\(row.kind == .modified ? "Old" : "Removed") line \(left.number): \(left.text)")
        }
        if let right = row.right {
            let label = switch row.kind {
            case .unchanged: "Line"
            case .modified: "New line"
            case .added, .deleted: "Added line"
            }
            parts.append("\(label) \(right.number): \(right.text)")
        }
        return parts.joined(separator: ". ")
    }
}
