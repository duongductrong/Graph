import AppKit
import SwiftUI

enum ImageCompareMode: String, CaseIterable, Identifiable, Sendable {
    case sideBySide
    case swipe
    case onionSkin
    case difference

    var id: String { rawValue }

    var title: String {
        switch self {
        case .sideBySide: "2-Up"
        case .swipe: "Swipe"
        case .onionSkin: "Onion Skin"
        case .difference: "Difference"
        }
    }

    var symbol: String {
        switch self {
        case .sideBySide: "rectangle.split.2x1"
        case .swipe: "slider.horizontal.below.square.filled.and.square"
        case .onionSkin: "square.on.square"
        case .difference: "circle.lefthalf.filled"
        }
    }
}

enum ImageCanvasBackdrop: String, CaseIterable, Identifiable {
    case checkerboard
    case light
    case dark

    var id: String { rawValue }

    var title: String {
        switch self {
        case .checkerboard: "Checkerboard"
        case .light: "Light"
        case .dark: "Dark"
        }
    }

    var symbol: String {
        switch self {
        case .checkerboard: "checkerboard.rectangle"
        case .light: "sun.max"
        case .dark: "moon"
        }
    }
}

/// Visual comparison view for raster images (PNG, JPEG, WebP, GIF, HEIC, TIFF, ICO), SVG, and PDF.
struct ImageDiffView: View {
    @Bindable var model: DiffViewModel
    let payload: BinaryDiffPayload
    var showsSVGToggle: Bool = false

    @State private var compareMode: ImageCompareMode = .sideBySide
    @State private var backdrop: ImageCanvasBackdrop = .checkerboard
    @State private var zoomScale: CGFloat = 1.0
    @State private var isFitToView = true
    @State private var panOffset: CGSize = .zero
    @State private var dragStartOffset: CGSize = .zero
    @State private var isPanning = false
    @State private var swipeFraction: CGFloat = 0.5
    @State private var onionOpacity: Double = 0.5
    @State private var blinkShowA = false
    @State private var pageIndex = 0

    @State private var visualA: DecodedVisual?
    @State private var visualB: DecodedVisual?
    @State private var pixelDiff: PixelDiffResult?
    @State private var isDecoding = true
    @State private var isComputingDiff = false
    @State private var decodeFailed = false

    private var hasBothSides: Bool { visualA != nil && visualB != nil }
    private var maxPages: Int { max(visualA?.pageCount ?? 1, visualB?.pageCount ?? 1) }

    private var decodeKey: String {
        "\(payload.a.sha256 ?? "nil")|\(payload.b.sha256 ?? "nil")|\(payload.kind.rawValue)|\(pageIndex)"
    }

    private var canStageWholeFile: Bool {
        model.hunkEditing && !model.isStagedSource && !payload.a.exists && payload.b.exists
    }

    var body: some View {
        VStack(spacing: 0) {
            if payload.a.isTooLargeForPreview || payload.b.isTooLargeForPreview {
                BinaryPreviewView(model: model, payload: payload)
            } else {
                canvasArea
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                Divider()
                bottomBar
            }
        }
        .background(Palette.surface)
        .task(id: decodeKey) { await decodeImages() }
        .onChange(of: compareMode) { _, mode in
            if mode == .difference && pixelDiff == nil {
                Task { await computePixelDiffIfNeeded() }
            }
        }
    }

    // MARK: Canvas

