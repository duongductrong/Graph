import LicenseKit
import SwiftUI

// MARK: - Unified License Copy

/// Single source of truth for how a `LicenseRecord` is described across
/// Settings › License, the Activation sheet, and the Pro Upgrade sheet so every
/// surface agrees on plan names, seat counts, and renewal wording.
enum LicenseSummary {
    static func productName(for record: LicenseRecord) -> String {
        record.license.product.name ?? "Graph"
    }

    /// Owner preference: organization outranks individual email/name so a team
    /// license does not read as belonging to one teammate on every Mac.
    static func ownerLine(for record: LicenseRecord) -> String {
        let subject = record.license.subject
        if let organization = subject.organization, !organization.isEmpty {
            return "Licensed to \(organization)"
        }
        if let email = subject.email, !email.isEmpty {
            return "Licensed to \(email)"
        }
        if let name = subject.name, !name.isEmpty {
            return "Licensed to \(name)"
        }
        return "Activated on this Mac"
    }

    static func planWord(for record: LicenseRecord) -> String {
        if record.license.policy.kind == .trial {
            return "Trial"
        }
        switch record.license.product.edition?.lowercased() {
        case "lifetime": return "Lifetime"
        case "team": return "Team"
        case "personal": return "Personal"
        case "sandbox": return "Sandbox"
        default:
            switch record.license.policy.kind {
            case .perpetual: return "Lifetime"
            case .subscription: return "Subscription"
            case .complimentary: return "Complimentary"
            default: return record.license.policy.kind.rawValue.capitalized
            }
        }
    }

    static func devices(for record: LicenseRecord) -> String? {
        guard let seats = record.license.policy.seats.maxActivations else { return nil }
        return seats == 1 ? "1 Mac" : "Up to \(seats) Macs"
    }

    /// Prefers Polar's display key so Graph matches the Polar Customer Portal,
    /// falling back to LicenseKit's redacted form (never the raw credential).
    static func displayKey(for record: LicenseRecord) -> String {
        if case .string(let display) = record.license.metadata["polar.displayKey"], !display.isEmpty {
            return display
        }
        return record.license.key.redacted
    }

    /// "Renews" for an active subscription; "Expires" for everything else so a
    /// healthy recurring subscription does not read like a warning.
    static func renewalLabel(for record: LicenseRecord) -> String {
        guard record.license.policy.kind == .subscription,
              record.providerState.status == .active
        else { return "Expires" }
        return "Renews"
    }

    static func renewalDate(for record: LicenseRecord) -> String? {
        record.effectiveExpiry.map { dateFormatter.string(from: $0) }
    }

    static func lastCheckedRelative(for record: LicenseRecord, relativeTo now: Date = Date()) -> String? {
        record.lastValidatedAt.map { relativeFormatter.localizedString(for: $0, relativeTo: now) }
    }

    static let dateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateStyle = .long
        formatter.timeStyle = .none
        return formatter
    }()

    static let relativeFormatter: RelativeDateTimeFormatter = {
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .full
        return formatter
    }()
}

/// Snapshot of the activated license rendered on the activation success screen.
struct ActivationSummary: Equatable, Sendable {
    var title: String
    var owner: String
    var plan: String
    var devices: String?
    var renewalLabel: String?
    var renewalDate: String?
    var maskedKey: String?

    init(
        title: String = "You’re all set.",
        owner: String,
        plan: String,
        devices: String? = nil,
        renewalLabel: String? = nil,
        renewalDate: String? = nil,
        maskedKey: String? = nil
    ) {
        self.title = title
        self.owner = owner
        self.plan = plan
        self.devices = devices
        self.renewalLabel = renewalLabel
        self.renewalDate = renewalDate
        self.maskedKey = maskedKey
    }

    init(record: LicenseRecord) {
        let renewal = LicenseSummary.renewalDate(for: record)
        let isTrial = record.license.policy.kind == .trial
        self.init(
            title: isTrial ? "Your 14-day trial is active." : "You’re all set.",
            owner: isTrial
                ? "All Graph Pro features are unlocked on this Mac."
                : LicenseSummary.ownerLine(for: record),
            plan: LicenseSummary.planWord(for: record),
            devices: isTrial ? "This Mac" : LicenseSummary.devices(for: record),
            renewalLabel: renewal == nil ? nil : LicenseSummary.renewalLabel(for: record),
            renewalDate: renewal,
            maskedKey: isTrial ? nil : LicenseSummary.displayKey(for: record)
        )
    }

    #if DEBUG
    static let preview = ActivationSummary(
        title: "You’re all set.",
        owner: "Licensed to dev@atcharm.com",
        plan: "Lifetime",
        devices: "Up to 2 Macs",
        renewalLabel: nil,
        renewalDate: nil,
        maskedKey: "GRAPH-••••-••••-4F2C"
    )
    #endif
}

// MARK: - Activation Choreography

