import AppKit
import Foundation
import LicenseKit
import Observation

/// App-wide licensing coordinator bridging `LicenseKit.ObservableLicenseController`
/// into Graph's SwiftUI views, menu bar companion, and feature gates.
@MainActor
@Observable
final class LicenseStore {
    static let shared = LicenseStore()

    struct StatusBanner: Equatable {
        enum Tone: Equatable { case accent, warning, critical }
        let text: String
        let detail: String?
        let symbol: String
        let tone: Tone
        let showsUpgradeAction: Bool
        let showsPortalAction: Bool
    }

    let controller: ObservableLicenseController
    let polarConfig: GraphLicensePolarConfig?

    /// Non-nil when a user invokes a Pro feature without entitlement; presents `ProUpgradeSheet`.
    var paywallRequest: GraphEntitlement?
    /// Non-nil when a `graph://activate?key=...` deep link arrives; presents a confirmation sheet.
    var pendingDeepLinkKey: String?
    /// Title of the notice the user closed. A changed title (one day less, a different state) shows again.
    var dismissedBannerText: String?
    /// Optional closure injected by the active SwiftUI scene to open the Settings window.
    @ObservationIgnored var openSettingsAction: (() -> Void)?

    #if DEBUG
    var debugOverride: GraphLicenseDebugOverride? = GraphLicenseDebugOverride.current()
    #endif

    @ObservationIgnored private var lifecycleObservers: [NSObjectProtocol] = []
    @ObservationIgnored private var started = false

    convenience init() {
        let polar = GraphLicenseFactory.resolvePolarConfig()
        let config = GraphLicenseFactory.makeDefaultConfiguration(polar: polar)
        self.init(controller: ObservableLicenseController(configuration: config), polarConfig: polar)
    }

    init(controller: ObservableLicenseController, polarConfig: GraphLicensePolarConfig?) {
        self.controller = controller
        self.polarConfig = polarConfig
    }

    // MARK: - Lifecycle

