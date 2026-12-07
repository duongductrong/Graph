import AppKit
import LicenseKit
import SwiftUI

/// Settings › License pane: centered Graph crest echoing Open Source's
/// `ThanksHeader`, frosted license pills, a clean Polar details card inspired
/// by Ruru's `LicenseInfoPopover`, and a dedicated two-phase activation sheet.
struct LicenseSettingsView: View {
    private enum ActiveSheet: Identifiable {
        case activate
        case trialStarted
        #if DEBUG
        case previewSuccess
        #endif

        var id: Int {
            switch self {
            case .activate: 0
            case .trialStarted: 1
            #if DEBUG
            case .previewSuccess: 2
            #endif
            }
        }
    }

    @Environment(LicenseStore.self) private var licensing
    @State private var activeSheet: ActiveSheet?
    @State private var confirmDeactivate = false
    @State private var statusBanner: (isError: Bool, text: String)?

    private var paidRecord: LicenseRecord? {
        guard let record = licensing.state.record, record.license.policy.kind != .trial else {
            return nil
        }
        return record
    }

    var body: some View {
        Form {
            crestSection

            if let record = paidRecord {
                detailsSection(record)
            }

            entitlementsSection

            #if DEBUG
            debugSection
            #endif
        }
        .settingsPane()
        .sheet(item: $activeSheet) { sheet in
            switch sheet {
            case .activate:
                LicenseActivationSheet()
                    .environment(licensing)
            case .trialStarted:
                LicenseActivationSheet(initialPhase: .success)
                    .environment(licensing)
            #if DEBUG
            case .previewSuccess:
                LicenseActivationSheet(
                    initialPhase: .success,
                    previewSummary: .preview
                )
                .environment(licensing)
            #endif
            }
        }
        .confirmationDialog("Deactivate this Mac?", isPresented: $confirmDeactivate, titleVisibility: .visible) {
            Button("Deactivate", role: .destructive) {
                Task {
                    statusBanner = nil
                    if await licensing.deactivate() {
                        statusBanner = (false, "Seat released and license removed from this Mac.")
                    }
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Deactivating releases this Mac’s seat on Polar so you can use Graph Pro on another Mac. Core Git stays available.")
        }
    }

    // MARK: - Centered Crest

    private var crestSection: some View {
        Section {
            VStack(spacing: Spacing.m) {
                ZStack {
                    Circle()
                        .fill(
                            RadialGradient(
                                colors: [crestGlowColor.opacity(0.18), .clear],
                                center: .center,
                                startRadius: 0,
                                endRadius: Sizing.aboutIconSize * 0.65
                            )
                        )
                        .frame(width: Sizing.aboutIconSize + Spacing.xl, height: Sizing.aboutIconSize + Spacing.xl)
                        .blur(radius: Spacing.s)

                    Image(nsImage: NSApplication.shared.applicationIconImage)
                        .resizable()
                        .frame(width: Sizing.aboutIconSize, height: Sizing.aboutIconSize)
                        .accessibilityHidden(true)
                }

                // Title stands alone so it sits on the true center axis; the
                // badges get their own centered row instead of pushing the
                // title off-center.
                VStack(spacing: Spacing.s) {
                    Text(crestTitle)
                        .appFont(.title, .bold)
                        .multilineTextAlignment(.center)

                    HStack(spacing: Spacing.xs) {
                        PlanBadge(text: planBadgeText, tint: planBadgeTint)
                        if licensing.isSandbox {
                            PlanBadge(text: "Sandbox", tint: Palette.warning)
                        }
                    }

                    VStack(spacing: Spacing.xxs) {
                        ForEach(crestSubtitleLines, id: \.self) { line in
                            Text(line)
                                .appFont(.control)
                                .foregroundStyle(.secondary)
                                .multilineTextAlignment(.center)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .frame(maxWidth: 380)
                    .padding(.top, Spacing.xxs)
                }

                if let record = paidRecord {
                    GlassGroup(spacing: Spacing.s) {
                        HStack(spacing: Spacing.s) {
                            LicenseStatPill(text: LicenseSummary.displayKey(for: record), symbol: "key.fill", monospaced: true)
                            if let devices = LicenseSummary.devices(for: record) {
                                LicenseStatPill(text: devices, symbol: "laptopcomputer")
                            }
                        }
                    }
                    .padding(.top, Spacing.xxs)
                }

                crestActions
                    .padding(.top, Spacing.s)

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
                            Button("Try Again") {
                                Task { await licensing.refresh() }
                            }
                            .glassButtonStyle()
                            .pointingHandCursor()
                        }
                    }
                    .padding(.top, Spacing.xs)
                } else if let statusBanner {
                    Label(
                        statusBanner.text,
                        systemImage: statusBanner.isError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill"
                    )
                    .appFont(.caption, .medium)
                    .foregroundStyle(statusBanner.isError ? Palette.warning : Palette.positive)
                    .padding(.top, Spacing.xxs)
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, Spacing.xl)
        }
    }

    private var crestGlowColor: Color {
        if licensing.hasProAccess {
            return licensing.state.isRunningOnGrace ? Palette.warning : Palette.accent
        }
        if case .invalid(let record, _) = licensing.state, record.license.policy.kind != .trial {
            return Palette.critical
        }
        return Palette.accent
    }

    private var crestTitle: String {
        if let record = paidRecord {
            return LicenseSummary.productName(for: record) + " Pro"
        }
        return licensing.planTitle
    }

    private var planBadgeText: String {
        if licensing.isTrial {
            if let days = licensing.daysRemaining {
                return "\(days)d Trial"
            }
            return "Trial"
        }
        if let record = paidRecord {
            if licensing.state.isRunningOnGrace { return "Grace" }
            if case .invalid = licensing.state { return "Attention" }
            return LicenseSummary.planWord(for: record)
        }
        if licensing.hasProAccess {
            return licensing.state.isRunningOnGrace ? "Grace" : "Pro"
        }
        if case .invalid(let record, _) = licensing.state {
            return record.license.policy.kind == .trial ? "Trial Ended" : "Attention"
        }
        return "Free"
    }

    private var planBadgeTint: Color? {
        if licensing.isTrial {
            if let days = licensing.daysRemaining, days <= 3 { return Palette.warning }
            return Palette.accent
        }
        if licensing.hasProAccess {
            return licensing.state.isRunningOnGrace ? Palette.warning : Palette.positive
        }
        if case .invalid(let record, _) = licensing.state {
            return record.license.policy.kind == .trial ? Palette.warning : Palette.critical
        }
        return nil
    }

    /// Subtitle split into sentences, one per line, so wrapping never strands
    /// a word or two on a ragged centered line.
    private var crestSubtitleLines: [String] {
        if licensing.isTrial {
            if let expiry = licensing.state.effectiveExpiry {
                return [
                    "All Graph Pro workflows are unlocked through \(LicenseSummary.dateFormatter.string(from: expiry)).",
                    "Core Git stays free after the trial."
                ]
            }
            return ["All Graph Pro workflows are unlocked during your 14-day evaluation."]
        }
        if case .invalid(let record, _) = licensing.state, record.license.policy.kind == .trial {
            return [
                "Your 14-day Pro trial has ended.",
                "Core Git stays free forever. Activate a license key anytime to restore Pro."
            ]
        }
        if !licensing.hasProAccess, !isInvalidState {
            return [
                "Core Git is free forever.",
                "Start a 14-day Pro trial or enter a Polar license key to unlock AI commits, Quick Commit, 3-way merge, rebase, worktrees, and compare."
            ]
        }
        return [crestSubtitle]
    }

    private var isInvalidState: Bool {
        if case .invalid = licensing.state { return true }
        return false
    }

    private var crestSubtitle: String {
        if licensing.isTrial {
            if let expiry = licensing.state.effectiveExpiry {
                return "All Graph Pro workflows are unlocked through \(LicenseSummary.dateFormatter.string(from: expiry)). Core Git stays free after the trial."
            }
            return "All Graph Pro workflows are unlocked during your 14-day evaluation."
        }
        if let record = paidRecord, licensing.hasProAccess {
            if licensing.state.isRunningOnGrace {
                return licensing.state.localizedSummary
            }
            return LicenseSummary.ownerLine(for: record)
        }
        if licensing.hasProAccess {
            return licensing.state.isRunningOnGrace
                ? licensing.state.localizedSummary
                : "All Graph Pro workflows are unlocked on this Mac."
        }
        if case .invalid(let record, let report) = licensing.state {
            if record.license.policy.kind == .trial {
                return "Your 14-day Pro trial has ended. Core Git stays free forever; activate a license key anytime to restore Pro."
            }
            return report.summary
        }
        return "Core Git is free forever. Start a 14-day Pro trial or enter a Polar license key to unlock AI commits, Quick Commit, 3-way merge, rebase, worktrees, and compare."
    }

    /// Shared minimum width so the crest's buttons read as a matched pair.
    private static let crestButtonMinWidth: CGFloat = 150

    @ViewBuilder
    private var crestActions: some View {
        GlassGroup(spacing: Spacing.s) {
            HStack(spacing: Spacing.s) {
                if !licensing.hasProAccess, licensing.trialEligibility == .eligible {
                    Button {
                        Task {
                            statusBanner = nil
                            if await licensing.startTrial(dismissPresentedSheets: false) {
                                activeSheet = .trialStarted
                            }
                        }
                    } label: {
                        Text("Start 14-Day Free Trial")
                            .frame(minWidth: Self.crestButtonMinWidth)
                    }
                    .glassButtonStyle(prominent: true)
                    .pointingHandCursor()
                }

                if !licensing.hasProAccess || licensing.isTrial {
                    Button {
                        statusBanner = nil
                        activeSheet = .activate
                    } label: {
                        Text("Activate License Key…")
                            .frame(minWidth: Self.crestButtonMinWidth)
                    }
                    .glassButtonStyle(prominent: licensing.trialEligibility != .eligible)
                    .pointingHandCursor()

                    if licensing.checkoutURL != nil {
                        Button {
                            licensing.openCheckout()
                        } label: {
                            Text("Buy Graph Pro").frame(minWidth: Self.crestButtonMinWidth)
                        }
                        .glassButtonStyle()
                        .pointingHandCursor()
                    }
                } else {
                    Button {
                        Task {
                            statusBanner = nil
                            if await licensing.refresh() {
                                statusBanner = (false, "License verified with Polar.")
                            }
                        }
                    } label: {
                        HStack(spacing: Spacing.xs) {
                            if licensing.isRefreshing {
                                ProgressView().controlSize(.small)
                            }
                            Text("Check Again")
                        }
                    }
                    .glassButtonStyle()
                    .disabled(licensing.isBusy)
                    .pointingHandCursor(!licensing.isBusy)

                    if licensing.portalURL != nil {
                        Button("Open Polar Portal") {
                            licensing.openCustomerPortal()
                        }
                        .glassButtonStyle(prominent: true)
                        .pointingHandCursor()
                    }

                    Button("Switch Key…") {
                        statusBanner = nil
                        activeSheet = .activate
                    }
                    .glassButtonStyle()
                    .pointingHandCursor()
                }

                if case .invalid(let record, _) = licensing.state, record.license.policy.kind == .trial {
                    Button("Dismiss") {
                        Task { await licensing.dismissExpiredTrial() }
                    }
                    .glassButtonStyle()
                    .pointingHandCursor()
                }
            }
            .controlSize(.large)
        }
    }

    // MARK: - License Details (Ruru-inspired key/value card)

    private func detailsSection(_ record: LicenseRecord) -> some View {
        Section {
            LabeledContent("Key") {
                Text(LicenseSummary.displayKey(for: record))
                    .appFont(.control, design: .monospaced)
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
            }

            if let owner = record.license.subject.organization
                ?? record.license.subject.email
                ?? record.license.subject.name {
                LabeledContent("Licensed To") {
                    Text(owner)
                        .appFont(.control)
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                }
            }

            if let devices = LicenseSummary.devices(for: record) {
                LabeledContent("Devices") {
                    Text(devices)
                        .appFont(.control)
                        .foregroundStyle(.secondary)
                }
            }

            if let activation = record.activation {
                LabeledContent("This Mac") {
                    Text(activation.deviceName ?? "Activated")
                        .appFont(.control)
                        .foregroundStyle(.secondary)
                }
            }

            if let renewalDate = LicenseSummary.renewalDate(for: record) {
                LabeledContent(LicenseSummary.renewalLabel(for: record)) {
                    Text(renewalDate)
                        .appFont(.control)
                        .foregroundStyle(.secondary)
                }
            } else {
                LabeledContent("Validity") {
                    Text(record.license.policy.kind == .subscription ? "Active subscription" : "Never expires")
                        .appFont(.control)
                        .foregroundStyle(.secondary)
                }
            }

            if let lastChecked = LicenseSummary.lastCheckedRelative(for: record) {
                LabeledContent("Last Checked") {
                    Text(lastChecked)
                        .appFont(.control)
                        .foregroundStyle(.secondary)
                }
            }

            if licensing.canDeactivate {
                HStack(spacing: Spacing.m) {
                    SettingLabel(
                        "Deactivate This Mac",
                        detail: "Releases this Mac’s seat so you can activate Graph Pro on another machine with the same key."
                    )
                    Spacer(minLength: Spacing.m)
                    Button("Deactivate…", role: .destructive) {
                        confirmDeactivate = true
                    }
                    .glassButtonStyle()
                    .controlSize(.small)
                    .disabled(licensing.isBusy)
                    .pointingHandCursor(!licensing.isBusy)
                }
            }
        } header: {
            Text("License Details")
        } footer: {
            Text("Polar handles payment and sends a one-time code to your email to sign in to the Customer Portal. Graph never sees your card details.")
        }
    }

    // MARK: - Pro Capabilities

    private var entitlementsSection: some View {
        let features = GraphEntitlement.shippedProFeatures
        let allUnlocked = features.allSatisfy { licensing.isEntitled(to: $0) }

        return Section {
            ForEach(features) { feature in
                CapabilityRow(feature: feature, unlocked: licensing.isEntitled(to: feature))
            }
        } header: {
            HStack(alignment: .firstTextBaseline) {
                Text("Graph Pro Capabilities")
                Spacer()
                Label(allUnlocked ? "All Unlocked" : "Requires Pro",
                      systemImage: allUnlocked ? "checkmark" : "lock.fill")
                    .appFont(.caption, .medium)
                    .foregroundStyle(.secondary)
            }
        } footer: {
            Text(licensing.isPolarConfigured
                 ? "Core Git (commit graph, diff, staging, branches, stashes, blame, reflog, submodules, multi-tab workspace) is always free."
                 : "Polar organization and benefit IDs are not configured in this build.")
        }
    }

    // MARK: - Debug

    #if DEBUG
    private var debugSection: some View {
        Section("Debug & QA") {
            Picker("Simulate License State", selection: Binding(
                get: { licensing.debugOverride },
                set: { licensing.debugOverride = $0 }
            )) {
                Text("Live (Polar\(licensing.isSandbox ? " Sandbox" : ""))").tag(GraphLicenseDebugOverride?.none)
                Divider()
                ForEach(GraphLicenseDebugOverride.allCases, id: \.self) { mode in
                    Text(mode.rawValue).tag(GraphLicenseDebugOverride?.some(mode))
                }
            }

            HStack {
                SettingLabel(
                    "Activation Success Preview",
                    detail: "Plays the drawn seal and staggered reveal without spending a Polar seat."
                )
                Spacer(minLength: Spacing.m)
                Button("Preview Reveal…") {
                    activeSheet = .previewSuccess
                }
                .glassButtonStyle()
                .controlSize(.small)
                .pointingHandCursor()
            }
        }
    }
    #endif
}

// MARK: - Capability Row

/// One Pro capability, laid out like a System Settings row: a monochrome
/// glyph on a small Liquid Glass tile, a title over a one-line caption, and a lock only
/// when the capability is unavailable (the section header carries the
/// "all unlocked" state, so unlocked rows stay quiet).
private struct CapabilityRow: View {
    let feature: GraphEntitlement
    let unlocked: Bool

    var body: some View {
        HStack(spacing: Spacing.m) {
            Image(systemName: feature.symbol)
                .font(.system(size: 13, weight: .medium))
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(unlocked ? AnyShapeStyle(.primary) : AnyShapeStyle(.tertiary))
                .frame(width: 28, height: 28)
                .glassSquare(cornerRadius: 7)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 1) {
                Text(feature.title)
                Text(feature.summary)
                    .appFont(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: Spacing.m)

            if !unlocked {
                Image(systemName: "lock.fill")
                    .appFont(.caption)
                    .foregroundStyle(.tertiary)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityValue(unlocked ? "Unlocked" : "Requires Graph Pro")
    }
}
