import SwiftUI

// Liquid Glass helpers. On macOS 26 these use the native glass APIs; on 14–15 they fall back to materials.

extension View {
    /// Glass background in a shape (rounded rect by default).
    @ViewBuilder
    func glassCard(cornerRadius: CGFloat = 16, tint: Color? = nil, interactive: Bool = false) -> some View {
        if #available(macOS 26.0, *) {
            let glass: Glass = tint.map { Glass.regular.tint($0.opacity(0.35)) } ?? .regular
            self.glassEffect(interactive ? glass.interactive() : glass, in: .rect(cornerRadius: cornerRadius))
        } else {
            self.background(.regularMaterial, in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous).strokeBorder(.white.opacity(0.12)))
                .shadow(color: .black.opacity(0.12), radius: 12, y: 4)
        }
    }

    /// Capsule glass, for pills/toasts/status chips.
    @ViewBuilder
    func glassCapsule(tint: Color? = nil, interactive: Bool = false) -> some View {
        if #available(macOS 26.0, *) {
            let glass: Glass = tint.map { Glass.regular.tint($0.opacity(0.35)) } ?? .regular
            self.glassEffect(interactive ? glass.interactive() : glass, in: .capsule)
        } else {
            self.background(.regularMaterial, in: Capsule())
                .overlay(Capsule().strokeBorder(.white.opacity(0.12)))
        }
    }

    /// Glass button style on macOS 26, bordered elsewhere.
    @ViewBuilder
    func glassButtonStyle(prominent: Bool = false) -> some View {
        if #available(macOS 26.0, *) {
            if prominent { self.buttonStyle(.glassProminent) } else { self.buttonStyle(.glass) }
        } else {
            if prominent { self.buttonStyle(.borderedProminent) } else { self.buttonStyle(.bordered) }
        }
    }
}

/// Groups glass shapes so they blend/morph together on macOS 26.
struct GlassGroup<Content: View>: View {
    var spacing: CGFloat = 8
    @ViewBuilder var content: Content

    var body: some View {
        if #available(macOS 26.0, *) {
            GlassEffectContainer(spacing: spacing) { content }
        } else {
            content
        }
    }
}

// MARK: - Palette

enum GraphPalette {
    /// Lane colors (matches the vivid branch colors of the reference graph).
    static let lanes: [Color] = [
        Color(red: 0.12, green: 0.53, blue: 0.95),   // blue
        Color(red: 0.20, green: 0.80, blue: 0.30),   // green
        Color(red: 0.96, green: 0.60, blue: 0.10),   // orange
        Color(red: 0.70, green: 0.25, blue: 0.90),   // purple
        Color(red: 0.95, green: 0.25, blue: 0.55),   // pink
        Color(red: 0.10, green: 0.75, blue: 0.80),   // teal
        Color(red: 0.95, green: 0.80, blue: 0.15),   // yellow
        Color(red: 0.90, green: 0.30, blue: 0.25),   // red
    ]
    static func lane(_ i: Int) -> Color { lanes[((i % lanes.count) + lanes.count) % lanes.count] }

    static let addition = Color(red: 0.20, green: 0.70, blue: 0.35)
    static let deletion = Color(red: 0.90, green: 0.30, blue: 0.30)
    static let modification = Color(red: 0.25, green: 0.50, blue: 0.95)
    static let conflict = Color(red: 0.95, green: 0.75, blue: 0.15)
    static let accent = Color(red: 0.54, green: 0.35, blue: 0.90)    // purple "B" accent

    /// Content surface: transparent, so panes, headers and the graph sit directly on the
    /// window's own (wallpaper-tinted on macOS 26) background — one continuous sheet,
    /// no separate opaque "editor" layer.
    static let surface = Color.clear

