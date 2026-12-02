import SwiftUI
import AppKit

/// Status letter badge (M/A/D/R/U) for file lists.
struct FileStatusBadge: View {
    let status: FileStatusCode
    var body: some View {
        Text(status.letter)
            .appFont(.micro, .bold, design: .rounded)
            .foregroundStyle(Palette.onFill)
            .frame(width: 16, height: 16)
            .background(Palette.color(for: status), in: RoundedRectangle(cornerRadius: Radius.badge, style: .continuous))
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
    static func draw(_ status: FileStatusCode, at origin: CGPoint, in ctx: CGContext) {
        let rect = CGRect(origin: origin, size: CGSize(width: side, height: side))
        ctx.setFillColor(Palette.nsColor(for: status).cgColor)
        ctx.addPath(CGPath(roundedRect: rect, cornerWidth: Radius.badge, cornerHeight: Radius.badge, transform: nil))
        ctx.fillPath()
        let line = CanvasText.line(status.letter, font: font, color: .white)
        CanvasText.draw(line, x: rect.midX - CanvasText.width(line) / 2,
                        baseline: CanvasText.baseline(font, top: rect.minY, height: rect.height), in: ctx)
    }
}
