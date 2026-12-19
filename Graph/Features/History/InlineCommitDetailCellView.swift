import AppKit
import CoreText

/// Loading state for the files pane of an inline commit detail row.
enum InlineCommitFilesState: Equatable {
    case loading
    case loaded([CommitFile])
    case failed(String)
}

struct InlineCommitDetailCallbacks {
    let onClose: () -> Void
    let onCopySHA: (String) -> Void
    let onSelectParent: (String) -> Void
    let onOpenFileDiff: (String, String) -> Void
    let onToggleFilesViewMode: () -> Void
    let onSwitchToRightPanel: () -> Void
    var onReviewMerge: () -> Void = {}
}

// MARK: - Unified Liquid Glass Expanded Commit Cell (Pure AppKit)

/// Pure-AppKit expanded commit row that seamlessly fuses the commit row header and its inline detail body
/// inside one continuous Liquid Glass card (`GlassBackgroundView`), while keeping the git graph lanes flowing
/// uninterrupted down the left gutter. Zero SwiftUI hosting views inside scrolling rows.
@MainActor
final class InlineCommitDetailCellView: NSView {
    static let reuseIdentifier = NSUserInterfaceItemIdentifier("InlineCommitDetailCell")

    private static let cardInsetX: CGFloat = 6
    static let cardTopInset: CGFloat = 2
    private static let cardBottomInset: CGFloat = 6
    private static let fileRowHeight: CGFloat = 24
    private static let rightHeaderHeight: CGFloat = 28

    private var currentCommitID: String?
    private var currentRow: CommitRowModel?
    private var columns = ColumnLayout(showGraph: true, graphWidth: 56, showDate: true, showAuthor: true)
    private var filesState: InlineCommitFilesState = .loading
    private var filesViewMode: CommitFilesViewMode = .tree
    private var uiScale: CGFloat = 1.0
    private var callbacks: InlineCommitDetailCallbacks?
    private var copyFeedbackTask: Task<Void, Never>?

    // Outer Liquid Glass panel wrapping both the commit header and inline detail body.
    private let glassCard = GlassBackgroundView(cornerRadius: Radius.panel)
    private let clippedSurface = ClippedGlassSurfaceView(cornerRadius: Radius.panel)

    // Seamless commit header strip inside the top of the glass card.
    private let headerStrip = InlineExpandedHeaderView()
    private let headerDivider = SoftDividerView()

    // Left pane: author avatar + metadata chips + commit message.
    private let leftScrollView = PassThroughScrollView()
    private let leftContentView = InlineCommitMetadataView()

    // Soft inset vertical divider between left and right panes.
    private let splitDivider = SoftDividerView()

    // Right pane: header + floating Liquid Glass action capsule + virtualized changed files well.
    private let rightContainer = FlippedContainerView()
    private let filesHeaderTitle = NSTextField(labelWithString: "Changed Files")
    private let filesAdditionsLabel = NSTextField(labelWithString: "")
    private let filesDeletionsLabel = NSTextField(labelWithString: "")

    private let actionCapsule = FlippedContainerView()
    private let copyButton: RowControlButton
    private let reviewMergeButton: RowControlButton
    private let viewModeButton: RowControlButton
    private let rightPanelButton: RowControlButton
    private let closeButton: RowControlButton

    private let filesWell = SubtleInsetWellView()
    private let filesScrollView = PassThroughScrollView()
    private let filesTableView = InlineCommitFilesTableView()
    private let filesStatusStack = FlippedContainerView()
    private let loadingSpinner = NSProgressIndicator()
    private let statusMessageLabel = NSTextField(labelWithString: "")

    // Unbroken graph lanes overlay (sits above the glass card so lines connect seamlessly across top/bottom edges).
    private let graphOverlay = InlineGraphOverlayView()

    // File list data source.
    private var displayRows: [CommitFileDisplayRow] = []

    override init(frame frameRect: NSRect) {
        // Same glyphs, sizes and tertiary colour as the inspector header's buttons.
        let iconFont = NSFont.systemFont(ofSize: AppFont.control.size, weight: .regular)
        let closeFont = NSFont.systemFont(ofSize: AppFont.heading.size, weight: .regular)
        copyButton = RowControlButton(title: "", symbol: "doc.on.doc", font: iconFont, symbolWeight: .regular, color: .tertiaryLabelColor)
        reviewMergeButton = RowControlButton(title: "", symbol: "arrow.triangle.merge", font: iconFont, symbolWeight: .regular, color: .tertiaryLabelColor)
        viewModeButton = RowControlButton(title: "", symbol: CommitFilesViewMode.tree.symbol, font: iconFont, symbolWeight: .regular, color: .tertiaryLabelColor)
        rightPanelButton = RowControlButton(title: "", symbol: "sidebar.right", font: iconFont, symbolWeight: .regular, color: .tertiaryLabelColor)
        closeButton = RowControlButton(title: "", symbol: "xmark.circle.fill", font: closeFont, symbolWeight: .regular, color: .tertiaryLabelColor)

        super.init(frame: frameRect)
        wantsLayer = true
        setupHierarchy()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        copyFeedbackTask?.cancel()
    }

    override var isFlipped: Bool { true }
    override var isOpaque: Bool { false }

    /// Frames are laid out by hand, so a size change (row height committed, column resize, reuse at a new
    /// width) must schedule `layout()`; otherwise the glass card keeps the frame from the previous size.
    override func setFrameSize(_ newSize: NSSize) {
        let changed = newSize != frame.size
        super.setFrameSize(newSize)
        if changed { needsLayout = true }
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        alphaValue = 1
    }

    // MARK: Setup

