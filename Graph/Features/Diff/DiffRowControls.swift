import AppKit

/// Stage / Unstage / Discard buttons on the first row of a hunk. AppKit, not SwiftUI: see `GlassBackgroundView`.
final class HunkActionBarView: NSView {
    enum Kind: Hashable {
        /// An untracked file, which can only be staged whole.
        case wholeFile
        case staged(selectedLines: Int)
        case unstaged(selectedLines: Int)

        init(entry: HunkEntry, stagedSource: Bool, selectedLines: Int = 0) {
            if entry.hunk == nil {
                self = .wholeFile
            } else if stagedSource {
                self = .staged(selectedLines: selectedLines)
            } else {
                self = .unstaged(selectedLines: selectedLines)
            }
        }
    }

    private struct Spec {
        let title: String
        let symbol: String
        let action: HunkAction
        let help: String
        var color: NSColor = .labelColor
        var hoverColor: NSColor? = .controlAccentColor
    }

    private static func specs(_ kind: Kind) -> [Spec] {
        switch kind {
        case .wholeFile:
            return [Spec(title: "Stage File", symbol: "plus.circle", action: .stage, help: "Stage this new file")]
        case .staged(let selected):
            if selected > 0 {
                let unit = selected == 1 ? "Line" : "Lines"
                return [
                    Spec(title: "Unstage \(selected) \(unit)", symbol: "minus.circle", action: .unstage,
                         help: "Remove the selected \(unit.lowercased()) from the index"),
                    Spec(title: "Clear", symbol: "xmark.circle", action: .clearSelection,
                         help: "Clear selected lines (Esc)", color: .secondaryLabelColor, hoverColor: .labelColor),
                ]
            }
            return [Spec(title: "Unstage Hunk", symbol: "minus.circle", action: .unstage,
                         help: "Remove this hunk from the index")]
        case .unstaged(let selected):
            if selected > 0 {
                let unit = selected == 1 ? "Line" : "Lines"
                return [
                    Spec(title: "Stage \(selected) \(unit)", symbol: "plus.circle", action: .stage,
                         help: "Add the selected \(unit.lowercased()) to the index"),
                    Spec(title: "Discard \(selected) \(unit)", symbol: "arrow.uturn.backward", action: .discard,
                         help: "Revert the selected \(unit.lowercased())", color: Palette.deletionNS, hoverColor: Palette.deletionNS),
                    Spec(title: "Clear", symbol: "xmark.circle", action: .clearSelection,
                         help: "Clear selected lines (Esc)", color: .secondaryLabelColor, hoverColor: .labelColor),
                ]
            }
            return [
                Spec(title: "Stage Hunk", symbol: "plus.circle", action: .stage, help: "Add this hunk to the index"),
                Spec(title: "Discard Hunk", symbol: "arrow.uturn.backward", action: .discard,
                     help: "Throw away this hunk's changes", color: Palette.deletionNS, hoverColor: Palette.deletionNS),
            ]
        }
    }

    static let height: CGFloat = 18
    private static let font = NSFont.systemFont(ofSize: AppFont.label.size, weight: .medium)
    private static let buttonPadding: CGFloat = 5
    private static let spacing: CGFloat = 2

    private(set) var kind: Kind?
    var perform: ((HunkAction) -> Void)?
    private let background = GlassBackgroundView()
    private var buttons: [(RowControlButton, HunkAction)] = []

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        addSubview(background)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override var isFlipped: Bool { true }

    /// Rebuilds the buttons only for a different set; recycled rows call this for every hunk they show.
    func configure(_ kind: Kind) {
        guard kind != self.kind else { return }
        self.kind = kind
        buttons.forEach { $0.0.removeFromSuperview() }
        buttons = Self.specs(kind).map { spec in
            let button = RowControlButton(title: spec.title, symbol: spec.symbol, font: Self.font, color: spec.color)
            button.hoverColor = spec.hoverColor
            button.toolTip = spec.help
            button.target = self
            button.action = #selector(tapped(_:))
            background.contentView.addSubview(button)
            return (button, spec.action)
        }
        needsLayout = true
    }