    @ViewBuilder
    private var canvasArea: some View {
        if isDecoding && visualA == nil && visualB == nil {
            ProgressView("Rendering preview…")
                .controlSize(.small)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if decodeFailed || (visualA == nil && visualB == nil) {
            VStack(spacing: Spacing.l) {
                BinaryPreviewView(model: model, payload: payload)
                if showsSVGToggle {
                    Button("View SVG Source Code") { model.svgDisplayMode = .code }
                        .glassButtonStyle(prominent: true)
                        .pointingHandCursor()
                        .padding(.bottom, Spacing.xl)
                }
            }
        } else if !hasBothSides {
            singleSideCanvas
        } else {
            switch compareMode {
            case .sideBySide:
                sideBySideCanvas
            case .swipe:
                swipeCanvas
            case .onionSkin:
                onionSkinCanvas
            case .difference:
                differenceCanvas
            }
        }
    }

    private var singleSideCanvas: some View {
        let isAdded = visualB != nil
        let visual = visualB ?? visualA!
        let sideData = isAdded ? payload.b : payload.a
        return VStack(spacing: 0) {
            zoomableSurface {
                renderedImage(visual.image)
            }
            Divider()
            HStack(spacing: Spacing.m) {
                Text(isAdded ? "Added" : "Deleted")
                    .appFont(.caption, .semibold)
                    .foregroundStyle(isAdded ? Palette.addition : Palette.deletion)
                    .padding(.horizontal, Spacing.m)
                    .padding(.vertical, 2)
                    .background((isAdded ? Palette.addition : Palette.deletion).opacity(0.14), in: Capsule())
                Text("\(visual.dimensionsLabel) · \(visual.formatLabel) · \(sideData.formattedSize)")
                    .appFont(.caption, design: .monospaced)
                    .foregroundStyle(.secondary)
                if let cs = visual.colorSpaceName {
                    Text("· \(cs)").appFont(.caption).foregroundStyle(.tertiary)
                }
                Spacer()
            }
            .padding(.horizontal, Spacing.l)
            .padding(.vertical, Spacing.s)
            .background(Palette.surface)
        }
    }

    private var sideBySideCanvas: some View {
        HStack(spacing: 0) {
            paneColumn(label: "A", visual: visualA, side: payload.a, other: visualB, accent: false)
            Divider()
            paneColumn(label: "B", visual: visualB, side: payload.b, other: visualA, accent: true)
        }
    }

    private func paneColumn(label: String, visual: DecodedVisual?, side: BinarySideData, other: DecodedVisual?, accent: Bool) -> some View {
        let sizeChanged = visual != nil && other != nil
            && (visual!.pixelWidth != other!.pixelWidth || visual!.pixelHeight != other!.pixelHeight)
        return VStack(spacing: 0) {
            if let visual {
                zoomableSurface {
                    renderedImage(visual.image)
                }
            } else {
                ContentUnavailableView("Page \(pageIndex + 1) Not Present", systemImage: "doc")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(canvasBackground)
            }
            Divider()
            HStack(spacing: Spacing.s) {
                SideMarker(label: label, active: true, color: accent ? Palette.accent : .secondary)
                if let visual {
                    Text(visual.dimensionsLabel)
                        .appFont(.caption, sizeChanged ? .semibold : .regular, design: .monospaced)
                        .foregroundStyle(sizeChanged ? Palette.modification : .secondary)
                    Text("· \(visual.formatLabel) · \(side.formattedSize)")
                        .appFont(.caption, design: .monospaced)
                        .foregroundStyle(.secondary)
                } else {
                    Text("Not present").appFont(.caption).foregroundStyle(.tertiary)
                }
                Spacer()
            }
            .padding(.horizontal, Spacing.m)
            .padding(.vertical, Spacing.xs + 2)
            .background(Palette.surface)
        }
    }

    private var swipeCanvas: some View {
        GeometryReader { geo in
            let splitX = max(16, min(geo.size.width - 16, geo.size.width * swipeFraction))
            ZStack {
                canvasBackground

                // Right side (B) full canvas underneath, left side (A) clipped to 0..<splitX.
                if let visualB {
                    overlayImage(visualB.image, containerSize: geo.size)
                }
                if let visualA {
                    overlayImage(visualA.image, containerSize: geo.size)
                        .mask(alignment: .leading) {
                            Rectangle().frame(width: splitX)
                        }
                }

                // Vertical split divider + draggable glass knob.
                Rectangle()
                    .fill(Color.white.opacity(0.9))
                    .shadow(color: .black.opacity(0.45), radius: 2)
                    .frame(width: 2)
                    .position(x: splitX, y: geo.size.height / 2)
                    .allowsHitTesting(false)

                ZStack {
                    Capsule()
                        .fill(.ultraThinMaterial)
                        .overlay(Capsule().strokeBorder(Color.white.opacity(0.45), lineWidth: 1))
                        .shadow(color: .black.opacity(0.35), radius: 4, y: 1)
                    Image(systemName: "chevron.left.chevron.right")
                        .appFont(.micro, .bold)
                        .foregroundStyle(.primary)
                }
                .frame(width: 34, height: 24)
                .position(x: splitX, y: geo.size.height / 2)
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { value in
                            let f = value.location.x / max(1, geo.size.width)
                            swipeFraction = min(0.98, max(0.02, f))
                        }
                )
                .columnResizeCursor()

                // Corner side labels
                VStack {
                    HStack {
                        cornerBadge("A · Before", accent: false)
                        Spacer()
                        cornerBadge("B · After", accent: true)
                    }
                    .padding(Spacing.l)
                    Spacer()
                }
                .allowsHitTesting(false)
            }
            .contentShape(Rectangle())
            .grabCursor(enabled: !isFitToView, active: isPanning)
            .gesture(
                DragGesture(minimumDistance: 2)
                    .onChanged { value in
                        if isFitToView {
                            let f = value.location.x / max(1, geo.size.width)
                            swipeFraction = min(0.98, max(0.02, f))
                        } else {
                            isPanning = true
                            panOffset = CGSize(
                                width: dragStartOffset.width + value.translation.width,
                                height: dragStartOffset.height + value.translation.height
                            )
                        }
                    }
                    .onEnded { _ in
                        isPanning = false
                        dragStartOffset = panOffset
                    }
            )
            .simultaneousGesture(magnificationGesture)
            .onTapGesture(count: 2) { resetZoom() }
        }
        .clipped()
    }