    private func setupHierarchy() {
        addSubview(glassCard)
        glassCard.contentView.addSubview(clippedSurface)

        clippedSurface.addSubview(headerStrip)
        clippedSurface.addSubview(headerDivider)

        configureScrollView(leftScrollView)
        leftScrollView.documentView = leftContentView
        clippedSurface.addSubview(leftScrollView)

        clippedSurface.addSubview(splitDivider)
        clippedSurface.addSubview(rightContainer)

        // Right pane header
        filesHeaderTitle.font = .systemFont(ofSize: AppFont.detail.size, weight: .semibold)
        filesHeaderTitle.textColor = .secondaryLabelColor
        filesHeaderTitle.lineBreakMode = .byTruncatingTail
        rightContainer.addSubview(filesHeaderTitle)

        let statFont = NSFont.monospacedSystemFont(ofSize: AppFont.detail.size, weight: .medium)
        filesAdditionsLabel.font = statFont
        filesAdditionsLabel.textColor = Palette.additionNS
        rightContainer.addSubview(filesAdditionsLabel)

        filesDeletionsLabel.font = statFont
        filesDeletionsLabel.textColor = Palette.deletionNS
        rightContainer.addSubview(filesDeletionsLabel)

        // Floating Liquid Glass action capsule
        rightContainer.addSubview(actionCapsule)
        for btn in [reviewMergeButton, copyButton, viewModeButton, rightPanelButton, closeButton] {
            btn.hoverColor = .labelColor
            btn.target = self
            actionCapsule.addSubview(btn)
        }
        copyButton.action = #selector(handleCopySHA)
        reviewMergeButton.action = #selector(handleReviewMerge)
        reviewMergeButton.toolTip = "Review Merge Resolution…"
        copyButton.toolTip = "Copy Commit SHA (⇧⌘C)"
        copyButton.setAccessibilityLabel("Copy Commit SHA")

        viewModeButton.action = #selector(handleToggleViewMode)
        viewModeButton.toolTip = "Toggle Tree / List View"
        viewModeButton.setAccessibilityLabel("Toggle Tree or List View")

        rightPanelButton.action = #selector(handleSwitchToRightPanel)
        rightPanelButton.toolTip = "Switch to Right Panel Inspector"
        rightPanelButton.setAccessibilityLabel("Switch to Right Panel Inspector")

        closeButton.action = #selector(handleClose)
        closeButton.toolTip = "Collapse Commit Details (Esc)"
        closeButton.setAccessibilityLabel("Collapse Commit Details")

        // Subtle inset well for the virtualized changed files table
        rightContainer.addSubview(filesWell)

        configureScrollView(filesScrollView)
        filesTableView.style = .plain
        filesTableView.headerView = nil
        filesTableView.backgroundColor = .clear
        filesTableView.usesAlternatingRowBackgroundColors = false
        filesTableView.intercellSpacing = .zero
        filesTableView.rowHeight = Self.fileRowHeight
        filesTableView.selectionHighlightStyle = .none
        filesTableView.gridStyleMask = []
        filesTableView.focusRingType = .none
        filesTableView.allowsEmptySelection = true
        filesTableView.allowsMultipleSelection = false
        filesTableView.columnAutoresizingStyle = .uniformColumnAutoresizingStyle

        let col = NSTableColumn(identifier: InlineCommitFileCellView.columnIdentifier)
        col.resizingMask = .autoresizingMask
        filesTableView.addTableColumn(col)
        filesTableView.dataSource = self
        filesTableView.delegate = self
        filesTableView.onClickRow = { [weak self] row in
            self?.handleFileRowClick(row)
        }
        filesTableView.onToolTipRow = { [weak self] row in
            self?.toolTipForFileRow(row) ?? ""
        }
        filesScrollView.documentView = filesTableView
        filesWell.addSubview(filesScrollView)

        // Loading / error / empty overlay
        loadingSpinner.style = .spinning
        loadingSpinner.controlSize = .small
        loadingSpinner.isDisplayedWhenStopped = false
        statusMessageLabel.font = .systemFont(ofSize: AppFont.control.size, weight: .regular)
        statusMessageLabel.textColor = .secondaryLabelColor
        statusMessageLabel.lineBreakMode = .byTruncatingTail
        filesStatusStack.addSubview(loadingSpinner)
        filesStatusStack.addSubview(statusMessageLabel)
        filesWell.addSubview(filesStatusStack)

        // Continuous graph overlay on top of the left edge of the glass card
        addSubview(graphOverlay)
    }

    private func configureScrollView(_ sv: NSScrollView) {
        sv.drawsBackground = false
        sv.backgroundColor = .clear
        sv.borderType = .noBorder
        sv.hasVerticalScroller = true
        sv.hasHorizontalScroller = false
        sv.autohidesScrollers = true
        sv.scrollerStyle = .overlay
        sv.contentView.drawsBackground = false
    }

    // MARK: Configuration

    func configure(
        row: CommitRowModel,
        columns: ColumnLayout,
        filesState: InlineCommitFilesState,
        filesViewMode: CommitFilesViewMode,
        uiScale: CGFloat = 1.0,
        callbacks: InlineCommitDetailCallbacks
    ) {
        self.callbacks = callbacks
        let commitChanged = currentCommitID != row.id || currentRow != row
        let columnsChanged = self.columns != columns
        let scaleChanged = self.uiScale != uiScale
        let filesChanged = self.filesState != filesState || self.filesViewMode != filesViewMode

        currentCommitID = row.id
        reviewMergeButton.isHidden = row.commit.parents.count != 2
        currentRow = row
        self.columns = columns
        self.filesState = filesState
        self.filesViewMode = filesViewMode
        self.uiScale = uiScale

        if scaleChanged {
            applyScale(uiScale)
        }

        if commitChanged || columnsChanged || scaleChanged {
            headerStrip.configure(row: row, columns: columns, cardInsetX: Self.cardInsetX, uiScale: uiScale)
            graphOverlay.configure(row: row, visible: columns.showGraph, uiScale: uiScale)
        }

        if commitChanged || scaleChanged {
            copyFeedbackTask?.cancel()
            resetCopyButtonIcon()
            leftContentView.configure(
                row: row,
                uiScale: uiScale,
                onSelectParent: { [weak self] sha in
                    self?.callbacks?.onSelectParent(sha)
                },
                onCopySHA: { [weak self] in
                    self?.handleCopySHA()
                }
            )
            if commitChanged {
                leftScrollView.contentView.scroll(to: .zero)
                leftScrollView.reflectScrolledClipView(leftScrollView.contentView)
            }
            needsLayout = true
        }

        if filesChanged || commitChanged || scaleChanged {
            updateViewModeButton()
            updateFilesPane()
        }

        if columnsChanged || scaleChanged {
            needsLayout = true
        }
    }

    private func applyScale(_ scale: CGFloat) {
        func sz(_ base: CGFloat) -> CGFloat { scale == 1 ? base : (base * scale).rounded() }
        filesHeaderTitle.font = .systemFont(ofSize: sz(AppFont.detail.size), weight: .semibold)
        let statFont = NSFont.monospacedSystemFont(ofSize: sz(AppFont.detail.size), weight: .medium)
        filesAdditionsLabel.font = statFont
        filesDeletionsLabel.font = statFont
        statusMessageLabel.font = .systemFont(ofSize: sz(AppFont.control.size), weight: .regular)
        filesTableView.rowHeight = scale == 1 ? Self.fileRowHeight : round(Self.fileRowHeight * scale)
    }

    private func updateViewModeButton() {
        let nextMode = filesViewMode.toggled
        let config = NSImage.SymbolConfiguration(pointSize: AppFont.control.size, weight: .regular)
        viewModeButton.image = NSImage(systemSymbolName: filesViewMode.symbol, accessibilityDescription: filesViewMode.title)?
            .withSymbolConfiguration(config)
        viewModeButton.toolTip = "Switch to \(nextMode.title)"
    }

    private func updateFilesPane() {
        switch filesState {
        case .loading:
            displayRows = []
            filesTableView.reloadData()
            filesHeaderTitle.stringValue = "Changed Files"
            filesAdditionsLabel.stringValue = ""
            filesDeletionsLabel.stringValue = ""
            filesScrollView.isHidden = true
            filesStatusStack.isHidden = false
            loadingSpinner.startAnimation(nil)
            statusMessageLabel.stringValue = "Loading files…"

        case .failed(let message):
            displayRows = []
            filesTableView.reloadData()
            filesHeaderTitle.stringValue = "Changed Files"
            filesAdditionsLabel.stringValue = ""
            filesDeletionsLabel.stringValue = ""
            filesScrollView.isHidden = true
            filesStatusStack.isHidden = false
            loadingSpinner.stopAnimation(nil)
            statusMessageLabel.stringValue = message

        case .loaded(let files):
            filesHeaderTitle.stringValue = "Changed Files (\(files.count))"
            let additions = files.reduce(0) { $0 + $1.additions }
            let deletions = files.reduce(0) { $0 + $1.deletions }
            filesAdditionsLabel.stringValue = additions > 0 ? "+\(additions)" : ""
            filesDeletionsLabel.stringValue = deletions > 0 ? "−\(deletions)" : ""

            if files.isEmpty {
                displayRows = []
                filesTableView.reloadData()
                filesScrollView.isHidden = true
                filesStatusStack.isHidden = false
                loadingSpinner.stopAnimation(nil)
                statusMessageLabel.stringValue = "No file changes"
            } else {
                displayRows = CommitFileDisplayRow.build(from: files, mode: filesViewMode)
                filesStatusStack.isHidden = true
                loadingSpinner.stopAnimation(nil)
                filesScrollView.isHidden = false
                filesTableView.reloadData()
                filesScrollView.contentView.scroll(to: .zero)
                filesScrollView.reflectScrolledClipView(filesScrollView.contentView)
            }
        }
        needsLayout = true
    }

