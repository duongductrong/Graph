import AppKit
import LicenseKit
import SwiftUI

/// Presented when a Free user invokes a Pro capability (`ai.commit`,
/// `quickCommit`, `mergeResolver`, `interactiveRebase`, `worktrees`, `compare`).
///
/// Morphs smoothly across three phases on one calm skeleton:
/// `.overview` → `.enterKey` (frameless key input + shake) → `.success` (drawn `ActivationSeal`).
struct ProUpgradeSheet: View {
    private enum Phase: Equatable {
        case overview
        case enterKey
        case success
    }

    let feature: GraphEntitlement
    @Environment(LicenseStore.self) private var licensing
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var phase: Phase = .overview
    @State private var keyInput = ""
    @State private var isRevealed = false
    @State private var rejections: CGFloat = 0
    @State private var capturedSummary: ActivationSummary?
    @FocusState private var isKeyFocused: Bool

    private let choreography = ActivationChoreography.standard

    private var activeSummary: ActivationSummary? {
        if let capturedSummary { return capturedSummary }
        return licensing.state.record.map(ActivationSummary.init(record:))
    }

    private var canSubmitKey: Bool {
        !keyInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !licensing.isActivating
    }

    var body: some View {
        VStack(spacing: Spacing.huge) {
            mark

            VStack(spacing: Spacing.xs) {
                HStack(spacing: Spacing.s) {
                    Text(headerTitle)
                        .appFont(.title, .bold)
                    if phase != .success {
                        PlanBadge(text: "Pro", tint: Palette.accent)
                    }
                }
                .activationRevealed(isRevealed, beat: .title, by: choreography, when: phase == .success, reduceMotion: reduceMotion)

                Text(headerSubtitle)
                    .appFont(.body)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: 380)
                    .activationRevealed(isRevealed, beat: .subtitle, by: choreography, when: phase == .success, reduceMotion: reduceMotion)
            }

            centralSlot

            footer
                .activationRevealed(isRevealed, beat: .action, by: choreography, when: phase == .success, reduceMotion: reduceMotion)
        }
        .padding(.horizontal, Spacing.huge + Spacing.xl)
        .padding(.vertical, Spacing.huge + Spacing.m)
        .frame(width: Sizing.sheetWidth + 40)
        .interactiveDismissDisabled(licensing.isActivating)
        .animation(reduceMotion ? .linear(duration: 0.01) : .easeOut(duration: 0.22), value: phase)
        .onExitCommand { close() }
        .onAppear { licensing.clearError() }
    }

    // MARK: - Mark & Header

    private var mark: some View {
        ZStack {
            Circle()
                .fill(
                    RadialGradient(
                        colors: [Palette.accent.opacity(0.20), .clear],
                        center: .center,
                        startRadius: 0,
                        endRadius: Sizing.aboutIconSize * 0.65
                    )
                )
                .frame(width: Sizing.aboutIconSize + Spacing.m, height: Sizing.aboutIconSize + Spacing.m)
                .blur(radius: Spacing.s)
                .opacity(phase == .success ? 0 : 1)

            Group {
                if phase == .enterKey {
                    Image(nsImage: NSApplication.shared.applicationIconImage)
                        .resizable()
                        .frame(width: Sizing.aboutIconSize - Spacing.m, height: Sizing.aboutIconSize - Spacing.m)
                } else {
                    ZStack {
                        RoundedRectangle(cornerRadius: Radius.panel, style: .continuous)
                            .fill(Palette.accent.opacity(0.12))
                            .frame(width: 58, height: 58)
                            .glassCard(cornerRadius: Radius.panel, tint: Palette.accent)
                        Image(systemName: feature.symbol)
                            .appFont(.title, .semibold)
                            .foregroundStyle(Palette.accent)
                    }
                }
            }
            .scaleEffect(phase == .success ? 0.82 : 1)
            .opacity(phase == .success ? 0 : 1)
            .accessibilityHidden(true)

            ActivationSeal(
                isRevealed: isRevealed,
                choreography: choreography,
                diameter: Sizing.aboutIconSize
            )
            .opacity(phase == .success ? 1 : 0)
        }
        .frame(width: Sizing.aboutIconSize + Spacing.m, height: Sizing.aboutIconSize + Spacing.m)
    }

    private var headerTitle: String {
        switch phase {
        case .overview: feature.title
        case .enterKey: "Activate Graph Pro"
        case .success: activeSummary?.title ?? "You’re all set."
        }
    }

    private var headerSubtitle: String {
        switch phase {
        case .overview:
            return feature.summary
        case .enterKey:
            return "Enter the license key from your Polar confirmation email."
        case .success:
            return activeSummary?.owner ?? "All Graph Pro workflows are unlocked on this Mac."
        }
    }

    // MARK: - Central Slot

    private var centralSlot: some View {
        Group {
            switch phase {
            case .overview:
                capabilitiesGrid.transition(.opacity)
            case .enterKey:
                keyEntrySlot.transition(.opacity)
            case .success:
                successSlot.transition(.asymmetric(insertion: .identity, removal: .opacity))
            }
        }
        .frame(maxWidth: .infinity)
        .modifier(LicenseShakeEffect(travel: rejections))
    }

    private var capabilitiesGrid: some View {
        VStack(alignment: .leading, spacing: Spacing.m) {
            Text("Included with Graph Pro")
                .appFont(.caption, .semibold)
                .foregroundStyle(.secondary)
                .padding(.horizontal, Spacing.xs)

            LazyVGrid(
                columns: [GridItem(.flexible(), spacing: Spacing.m), GridItem(.flexible(), spacing: Spacing.m)],
                alignment: .leading,
                spacing: Spacing.s
            ) {
                ForEach(GraphEntitlement.shippedProFeatures) { item in
                    let isHighlighted = item == feature
                    HStack(spacing: Spacing.s) {
                        Image(systemName: item.symbol)
                            .appFont(.caption, isHighlighted ? .semibold : .regular)
                            .foregroundStyle(isHighlighted ? Palette.accent : .secondary)
                            .frame(width: 16)
                        Text(item.title)
                            .appFont(.control, isHighlighted ? .semibold : .regular)
                            .foregroundStyle(isHighlighted ? .primary : .secondary)
                            .lineLimit(1)
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, Spacing.m)
                    .padding(.vertical, Spacing.s)
                    .background(
                        RoundedRectangle(cornerRadius: Radius.control, style: .continuous)
                            .fill(isHighlighted ? Palette.accent.opacity(0.12) : Color.primary.opacity(0.04))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: Radius.control, style: .continuous)
                            .strokeBorder(
                                isHighlighted ? Palette.accent.opacity(0.32) : Color.primary.opacity(0.06),
                                lineWidth: 0.75
                            )
                    )
                }
            }

            Text("Core Git stays free forever — no account required to try Pro for 14 days.")
                .appFont(.caption)
                .foregroundStyle(.tertiary)
                .frame(maxWidth: .infinity, alignment: .center)
                .padding(.top, Spacing.xxs)
        }
    }

    private var keyEntrySlot: some View {
        VStack(spacing: Spacing.xl) {
            FramelessLicenseKeyField(
                text: $keyInput,
                isFocused: $isKeyFocused,
                isEnabled: !licensing.isActivating,
                onSubmit: activateKey
            )

            if let error = licensing.errorPresentation {
                SheetNotice(kind: .error, message: "\(error.title). \(error.message)") {
                    if error.showsPortalAction, licensing.portalURL != nil {
                        Button("Open Polar Portal") {
                            licensing.openCustomerPortal()
                        }
                        .glassButtonStyle()
                        .pointingHandCursor()
                    }
                    if error.showsRetryAction {
                        Button("Try Again") { activateKey() }
                            .glassButtonStyle()
                            .pointingHandCursor()
                    }
                }
            } else {
                HStack(spacing: Spacing.m) {
                    if licensing.checkoutURL != nil {
                        QuietLicenseLink(title: "Buy Graph Pro") {
                            licensing.openCheckout()
                        }
                    }
                    if licensing.checkoutURL != nil && licensing.portalURL != nil {
                        Text("·")
                            .appFont(.detail)
                            .foregroundStyle(.tertiary)
                    }
                    if licensing.portalURL != nil {
                        QuietLicenseLink(title: "Open Customer Portal") {
                            licensing.openCustomerPortal()
                        }
                    }
                }
            }
        }
    }

    private var successSlot: some View {
        VStack(spacing: Spacing.m) {
            if let summary = activeSummary {
                GlassGroup(spacing: Spacing.m) {
                    HStack(spacing: Spacing.m) {
                        LicenseStatPill(text: summary.plan, symbol: "sparkles")
                        if let devices = summary.devices {
                            LicenseStatPill(text: devices, symbol: "laptopcomputer")
                        }
                    }
                }

                if let maskedKey = summary.maskedKey {
                    LicenseStatPill(text: maskedKey, symbol: "key.fill", monospaced: true)
                }

                if let label = summary.renewalLabel, let date = summary.renewalDate {
                    Text("\(label) \(date)")
                        .appFont(.detail)
                        .foregroundStyle(.secondary)
                        .padding(.top, Spacing.xxs)
                }
            }
        }
        .activationRevealed(isRevealed, beat: .pills, by: choreography, when: true, reduceMotion: reduceMotion)
    }

    // MARK: - Footer

    private var footer: some View {
        HStack(spacing: Spacing.m) {
            switch phase {
            case .overview:
                Button("Enter Key…") {
                    licensing.clearError()
                    phase = .enterKey
                    Task { @MainActor in
                        try? await Task.sleep(for: .milliseconds(160))
                        isKeyFocused = true
                    }
                }
                .glassButtonStyle()
                .pointingHandCursor()

                Spacer(minLength: Spacing.m)

                GlassGroup(spacing: Spacing.m) {
                    HStack(spacing: Spacing.m) {
                        Button("Not Now") { close() }
                            .glassButtonStyle()
                            .keyboardShortcut(.cancelAction)
                            .pointingHandCursor()

                        if licensing.trialEligibility == .eligible {
                            Button("Start 14-Day Free Trial") {
                                startTrial()
                            }
                            .glassButtonStyle(prominent: true)
                            .keyboardShortcut(.defaultAction)
                            .pointingHandCursor()
                        } else if licensing.checkoutURL != nil {
                            Button("Buy Graph Pro") {
                                licensing.openCheckout()
                            }
                            .glassButtonStyle(prominent: true)
                            .keyboardShortcut(.defaultAction)
                            .pointingHandCursor()
                        }
                    }
                }

            case .enterKey:
                Button("Back") {
                    licensing.clearError()
                    isKeyFocused = false
                    phase = .overview
                }
                .glassButtonStyle()
                .disabled(licensing.isActivating)
                .pointingHandCursor(!licensing.isActivating)

                Spacer(minLength: Spacing.m)

                GlassGroup(spacing: Spacing.m) {
                    HStack(spacing: Spacing.m) {
                        Button("Cancel") { close() }
                            .glassButtonStyle()
                            .keyboardShortcut(.cancelAction)
                            .disabled(licensing.isActivating)
                            .pointingHandCursor(!licensing.isActivating)

                        Button {
                            activateKey()
                        } label: {
                            HStack(spacing: Spacing.s) {
                                if licensing.isActivating {
                                    ProgressView().controlSize(.small)
                                }
                                Text(licensing.isActivating ? "Activating…" : "Activate")
                            }
                        }
                        .glassButtonStyle(prominent: true)
                        .keyboardShortcut(.defaultAction)
                        .disabled(!canSubmitKey)
                        .pointingHandCursor(canSubmitKey)
                    }
                }

            case .success:
                Spacer(minLength: 0)
                Button("Continue") { close() }
                    .glassButtonStyle(prominent: true)
                    .keyboardShortcut(.defaultAction)
                    .pointingHandCursor()
                Spacer(minLength: 0)
            }
        }
    }

    // MARK: - Actions

    private func startTrial() {
        Task {
            if await licensing.startTrial(dismissPresentedSheets: false) {
                capturedSummary = licensing.state.record.map(ActivationSummary.init(record:))
                phase = .success
                beginReveal()
            }
        }
    }

    private func activateKey() {
        let trimmed = keyInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !licensing.isActivating else { return }
        Task {
            if await licensing.activate(key: trimmed, dismissPresentedSheets: false) {
                keyInput = ""
                isKeyFocused = false
                capturedSummary = licensing.state.record.map(ActivationSummary.init(record:))
                phase = .success
                beginReveal()
            } else if !reduceMotion {
                withAnimation(.easeInOut(duration: 0.36)) {
                    rejections += 1
                }
            }
        }
    }

    private func beginReveal() {
        guard !isRevealed else { return }
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(24))
            isRevealed = true
        }
    }

    private func close() {
        licensing.paywallRequest = nil
        dismiss()
    }
}