    private var onionSkinCanvas: some View {
        VStack(spacing: 0) {
            GeometryReader { geo in
                ZStack {
                    canvasBackground
                    if let visualA {
                        overlayImage(visualA.image, containerSize: geo.size)
                    }
                    if let visualB {
                        overlayImage(visualB.image, containerSize: geo.size)
                            .opacity(blinkShowA ? 0 : onionOpacity)
                    }
                }
                .contentShape(Rectangle())
                .grabCursor(enabled: !isFitToView, active: isPanning)
                .gesture(panGesture)
                .simultaneousGesture(magnificationGesture)
                .onTapGesture(count: 2) { resetZoom() }
            }
            .clipped()

            Divider()
            HStack(spacing: Spacing.m) {
                Button("A") { onionOpacity = 0 }
                    .buttonStyle(.borderless)
                    .appFont(.caption, .semibold)
                    .foregroundStyle(onionOpacity < 0.05 ? Palette.accent : .secondary)
                    .pointingHandCursor()
                Slider(value: $onionOpacity, in: 0...1)
                    .frame(maxWidth: 260)
                Button("B") { onionOpacity = 1 }
                    .buttonStyle(.borderless)
                    .appFont(.caption, .semibold)
                    .foregroundStyle(onionOpacity > 0.95 ? Palette.accent : .secondary)
                    .pointingHandCursor()
                Text("\(Int((onionOpacity * 100).rounded()))%")
                    .appFont(.micro, design: .monospaced)
                    .foregroundStyle(.secondary)
                    .frame(width: 34, alignment: .trailing)
                Divider().frame(height: 14)
                Button {
                    blinkShowA.toggle()
                } label: {
                    Label(blinkShowA ? "Showing A" : "Toggle A/B", systemImage: "eye")
                        .appFont(.caption)
                }
                .buttonStyle(.borderless)
                .pointingHandCursor()
                .help("Quickly flip between A and B")
            }
            .padding(.horizontal, Spacing.l)
            .padding(.vertical, Spacing.s)
            .background(Palette.surface)
        }
    }