    // MARK: Layout

    override func layout() {
        super.layout()
        let w = bounds.width
        let h = bounds.height
        guard w > 0, h > 0 else { return }

        // 1. Unified Liquid Glass panel spanning the full row width (with small breathing insets).
        let cardW = max(0, w - Self.cardInsetX * 2)
        let cardH = max(0, h - Self.cardTopInset - Self.cardBottomInset)
        glassCard.frame = CGRect(x: Self.cardInsetX, y: Self.cardTopInset, width: cardW, height: cardH)
        clippedSurface.frame = CGRect(x: 0, y: 0, width: cardW, height: cardH)

        // 2. Continuous graph lanes overlay on top of the left edge (y = 0...h, zero gap).
        let gutterW = columns.showGraph ? columns.graphWidth : 0
        graphOverlay.frame = CGRect(x: 0, y: 0, width: gutterW, height: h)
        graphOverlay.isHidden = !columns.showGraph

        guard cardW > 60, cardH > 40 else { return }

        // 3. Commit row header inside the top of the Liquid Glass card.
        let headerH = GraphMetrics.expandedHeaderHeight(scale: uiScale) - Self.cardTopInset
        headerStrip.frame = CGRect(x: 0, y: 0, width: cardW, height: headerH)
        headerStrip.fullRowWidth = w

        let bodyLeading: CGFloat = columns.showGraph ? max(14, columns.graphWidth - Self.cardInsetX + 4) : 14
        let bodyTrailing: CGFloat = 12
        headerDivider.frame = CGRect(x: bodyLeading, y: headerH, width: max(0, cardW - bodyLeading - bodyTrailing), height: 1)

        // 4. Split detail body into left (author + metadata + message) and right (changed files).
        let bodyY = headerH + 1
        let bodyH = max(0, cardH - bodyY)
        let bodyW = max(0, cardW - bodyLeading - bodyTrailing)
        guard bodyW > 120, bodyH > 20 else { return }

        let splitGap: CGFloat = 14
        let leftFraction: CGFloat = bodyW >= 660 ? 0.52 : 0.49
        let leftW = max(140, floor((bodyW - splitGap) * leftFraction))
        let dividerX = bodyLeading + leftW + floor(splitGap * 0.5)
        let rightX = bodyLeading + leftW + splitGap
        let rightW = max(0, bodyW - leftW - splitGap)

        leftScrollView.frame = CGRect(x: bodyLeading, y: bodyY, width: leftW, height: bodyH)
        let leftContentHeight = leftContentView.layoutForWidth(leftW)
        leftContentView.frame = CGRect(x: 0, y: 0, width: leftW, height: max(bodyH, leftContentHeight))

        splitDivider.frame = CGRect(x: dividerX, y: bodyY + 12, width: 1, height: max(0, bodyH - 24))
        rightContainer.frame = CGRect(x: rightX, y: bodyY, width: rightW, height: bodyH)

        // 5. Right pane header: title + stats on left, floating Liquid Glass action capsule on right.
        let topPad: CGFloat = 8
        let rightHeaderH = Self.rightHeaderHeight
        let capsuleButtons = [reviewMergeButton, copyButton, viewModeButton, rightPanelButton, closeButton].filter { !$0.isHidden }
        let btnW: CGFloat = 22
        let btnH: CGFloat = 22
        let capsulePadX: CGFloat = 0
        let btnGap: CGFloat = 2
        let capsuleW = capsulePadX * 2 + CGFloat(capsuleButtons.count) * btnW + CGFloat(capsuleButtons.count - 1) * btnGap
        let capsuleH: CGFloat = 22
        let capsuleX = max(0, rightW - capsuleW)
        let capsuleY = topPad + floor((rightHeaderH - capsuleH) * 0.5)
        actionCapsule.frame = CGRect(x: capsuleX, y: capsuleY, width: capsuleW, height: capsuleH)

        var bx = capsulePadX
        for btn in capsuleButtons {
            btn.frame = CGRect(x: bx, y: floor((capsuleH - btnH) * 0.5), width: btnW, height: btnH)
            bx += btnW + btnGap
        }

        filesHeaderTitle.sizeToFit()
        filesAdditionsLabel.sizeToFit()
        filesDeletionsLabel.sizeToFit()

        let titleY = topPad + floor((rightHeaderH - 15) * 0.5)
        let maxHeaderRight = max(0, capsuleX - 8)
        let titleW = min(ceil(filesHeaderTitle.frame.width), maxHeaderRight)
        filesHeaderTitle.frame = CGRect(x: 2, y: titleY, width: titleW, height: 15)

        var statX = 2 + titleW + 8
        let addW = filesAdditionsLabel.stringValue.isEmpty ? 0 : ceil(filesAdditionsLabel.frame.width)
        if addW > 0 && statX + addW <= maxHeaderRight {
            filesAdditionsLabel.frame = CGRect(x: statX, y: titleY, width: addW, height: 15)
            statX += addW + 5
        } else {
            filesAdditionsLabel.frame = .zero
        }
        let delW = filesDeletionsLabel.stringValue.isEmpty ? 0 : ceil(filesDeletionsLabel.frame.width)
        if delW > 0 && statX + delW <= maxHeaderRight {
            filesDeletionsLabel.frame = CGRect(x: statX, y: titleY, width: delW, height: 15)
        } else {
            filesDeletionsLabel.frame = .zero
        }

        // 6. Files well below header.
        let wellY = topPad + rightHeaderH + 4
        let wellH = max(0, bodyH - wellY - 10)
        filesWell.frame = CGRect(x: 0, y: wellY, width: rightW, height: wellH)
        filesScrollView.frame = CGRect(x: 0, y: 4, width: rightW, height: max(0, wellH - 8))
        if let col = filesTableView.tableColumns.first {
            col.width = max(40, rightW)
        }

        filesStatusStack.frame = CGRect(x: 0, y: 0, width: rightW, height: wellH)
        let spinnerSize: CGFloat = 14
        let showSpinner = !loadingSpinner.isHidden && filesState == .loading
        statusMessageLabel.sizeToFit()
        let msgW = min(ceil(statusMessageLabel.frame.width), max(0, rightW - 24 - (showSpinner ? spinnerSize + 6 : 0)))
        let msgH = max(15, ceil(statusMessageLabel.frame.height))
        let totalW = msgW + (showSpinner ? spinnerSize + 6 : 0)
        let startX = max(10, floor((rightW - totalW) * 0.5))
        let centerY = floor((wellH - msgH) * 0.5)
        if showSpinner {
            loadingSpinner.frame = CGRect(x: startX, y: floor((wellH - spinnerSize) * 0.5), width: spinnerSize, height: spinnerSize)
            statusMessageLabel.frame = CGRect(x: startX + spinnerSize + 6, y: centerY, width: msgW, height: msgH)
        } else {
            loadingSpinner.frame = .zero
            statusMessageLabel.frame = CGRect(x: startX, y: centerY, width: msgW, height: msgH)
        }
    }

    // MARK: Actions

    @objc private func handleReviewMerge() { callbacks?.onReviewMerge() }

    @objc private func handleClose() {
        callbacks?.onClose()
    }

