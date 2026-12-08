import SwiftUI
import AppKit

// MARK: - Public embeddable view

/// Embeddable diff (no history panel). Used by the Changes screen.
struct DiffContentView: View {
    let repo: GitRepository
    let source: DiffSource
    let refreshToken: String
    var findTriggerToken: Int = 0
    var fileID: String? = nil
    var changesSession: ChangesSessionState? = nil
    let hunkActions: ((HunkAction, HunkEntry, String) -> Void)?
    let lineActions: ((HunkAction, RawHunk, IndexSet, String) -> Void)?
    @State private var model: DiffViewModel

    /// - Parameters:
    ///   - hunkActions: when set, working-copy diffs show Stage / Unstage / Discard buttons per hunk and call this
    ///     with the action, the hunk and the file path.
    ///   - refreshToken: changing it reloads the diff in place (scroll position is kept).
    init(repo: GitRepository, source: DiffSource, refreshToken: String = "",
         findTriggerToken: Int = 0,
         fileID: String? = nil,
         changesSession: ChangesSessionState? = nil,
         hunkActions: ((HunkAction, HunkEntry, String) -> Void)? = nil,
         lineActions: ((HunkAction, RawHunk, IndexSet, String) -> Void)? = nil) {
        self.repo = repo
        self.source = source
        self.refreshToken = refreshToken
        self.findTriggerToken = findTriggerToken
        self.fileID = fileID
        self.changesSession = changesSession
        self.hunkActions = hunkActions
        self.lineActions = lineActions
        let m = DiffViewModel(repo: repo, source: source, hunkEditing: hunkActions != nil)
        m.hunkHandler = hunkActions
        m.lineHandler = lineActions
        if let changesSession {
            m.bindSession(repo: repo, source: source, fileID: fileID, refreshToken: refreshToken, changesSession: changesSession)
        }
        _model = State(initialValue: m)
    }

    private struct SessionBindKey: Equatable {
        let repoURL: URL
        let source: DiffSource
        let fileID: String?
        let refreshToken: String
        let sessionID: ObjectIdentifier?
    }

    private var sessionBindKey: SessionBindKey {
        SessionBindKey(
            repoURL: repo.url,
            source: source,
            fileID: fileID,
            refreshToken: refreshToken,
            sessionID: changesSession.map(ObjectIdentifier.init)
        )
    }

    var body: some View {
        DiffBody(model: model, embedded: true)
            .onChange(of: sessionBindKey) { _, _ in
                model.hunkHandler = hunkActions
                model.lineHandler = lineActions
                if let changesSession {
                    model.bindSession(repo: repo, source: source, fileID: fileID, refreshToken: refreshToken, changesSession: changesSession)
                } else if model.source != source || model.repo.url != repo.url {
                    model.setSource(source, repo: repo)
                } else {
                    model.reloadSoon()
                }
            }
            .onChange(of: findTriggerToken) { _, _ in model.openFind() }
            .onDisappear { model.saveCurrentSessionState() }
    }
}

// MARK: - Metrics

struct DiffMetrics: Equatable {
    static let blameGutterWidth: CGFloat = 176
    static let wrapTrailing: CGFloat = 6
    static let foldHeight: CGFloat = 28
    /// Default single-character advance width (kept for callers/tests without a custom `AppearanceSnapshot`).
    static let charWidth: CGFloat = {
        let font = NSFont.monospacedSystemFont(ofSize: CodeFont.size, weight: .regular)
        return ("M" as NSString).size(withAttributes: [.font: font]).width
    }()

    let appearance: AppearanceSnapshot
    let fontSize: CGFloat
    let nsCodeFont: NSFont
    let nsGutterFont: NSFont
    let nsBlameFont: NSFont
    let nsBlameHighlightFont: NSFont
    let nsMarkerFont: NSFont
    let charWidth: CGFloat
    let wrapLineHeight: CGFloat
    let rowHeight: CGFloat
    let ligatureValue: Int
    let letterSpacing: CGFloat
    let connectorWidth: CGFloat = 44
    let markerWidth: CGFloat
    let bracketWidth: CGFloat = 16
    let gutterWidth: CGFloat

