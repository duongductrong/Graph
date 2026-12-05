//
//  Typography.swift
//  Graph
//
//  One type scale, SF Pro throughout, SF Mono for code. Graph is a dense
//  developer tool, so the scale runs small: most rows are 12.5 pt, metadata
//  drops to 10.5–11.5 pt, and only empty states and the welcome title grow.
//
//  Use `.appFont(.row)` instead of `.font(.system(size:))` so the scale can be
//  tuned here in one place. Weight and design are arguments, not new styles:
//
//      Text(subject).appFont(.row, .medium)
//      Text(sha).appFont(.label, design: .monospaced)
//
//  macOS has no Dynamic Type, so the system text styles (`.caption`,
//  `.callout`, …) map onto this scale:
//      caption / caption2 → micro   subheadline → caption   callout → control
//      body → body                  headline → body, bold   title3 → heading
//

import SwiftUI

enum AppFont: CaseIterable {
    /// 8 — glyphs inside chips (A/B markers on tabs).
    case nano
    /// 9 — check marks and tags on conflict markers.
    case mini
    /// 10 — badge text, counters, remote chips, `FileStatusBadge`.
    case micro
    /// 10.5 — secondary metadata under a row: paths, SHAs, change counts.
    case label
    /// 11 — captions, section labels, toolbar counters.
    case caption
    /// 11.5 — secondary lines in inspectors, dates, commit-detail text.
    case detail
    /// 12 — controls and panel rows.
    case control
    /// 12.5 — primary row text: commit rows, changed files, diff code.
    case row
    /// 13 — body copy, headlines inside panels.
    case body
    /// 14 — panel titles (commit subject, conflict header).
    case subtitle
    /// 15 — section icons, big counters.
    case heading
    /// 17 — page-level headings.
    case title
    /// 34 — the welcome window title. One per app.
    case hero
    /// 40 — a large symbol on an empty state.
    case glyph

    var size: CGFloat {
        switch self {
        case .nano: 8
        case .mini: 9
        case .micro: 10
        case .label: 10.5
        case .caption: 11
        case .detail: 11.5
        case .control: 12
        case .row: 12.5
        case .body: 13
        case .subtitle: 14
        case .heading: 15
        case .title: 17
        case .hero: 34
        case .glyph: 40
        }
    }

    var name: String {
        switch self {
        case .nano: "Nano"
        case .mini: "Mini"
        case .micro: "Micro"
        case .label: "Label"
        case .caption: "Caption"
        case .detail: "Detail"
        case .control: "Control"
        case .row: "Row"
        case .body: "Body"
        case .subtitle: "Subtitle"
        case .heading: "Heading"
        case .title: "Title"
        case .hero: "Hero"
        case .glyph: "Glyph"
        }
    }

    func font(_ weight: Font.Weight = .regular, design: Font.Design = .default) -> Font {
        .system(size: size, weight: weight, design: design)
    }
}

extension Font {
    /// A step of the scale as a `Font`, for call sites that need a value
    /// (`Text.font`, shared constants) rather than a modifier.
    static func app(_ style: AppFont, _ weight: Font.Weight = .regular, design: Font.Design = .default) -> Font {
        style.font(weight, design: design)
    }

    /// For glyphs that scale with their container (avatar initials). Prefer
    /// a step of `AppFont` whenever the size is fixed.
    static func appScaled(_ size: CGFloat, _ weight: Font.Weight = .regular, design: Font.Design = .default) -> Font {
        .system(size: size, weight: weight, design: design)
    }
}

private struct ScaledAppFontModifier: ViewModifier {
    @Environment(\.appearance) private var appearance
    let style: AppFont
    let weight: Font.Weight
    let design: Font.Design

    func body(content: Content) -> some View {
        content.font(appearance.swiftUIFont(style, weight, design: design))
    }
}

private struct DynamicCodeFontModifier: ViewModifier {
    @Environment(\.appearance) private var appearance
    let isGutter: Bool

    func body(content: Content) -> some View {
        content.font(isGutter ? appearance.swiftUIGutterFont() : appearance.swiftUICodeFont())
    }
}

extension View {
    func appFont(_ style: AppFont, _ weight: Font.Weight = .regular, design: Font.Design = .default) -> some View {
        modifier(ScaledAppFontModifier(style: style, weight: weight, design: design))
    }

    /// Applies the user's configured monospace code font (family, size, weight).
    func codeFont() -> some View {
        modifier(DynamicCodeFontModifier(isGutter: false))
    }

    /// Applies the user's configured code gutter (line number) font.
    func codeGutterFont() -> some View {
        modifier(DynamicCodeFontModifier(isGutter: true))
    }
}

/// Fonts for source code and diffs: monospaced, one size per role so the
/// gutter and the code column stay in step.
enum CodeFont {
    static let size: CGFloat = AppFont.row.size
    static let line = Font.app(.row, design: .monospaced)
    static let gutter = Font.app(.caption, design: .monospaced)
    static let inline = Font.app(.detail, design: .monospaced)
}
