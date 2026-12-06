import SwiftUI

/// Drawn completion seal shown when a license key or 14-day Pro trial lands.
///
/// The ring traces clockwise from 12 o'clock and the checkmark strokes in before
/// the ring settles, over a single soft bloom of light. Colours are adaptive so
/// the mark reads with crisp contrast in both Light and Dark macOS appearances.
struct ActivationSeal: View {
    var isRevealed: Bool
    var choreography: ActivationChoreography = .standard
    var diameter: CGFloat = Sizing.aboutIconSize

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme

    private var ringWidth: CGFloat { diameter * 0.04 }
    private var checkWidth: CGFloat { diameter * 0.056 }

    private var strokeLead: Color {
        colorScheme == .dark ? Palette.onFill.opacity(0.96) : Palette.accent
    }

    private var strokeTrail: Color {
        colorScheme == .dark ? Palette.onFill.opacity(0.58) : Palette.accent.opacity(0.60)
    }

    private var bloomColor: Color {
        colorScheme == .dark ? Palette.onFill : Palette.accent
    }

    var body: some View {
        ZStack {
            bloom
            plate
            ring
            check
        }
        .frame(width: diameter, height: diameter)
        .scaleEffect(isRevealed || reduceMotion ? 1 : 0.84)
        .animation(choreography.sealSettleAnimation(reduceMotion: reduceMotion), value: isRevealed)
        .accessibilityElement()
        .accessibilityLabel("License activated")
    }

    private var bloom: some View {
        Circle()
            .fill(
                RadialGradient(
                    colors: [bloomColor.opacity(0.32), bloomColor.opacity(0.08), .clear],
                    center: .center,
                    startRadius: 0,
                    endRadius: diameter * 0.62
                )
            )
            .scaleEffect(isRevealed ? 1.85 : 0.55)
            .opacity(isRevealed ? 0 : 0.9)
            .animation(choreography.animation(for: .bloom, reduceMotion: reduceMotion), value: isRevealed)
            .allowsHitTesting(false)
    }

    private var plate: some View {
        Circle()
            .fill((colorScheme == .dark ? Color.primary : Palette.accent).opacity(0.08))
            .overlay(
                Circle().strokeBorder(Color.primary.opacity(0.10), lineWidth: 0.75)
            )
    }

    private var ring: some View {
        Circle()
            .trim(from: 0, to: isRevealed ? 1 : 0)
            .stroke(
                LinearGradient(
                    colors: [strokeLead, strokeTrail],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                ),
                style: StrokeStyle(lineWidth: ringWidth, lineCap: .round)
            )
            .rotationEffect(.degrees(-90))
            .animation(choreography.animation(for: .ring, reduceMotion: reduceMotion), value: isRevealed)
    }

    private var check: some View {
        ActivationCheckmarkShape()
            .trim(from: 0, to: isRevealed ? 1 : 0)
            .stroke(
                strokeLead,
                style: StrokeStyle(lineWidth: checkWidth, lineCap: .round, lineJoin: .round)
            )
            .frame(width: diameter * 0.42, height: diameter * 0.32)
            .animation(choreography.animation(for: .check, reduceMotion: reduceMotion), value: isRevealed)
    }
}

/// SF-proportioned continuous checkmark path: short leading arm and shallow angle
/// so the stroked tick feels deliberate rather than geometric.
private struct ActivationCheckmarkShape: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: rect.midY + rect.height * 0.06))
        path.addLine(to: CGPoint(x: rect.minX + rect.width * 0.36, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
        return path
    }
}
