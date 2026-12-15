import SwiftUI
import AppKit

/// Status letter badge (M/A/D/R/U) for file lists.
/// Uses a restrained translucent tint with a hairline border so it never collides visually
/// with solid checkboxes or row selections while keeping clear semantic colour cues.
struct FileStatusBadge: View {
    let status: FileStatusCode
    var emphasized: Bool = false

    private var tint: Color { Palette.color(for: status) }
    private var letterColor: Color {
        if emphasized { return Palette.onFill }
        return status == .unmerged ? Palette.warning : tint
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Radius.badge, style: .continuous)
        Text(status.letter)
            .appFont(.micro, .bold, design: .rounded)
            .foregroundStyle(letterColor)
            .frame(width: Self.side, height: Self.side)
            .background(emphasized ? Palette.onFill.opacity(0.20) : tint.opacity(0.15), in: shape)
            .overlay(shape.strokeBorder(emphasized ? Palette.onFill.opacity(0.38) : tint.opacity(0.36), lineWidth: 0.75))
            .help(status.label)
    }
}

extension FileStatusBadge {
    static let side: CGFloat = 16
    private static let font: NSFont = {
        let base = NSFont.systemFont(ofSize: AppFont.micro.size, weight: .bold)
        return base.fontDescriptor.withDesign(.rounded).flatMap { NSFont(descriptor: $0, size: base.pointSize) } ?? base
    }()

    /// The same badge drawn into a flipped CoreGraphics context, for rows of a virtualized table.
    static func draw(_ status: FileStatusCode, at origin: CGPoint, emphasized: Bool = false, in ctx: CGContext) {
        let rect = CGRect(origin: origin, size: CGSize(width: side, height: side))
        let base = Palette.nsColor(for: status)
        let fill: NSColor = emphasized ? NSColor.white.withAlphaComponent(0.20) : base.withAlphaComponent(0.16)
        let stroke: NSColor = emphasized ? NSColor.white.withAlphaComponent(0.38) : base.withAlphaComponent(0.38)
        let textColor: NSColor = emphasized ? .white : (status == .unmerged ? .systemOrange : base)

        ctx.saveGState()
        let fillPath = CGPath(roundedRect: rect, cornerWidth: Radius.badge, cornerHeight: Radius.badge, transform: nil)
        ctx.setFillColor(fill.cgColor)
        ctx.addPath(fillPath)
        ctx.fillPath()

        let strokeRect = rect.insetBy(dx: 0.375, dy: 0.375)
        let strokePath = CGPath(roundedRect: strokeRect, cornerWidth: max(1, Radius.badge - 0.375),
                                cornerHeight: max(1, Radius.badge - 0.375), transform: nil)
        ctx.setStrokeColor(stroke.cgColor)
        ctx.setLineWidth(0.75)
        ctx.addPath(strokePath)
        ctx.strokePath()
        ctx.restoreGState()

        let line = CanvasText.line(status.letter, font: font, color: textColor)
        CanvasText.draw(line, x: rect.midX - CanvasText.width(line) / 2,
                        baseline: CanvasText.baseline(font, top: rect.minY, height: rect.height), in: ctx)
    }
}