/// Ordered beats of the activation success reveal so each element arrives in
/// reading order rather than appearing all at once.
enum ActivationBeat: Int, CaseIterable, Sendable {
    case ring
    case bloom
    case check
    case title
    case subtitle
    case pills
    case action
}

/// Timing curves for the activation reveal, respecting Reduce Motion.
struct ActivationChoreography: Equatable, Sendable {
    static let standard = ActivationChoreography()

    private static let delays: [ActivationBeat: Double] = [
        .ring: 0.04,
        .bloom: 0.20,
        .check: 0.34,
        .title: 0.30,
        .subtitle: 0.38,
        .pills: 0.46,
        .action: 0.56,
    ]

    func delay(for beat: ActivationBeat) -> Double {
        Self.delays[beat] ?? 0
    }

    func animation(for beat: ActivationBeat, reduceMotion: Bool) -> Animation {
        guard !reduceMotion else { return .linear(duration: 0.01) }
        let base: Animation = switch beat {
        case .ring:
            .timingCurve(0.16, 0.84, 0.24, 1, duration: 0.62)
        case .bloom:
            .easeOut(duration: 0.72)
        case .check:
            .timingCurve(0.20, 0.90, 0.30, 1, duration: 0.34)
        case .title, .subtitle, .action:
            .spring(duration: 0.44, bounce: 0.18)
        case .pills:
            .spring(duration: 0.46, bounce: 0.20)
        }
        return base.delay(delay(for: beat))
    }

    func sealSettleAnimation(reduceMotion: Bool) -> Animation {
        guard !reduceMotion else { return .linear(duration: 0.01) }
        return .spring(duration: 0.54, bounce: 0.34).delay(delay(for: .ring))
    }
}

extension View {
    func activationRevealed(
        _ isRevealed: Bool,
        beat: ActivationBeat,
        by choreography: ActivationChoreography = .standard,
        when applies: Bool = true,
        reduceMotion: Bool
    ) -> some View {
        let settled = isRevealed || !applies
        return self
            .opacity(settled ? 1 : 0)
            .offset(y: settled || reduceMotion ? 0 : Spacing.m)
            .animation(
                applies ? choreography.animation(for: beat, reduceMotion: reduceMotion) : nil,
                value: isRevealed
            )
    }
}

// MARK: - Shake Feedback

/// Damped horizontal shake played on the license key input when Polar rejects a key.
struct LicenseShakeEffect: GeometryEffect {
    var travel: CGFloat

    var animatableData: CGFloat {
        get { travel }
        set { travel = newValue }
    }

    func effectValue(size: CGSize) -> ProjectionTransform {
        let progress = travel.truncatingRemainder(dividingBy: 1)
        let damping = 1 - progress
        return ProjectionTransform(
            CGAffineTransform(translationX: sin(progress * .pi * 6) * Spacing.s * damping, y: 0)
        )
    }
}

// MARK: - Shared Badges & Pills

/// Small, tracked uppercase plan badge built from semantic colours so it reads
/// cleanly across both light and dark macOS surfaces.
struct PlanBadge: View {
    let text: String
    var tint: Color? = nil

    var body: some View {
        Text(text.uppercased())
            .appFont(.mini, .bold)
            .tracking(0.6)
            .foregroundStyle(tint ?? .secondary)
            .padding(.horizontal, Spacing.s)
            .padding(.vertical, Spacing.xxs)
            .background(Capsule().fill((tint ?? Color.primary).opacity(0.10)))
            .overlay(
                Capsule().strokeBorder((tint ?? Color.primary).opacity(0.12), lineWidth: 0.5)
            )
            .fixedSize()
            .accessibilityLabel("\(text) plan")
    }
}

/// Frosted capsule pill for displaying license facts (plan, device seats,
/// masked key) without wrapping them in a heavy nested box.
struct LicenseStatPill: View {
    let text: String
    var symbol: String? = nil
    var monospaced: Bool = false

    var body: some View {
        HStack(spacing: Spacing.xs) {
            if let symbol {
                Image(systemName: symbol)
                    .appFont(.micro, .medium)
                    .foregroundStyle(.secondary)
            }
            Text(text)
                .appFont(.detail, .medium, design: monospaced ? .monospaced : .default)
                .foregroundStyle(.primary)
                .textSelection(.enabled)
        }
        .padding(.horizontal, Spacing.xl)
        .padding(.vertical, Spacing.xs + 1)
        .glassCapsule()
        .fixedSize()
    }
}

/// Subtle inline link button that underlines only on hover, matching Ruru's quiet
/// footnote links while remaining adaptive to Graph's light/dark appearance.
struct QuietLicenseLink: View {
    let title: String
    let action: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            Text(title)
                .appFont(.detail, .medium)
                .foregroundStyle(isHovered ? .primary : .secondary)
                .underline(isHovered)
        }
        .buttonStyle(.plain)
        .pointingHandCursor()
        .onHover { hovering in
            withAnimation(.easeOut(duration: 0.12)) {
                isHovered = hovering
            }
        }
    }
}