    @objc private func handleCopySHA() {
        guard let sha = currentCommitID else { return }
        callbacks?.onCopySHA(sha)
        let config = NSImage.SymbolConfiguration(pointSize: AppFont.control.size, weight: .semibold)
        copyButton.image = NSImage(systemSymbolName: "checkmark", accessibilityDescription: "Copied")?
            .withSymbolConfiguration(config)
        copyButton.color = Palette.additionNS
        leftContentView.showCopiedFeedback(true)
        copyFeedbackTask?.cancel()
        copyFeedbackTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(1.2))
            guard !Task.isCancelled else { return }
            self?.resetCopyButtonIcon()
        }
    }

    private func resetCopyButtonIcon() {
        let config = NSImage.SymbolConfiguration(pointSize: AppFont.control.size, weight: .regular)
        copyButton.image = NSImage(systemSymbolName: "doc.on.doc", accessibilityDescription: "Copy SHA")?
            .withSymbolConfiguration(config)
        copyButton.color = .tertiaryLabelColor
        leftContentView.showCopiedFeedback(false)
    }

    @objc private func handleToggleViewMode() {
        callbacks?.onToggleFilesViewMode()
    }

    @objc private func handleSwitchToRightPanel() {
        callbacks?.onSwitchToRightPanel()
    }

    private func handleFileRowClick(_ row: Int) {
        guard let sha = currentCommitID, displayRows.indices.contains(row) else { return }
        if case .file(let file, _, _, _) = displayRows[row] {
            callbacks?.onOpenFileDiff(sha, file.path)
        }
    }

    private func toolTipForFileRow(_ row: Int) -> String? {
        guard displayRows.indices.contains(row) else { return nil }
        switch displayRows[row] {
        case .folder(_, let fullPath, _):
            return fullPath
        case .file(let file, _, _, _):
            return file.oldPath.map { "\($0) → \(file.path)" } ?? file.path
        }
    }

    // MARK: Accessibility

    override func isAccessibilityElement() -> Bool { false }
}

// MARK: - Files Table DataSource & Delegate

extension InlineCommitDetailCellView: NSTableViewDataSource, NSTableViewDelegate {
    func numberOfRows(in tableView: NSTableView) -> Int {
        displayRows.count
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard displayRows.indices.contains(row) else { return nil }
        let cell: InlineCommitFileCellView
        if let reused = tableView.makeView(withIdentifier: InlineCommitFileCellView.reuseIdentifier, owner: self) as? InlineCommitFileCellView {
            cell = reused
        } else {
            cell = InlineCommitFileCellView()
            cell.identifier = InlineCommitFileCellView.reuseIdentifier
        }
        let isHovered = filesTableView.isRowActive(row)
        cell.configure(displayRows[row], showDirectory: filesViewMode == .list, uiScale: uiScale, isHovered: isHovered)
        return cell
    }

    func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? {
        let rowView: InlineFileTableRowView
        if let reused = tableView.makeView(withIdentifier: InlineFileTableRowView.reuseIdentifier, owner: self) as? InlineFileTableRowView {
            rowView = reused
        } else {
            rowView = InlineFileTableRowView()
            rowView.identifier = InlineFileTableRowView.reuseIdentifier
        }
        return rowView
    }

    func tableView(_ tableView: NSTableView, shouldSelectRow row: Int) -> Bool {
        false
    }
}

// MARK: - Seamless Expanded Commit Header

/// Renders the commit row's badges, subject, date, author, and SHA at the exact column positions of normal rows,
/// on the plain glass of the card (the inspector's colours: no accent wash).
@MainActor
private final class InlineExpandedHeaderView: NSView {
    private var row: CommitRowModel?
    private var columns = ColumnLayout(showGraph: true, graphWidth: 56, showDate: true, showAuthor: true)
    private var cardInsetX: CGFloat = 6
    private var uiScale: CGFloat = 1.0
    var fullRowWidth: CGFloat = 0 {
        didSet { if oldValue != fullRowWidth { needsDisplay = true } }
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layerContentsRedrawPolicy = .onSetNeedsDisplay
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var isFlipped: Bool { true }
    override var isOpaque: Bool { false }

    override func setFrameSize(_ newSize: NSSize) {
        let changed = newSize != frame.size
        super.setFrameSize(newSize)
        if changed { needsDisplay = true }
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        // Let GraphTableView handle header clicks (collapse / badge double-click / context menu).
        nil
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }

    func configure(row: CommitRowModel, columns: ColumnLayout, cardInsetX: CGFloat, uiScale: CGFloat = 1.0) {
        self.row = row
        self.columns = columns
        self.cardInsetX = cardInsetX
        self.uiScale = uiScale
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let row, let ctx = NSGraphicsContext.current?.cgContext else { return }
        ctx.saveGState()

        // Translate back by `-cardInsetX` so columns align pixel-for-pixel with collapsed commit rows.
        let scale = window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2
        let rowWidth = fullRowWidth > 0 ? fullRowWidth : (bounds.width + cardInsetX * 2)
        ctx.translateBy(x: -cardInsetX, y: 0)
        CommitGraphRowRenderer.drawCommit(
            row,
            columns: columns,
            isSelected: false,
            isHovered: false,
            scale: scale,
            uiScale: uiScale,
            in: ctx,
            bounds: CGRect(x: 0, y: 0, width: rowWidth, height: bounds.height),
            drawBackground: false,
            drawGraph: false
        )
        ctx.restoreGState()
    }
}

// MARK: - Continuous Graph Lanes Overlay

/// Draws the commit's graph node + upper/lower curves in the top header band and straight vertical lane
/// continuations down through the rest of the card, connecting pixel-for-pixel with rows above and below.
@MainActor
final class InlineGraphOverlayView: NSView {
    private var row: CommitRowModel?
    private var continuationLanes: [(lane: Int, colorIndex: Int)] = []
    private var uiScale: CGFloat = 1.0

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layerContentsRedrawPolicy = .onSetNeedsDisplay
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var isFlipped: Bool { true }
    override var isOpaque: Bool { false }

    override func setFrameSize(_ newSize: NSSize) {
        let changed = newSize != frame.size
        super.setFrameSize(newSize)
        if changed { needsDisplay = true }
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        nil
    }

    func configure(row: CommitRowModel, visible: Bool, uiScale: CGFloat = 1.0) {
        let lanes = Self.continuationLanes(from: row.layout)
        self.row = row
        self.continuationLanes = lanes
        self.uiScale = uiScale
        isHidden = !visible
        needsDisplay = true
    }

    /// Computes every lane exiting the bottom of a commit row (full pass-throughs and non-fading lower segments).
    static func continuationLanes(from layout: GraphRow) -> [(lane: Int, colorIndex: Int)] {
        var seen = Set<Int>()
        var result: [(lane: Int, colorIndex: Int)] = []
        for seg in layout.segments {
            switch seg.part {
            case .full:
                if seen.insert(seg.toLane).inserted {
                    result.append((seg.toLane, seg.colorIndex))
                }
            case .lower where !seg.fades:
                if seen.insert(seg.toLane).inserted {
                    result.append((seg.toLane, seg.colorIndex))
                }
            default:
                break
            }
        }
        return result
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let row, let ctx = NSGraphicsContext.current?.cgContext else { return }
        let headerH = GraphMetrics.expandedHeaderHeight(scale: uiScale)

        // 1. Vertical continuation lanes below the header down to the bottom edge.
        if !continuationLanes.isEmpty && bounds.height > headerH {
            ctx.saveGState()
            ctx.clip(to: CGRect(x: 0, y: headerH - 0.5, width: bounds.width, height: bounds.height - headerH + 1))
            ctx.setLineWidth(2)
            ctx.setLineCap(.butt)
            for item in continuationLanes {
                let x = GraphMetrics.x(item.lane)
                ctx.setStrokeColor(Palette.laneNSColor(item.colorIndex).cgColor)
                ctx.move(to: CGPoint(x: x, y: headerH - 0.5))
                ctx.addLine(to: CGPoint(x: x, y: bounds.height + 0.5))
                ctx.strokePath()
            }
            ctx.restoreGState()
        }

        // 2. Commit node & curves in the top header band (connects seamlessly to y = 0 above and y = headerH below).
        CommitGraphRowRenderer.drawGraphColumn(
            row.layout,
            isHead: row.isHead,
            width: bounds.width,
            height: headerH,
            in: ctx
        )
    }
}

// MARK: - Left Pane: Author Avatar + Metadata Chips + Commit Message

@MainActor
final class InlineCommitMetadataView: NSView {
    private static let paddingTop: CGFloat = 10
    private static let paddingBottom: CGFloat = 12
    private static let avatarSize: CGFloat = 34
    private static let labelColumnWidth: CGFloat = 52