    private var differenceCanvas: some View {
        VStack(spacing: 0) {
            if isComputingDiff {
                ProgressView("Computing pixel difference…")
                    .controlSize(.small)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(canvasBackground)
            } else if let pixelDiff {
                zoomableSurface {
                    renderedImage(pixelDiff.image)
                }
                .overlay(alignment: .top) {
                    HStack(spacing: Spacing.s) {
                        Image(systemName: pixelDiff.changedPixels == 0 ? "checkmark.circle.fill" : "sparkles")
                            .foregroundStyle(pixelDiff.changedPixels == 0 ? Palette.positive : Palette.accent)
                        Text(pixelDiff.summaryLabel)
                            .appFont(.caption, .semibold)
                    }
                    .padding(.horizontal, Spacing.l)
                    .padding(.vertical, Spacing.xs + 2)
                    .glassCapsule()
                    .padding(.top, Spacing.l)
                }
            } else {
                ContentUnavailableView("Couldn't Compute Difference", systemImage: "exclamationmark.triangle")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }

    // MARK: Zoomable image primitives

    private func zoomableSurface<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        let rendered = content()
        return GeometryReader { geo in
            ZStack {
                canvasBackground
                rendered
                    .scaleEffect(isFitToView ? 1.0 : zoomScale)
                    .offset(panOffset)
                    .frame(maxWidth: geo.size.width - 32, maxHeight: geo.size.height - 32)
            }
            .frame(width: geo.size.width, height: geo.size.height)
            .contentShape(Rectangle())
            .grabCursor(enabled: !isFitToView, active: isPanning)
            .gesture(panGesture)
            .simultaneousGesture(magnificationGesture)
            .onTapGesture(count: 2) { resetZoom() }
        }
        .clipped()
    }

    private func renderedImage(_ cgImage: CGImage) -> some View {
        Image(decorative: cgImage, scale: 1.0)
            .resizable()
            .interpolation(zoomScale >= 2.0 ? .none : .high)
            .aspectRatio(contentMode: .fit)
            .shadow(color: .black.opacity(0.18), radius: 6, y: 2)
    }

    private func overlayImage(_ cgImage: CGImage, containerSize: CGSize) -> some View {
        renderedImage(cgImage)
            .frame(maxWidth: max(1, containerSize.width - 40), maxHeight: max(1, containerSize.height - 40))
            .scaleEffect(isFitToView ? 1.0 : zoomScale)
            .offset(panOffset)
    }

    private var panGesture: some Gesture {
        DragGesture(minimumDistance: 2)
            .onChanged { value in
                guard !isFitToView else { return }
                isPanning = true
                panOffset = CGSize(
                    width: dragStartOffset.width + value.translation.width,
                    height: dragStartOffset.height + value.translation.height
                )
            }
            .onEnded { _ in
                isPanning = false
                dragStartOffset = panOffset
            }
    }

    private var magnificationGesture: some Gesture {
        MagnificationGesture()
            .onChanged { value in
                isFitToView = false
                zoomScale = min(8.0, max(0.25, value))
            }
    }

    @ViewBuilder
    private var canvasBackground: some View {
        switch backdrop {
        case .checkerboard:
            CheckerboardBackground()
        case .light:
            Color.white
        case .dark:
            Color(red: 0.09, green: 0.09, blue: 0.10)
        }
    }

    private func cornerBadge(_ text: String, accent: Bool) -> some View {
        Text(text)
            .appFont(.micro, .semibold)
            .foregroundStyle(accent ? Palette.accent : .primary)
            .padding(.horizontal, Spacing.m)
            .padding(.vertical, 3)
            .glassCapsule()
    }

    // MARK: Bottom bar

    private var bottomBar: some View {
        HStack(spacing: Spacing.m) {
            if hasBothSides {
                Picker("Compare Mode", selection: $compareMode) {
                    ForEach(ImageCompareMode.allCases) { m in
                        Label(m.title, systemImage: m.symbol).tag(m)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
                .pointingHandCursor()
                .help("Visual comparison mode")
            }

            if showsSVGToggle {
                Picker("SVG View", selection: $model.svgDisplayMode) {
                    Text("Visual").tag(SVGDisplayMode.visual)
                    Text("Code").tag(SVGDisplayMode.code)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
                .pointingHandCursor()
                .help("Switch between rendered SVG preview and XML source diff")
            }

            Picker("Backdrop", selection: $backdrop) {
                ForEach(ImageCanvasBackdrop.allCases) { bg in
                    Image(systemName: bg.symbol).help(bg.title).tag(bg)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
            .pointingHandCursor()
            .help("Canvas background (Checkerboard / Light / Dark)")

            if payload.kind == .pdf && maxPages > 1 {
                Divider().frame(height: 14)
                HStack(spacing: 4) {
                    Button { pageIndex = max(0, pageIndex - 1) } label: { Image(systemName: "chevron.left") }
                        .disabled(pageIndex <= 0)
                        .pointingHandCursor(pageIndex > 0)
                        .help("Previous page")
                    Text("Page \(pageIndex + 1) of \(maxPages)")
                        .appFont(.caption)
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                    Button { pageIndex = min(maxPages - 1, pageIndex + 1) } label: { Image(systemName: "chevron.right") }
                        .disabled(pageIndex >= maxPages - 1)
                        .pointingHandCursor(pageIndex < maxPages - 1)
                        .help("Next page")
                }
            }

            Spacer(minLength: Spacing.s)

            if let delta = payload.formattedDelta {
                Text(delta)
                    .appFont(.micro, .medium, design: .monospaced)
                    .foregroundStyle(payload.sizeDelta > 0 ? Palette.addition : Palette.deletion)
                    .lineLimit(1)
            } else if payload.isIdentical {
                Label("Identical", systemImage: "equal.circle")
                    .appFont(.micro, .medium)
                    .foregroundStyle(.secondary)
            }

            Divider().frame(height: 14)

            HStack(spacing: 4) {
                Button { adjustZoom(by: 0.8) } label: { Image(systemName: "minus.magnifyingglass") }
                    .pointingHandCursor()
                    .help("Zoom out")
                Button { resetZoom() } label: {
                    Text(isFitToView ? "Fit" : "\(Int((zoomScale * 100).rounded()))%")
                        .appFont(.micro, .medium, design: .monospaced)
                        .frame(minWidth: 34)
                }
                .pointingHandCursor()
                .help("Fit to view (double-click canvas)")
                Button {
                    isFitToView = false
                    zoomScale = 1.0
                    panOffset = .zero
                    dragStartOffset = .zero
                } label: {
                    Text("1:1").appFont(.micro, .medium, design: .monospaced)
                }
                .pointingHandCursor()
                .help("Actual size (100%)")
                Button { adjustZoom(by: 1.25) } label: { Image(systemName: "plus.magnifyingglass") }
                    .pointingHandCursor()
                    .help("Zoom in")
            }

            if canStageWholeFile {
                Divider().frame(height: 14)
                Button {
                    model.performHunk(.stage, HunkEntry(block: 0, hunk: nil))
                } label: {
                    Label("Stage File", systemImage: "plus.circle")
                }
                .glassButtonStyle(prominent: true)
                .pointingHandCursor()
            }
        }
        .controlSize(.small)
        .buttonStyle(.borderless)
        .padding(.horizontal, Spacing.l)
        .frame(height: 34)
        .background(Palette.surface)
    }

    // MARK: Actions & Decoding

    private func adjustZoom(by factor: CGFloat) {
        let base = isFitToView ? 1.0 : zoomScale
        isFitToView = false
        zoomScale = min(8.0, max(0.25, base * factor))
    }

    private func resetZoom() {
        isFitToView = true
        zoomScale = 1.0
        panOffset = .zero
        dragStartOffset = .zero
    }

    private func decodeImages() async {
        isDecoding = true
        decodeFailed = false
        pixelDiff = nil

        async let da = ImageDiffDecoder.decode(
            side: payload.a, kind: payload.kind, formatLabel: payload.formatLabel, pageIndex: pageIndex
        )
        async let db = ImageDiffDecoder.decode(
            side: payload.b, kind: payload.kind, formatLabel: payload.formatLabel, pageIndex: pageIndex
        )
        let (a, b) = await (da, db)
        guard !Task.isCancelled else { return }

        visualA = a
        visualB = b
        isDecoding = false
        decodeFailed = (a == nil && b == nil)

        if compareMode == .difference, a != nil, b != nil {
            await computePixelDiffIfNeeded()
        }
    }

    private func computePixelDiffIfNeeded() async {
        guard let a = visualA?.image, let b = visualB?.image else { return }
        isComputingDiff = true
        let result = await ImageDiffDecoder.computeDifference(a: a, b: b)
        guard !Task.isCancelled else { return }
        pixelDiff = result
        isComputingDiff = false
    }
}

/// GPU-friendly tiled checkerboard backdrop for transparent images (zero per-frame heap churn).
private struct CheckerboardBackground: View {
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        Canvas { ctx, size in
            let tile: CGFloat = 12
            let light: Color = colorScheme == .dark ? Color(white: 0.16) : Color(white: 0.94)
            let dark: Color = colorScheme == .dark ? Color(white: 0.12) : Color(white: 0.86)
            ctx.fill(Path(CGRect(origin: .zero, size: size)), with: .color(light))

            let cols = Int(ceil(size.width / tile))
            let rows = Int(ceil(size.height / tile))
            var path = Path()
            for r in 0..<rows {
                let startCol = r % 2 == 0 ? 0 : 1
                var c = startCol
                while c < cols {
                    path.addRect(CGRect(x: CGFloat(c) * tile, y: CGFloat(r) * tile, width: tile, height: tile))
                    c += 2
                }
            }
            ctx.fill(path, with: .color(dark))
        }
    }
}