    init(document: DiffDocument, appearance: AppearanceSnapshot = .default) {
        self.appearance = appearance
        self.fontSize = CGFloat(appearance.codeFontSize)
        let codeFont = appearance.resolveNSCodeFont()
        let gutterFont = appearance.resolveNSGutterFont()
        let blameSize = appearance.scaledSize(for: .caption)

        self.nsCodeFont = codeFont
        self.nsGutterFont = gutterFont
        self.nsBlameFont = NSFont.systemFont(ofSize: blameSize, weight: .regular)
        self.nsBlameHighlightFont = NSFont.systemFont(ofSize: blameSize, weight: .medium)
        self.nsMarkerFont = NSFont.monospacedSystemFont(ofSize: gutterFont.pointSize, weight: .bold)

        let kern = CGFloat(appearance.codeLetterSpacing)
        self.letterSpacing = kern
        self.ligatureValue = appearance.codeLigatures ? 1 : 0

        let rawAdvance = ("M" as NSString).size(withAttributes: [.font: codeFont]).width
        self.charWidth = max(4, rawAdvance + kern)

        let (wrapH, rowH) = appearance.codeLineMetrics(for: codeFont)
        self.wrapLineHeight = wrapH
        self.rowHeight = rowH

        self.markerWidth = max(14, ceil(gutterFont.pointSize * 1.25))

        let digits = max(3, String(document.maxLineNumber).count)
        let digitWidth = max(7, ceil(("8" as NSString).size(withAttributes: [.font: gutterFont]).width))
        self.gutterWidth = CGFloat(digits) * digitWidth + 12
    }

    static func == (lhs: DiffMetrics, rhs: DiffMetrics) -> Bool {
        lhs.appearance == rhs.appearance
            && lhs.gutterWidth == rhs.gutterWidth
            && lhs.rowHeight == rhs.rowHeight
            && lhs.wrapLineHeight == rhs.wrapLineHeight
    }

    static func nsColor(_ kind: DiffChangeKind) -> NSColor {
        switch kind {
        case .added: Palette.additionNS
        case .deleted: Palette.deletionNS
        case .modified: Palette.modificationNS
        }
    }
}

// MARK: - Body (breadcrumbs + content + bottom bar)

struct DiffBody: View {
    @Bindable var model: DiffViewModel
    var embedded: Bool
    @AppStorage(SyntaxSettings.enabledKey) private var syntaxEnabled = true
    @Environment(\.appearance) private var appearance

    var body: some View {
        VStack(spacing: 0) {
            DiffBreadcrumbBar(model: model)
            Divider()
            if model.isFindPresented && !model.isShowingVisualOrBinary {
                DiffFindBar(model: model)
                Divider()
            }
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            if !model.isShowingVisualOrBinary {
                Divider()
                DiffBottomBar(model: model, showsModePicker: embedded)
            }
        }
        .background(Palette.surface)
        .onAppear { model.start() }
        .onChange(of: syntaxEnabled) { _, _ in model.reload(keepPosition: true) }
        .onChange(of: appearance.codeTabWidth) { _, _ in model.reload(keepPosition: true) }
    }