    private let avatarView = InlineAvatarView()
    private let authorNameLabel = InlineCommitMetadataView.makeSingleLineLabel(
        font: .systemFont(ofSize: AppFont.subtitle.size, weight: .semibold),
        color: .labelColor,
        selectable: true
    )
    private let dateLabel = InlineCommitMetadataView.makeSingleLineLabel(
        font: .systemFont(ofSize: AppFont.detail.size, weight: .regular),
        color: .secondaryLabelColor,
        selectable: false
    )

    private let divider = SoftDividerView()
    private let commitCaptionLabel = InlineCommitMetadataView.makeSingleLineLabel(
        font: .systemFont(ofSize: AppFont.caption.size, weight: .medium),
        color: .secondaryLabelColor,
        selectable: false
    )
    private let shaChip = InlineSHAChipView()
    private let parentCaptionLabel = InlineCommitMetadataView.makeSingleLineLabel(
        font: .systemFont(ofSize: AppFont.caption.size, weight: .medium),
        color: .secondaryLabelColor,
        selectable: false
    )
    private var parentButtons: [InlineParentCapsuleButton] = []

    private let subjectLabel = InlineCommitMetadataView.makeWrappingLabel(
        font: .systemFont(ofSize: AppFont.subtitle.size, weight: .semibold),
        color: .labelColor
    )
    private let bodyLabel = InlineCommitMetadataView.makeWrappingLabel(
        font: .systemFont(ofSize: AppFont.row.size, weight: .regular),
        color: .secondaryLabelColor
    )

    private var hasBody = false
    private var currentScale: CGFloat = 1.0

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        commitCaptionLabel.stringValue = "Commit"
        for view in [avatarView, authorNameLabel, dateLabel, divider, commitCaptionLabel, shaChip, parentCaptionLabel, subjectLabel, bodyLabel] {
            addSubview(view)
        }
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var isFlipped: Bool { true }

    func configure(
        row: CommitRowModel,
        uiScale: CGFloat = 1.0,
        onSelectParent: @escaping (String) -> Void,
        onCopySHA: @escaping () -> Void
    ) {
        currentScale = uiScale
        func sz(_ base: CGFloat) -> CGFloat { uiScale == 1 ? base : (base * uiScale).rounded() }
        authorNameLabel.font = .systemFont(ofSize: sz(AppFont.subtitle.size), weight: .semibold)
        dateLabel.font = .systemFont(ofSize: sz(AppFont.detail.size), weight: .regular)
        commitCaptionLabel.font = .systemFont(ofSize: sz(AppFont.caption.size), weight: .medium)
        parentCaptionLabel.font = .systemFont(ofSize: sz(AppFont.caption.size), weight: .medium)
        subjectLabel.font = .systemFont(ofSize: sz(AppFont.subtitle.size), weight: .semibold)
        bodyLabel.font = .systemFont(ofSize: sz(AppFont.row.size), weight: .regular)
        let commit = row.commit

        avatarView.configure(email: commit.authorEmail, initials: row.authorInitials, colorIndex: row.authorColorIndex)
        authorNameLabel.stringValue = commit.authorName
        // One secondary line under the name: "email · date" (the inspector stacks the same two values).
        dateLabel.stringValue = [commit.authorEmail, commit.date.longGraphDate].filter { !$0.isEmpty }.joined(separator: " · ")
        dateLabel.toolTip = commit.authorEmail.isEmpty ? nil : commit.authorEmail

        shaChip.configure(sha: commit.id, onCopy: onCopySHA)

        parentCaptionLabel.stringValue = commit.parents.count > 1 ? "Parents" : "Parent"
        parentCaptionLabel.isHidden = commit.parents.isEmpty

        for btn in parentButtons { btn.removeFromSuperview() }
        parentButtons.removeAll(keepingCapacity: true)
        for sha in commit.parents {
            let btn = InlineParentCapsuleButton(sha: sha, accent: .controlAccentColor, onClick: onSelectParent)
            addSubview(btn)
            parentButtons.append(btn)
        }

        subjectLabel.stringValue = commit.subject
        hasBody = !commit.body.isEmpty
        bodyLabel.stringValue = commit.body
        bodyLabel.isHidden = !hasBody
    }

    func showCopiedFeedback(_ copied: Bool) {
        shaChip.showCopiedFeedback(copied)
    }

    @discardableResult
    func layoutForWidth(_ width: CGFloat) -> CGFloat {
        let innerW = max(100, width - 6)
        var y = Self.paddingTop

        let s = max(1.0, currentScale)
        let avatarSide = round(Self.avatarSize * s)
        let nameH = round(19 * s)
        let dateH = round(15 * s)

        // 1. Author block, as in CommitDetailView: name, then email and date in secondary.
        avatarView.frame = CGRect(x: 0, y: y, width: avatarSide, height: avatarSide)
        let textX = avatarSide + 10
        let textW = max(60, innerW - textX)
        authorNameLabel.frame = CGRect(x: textX, y: y - 1, width: textW, height: nameH)
        dateLabel.frame = CGRect(x: textX, y: y + nameH, width: textW, height: dateH)
        y += max(avatarSide, nameH + dateH) + 10

        divider.frame = CGRect(x: 0, y: y, width: innerW, height: 1)
        y += 1 + 9

        // 2. Labeled rows, as in CommitDetailView: "Commit" + SHA with copy, "Parent(s)" + accent capsules.
        let captionH = round(14 * s)
        let rowH = max(round(18 * s), captionH + 4)
        let measuredLabelW = ceil(max(commitCaptionLabel.intrinsicContentSize.width, parentCaptionLabel.intrinsicContentSize.width)) + 4
        let labelColW = max(round(Self.labelColumnWidth * s), measuredLabelW)
        let valueX = labelColW + 8
        let valueW = max(40, innerW - valueX)
        commitCaptionLabel.frame = CGRect(x: 0, y: y + floor((rowH - captionH) * 0.5), width: labelColW, height: captionH)
        shaChip.frame = CGRect(x: valueX, y: y, width: shaChip.idealWidth(maxWidth: valueW), height: rowH)
        y += rowH

        if !parentButtons.isEmpty {
            y += 8
            parentCaptionLabel.frame = CGRect(x: 0, y: y + floor((rowH - captionH) * 0.5), width: labelColW, height: captionH)
            var chipX = valueX
            for btn in parentButtons {
                let sz = btn.intrinsicContentSize
                if chipX > valueX && chipX + sz.width > innerW {
                    chipX = valueX
                    y += rowH + 4
                }
                btn.frame = CGRect(x: chipX, y: y + floor((rowH - sz.height) * 0.5), width: sz.width, height: sz.height)
                chipX += sz.width + 6
            }
            y += rowH
        } else {
            parentCaptionLabel.frame = .zero
        }
        y += 14

        // 3. Commit subject + body
        let subjectHeight = measureWrappingHeight(subjectLabel, width: innerW)
        subjectLabel.frame = CGRect(x: 0, y: y, width: innerW, height: subjectHeight)
        y += subjectHeight

        if hasBody {
            y += 6
            let bodyHeight = measureWrappingHeight(bodyLabel, width: innerW)
            bodyLabel.frame = CGRect(x: 0, y: y, width: innerW, height: bodyHeight)
            y += bodyHeight
        } else {
            bodyLabel.frame = .zero
        }

        return y + Self.paddingBottom
    }

