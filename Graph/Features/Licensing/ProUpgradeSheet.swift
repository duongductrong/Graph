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
        VStack(spacing: Spacing.huge + Spacing.xs) {
            mark

            VStack(spacing: Spacing.xs) {
                HStack(spacing: Spacing.s) {
                    Text(headerTitle)
                        .appFont(.title, .bold)
                    if phase != .success {
                        PlanBadge(text: "Pro")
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
            ProAppMark()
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
        VStack(alignment: .leading, spacing: Spacing.xl) {
            Text("Everything in Graph Pro")
                .appFont(.caption, .semibold)
                .textCase(.uppercase)
                .tracking(0.8)
                .foregroundStyle(.tertiary)

            Grid(alignment: .topLeading, horizontalSpacing: Spacing.huge + Spacing.xs, verticalSpacing: Spacing.huge + Spacing.xs) {
                ForEach(Array(featurePairs.enumerated()), id: \.offset) { _, pair in
                    GridRow {
                        ForEach(pair) { item in
                            capabilityRow(item)
                        }
                        if pair.count == 1 { Color.clear.gridCellUnsizedAxes([.horizontal, .vertical]) }
                    }
                }
            }

            Text(footnote)
                .appFont(.caption)
                .foregroundStyle(.tertiary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity)
                .padding(.top, Spacing.s)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var featurePairs: [[GraphEntitlement]] {
        let items = GraphEntitlement.shippedProFeatures
        return stride(from: 0, to: items.count, by: 2).map { Array(items[$0..<min($0 + 2, items.count)]) }
    }

    /// Icon, name and a short promise per capability. Hierarchy comes from
    /// weight and opacity only; the capability that opened the sheet reads
    /// at full strength while the rest sit one step back.
    private func capabilityRow(_ item: GraphEntitlement) -> some View {
        let isCurrent = item == feature
        return HStack(alignment: .firstTextBaseline, spacing: Spacing.l) {
            Image(systemName: item.symbol)
                .appFont(.body, .medium)
                .foregroundStyle(isCurrent ? .primary : .secondary)
                .frame(width: 18)
            VStack(alignment: .leading, spacing: Spacing.xxs) {
                Text(item.title)
                    .appFont(.control, .semibold)
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.9)
                Text(item.tagline)
                    .appFont(.detail)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .opacity(isCurrent ? 1 : 0.82)
        .frame(maxWidth: .infinity, alignment: .leading)
        .help(item.summary)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isCurrent ? .isSelected : [])
    }

    private var footnote: String {
        licensing.trialEligibility == .eligible
            ? "Try every Pro workflow free for 14 days. No account or card required."
            : "One license, every Pro workflow. Core Git stays free."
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
                QuietLicenseLink(title: "I have a license key") {
                    licensing.clearError()
                    phase = .enterKey
                    Task { @MainActor in
                        try? await Task.sleep(for: .milliseconds(160))
                        isKeyFocused = true
                    }
                }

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
                            Button("Get Graph Pro") {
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
            ProAppMark()

            VStack(spacing: Spacing.s) {
                HStack(spacing: Spacing.s) {
                    Text(feature.title)
                        .appFont(.title, .bold)
                    PlanBadge(text: "Pro")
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

/// The app's own icon, shown as-is on Pro surfaces.
struct ProAppMark: View {
    var body: some View {
        Image(nsImage: NSApplication.shared.applicationIconImage)
            .resizable()
            .interpolation(.high)
            .frame(width: Sizing.aboutIconSize, height: Sizing.aboutIconSize)
            .accessibilityHidden(true)
    }
}