/// Confirmation sheet for `graph://activate?key=...` deep links, reusing the
/// unified two-phase `LicenseActivationSheet` so external URLs require explicit
/// user approval and conclude with the same drawn `ActivationSeal`.
struct DeepLinkActivationSheet: View {
    let key: String

    var body: some View {
        LicenseActivationSheet(prefilledKey: key)
    }
}

/// Inline placeholder shown in a detail pane (such as 3-Way Merge Conflict Resolver)
/// when a Free user opens a Pro surface. Always offers a non-blocking path back to
/// Core Git tools so Free users are never stranded.
struct ProFeatureGateView: View {
    let feature: GraphEntitlement
    var secondaryActionTitle: String? = nil
    var secondaryAction: (() -> Void)? = nil
    @Environment(LicenseStore.self) private var licensing

    var body: some View {
        VStack(spacing: Spacing.huge) {
            ZStack {
                Circle()
                    .fill(
                        RadialGradient(
                            colors: [Palette.accent.opacity(0.18), .clear],
                            center: .center,
                            startRadius: 0,
                            endRadius: 48
                        )
                    )
                    .frame(width: 84, height: 84)
                    .blur(radius: Spacing.s)

                ZStack {
                    RoundedRectangle(cornerRadius: Radius.panel, style: .continuous)
                        .fill(Palette.accent.opacity(0.12))
                        .frame(width: 58, height: 58)
                        .glassCard(cornerRadius: Radius.panel, tint: Palette.accent)
                    Image(systemName: feature.symbol)
                        .appFont(.title, .semibold)
                        .foregroundStyle(Palette.accent)
                }
            }

            VStack(spacing: Spacing.s) {
                HStack(spacing: Spacing.s) {
                    Text(feature.title)
                        .appFont(.title, .bold)
                    PlanBadge(text: "Pro", tint: Palette.accent)
                }

                Text(feature.summary)
                    .appFont(.body)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: 420)
            }

            GlassGroup(spacing: Spacing.m) {
                HStack(spacing: Spacing.m) {
                    if let secondaryActionTitle, let secondaryAction {
                        Button(secondaryActionTitle, action: secondaryAction)
                            .glassButtonStyle()
                            .pointingHandCursor()
                    }
                    if licensing.trialEligibility == .eligible {
                        Button("Start 14-Day Free Trial") {
                            Task { await licensing.startTrial() }
                        }
                        .glassButtonStyle(prominent: true)
                        .pointingHandCursor()
                    } else {
                        Button("Unlock Graph Pro…") {
                            licensing.paywallRequest = feature
                        }
                        .glassButtonStyle(prominent: true)
                        .pointingHandCursor()
                    }
                }
            }

            Text("Core Git stays free forever. Start a 14-day trial anytime with no account or card required.")
                .appFont(.caption)
                .foregroundStyle(.tertiary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(Spacing.huge)
    }
}