    private func measureWrappingHeight(_ field: NSTextField, width: CGFloat) -> CGFloat {
        guard width > 0, !field.stringValue.isEmpty, let cell = field.cell else { return 0 }
        let rect = cell.cellSize(forBounds: NSRect(x: 0, y: 0, width: width, height: .greatestFiniteMagnitude))
        return ceil(rect.height)
    }

    private static func makeSingleLineLabel(font: NSFont, color: NSColor, selectable: Bool) -> NSTextField {
        let tf = NSTextField(labelWithString: "")
        tf.font = font
        tf.textColor = color
        tf.isSelectable = selectable
        tf.lineBreakMode = .byTruncatingMiddle
        tf.maximumNumberOfLines = 1
        return tf
    }

    private static func makeWrappingLabel(font: NSFont, color: NSColor) -> NSTextField {
        let tf = NSTextField(wrappingLabelWithString: "")
        tf.font = font
        tf.textColor = color
        tf.isSelectable = true
        tf.lineBreakMode = .byWordWrapping
        return tf
    }
}

/// Pure-AppKit gradient circle avatar matching `AvatarView`.
private final class InlineAvatarView: NSView {
    private static let colorSpace = CGColorSpaceCreateDeviceRGB()
    private var email = ""
    private var initials = "?"
    private var colorIndex = 0

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layerContentsRedrawPolicy = .onSetNeedsDisplay
        NotificationCenter.default.addObserver(self, selector: #selector(avatarsDidChange), name: .avatarsDidChange, object: nil)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var isOpaque: Bool { false }

    @objc private func avatarsDidChange(_ note: Notification) {
        if let changed = note.object as? String, changed != AvatarSource.normalize(email) { return }
        needsDisplay = true
    }

    func configure(email: String, initials: String, colorIndex: Int) {
        guard self.email != email || self.initials != initials || self.colorIndex != colorIndex else { return }
        self.email = email
        self.initials = initials
        self.colorIndex = colorIndex
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        let rect = bounds
        ctx.saveGState()
        ctx.addEllipse(in: rect)
        ctx.clip()

        if let picture = AvatarStore.shared.image(for: email) {
            ctx.interpolationQuality = .high
            ctx.draw(picture, in: rect)
            ctx.restoreGState()
            return
        }

        let lane = Palette.laneNSColor(colorIndex)
        let colors = [lane.withAlphaComponent(0.9).cgColor, lane.withAlphaComponent(0.6).cgColor] as CFArray
        if let grad = CGGradient(colorsSpace: Self.colorSpace, colors: colors, locations: [0, 1]) {
            ctx.drawLinearGradient(
                grad,
                start: CGPoint(x: rect.midX, y: rect.maxY),
                end: CGPoint(x: rect.midX, y: rect.minY),
                options: []
            )
        }
        ctx.restoreGState()

        let font = NSFont.systemFont(ofSize: rect.height * 0.4, weight: .semibold)
        let str = initials as NSString
        let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: NSColor.white]
        let sz = str.size(withAttributes: attrs)
        str.draw(at: CGPoint(x: (rect.width - sz.width) * 0.5, y: (rect.height - sz.height) * 0.5), withAttributes: attrs)
    }
}

/// Subtle pill displaying the commit SHA with a quick inline copy icon.
@MainActor
private final class InlineSHAChipView: NSView {
    private let shaLabel = NSTextField(labelWithString: "")
    private let copyButton: RowControlButton
    private var onCopy: (() -> Void)?

    override init(frame frameRect: NSRect) {
        let iconFont = NSFont.systemFont(ofSize: AppFont.caption.size, weight: .regular)
        copyButton = RowControlButton(title: "", symbol: "doc.on.doc", font: iconFont, symbolWeight: .medium, color: .secondaryLabelColor)
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.cornerCurve = .continuous

        shaLabel.font = .monospacedSystemFont(ofSize: AppFont.caption.size, weight: .regular)
        shaLabel.textColor = .labelColor
        shaLabel.isSelectable = true
        shaLabel.lineBreakMode = .byTruncatingMiddle
        shaLabel.maximumNumberOfLines = 1
        addSubview(shaLabel)

        copyButton.hoverColor = .labelColor
        copyButton.toolTip = "Copy full SHA"
        copyButton.setAccessibilityLabel("Copy full SHA")
        copyButton.target = self
        copyButton.action = #selector(clickedCopy)
        addSubview(copyButton)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var isFlipped: Bool { true }

    func configure(sha: String, onCopy: @escaping () -> Void) {
        self.onCopy = onCopy
        shaLabel.stringValue = sha
        shaLabel.toolTip = sha
        needsLayout = true
    }

    func showCopiedFeedback(_ copied: Bool) {
        let symbol = copied ? "checkmark" : "doc.on.doc"
        let weight: NSFont.Weight = copied ? .semibold : .medium
        let config = NSImage.SymbolConfiguration(pointSize: AppFont.caption.size, weight: weight)
        copyButton.image = NSImage(systemSymbolName: symbol, accessibilityDescription: copied ? "Copied" : "Copy SHA")?
            .withSymbolConfiguration(config)
        copyButton.color = copied ? Palette.additionNS : .secondaryLabelColor
    }

    func idealWidth(maxWidth: CGFloat) -> CGFloat {
        let str = shaLabel.stringValue as NSString
        let textW = ceil(str.size(withAttributes: [.font: shaLabel.font ?? NSFont.monospacedSystemFont(ofSize: AppFont.caption.size, weight: .regular)]).width)
        return min(maxWidth, textW + 6 + 16)
    }

    override func layout() {
        super.layout()
        let btnSize: CGFloat = 16
        let textW = max(20, bounds.width - 6 - btnSize)
        shaLabel.frame = CGRect(x: 0, y: floor((bounds.height - 15) * 0.5), width: textW, height: 15)
        copyButton.frame = CGRect(x: bounds.width - btnSize, y: floor((bounds.height - btnSize) * 0.5), width: btnSize, height: btnSize)
    }

    @objc private func clickedCopy() {
        onCopy?()
    }
}

/// Capsule button for parent SHAs, matching `CommitDetailView`'s accent-tinted capsule pills.
private final class InlineParentCapsuleButton: NSButton {
    private let sha: String
    private let accent: NSColor
    private let onClick: (String) -> Void
    private var hovering = false
    private var hoverArea: NSTrackingArea?

