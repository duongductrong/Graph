import AppKit
import LicenseKit
import SwiftUI

/// Dedicated two-phase activation sheet inspired by Ruru's calm glass crest:
/// one vertical skeleton (`mark → title → subtitle → centralSlot → actions → footnote`)
/// that morphs smoothly from key entry into the drawn `ActivationSeal` reveal.
struct LicenseActivationSheet: View {
    enum Phase: Equatable {
        case entry
        case success
    }

    var prefilledKey: String? = nil
    var initialPhase: Phase = .entry
    var previewSummary: ActivationSummary? = nil
    var onComplete: (() -> Void)? = nil

    @Environment(LicenseStore.self) private var licensing
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var phase: Phase
    @State private var enteredKey: String
    @State private var isRevealed = false
    @State private var rejections: CGFloat = 0
    @State private var capturedSummary: ActivationSummary?
    @FocusState private var isKeyFocused: Bool

    private let choreography = ActivationChoreography.standard

    init(
        prefilledKey: String? = nil,
        initialPhase: Phase = .entry,
        previewSummary: ActivationSummary? = nil,
        onComplete: (() -> Void)? = nil
    ) {
        self.prefilledKey = prefilledKey
        self.initialPhase = initialPhase
        self.previewSummary = previewSummary
        self.onComplete = onComplete
        _phase = State(initialValue: initialPhase)
        _enteredKey = State(initialValue: prefilledKey ?? "")
        _capturedSummary = State(initialValue: previewSummary)
    }

    private var isDeepLinkConfirmation: Bool {
        prefilledKey != nil && phase == .entry
    }

    private var canSubmit: Bool {
        !enteredKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !licensing.isActivating
    }

    private var activeSummary: ActivationSummary? {
        if let capturedSummary { return capturedSummary }
        return licensing.state.record.map(ActivationSummary.init(record:))
    }

