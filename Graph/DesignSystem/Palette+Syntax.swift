//
//  Palette+Syntax.swift
//  Graph
//
//  Colour of syntax-highlighted code. Each token has a light and a dark value;
//  operators and punctuation keep the normal text colour (`nil`).
//

import SwiftUI
import AppKit

extension Palette {
    /// Foreground for a syntax token; `nil` means "use the default text colour".
    static func syntax(_ token: SyntaxToken) -> Color? { syntaxColors[token] }

    private static let syntaxColors: [SyntaxToken: Color] = {
        func c(_ light: (CGFloat, CGFloat, CGFloat), _ dark: (CGFloat, CGFloat, CGFloat)) -> Color {
            Color(nsColor: NSColor(name: nil) { appearance in
                let isDark = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
                let v = isDark ? dark : light
                return NSColor(srgbRed: v.0, green: v.1, blue: v.2, alpha: 1)
            })
        }
        return [
            .keyword:   c((0.67, 0.05, 0.57), (1.00, 0.47, 0.69)),
            .string:    c((0.77, 0.10, 0.09), (1.00, 0.51, 0.44)),
            .comment:   c((0.42, 0.47, 0.51), (0.50, 0.55, 0.60)),
            .number:    c((0.11, 0.00, 0.81), (0.85, 0.78, 0.45)),
            .type:      c((0.11, 0.43, 0.45), (0.35, 0.85, 0.80)),
            .function:  c((0.20, 0.35, 0.52), (0.40, 0.70, 1.00)),
            .property:  c((0.25, 0.42, 0.50), (0.55, 0.80, 0.90)),
            .constant:  c((0.33, 0.14, 0.65), (0.72, 0.62, 1.00)),
            .attribute: c((0.55, 0.34, 0.05), (0.92, 0.66, 0.40)),
            .tag:       c((0.62, 0.09, 0.36), (1.00, 0.50, 0.60)),
        ]
    }()
}