    func start() {
        guard !started else { return }
        started = true
        controller.start(refreshMode: .background)

        guard !GraphLicenseFactory.isRunningTests else { return }

        let activeObs = NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                await self?.controller.refreshIfNeeded()
            }
        }
        let wakeObs = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                await self?.controller.refreshIfNeeded()
            }
        }
        lifecycleObservers = [activeObs, wakeObs]
    }

    // MARK: - State queries

    var state: LicenseState { controller.state }
    var isStarted: Bool { controller.isStarted }
    var isBusy: Bool { controller.isBusy }
    var isActivating: Bool { controller.isActivating }
    var isRefreshing: Bool { controller.isRefreshing }
    var isDeactivating: Bool { controller.isDeactivating }
    var canDeactivate: Bool { controller.canDeactivate }
    var isPolarConfigured: Bool { polarConfig != nil }
    var isSandbox: Bool { polarConfig?.isSandbox ?? false }
    var checkoutURL: URL? { polarConfig?.checkoutURL }
    var portalURL: URL? { polarConfig?.portalURL }

    var trialEligibility: TrialEligibility {
        #if DEBUG
        if let override = debugOverride {
            switch override {
            case .free: return .eligible
            case .trial: return .active(endsAt: Date().addingTimeInterval(.licenseDays(14)))
            case .trialEnding: return .active(endsAt: Date().addingTimeInterval(.licenseDays(2)))
            case .trialExpired: return .expired(endedAt: Date().addingTimeInterval(-.licenseDays(1)))
            case .pro, .proGrace, .revoked: return .converted
            }
        }
        #endif
        return controller.trialEligibility
    }

    var isTrial: Bool {
        #if DEBUG
        if let override = debugOverride {
            return override == .trial || override == .trialEnding
        }
        #endif
        return controller.isTrial && controller.isLicensed
    }

    var hasProAccess: Bool {
        isEntitled(to: .aiCommit)
    }

    func isEntitled(to feature: GraphEntitlement) -> Bool {
        #if DEBUG
        if let override = debugOverride {
            switch override {
            case .trial, .trialEnding, .pro, .proGrace: return true
            case .free, .trialExpired, .revoked: return false
            }
        }
        #endif
        return controller.isEntitled(to: feature.entitlementID)
    }

    /// Gate helper for UI actions: returns `true` when entitled, otherwise
    /// opens the Pro upgrade/trial sheet focused on `feature` and returns `false`.
    @discardableResult
    func require(_ feature: GraphEntitlement) -> Bool {
        if isEntitled(to: feature) { return true }
        paywallRequest = feature
        return false
    }

    var errorPresentation: GraphLicenseErrorPresentation? {
        controller.lastError.map(GraphLicenseErrorPresentation.describe)
    }

    var planTitle: String {
        #if DEBUG
        if let override = debugOverride {
            switch override {
            case .free: return "Graph Free"
            case .trial, .trialEnding: return "Graph Pro (14-Day Trial)"
            case .trialExpired: return "Trial Ended · Graph Free"
            case .pro: return "Graph Pro"
            case .proGrace: return "Graph Pro (Grace Period)"
            case .revoked: return "License Inactive"
            }
        }
        #endif
        switch state {
        case .unlicensed:
            return "Graph Free"
        case .licensed(let record, _):
            if record.license.policy.kind == .trial {
                return "Graph Pro Trial"
            }
            switch record.license.product.edition?.lowercased() {
            case "lifetime": return "Graph Pro · Lifetime"
            case "team": return "Graph Pro · Team"
            case "personal": return "Graph Pro · Personal"
            case "sandbox": return "Graph Pro · Sandbox"
            default:
                return record.license.policy.kind == .perpetual
                    ? "Graph Pro · Lifetime"
                    : "Graph Pro"
            }
        case .invalid(let record, _):
            return record.license.policy.kind == .trial
                ? "Pro Trial Ended"
                : "License Needs Attention"
        }
    }

    var maskedKey: String? {
        guard let license = state.license, license.policy.kind != .trial else { return nil }
        if case .string(let display) = license.metadata["polar.displayKey"], !display.isEmpty {
            return display
        }
        return license.key.redacted
    }

    var daysRemaining: Int? {
        #if DEBUG
        if let override = debugOverride {
            switch override {
            case .trial: return 14
            case .trialEnding: return 2
            case .proGrace: return 3
            default: return nil
            }
        }
        #endif
        return state.daysRemaining()
    }

    /// Subtle banner surfaced when the user is nearing trial end, inside a grace
    /// window, or holds an invalid/expired paid license. `nil` during normal use.
    var statusBanner: StatusBanner? {
        #if DEBUG
        if let override = debugOverride {
            switch override {
            case .trialEnding:
                return StatusBanner(
                    text: "Pro trial ends in 2 days",
                    detail: "Activate a license key anytime to keep Pro features. Core Git stays free forever.",
                    symbol: "clock.badge.exclamationmark",
                    tone: .accent,
                    showsUpgradeAction: true,
                    showsPortalAction: false
                )
            case .proGrace:
                return StatusBanner(
                    text: "Running in grace period",
                    detail: "Reconnect or update billing in Polar to keep Pro unlocked.",
                    symbol: "exclamationmark.triangle.fill",
                    tone: .warning,
                    showsUpgradeAction: false,
                    showsPortalAction: true
                )
            case .revoked:
                return StatusBanner(
                    text: "License is no longer active",
                    detail: "Check your subscription in the Polar Customer Portal or enter a new key.",
                    symbol: "key.slash.fill",
                    tone: .critical,
                    showsUpgradeAction: true,
                    showsPortalAction: true
                )
            default:
                return nil
            }
        }
        #endif

        switch state {
        case .unlicensed:
            return nil
        case .licensed(let record, let report):
            if record.license.policy.kind == .trial, let days = state.daysRemaining(), days <= 3 {
                let dayLabel = days == 1 ? "1 day" : "\(days) days"
                return StatusBanner(
                    text: "Pro trial ends in \(dayLabel)",
                    detail: "Buy Graph Pro or enter a license key to keep Pro workflows. Core Git stays free.",
                    symbol: "clock.badge.exclamationmark",
                    tone: .accent,
                    showsUpgradeAction: true,
                    showsPortalAction: false
                )
            }
            if report.isRunningOnGrace {
                let isOffline = state.needsOnlineRevalidation
                return StatusBanner(
                    text: isOffline ? "Reconnect to verify license" : "Subscription renewal needed",
                    detail: report.summary,
                    symbol: isOffline ? "wifi.exclamationmark" : "exclamationmark.triangle.fill",
                    tone: .warning,
                    showsUpgradeAction: false,
                    showsPortalAction: !isOffline
                )
            }
            return nil
        case .invalid(let record, let report):
            if record.license.policy.kind == .trial {
                return nil
            }
            return StatusBanner(
                text: "License inactive",
                detail: report.summary,
                symbol: "key.slash.fill",
                tone: .critical,
                showsUpgradeAction: true,
                showsPortalAction: true
            )
        }
    }

    /// `statusBanner` unless the user has closed it.
    var visibleBanner: StatusBanner? {
        statusBanner.flatMap { $0.text == dismissedBannerText ? nil : $0 }
    }

    // MARK: - Actions

    @discardableResult
    func activate(key: String, dismissPresentedSheets: Bool = true) async -> Bool {
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        let ok = await controller.activate(key: trimmed)
        if ok && dismissPresentedSheets {
            paywallRequest = nil
            pendingDeepLinkKey = nil
        }
        return ok
    }

    @discardableResult
    func startTrial(dismissPresentedSheets: Bool = true) async -> Bool {
        let ok = await controller.startTrialIfEligible()
        if ok && dismissPresentedSheets {
            paywallRequest = nil
        }
        return ok
    }

    @discardableResult
    func refresh() async -> Bool {
        await controller.refresh()
    }

    @discardableResult
    func deactivate() async -> Bool {
        await controller.deactivate()
    }

    @discardableResult
    func dismissExpiredTrial() async -> Bool {
        await controller.removeLicense()
    }

    func clearError() {
        controller.clearError()
    }

    func handleActivateDeepLink(key: String?) {
        if let key, !key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            pendingDeepLinkKey = key.trimmingCharacters(in: .whitespacesAndNewlines)
        } else {
            openLicenseSettings()
        }
    }

    func openCheckout() {
        guard let url = checkoutURL else { return }
        NSWorkspace.shared.open(url)
    }

    func openCustomerPortal() {
        guard let url = portalURL else { return }
        NSWorkspace.shared.open(url)
    }

    func openLicenseSettings() {
        if let openSettingsAction {
            SettingsNavigationState.shared.select(.license)
            NSApp.activate(ignoringOtherApps: true)
            openSettingsAction()
        } else {
            SettingsWindowController.shared.show(pane: .license)
        }
    }
}