    init(sha: String, accent: NSColor, onClick: @escaping (String) -> Void) {
        self.sha = sha
        self.accent = accent
        self.onClick = onClick
        super.init(frame: .zero)
        isBordered = false
        setButtonType(.momentaryChange)
        focusRingType = .none
        wantsLayer = true
        layer?.cornerCurve = .continuous
        toolTip = "Go to parent \(sha.prefix(8))"
        target = self
        action = #selector(clicked)
        updateAppearance()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var intrinsicContentSize: NSSize {
        let str = String(sha.prefix(8)) as NSString
        let size = str.size(withAttributes: [.font: NSFont.monospacedSystemFont(ofSize: AppFont.caption.size, weight: .regular)])
        return NSSize(width: ceil(size.width) + 14, height: ceil(size.height) + 4)
    }

    override func layout() {
        super.layout()
        layer?.cornerRadius = bounds.height * 0.5
    }

    private func updateAppearance() {
        let str = String(sha.prefix(8))
        attributedTitle = NSAttributedString(
            string: str,
            attributes: [
                .font: NSFont.monospacedSystemFont(ofSize: AppFont.caption.size, weight: .regular),
                .foregroundColor: accent,
            ]
        )
        layer?.backgroundColor = accent.withAlphaComponent(hovering ? 0.26 : 0.16).cgColor
    }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .pointingHand)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let hoverArea { removeTrackingArea(hoverArea) }
        let area = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self, userInfo: nil)
        addTrackingArea(area)
        hoverArea = area
    }

    override func mouseEntered(with event: NSEvent) {
        hovering = true
        updateAppearance()
    }

    override func mouseExited(with event: NSEvent) {
        hovering = false
        updateAppearance()
    }

    @objc private func clicked() {
        onClick(sha)
    }
}

// MARK: - Right Pane: Virtualized File Tree / List Table

final class InlineCommitFilesTableView: NSTableView, NSViewToolTipOwner {
    var onClickRow: ((Int) -> Void)?
    var onToolTipRow: ((Int) -> String)?

    private(set) var hoveredRowIndex: Int = -1
    private(set) var focusedRowIndex: Int = -1
    private var hoverArea: NSTrackingArea?
    private var registeredToolTipBounds: CGRect = .zero

    override var acceptsFirstResponder: Bool { true }
    override var isOpaque: Bool { false }

    func isRowActive(_ row: Int) -> Bool {
        row >= 0 && (row == hoveredRowIndex || row == focusedRowIndex)
    }

    override func reloadData() {
        focusedRowIndex = -1
        super.reloadData()
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let hoverArea { removeTrackingArea(hoverArea) }
        let area = NSTrackingArea(
            rect: .zero,
            options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        hoverArea = area

        if registeredToolTipBounds != bounds {
            removeAllToolTips()
            registeredToolTipBounds = bounds
            if !bounds.isEmpty {
                addToolTip(bounds, owner: self, userData: nil)
            }
        }
    }

    override func mouseMoved(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        setHoveredRow(row(at: pt))
    }

    override func mouseExited(with event: NSEvent) {
        setHoveredRow(-1)
    }

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        let pt = convert(event.locationInWindow, from: nil)
        let r = row(at: pt)
        if r >= 0 {
            setFocusedRow(r)
            onClickRow?(r)
        }
    }

    override func keyDown(with event: NSEvent) {
        let mods = event.modifierFlags.intersection([.command, .control, .option])
        guard mods.isEmpty, numberOfRows > 0 else {
            super.keyDown(with: event)
            return
        }
        switch event.keyCode {
        case 125: // Down arrow
            let next = focusedRowIndex < 0 ? 0 : min(numberOfRows - 1, focusedRowIndex + 1)
            setFocusedRow(next)
            scrollRowToVisible(next)
        case 126: // Up arrow
            let next = focusedRowIndex < 0 ? 0 : max(0, focusedRowIndex - 1)
            setFocusedRow(next)
            scrollRowToVisible(next)
        case 36, 76, 49: // Return, Enter, Space
            if focusedRowIndex >= 0 && focusedRowIndex < numberOfRows {
                onClickRow?(focusedRowIndex)
            }
        default:
            super.keyDown(with: event)
        }
    }

    private func setFocusedRow(_ next: Int) {
        guard next != focusedRowIndex else { return }
        let old = focusedRowIndex
        focusedRowIndex = next
        updateHoverCell(at: old)
        updateHoverCell(at: next)
    }

    private func setHoveredRow(_ next: Int) {
        guard next != hoveredRowIndex else { return }
        let old = hoveredRowIndex
        hoveredRowIndex = next
        updateHoverCell(at: old)
        updateHoverCell(at: next)
    }

    private func updateHoverCell(at row: Int) {
        guard row >= 0, row < numberOfRows else { return }
        guard let cell = view(atColumn: 0, row: row, makeIfNecessary: false) as? InlineCommitFileCellView else { return }
        cell.setHovered(isRowActive(row))
    }

    func view(_ view: NSView, stringForToolTip tag: NSView.ToolTipTag, point: NSPoint, userData data: UnsafeMutableRawPointer?) -> String {
        let r = row(at: point)
        guard r >= 0 else { return "" }
        return onToolTipRow?(r) ?? ""
    }
}

private final class InlineFileTableRowView: NSTableRowView {
    static let reuseIdentifier = NSUserInterfaceItemIdentifier("InlineFileTableRowView")
    override var isOpaque: Bool { false }
    override func drawBackground(in dirtyRect: NSRect) {}
    override func drawSelection(in dirtyRect: NSRect) {}
    override func drawSeparator(in dirtyRect: NSRect) {}
}

@MainActor
final class InlineCommitFileCellView: NSView {
    static let columnIdentifier = NSUserInterfaceItemIdentifier("InlineCommitFileColumn")
    static let reuseIdentifier = NSUserInterfaceItemIdentifier("InlineCommitFileCell")

    private static let folderFont = NSFont.systemFont(ofSize: AppFont.control.size, weight: .medium)
    private static let fileNameFont = NSFont.systemFont(ofSize: AppFont.row.size, weight: .medium)
    private static let dirFont = NSFont.systemFont(ofSize: AppFont.label.size, weight: .regular)
    private static let statFont = NSFont.monospacedSystemFont(ofSize: AppFont.caption.size, weight: .medium)
    private static let folderSymbolConfig = NSImage.SymbolConfiguration(pointSize: AppFont.caption.size, weight: .medium)
    private static let folderIcon: NSImage? = NSImage(systemSymbolName: "folder.fill", accessibilityDescription: nil)?
        .withSymbolConfiguration(folderSymbolConfig)

    private var item: CommitFileDisplayRow?
    private var showDirectory = false
    private var uiScale: CGFloat = 1.0
    private var isHovered = false
    private var explicitAccessibilityLabel: String?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layerContentsRedrawPolicy = .onSetNeedsDisplay
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var isFlipped: Bool { true }
    override var isOpaque: Bool { false }

    override func setFrameSize(_ newSize: NSSize) {
        let changed = newSize != frame.size
        super.setFrameSize(newSize)
        if changed { needsDisplay = true }
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }

    override func resetCursorRects() {
        if case .file = item {
            addCursorRect(bounds, cursor: .pointingHand)
        }
    }

    func configure(_ item: CommitFileDisplayRow, showDirectory: Bool, uiScale: CGFloat = 1.0, isHovered: Bool) {
        if self.item == item && self.showDirectory == showDirectory && self.uiScale == uiScale && self.isHovered == isHovered {
            return
        }
        let wasFile: Bool = { if case .file = self.item { return true }; return false }()
        let isFile: Bool = { if case .file = item { return true }; return false }()
        self.item = item
        self.showDirectory = showDirectory
        self.uiScale = uiScale
        self.isHovered = isHovered
        if wasFile != isFile {
            window?.invalidateCursorRects(for: self)
        }
        needsDisplay = true
    }

