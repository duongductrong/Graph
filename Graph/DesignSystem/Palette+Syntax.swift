//
//  Palette+Syntax.swift
//  Graph
//
//  Colour of syntax-highlighted code. Each token has a light and a dark value;
//  the same roles apply to every bundled language and embedded code.
//

import SwiftUI
import AppKit

extension Palette {
    /// Theme colours are independent of parsing, so appearance changes only rebuild visible text layouts.
    static func syntaxNSColor(_ token: SyntaxToken) -> NSColor? { syntaxColors[token] }

    private static let syntaxColors: [SyntaxToken: NSColor] = {
        func c(_ light: (CGFloat, CGFloat, CGFloat), _ dark: (CGFloat, CGFloat, CGFloat)) -> NSColor {
            NSColor(name: nil) { appearance in
                let isDark = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
                let v = isDark ? dark : light
                return NSColor(srgbRed: v.0, green: v.1, blue: v.2, alpha: 1)
            }
        }
        return [
            .keyword:   c((0.67, 0.05, 0.57), (1.00, 0.47, 0.69)),
            .string:    c((0.72, 0.09, 0.08), (1.00, 0.51, 0.44)),
            .comment:   c((0.31, 0.36, 0.40), (0.59, 0.64, 0.69)),
            .number:    c((0.11, 0.00, 0.81), (0.85, 0.78, 0.45)),
            .type:      c((0.10, 0.40, 0.42), (0.35, 0.85, 0.80)),
            .function:  c((0.20, 0.35, 0.52), (0.40, 0.70, 1.00)),
            .property:  c((0.22, 0.39, 0.47), (0.55, 0.80, 0.90)),
            .constant:  c((0.33, 0.14, 0.65), (0.72, 0.62, 1.00)),
            .attribute: c((0.52, 0.31, 0.04), (0.92, 0.66, 0.40)),
            .tag:       c((0.62, 0.09, 0.36), (1.00, 0.50, 0.60)),
            .variable:  .labelColor,
            .parameter: c((0.34, 0.27, 0.54), (0.76, 0.72, 0.96)),
            .builtin:   c((0.36, 0.20, 0.63), (0.76, 0.64, 1.00)),
            .escape:    c((0.55, 0.26, 0.05), (1.00, 0.73, 0.42)),
            .regexp:    c((0.62, 0.18, 0.23), (1.00, 0.63, 0.57)),
            .heading:   c((0.13, 0.32, 0.62), (0.49, 0.73, 1.00)),
            .link:      c((0.08, 0.35, 0.65), (0.42, 0.73, 1.00)),
            .emphasis:  c((0.45, 0.23, 0.58), (0.83, 0.68, 0.94)),
            .operator:  .labelColor,
            .punctuation: .labelColor,
            .plain:     .labelColor,
        ]
    }()
}