    @ViewBuilder
    private var content: some View {
        switch model.result {
        case nil:
            ProgressView().controlSize(.small)
        case .binary(let payload):
            if payload.kind.supportsVisualDiff {
                ImageDiffView(model: model, payload: payload, showsSVGToggle: false)
            } else {
                BinaryPreviewView(model: model, payload: payload)
            }
        case .svg(let doc, let a, let b, let payload):
            if model.svgDisplayMode == .visual {
                ImageDiffView(model: model, payload: payload, showsSVGToggle: true)
            } else {
                textDocumentView(doc: doc, a: a, b: b)
            }
        case .submodule(let payload):
            SubmoduleDiffView(model: model, payload: payload)
        case .notFound:
            ContentUnavailableView("File Not Found", systemImage: "questionmark.folder",
                                   description: Text("\(model.sideB.path) doesn't exist in either revision."))
        case .failed(let msg):
            ContentUnavailableView("Couldn't Load Diff", systemImage: "exclamationmark.triangle", description: Text(msg))
        case .document(let doc, let a, let b):
            textDocumentView(doc: doc, a: a, b: b)
        }
    }

    @ViewBuilder
    private func textDocumentView(doc: DiffDocument, a: DiffSideInfo, b: DiffSideInfo) -> some View {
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
    @Environment(\.appearance) private var appearance

    var body: some View {
        let mode = model.mode
        let metrics = DiffMetrics(document: document, appearance: appearance)
        let blameWidth: CGFloat = model.showBlame ? DiffMetrics.blameGutterWidth : 0
        let snapshot = DiffTableSnapshot(document: document, version: model.resultVersion, mode: mode,
                                         expanded: model.expanded, wrap: model.wrapLines,
                                         horizontalOffset: model.horizontalOffset, currentChange: model.currentChange,
                                         scrollRequest: model.scrollRequest,
                                         scrollRestoreToken: model.scrollRestoreToken,
                                         restoredScrollY: model.restoredScrollY,
                                         hunkEntries: model.hunkEntries,
                                         findResult: model.findResult, activeMatch: model.activeFindMatch,
                                         rowScrollTarget: model.rowScrollTarget,
                                         selectedLines: model.selectedLines,
                                         showBlame: model.showBlame,
                                         blameDocument: model.blameDocument,
                                         blameDates: model.blameDates,
                                         blameTargetSide: model.blameTargetSide,
                                         blameVersion: model.blameVersion,
                                         appearance: appearance)
        // Rows are width-agnostic and drawn by AppKit: there is no `GeometryReader` here, so resizing the pane
        // (sidebar open / close, window drag) repaints the visible rows without re-running this body.
        DiffTableView(snapshot: snapshot, model: model)
            .background(HorizontalWheelReader { dx in
                guard !model.wrapLines else { return }
                let maxOffset = maxHorizontalOffset(viewportWidth: viewport.width, mode: mode, metrics: metrics, blameWidth: blameWidth)
                model.horizontalOffset = min(maxOffset, max(0, model.horizontalOffset - dx))
            })
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { w in
                viewport.width = w
                let maxOffset = maxHorizontalOffset(viewportWidth: w, mode: mode, metrics: metrics, blameWidth: blameWidth)
                if model.horizontalOffset > maxOffset {
                    // Hop out of the layout pass before touching observable state.
                    Task { @MainActor in model.horizontalOffset = min(model.horizontalOffset, maxOffset) }
                }
            }
            .onChange(of: mode) { _, newMode in
                let maxOffset = maxHorizontalOffset(viewportWidth: viewport.width, mode: newMode, metrics: metrics, blameWidth: blameWidth)
                if model.horizontalOffset > maxOffset { model.horizontalOffset = maxOffset }
            }
    }

    /// The scroll view's live width. A plain reference: updating it must not invalidate the body.
    private final class Viewport { var width: CGFloat = 0 }
    @State private var viewport = Viewport()

    private func maxHorizontalOffset(viewportWidth: CGFloat, mode: DiffViewMode, metrics: DiffMetrics, blameWidth: CGFloat) -> CGFloat {
        let codeWidth: CGFloat
        if mode == .sideBySide {
            codeWidth = (viewportWidth - metrics.connectorWidth - blameWidth) / 2 - metrics.gutterWidth - metrics.markerWidth
        } else {
            codeWidth = viewportWidth - blameWidth - 2 * metrics.gutterWidth - metrics.markerWidth - metrics.bracketWidth
        }
        return max(0, CGFloat(document.maxLineLength) * metrics.charWidth + 40 - codeWidth)
    }
}

enum DiffPaneSide { case a, b }

// MARK: - Breadcrumbs

struct DiffBreadcrumbBar: View {
    let model: DiffViewModel
    @Environment(\.appearance) private var appearance