    func setHovered(_ hovered: Bool) {
        guard isHovered != hovered else { return }
        isHovered = hovered
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let item, let ctx = NSGraphicsContext.current?.cgContext else { return }
        let h = bounds.height
        let w = bounds.width

        func scaled(_ base: NSFont) -> NSFont {
            uiScale == 1 ? base : (NSFont(descriptor: base.fontDescriptor, size: (base.pointSize * uiScale).rounded()) ?? base)
        }
        let folderFont = scaled(Self.folderFont)
        let fileNameFont = scaled(Self.fileNameFont)
        let dirFont = scaled(Self.dirFont)
        let statFont = scaled(Self.statFont)

        switch item {
        case .folder(let name, _, let depth):
            let x = 10 + CGFloat(depth) * 14
            var cursorX = x
            if let base = Self.folderIcon {
                let tinted = base.withSymbolConfiguration(.init(paletteColors: [.secondaryLabelColor])) ?? base
                let sz = tinted.size
                let iconRect = CGRect(x: cursorX, y: floor((h - sz.height) * 0.5), width: sz.width, height: sz.height)
                tinted.draw(in: iconRect)
                cursorX += sz.width + 6
            }
            let availW = max(0, w - cursorX - 10)
            drawLine(name, font: folderFont, color: .secondaryLabelColor, x: cursorX, width: availW, rowHeight: h, in: ctx)

        case .file(let file, let name, let directory, let depth):
            if isHovered {
                let bgRect = CGRect(x: 4, y: 1, width: max(0, w - 8), height: max(0, h - 2))
                let path = CGPath(roundedRect: bgRect, cornerWidth: Radius.chip, cornerHeight: Radius.chip, transform: nil)
                ctx.saveGState()
                ctx.setFillColor(NSColor.labelColor.withAlphaComponent(0.07).cgColor)
                ctx.addPath(path)
                ctx.fillPath()
                ctx.restoreGState()
            }

            let indentX = 10 + CGFloat(depth) * 14

            // 1. Status badge: the shared solid FileStatusBadge, as in the inspector and Changes list.
            let badgeSize = FileStatusBadge.side
            FileStatusBadge.draw(file.status, at: CGPoint(x: indentX, y: floor((h - badgeSize) * 0.5)), in: ctx)

            // 2. Right-aligned +/- stats
            var rightEdge = w - 10
            if file.deletions > 0 {
                let delStr = "−\(file.deletions)"
                let delW = measureWidth(delStr, font: statFont)
                rightEdge -= delW
                drawLine(delStr, font: statFont, color: Palette.deletionNS, x: rightEdge, width: delW + 1, rowHeight: h, in: ctx)
                rightEdge -= 5
            }
            if file.additions > 0 {
                let addStr = "+\(file.additions)"
                let addW = measureWidth(addStr, font: statFont)
                rightEdge -= addW
                drawLine(addStr, font: statFont, color: Palette.additionNS, x: rightEdge, width: addW + 1, rowHeight: h, in: ctx)
                rightEdge -= 8
            }

            // 3. File name (+ muted directory in flat list mode)
            let nameX = indentX + badgeSize + 8
            let availW = max(0, rightEdge - nameX)
            if availW > 2 {
                if showDirectory && !directory.isEmpty {
                    let nameW = min(availW, ceil(measureWidth(name, font: fileNameFont)))
                    drawLine(name, font: fileNameFont, color: .labelColor, x: nameX, width: nameW, rowHeight: h, in: ctx)
                    let dirX = nameX + nameW + 6
                    let dirW = max(0, rightEdge - dirX)
                    if dirW > 12 {
                        drawLine(directory, font: dirFont, color: .secondaryLabelColor, x: dirX, width: dirW, rowHeight: h, truncation: .start, in: ctx)
                    }
                } else {
                    drawLine(name, font: fileNameFont, color: .labelColor, x: nameX, width: availW, rowHeight: h, truncation: .middle, in: ctx)
                }
            }
        }
    }

    private func measureWidth(_ string: String, font: NSFont) -> CGFloat {
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: string, attributes: [.font: font]))
        return CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil))
    }

    private func drawLine(
        _ string: String,
        font: NSFont,
        color: NSColor,
        x: CGFloat,
        width: CGFloat,
        rowHeight: CGFloat,
        truncation: CTLineTruncationType = .end,
        in ctx: CGContext
    ) {
        guard width > 0, !string.isEmpty else { return }
        let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: color]
        let full = CTLineCreateWithAttributedString(NSAttributedString(string: string, attributes: attrs))
        let lineW = CTLineGetTypographicBounds(full, nil, nil, nil)
        let line: CTLine
        if lineW > width {
            let ellipsis = CTLineCreateWithAttributedString(NSAttributedString(string: "…", attributes: attrs))
            line = CTLineCreateTruncatedLine(full, Double(width), truncation, ellipsis) ?? full
        } else {
            line = full
        }
        let baselineY = floor(rowHeight * 0.5 + (font.ascender + font.descender) * 0.5)
        ctx.saveGState()
        ctx.textMatrix = CGAffineTransform(scaleX: 1, y: -1)
        ctx.textPosition = CGPoint(x: x, y: baselineY)
        CTLineDraw(line, ctx)
        ctx.restoreGState()
    }

    override func setAccessibilityLabel(_ accessibilityLabel: String?) {
        explicitAccessibilityLabel = accessibilityLabel
        super.setAccessibilityLabel(accessibilityLabel)
    }

    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityRole() -> NSAccessibility.Role? { .cell }

    override func accessibilityLabel() -> String? {
        if let explicitAccessibilityLabel, !explicitAccessibilityLabel.isEmpty {
            return explicitAccessibilityLabel
        }
        guard let item else { return nil }
        switch item {
        case .folder(let name, _, _):
            return "Folder \(name)"
        case .file(let file, let name, let directory, _):
            let location = showDirectory && !directory.isEmpty ? " in \(directory)" : ""
            return "\(name)\(location), \(file.status.label), +\(file.additions), −\(file.deletions)"
        }
    }
}

// MARK: - Small AppKit Surface Helpers

private final class FlippedContainerView: NSView {
    override var isFlipped: Bool { true }
    override var isOpaque: Bool { false }
}

private final class ClippedGlassSurfaceView: NSView {
    private let radius: CGFloat

    init(cornerRadius: CGFloat) {
        self.radius = cornerRadius
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = cornerRadius
        layer?.cornerCurve = .continuous
        layer?.masksToBounds = true
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var isFlipped: Bool { true }
    override var isOpaque: Bool { false }
}

private final class SoftDividerView: NSView {
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var wantsUpdateLayer: Bool { true }

    override func updateLayer() {
        let isDark = effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        layer?.backgroundColor = NSColor.labelColor.withAlphaComponent(isDark ? 0.08 : 0.07).cgColor
    }
}

/// Plain container for the files list: the inspector lists files straight on the glass, with no inset fill.
private final class SubtleInsetWellView: NSView {
    override var isFlipped: Bool { true }
}

/// An `NSScrollView` that forwards scroll wheel events to the enclosing scroll view when its own content
/// doesn't overflow or has reached the top/bottom edge, preventing scroll-trapping inside an inline table row.
private final class PassThroughScrollView: NSScrollView {
    override func scrollWheel(with event: NSEvent) {
        guard let doc = documentView else {
            nextResponder?.scrollWheel(with: event)
            return
        }
        let visible = contentView.bounds
        let maxY = max(0, doc.frame.height - visible.height)
        if maxY <= 0.5 {
            nextResponder?.scrollWheel(with: event)
            return
        }
        let dy = event.scrollingDeltaY
        let atTop = visible.origin.y <= 0.5
        let atBottom = visible.origin.y >= maxY - 0.5
        if (dy > 0 && atTop) || (dy < 0 && atBottom) {
            nextResponder?.scrollWheel(with: event)
            return
        }
        super.scrollWheel(with: event)
    }
}
