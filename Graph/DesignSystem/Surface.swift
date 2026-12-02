import SwiftUI

// Liquid Glass helpers. On macOS 26 these use the native glass APIs; on 14–15 they fall back to materials.

extension View {
    /// Glass background in a shape (rounded rect by default).
    @ViewBuilder
    func glassCard(cornerRadius: CGFloat = Radius.panel, tint: Color? = nil, interactive: Bool = false) -> some View {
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

    /// Capsule glass button style on macOS 26, capsule bordered elsewhere.
    @ViewBuilder
    func glassButtonStyle(prominent: Bool = false) -> some View {
        if #available(macOS 26.0, *) {
            Group {
                if prominent { self.buttonStyle(.glassProminent) } else { self.buttonStyle(.glass) }
            }
            .buttonBorderShape(.capsule)
        } else {
            Group {
                if prominent { self.buttonStyle(.borderedProminent) } else { self.buttonStyle(.bordered) }
            }
            .buttonBorderShape(.capsule)
        }
    }

    /// Shows a pointing-hand cursor on hover when `enabled` is true.
    @ViewBuilder
    func pointingHandCursor(_ enabled: Bool = true) -> some View {
        if #available(macOS 15.0, *) {
            self.pointerStyle(enabled ? .link : .default)
        } else {
            self.modifier(PointingHandCursorModifier(enabled: enabled))
        }
    }
}

private struct PointingHandCursorModifier: ViewModifier {
    let enabled: Bool
    @State private var hovering = false
    @State private var isPushed = false

    func body(content: Content) -> some View {
        content
            .onHover { inside in
                hovering = inside
                syncCursor()
            }
            .onChange(of: enabled) { _, _ in
                syncCursor()
            }
            .onDisappear {
                if isPushed {
                    NSCursor.pop()
                    isPushed = false
                }
            }
    }

    private func syncCursor() {
        let shouldPush = enabled && hovering
        if shouldPush && !isPushed {
            NSCursor.pointingHand.push()
            isPushed = true
        } else if !shouldPush && isPushed {
            NSCursor.pop()
            isPushed = false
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

/// Capsule glass label for `Menu` controls.
/// Pair with `.menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden)` on `Menu`
/// so AppKit's pull-down bezel doesn't override Liquid Glass.
struct GlassMenuLabel<Content: View>: View {
    var showIndicator: Bool = true
    var horizontalPadding: CGFloat = Spacing.l
    @ViewBuilder var content: () -> Content

    var body: some View {
        HStack(spacing: Spacing.s) {
            content()
            if showIndicator {
                Image(systemName: "chevron.down")
                    .appFont(.nano, .semibold)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, horizontalPadding)
        .padding(.vertical, Spacing.xs)
        .frame(minHeight: 24)
        .glassCapsule(interactive: true)
        .contentShape(Capsule())
    }
}