    var body: some View {
        HStack(spacing: 0) {
            crumb(label: "A", side: model.sideA, info: model.infoA, active: false)
            Divider()
            crumb(label: "B", side: model.sideB, info: model.infoB, active: true)
        }
        .frame(height: max(30, ceil(appearance.scaledSize(for: .control) * 2.2)))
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
        let controlSize = appearance.scaledSize(for: .control)
        let microSize = appearance.scaledSize(for: .micro)
        let captionSize = appearance.scaledSize(for: .caption)
        var s = AttributedString()
        let comps = side.path.split(separator: "/").map(String.init)
        for (i, c) in comps.enumerated() {
            var part = AttributedString(c)
            if i == comps.count - 1 {
                part.font = .system(size: controlSize, weight: .semibold)
            } else {
                part.font = .system(size: controlSize)
                part.foregroundColor = .secondary
            }
            s += part
            if i < comps.count - 1 {
                var sep = AttributedString("  ›  ")
                sep.font = .system(size: microSize)
                sep.foregroundColor = Color.secondary.opacity(0.6)
                s += sep
            }
        }
        var rev = AttributedString("  (\(side.revision.label))")
        rev.font = .system(size: captionSize, design: .monospaced)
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
            Button { model.openFind() } label: { Image(systemName: "magnifyingglass") }
                .pointingHandCursor()
                .help("Find in Diff (⌘F)")
            Toggle(isOn: $model.ignoreWhitespace) {
                Image(systemName: "text.word.spacing")
            }
            .toggleStyle(.button)
            .keyboardShortcut("i", modifiers: [.command, .option])
            .pointingHandCursor()
            .help("Ignore Whitespace (⌥⌘I)")
            Toggle(isOn: $model.wrapLines) {
                Image(systemName: "text.alignleft")
            }
            .toggleStyle(.button)
            .keyboardShortcut("w", modifiers: [.command, .option])
            .pointingHandCursor()
            .help("Wrap Lines (⌥⌘W)")
            Toggle(isOn: $model.showBlame) {
                HStack(spacing: Spacing.xs) {
                    if model.isLoadingBlame {
                        ProgressView().controlSize(.mini).scaleEffect(0.75)
                    } else {
                        Image(systemName: "person.text.rectangle")
                    }
                }
            }
            .toggleStyle(.button)
            .keyboardShortcut("b", modifiers: [.command, .option])
            .pointingHandCursor()
            .help("Toggle Blame Annotations (⌥⌘B)")
            Button { model.expandAll() } label: { Image(systemName: "rectangle.expand.vertical") }
                .pointingHandCursor()
                .help("Show All Unchanged Lines")
            Button { model.collapseAll() } label: { Image(systemName: "rectangle.compress.vertical") }
                .pointingHandCursor()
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
                .pointingHandCursor()
            }
            if model.binaryPayload?.kind == .svg {
                Picker("SVG View", selection: $model.svgDisplayMode) {
                    Text("Visual").tag(SVGDisplayMode.visual)
                    Text("Code").tag(SVGDisplayMode.code)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
                .pointingHandCursor()
                .help("Switch back to visual SVG preview")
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
                    .pointingHandCursor(model.currentChange > 0)
                Button { model.nextChange() } label: { Image(systemName: "chevron.down") }
                    .keyboardShortcut(.downArrow, modifiers: .option)
                    .help(showsModePicker ? "Next Change (⌥↓)" : "Next Change (⌥↓ / ⌘↓)")
                    .disabled(model.currentChange >= model.changeCount - 1)
                    .pointingHandCursor(model.currentChange < model.changeCount - 1)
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