    var body: some View {
        VStack(spacing: 0) {
            mark
            Spacer().frame(height: Spacing.huge)

            Text(title)
                .appFont(.title, .bold)
                .multilineTextAlignment(.center)
                .activationRevealed(isRevealed, beat: .title, by: choreography, when: phase == .success, reduceMotion: reduceMotion)

            Spacer().frame(height: Spacing.s)

            Text(subtitle)
                .appFont(.body)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: 340)
                .activationRevealed(isRevealed, beat: .subtitle, by: choreography, when: phase == .success, reduceMotion: reduceMotion)

            Spacer().frame(height: Spacing.huge + Spacing.m)

            centralSlot

            Spacer().frame(height: Spacing.huge + Spacing.m)

            actionBar
                .activationRevealed(isRevealed, beat: .action, by: choreography, when: phase == .success, reduceMotion: reduceMotion)

            Spacer().frame(height: Spacing.xl)

            footnote
        }
        .padding(.horizontal, Spacing.huge + Spacing.xl)
        .padding(.vertical, Spacing.huge + Spacing.m)
        .frame(width: Sizing.sheetWidth)
        .interactiveDismissDisabled(licensing.isActivating)
        .animation(reduceMotion ? .linear(duration: 0.01) : .easeOut(duration: 0.24), value: phase)
        .onExitCommand { close() }
        .task {
            licensing.clearError()
            if phase == .success {
                beginReveal()
            } else if prefilledKey == nil {
                try? await Task.sleep(for: .milliseconds(160))
                isKeyFocused = true
            }
        }
    }

    // MARK: - Mark

    private var mark: some View {
        ZStack {
            Circle()
                .fill(
                    RadialGradient(
                        colors: [Palette.accent.opacity(0.18), .clear],
                        center: .center,
                        startRadius: 0,
                        endRadius: Sizing.aboutIconSize * 0.65
                    )
                )
                .frame(width: Sizing.aboutIconSize + Spacing.xl, height: Sizing.aboutIconSize + Spacing.xl)
                .blur(radius: Spacing.s)
                .opacity(phase == .success ? 0 : 1)

            Image(nsImage: NSApplication.shared.applicationIconImage)
                .resizable()
                .frame(width: Sizing.aboutIconSize - Spacing.m, height: Sizing.aboutIconSize - Spacing.m)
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
        .frame(width: Sizing.aboutIconSize + Spacing.xl, height: Sizing.aboutIconSize + Spacing.xl)
    }

    private var title: String {
        switch phase {
        case .entry:
            if isDeepLinkConfirmation { return "Activate Graph Pro?" }
            return licensing.hasProAccess && !licensing.isTrial ? "Switch License Key" : "Activate Graph Pro"
        case .success:
            return activeSummary?.title ?? "You’re all set."
        }
    }

    private var subtitle: String {
        switch phase {
        case .entry:
            if isDeepLinkConfirmation {
                return "A link requested activating this license key on your Mac."
            }
            return "Enter the license key from your Polar receipt email."
        case .success:
            return activeSummary?.owner ?? "Your license is active on this Mac."
        }
    }

    // MARK: - Central Slot

    private var centralSlot: some View {
        Group {
            switch phase {
            case .entry:
                entrySlot.transition(.opacity)
            case .success:
                successSlot.transition(.asymmetric(insertion: .identity, removal: .opacity))
            }
        }
        .frame(maxWidth: .infinity)
        .modifier(LicenseShakeEffect(travel: rejections))
    }

    private var entrySlot: some View {
        VStack(spacing: Spacing.xl) {
            if isDeepLinkConfirmation {
                LicenseStatPill(text: redactedPrefilledKey, symbol: "key.fill", monospaced: true)
            } else {
                FramelessLicenseKeyField(
                    text: $enteredKey,
                    isFocused: $isKeyFocused,
                    isEnabled: !licensing.isActivating,
                    onSubmit: submit
                )
            }

            if isDeepLinkConfirmation, licensing.hasProAccess, !licensing.isTrial {
                SheetNotice(
                    kind: .warning,
                    message: "Activating this key will replace the license currently installed on this Mac."
                )
            }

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
                        Button("Try Again") { submit() }
                            .glassButtonStyle()
                            .pointingHandCursor()
                    }
                }
            } else if !isDeepLinkConfirmation {
                VStack(spacing: Spacing.xs) {
                    Text("Your key is in your Polar confirmation email or Customer Portal.")
                        .appFont(.detail)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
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
                        .padding(.top, Spacing.xs)
                }
            } else {
                Text("All Graph Pro workflows are unlocked on this Mac.")
                    .appFont(.control)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
        }
        .activationRevealed(isRevealed, beat: .pills, by: choreography, when: true, reduceMotion: reduceMotion)
    }

    // MARK: - Actions & Footnote

    private var actionBar: some View {
        GlassGroup(spacing: Spacing.m) {
            HStack(spacing: Spacing.m) {
                switch phase {
                case .entry:
                    Button("Cancel") { close() }
                        .glassButtonStyle()
                        .keyboardShortcut(.cancelAction)
                        .disabled(licensing.isActivating)
                        .pointingHandCursor(!licensing.isActivating)

                    Button {
                        submit()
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
                    .disabled(!canSubmit)
                    .pointingHandCursor(canSubmit)

                case .success:
                    Button("Start Using Graph Pro") { close() }
                        .glassButtonStyle(prominent: true)
                        .keyboardShortcut(.defaultAction)
                        .pointingHandCursor()
                }
            }
        }
    }

    @ViewBuilder
    private var footnote: some View {
        switch phase {
        case .entry:
            VStack(spacing: Spacing.xs) {
                HStack(spacing: Spacing.m) {
                    if licensing.checkoutURL != nil {
                        HStack(spacing: Spacing.xs) {
                            Text("Don’t have a key?")
                                .appFont(.detail)
                                .foregroundStyle(.tertiary)
                            QuietLicenseLink(title: "Buy Graph Pro") {
                                licensing.openCheckout()
                            }
                        }
                    }

                    if licensing.checkoutURL != nil && licensing.portalURL != nil {
                        Text("·")
                            .appFont(.detail)
                            .foregroundStyle(.tertiary)
                    }

                    if licensing.portalURL != nil {
                        QuietLicenseLink(title: "Customer Portal") {
                            licensing.openCustomerPortal()
                        }
                    }
                }

                if licensing.isTrial, let days = licensing.daysRemaining {
                    Text(days == 1 ? "1 day left in your Pro trial." : "\(days) days left in your Pro trial.")
                        .appFont(.caption)
                        .foregroundStyle(.tertiary)
                }
            }
        case .success:
            Text("Manage your license and devices anytime in Settings › License.")
                .appFont(.caption)
                .foregroundStyle(.tertiary)
                .multilineTextAlignment(.center)
                .activationRevealed(isRevealed, beat: .action, by: choreography, when: true, reduceMotion: reduceMotion)
        }
    }

    private var redactedPrefilledKey: String {
        let compact = (prefilledKey ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard compact.count > 8 else { return "••••" }
        return "\(compact.prefix(4))••••\(compact.suffix(4))"
    }

    // MARK: - Actions

    private func submit() {
        let trimmed = enteredKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !licensing.isActivating else { return }

        Task {
            if await licensing.activate(key: trimmed, dismissPresentedSheets: false) {
                enteredKey = ""
                isKeyFocused = false
                capturedSummary = licensing.state.record.map(ActivationSummary.init(record:))
                withAnimation(reduceMotion ? .linear(duration: 0.01) : .easeOut(duration: 0.24)) {
                    phase = .success
                }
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
        if prefilledKey != nil {
            licensing.pendingDeepLinkKey = nil
        }
        onComplete?()
        dismiss()
    }
}

// MARK: - Frameless Monospaced Key Input

/// Centered, borderless license key field with a quiet placeholder and subtle
/// bottom hairline that illuminates softly on focus — inspired by Ruru's
/// frameless key field and adapted for Graph's light & dark window surfaces.
struct FramelessLicenseKeyField: View {
    @Binding var text: String
    @FocusState.Binding var isFocused: Bool
    var isEnabled: Bool
    var onSubmit: () -> Void

    var body: some View {
        VStack(spacing: Spacing.s) {
            ZStack {
                if text.isEmpty {
                    Text("GRAPH-XXXX-XXXX-XXXX")
                        .appFont(.subtitle, .medium, design: .monospaced)
                        .tracking(1.1)
                        .foregroundStyle(.quaternary)
                        .multilineTextAlignment(.center)
                        .allowsHitTesting(false)
                }

                TextField("", text: $text)
                    .textFieldStyle(.plain)
                    .appFont(.subtitle, .medium, design: .monospaced)
                    .tracking(1.1)
                    .foregroundStyle(.primary)
                    .multilineTextAlignment(.center)
                    .autocorrectionDisabled()
                    .focused($isFocused)
                    .focusEffectDisabled()
                    .onSubmit(onSubmit)
                    .disabled(!isEnabled)
            }
            .frame(minHeight: Spacing.huge + Spacing.huge)

            Capsule()
                .fill(isFocused ? Palette.accent.opacity(0.65) : Color.primary.opacity(0.12))
                .frame(maxWidth: 280, minHeight: isFocused ? 1.5 : 1, maxHeight: isFocused ? 1.5 : 1)
                .animation(.easeOut(duration: 0.16), value: isFocused)
        }
        .accessibilityLabel("Polar license key")
    }
}
