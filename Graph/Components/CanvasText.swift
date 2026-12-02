import AppKit
import CoreText

/// CoreText helpers for rows drawn straight into a flipped view (recycled table cells).
enum CanvasText {
    static func line(_ string: String, font: NSFont, color: NSColor) -> CTLine {
        CTLineCreateWithAttributedString(NSAttributedString(string: string, attributes: [.font: font, .foregroundColor: color]))
    }

    static func width(_ line: CTLine) -> CGFloat {
        CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil))
    }

    /// `string` as one line no wider than `width`.
    static func truncated(_ string: String, font: NSFont, color: NSColor, width: CGFloat,
                          type: CTLineTruncationType) -> CTLine {
        let full = line(string, font: font, color: color)
        guard self.width(full) > width else { return full }
        return CTLineCreateTruncatedLine(full, Double(width), type, line("…", font: font, color: color)) ?? full
    }

    /// Baseline that centres `font`'s line box in a strip starting at `top` (flipped coordinates).
    static func baseline(_ font: NSFont, top: CGFloat, height: CGFloat) -> CGFloat {
        top + floor(height * 0.5 + (font.ascender + font.descender) * 0.5 + 0.5)
    }

    static func draw(_ line: CTLine, x: CGFloat, baseline: CGFloat, in ctx: CGContext) {
        ctx.saveGState()
        ctx.textMatrix = CGAffineTransform(scaleX: 1, y: -1)
        ctx.textPosition = CGPoint(x: x, y: baseline)
        CTLineDraw(line, ctx)
        ctx.restoreGState()
    }
}

extension NSColor {
    /// The colour with its own alpha scaled by `factor` (SwiftUI's `.opacity`). Resolves dynamic colours against
    /// the current drawing appearance, so only call it while drawing.
    func faded(_ factor: CGFloat) -> NSColor {
        let resolved = usingColorSpace(.sRGB) ?? self
        return resolved.withAlphaComponent(resolved.alphaComponent * factor)
    }
}