    /// The bar's size for a set of buttons, measured once.
    static func size(for kind: Kind) -> CGSize {
        if let size = sizes[kind] { return size }
        let widths = specs(kind).map {
            RowControlButton(title: $0.title, symbol: $0.symbol, font: font, color: $0.color).fittingSize.width
        }
        let size = CGSize(width: ceil(widths.reduce(0) { $0 + $1 + 2 * buttonPadding }
                                      + CGFloat(max(0, widths.count - 1)) * spacing + 2 * buttonPadding),
                          height: height)
        if sizes.count > 32 { sizes.removeAll(keepingCapacity: true) }
        sizes[kind] = size
        return size
    }
    private static var sizes: [Kind: CGSize] = [:]

    override func layout() {
        super.layout()
        background.frame = bounds
        var x = Self.buttonPadding
        for (button, _) in buttons {
            let size = button.fittingSize
            let width = ceil(size.width) + 2 * Self.buttonPadding
            button.frame = CGRect(x: x, y: 0, width: width, height: bounds.height)
            x += width + Self.spacing
        }
    }

    @objc private func tapped(_ sender: RowControlButton) {
        guard let action = buttons.first(where: { $0.0 === sender })?.1 else { return }
        perform?(action)
    }
}

/// The "⋯ N Unchanged Lines" row: a hairline either side of a glass pill that opens the fold.
final class DiffFoldCellView: NSView {
    static let reuseIdentifier = NSUserInterfaceItemIdentifier("DiffFoldCell")

    private static let font = NSFont.systemFont(ofSize: AppFont.caption.size, weight: .medium)
    private let pill = GlassBackgroundView()
    private var button: RowControlButton?
    private(set) var fold = -1
    private(set) var count = -1
    private var expand: (() -> Void)?
    var pillFrame: CGRect { pill.frame }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        identifier = Self.reuseIdentifier
        wantsLayer = true
        layerContentsRedrawPolicy = .onSetNeedsDisplay
        addSubview(pill)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override var isFlipped: Bool { true }
    override var isOpaque: Bool { false }

    func configure(fold: Int, count: Int, expand: @escaping () -> Void) {
        self.expand = expand
        guard fold != self.fold || count != self.count else { return }
        self.fold = fold
        self.count = count
        self.button?.removeFromSuperview()
        let button = RowControlButton(title: "\(count) Unchanged Lines", symbol: "ellipsis", font: Self.font,
                                      color: .secondaryLabelColor)
        button.hoverColor = .labelColor
        button.toolTip = "Show unchanged lines"
        button.target = self
        button.action = #selector(tapped)
        pill.contentView.addSubview(button)
        self.button = button
        needsLayout = true
    }

    override func layout() {
        super.layout()
        guard let button else { return }
        let size = button.fittingSize
        let pillSize = CGSize(width: ceil(size.width) + 20, height: ceil(size.height) + 6)
        let frame = CGRect(x: floor((bounds.width - pillSize.width) / 2), y: floor((bounds.height - pillSize.height) / 2),
                           width: pillSize.width, height: pillSize.height)
        if frame != pill.frame {
            pill.frame = frame
            needsDisplay = true       // the hairlines end at the pill
        }
        button.frame = pill.bounds
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        ctx.setFillColor(NSColor.secondaryLabelColor.faded(0.18).cgColor)
        let y = floor(bounds.midY)
        let left = CGRect(x: 12, y: y, width: max(0, pill.frame.minX - 10 - 12), height: 1)
        let right = CGRect(x: pill.frame.maxX + 10, y: y, width: max(0, bounds.width - 12 - pill.frame.maxX - 10), height: 1)
        ctx.fill([left, right])
    }

    @objc private func tapped() { expand?() }
}