    // Change tints are adaptive: stronger in light mode, restrained in dark mode so a warm
    // color like yellow never turns into a muddy brown block over the dark window.
    static let additionBG = adaptive(addition, light: 0.16, dark: 0.13)
    static let deletionBG = adaptive(deletion, light: 0.14, dark: 0.12)
    static let modificationBG = adaptive(modification, light: 0.12, dark: 0.12)
    static let conflictBG = adaptive(conflict, light: 0.10, dark: 0.0)
    static let conflictBGStrong = adaptive(conflict, light: 0.38, dark: 0.22)

    static func adaptive(_ color: Color, light: CGFloat, dark: CGFloat) -> Color {
        let base = NSColor(color)
        return Color(nsColor: NSColor(name: nil) { appearance in
            let isDark = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            return base.withAlphaComponent(isDark ? dark : light)
        })
    }

    static func color(for status: FileStatusCode) -> Color {
        switch status {
        case .added, .untracked: addition
        case .deleted: deletion
        case .unmerged: conflict
        case .renamed, .copied: accent
        default: modification
        }
    }
}

// MARK: - Small shared views

/// Circle with author initials, colored deterministically from the name.
struct AvatarView: View {
    let name: String
    var size: CGFloat = 28

    var initials: String {
        let parts = name.split(separator: " ").prefix(2)
        let s = parts.compactMap(\.first).map(String.init).joined()
        return s.isEmpty ? "?" : s.uppercased()
    }

    var body: some View {
        let hash = name.unicodeScalars.reduce(0) { ($0 &* 31 &+ Int($1.value)) & 0xffff }
        let color = GraphPalette.lane(hash)
        Circle()
            .fill(LinearGradient(colors: [color.opacity(0.9), color.opacity(0.6)], startPoint: .top, endPoint: .bottom))
            .overlay(Text(initials).font(.system(size: size * 0.4, weight: .semibold)).foregroundStyle(.white))
            .frame(width: size, height: size)
    }
}

/// Status letter badge (M/A/D/R/U) for file lists.
struct FileStatusBadge: View {
    let status: FileStatusCode
    var body: some View {
        Text(status.letter)
            .font(.system(size: 10, weight: .bold, design: .rounded))
            .foregroundStyle(.white)
            .frame(width: 16, height: 16)
            .background(GraphPalette.color(for: status), in: RoundedRectangle(cornerRadius: 4, style: .continuous))
            .help(status.label)
    }
}

/// Small "A" / "B" side marker like the reference diff header.
struct SideMarker: View {
    let label: String
    var active: Bool = true
    var color: Color = GraphPalette.accent
    var body: some View {
        Text(label)
            .font(.system(size: 10, weight: .bold, design: .rounded))
            .foregroundStyle(active ? .white : .secondary)
            .frame(width: 16, height: 16)
            .background(active ? color : Color.secondary.opacity(0.15), in: RoundedRectangle(cornerRadius: 4, style: .continuous))
    }
}

/// Glass toast overlay bound to `RepositoryStore.toast`.
struct ToastView: View {
    let toast: Toast
    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: icon).foregroundStyle(color)
            Text(toast.message).font(.callout).lineLimit(3)
        }
        .padding(.horizontal, 14).padding(.vertical, 9)
        .glassCapsule(tint: toast.kind == .error ? color : nil)
        .frame(maxWidth: 520)
    }
    private var icon: String {
        switch toast.kind { case .info: "info.circle.fill"; case .success: "checkmark.circle.fill"; case .error: "exclamationmark.triangle.fill" }
    }
    private var color: Color {
        switch toast.kind { case .info: .blue; case .success: .green; case .error: .red }
    }
}

extension Date {
    /// "30.09.25" short style used in the reference history panel.
    var shortGraphDate: String {
        let f = DateFormatter(); f.dateFormat = "dd.MM.yy"; return f.string(from: self)
    }
    /// "3 Sep 2019 23:27"
    var graphDateTime: String {
        let f = DateFormatter(); f.dateFormat = "d MMM yyyy HH:mm"; return f.string(from: self)
    }
    /// "23. September 2025 at 19:55"
    var longGraphDate: String {
        let f = DateFormatter(); f.dateFormat = "d. MMMM yyyy 'at' HH:mm"; return f.string(from: self)
    }
}
