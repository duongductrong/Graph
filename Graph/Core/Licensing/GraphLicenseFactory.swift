import Foundation
import LicenseKit

/// Assembles `LicenseKitConfiguration` cleanly for production, local Debug,
/// and unit-test environments, and formats errors for Graph's UI.
enum GraphLicenseFactory {

    static var isRunningTests: Bool {
        ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
    }

    static var appVersionString: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0.0"
    }

    /// Resolves Polar settings for the current build.
    ///
    /// Release builds only read `Bundle.main.infoDictionary` and only talk to
    /// `https://api.polar.sh`. Debug builds fall back to Polar Sandbox settings
    /// from the environment or `.env.release` when `Info.plist` is empty.
    static func resolvePolarConfig(
        info: [String: Any] = Bundle.main.infoDictionary ?? [:]
    ) -> GraphLicensePolarConfig? {
        if let production = GraphLicensePolarConfig.fromInfoDictionary(info) {
            return production
        }
        #if DEBUG
        if !isRunningTests {
            return GraphLicensePolarConfig.fromDebugSandbox()
        }
        #endif
        return nil
    }

    /// Production-hardened configuration (0 `.risk` findings on `audit()`).
    static func makeProductionConfiguration(
        polar: GraphLicensePolarConfig,
        secrets: any SecretStore = KeychainSecretStore(
            service: GraphLicensePolarConfig.keychainService,
            label: GraphLicensePolarConfig.keychainLabel
        ),
        store: (any LicenseKit.LicenseStore)? = nil,
        transport: any HTTPTransport = URLSessionHTTPTransport.ephemeral(),
        retryPolicy: RetryPolicy = .default,
        log: any LicenseLogging = OSLogLicenseLog(subsystem: GraphLicensePolarConfig.keychainService, category: "Licensing")
    ) throws -> LicenseKitConfiguration {
        try LicenseKitConfiguration.polar(
            product: GraphLicensePolarConfig.product,
            organizationID: polar.organizationID,
            benefits: polar.benefits,
            fingerprintSalt: GraphLicensePolarConfig.fingerprintSalt,
            secrets: secrets,
            store: store,
            applicationSupportSubdirectory: GraphLicensePolarConfig.keychainService,
            baseURL: polar.baseURL,
            activationMode: .activateOrValidate,
            activationMetadata: [
                "app_version": appVersionString,
                "platform": "macos",
            ],
            transport: transport,
            retryPolicy: retryPolicy,
            maximumOfflineGrace: .licenseDays(30),
            refreshPolicy: RefreshPolicy(
                refreshesOnStart: true,
                minimumInterval: .licenseHours(6),
                eagerRefreshWindow: .licenseDays(3),
                startRefreshMode: .background
            ),
            trial: TrialOptions(
                duration: GraphLicensePolarConfig.trialDuration,
                entitlements: GraphEntitlement.proEntitlementSet,
                edition: "trial",
                startsAutomatically: false
            ),
            log: log
        )
    }

    /// Builds the runtime configuration appropriate for the running process:
    /// - XCTest: pure in-memory, offline, zero Keychain or disk side effects.
    /// - Debug: file-backed secrets in Application Support (no Keychain prompts
    ///   across ad-hoc rebuilds) + Polar Sandbox if configured.
    /// - Release: Keychain-backed single-item `NamespacedSecretStore` + Polar.
    static func makeDefaultConfiguration(polar: GraphLicensePolarConfig?) -> LicenseKitConfiguration {
        if isRunningTests {
            return makeTestConfiguration(polar: polar)
        }

        #if DEBUG
        let secrets: any SecretStore = (try? FileSecretStore.applicationSupport(
            subdirectory: "\(GraphLicensePolarConfig.keychainService).debug",
            filename: "secrets.json"
        )) ?? InMemorySecretStore()
        let subdirectory = "\(GraphLicensePolarConfig.keychainService).debug"
        #else
        let secrets: any SecretStore = KeychainSecretStore(
            service: GraphLicensePolarConfig.keychainService,
            label: GraphLicensePolarConfig.keychainLabel
        )
        let subdirectory = GraphLicensePolarConfig.keychainService
        #endif

        let log = OSLogLicenseLog(subsystem: GraphLicensePolarConfig.keychainService, category: "Licensing")

        if let polar, let configured = try? LicenseKitConfiguration.polar(
            product: GraphLicensePolarConfig.product,
            organizationID: polar.organizationID,
            benefits: polar.benefits,
            fingerprintSalt: GraphLicensePolarConfig.fingerprintSalt,
            secrets: secrets,
            applicationSupportSubdirectory: subdirectory,
            baseURL: polar.baseURL,
            activationMode: .activateOrValidate,
            activationMetadata: [
                "app_version": appVersionString,
                "platform": "macos",
            ],
            maximumOfflineGrace: .licenseDays(30),
            refreshPolicy: RefreshPolicy(
                refreshesOnStart: true,
                minimumInterval: .licenseHours(6),
                eagerRefreshWindow: .licenseDays(3),
                startRefreshMode: .background
            ),
            trial: TrialOptions(
                duration: GraphLicensePolarConfig.trialDuration,
                entitlements: GraphEntitlement.proEntitlementSet,
                edition: "trial",
                startsAutomatically: false
            ),
            log: log
        ) {
            return configured
        }

        // No Polar configuration yet (pre-release or unconfigured build): local
        // trial still works cleanly with zero network traffic.
        return (try? LicenseKitConfiguration.connected(
            product: GraphLicensePolarConfig.product.id,
            providers: [],
            fingerprintSalt: GraphLicensePolarConfig.fingerprintSalt,
            secrets: secrets,
            applicationSupportSubdirectory: subdirectory,
            refreshPolicy: .manual,
            trial: TrialOptions(
                duration: GraphLicensePolarConfig.trialDuration,
                entitlements: GraphEntitlement.proEntitlementSet,
                edition: "trial",
                startsAutomatically: false
            ),
            log: log
        )) ?? LicenseKitConfiguration(
            product: GraphLicensePolarConfig.product.id,
            verifier: RejectingVerifier(),
            validator: .connectedDefault()
        )
    }

    static func makeTestConfiguration(
        polar: GraphLicensePolarConfig? = nil,
        transport: any HTTPTransport = OfflineHTTPTransport(),
        clock: any LicenseClock = SystemLicenseClock(),
        secrets: any SecretStore = InMemorySecretStore(),
        store: any LicenseKit.LicenseStore = InMemoryLicenseStore()
    ) -> LicenseKitConfiguration {
        let sharedSecrets = NamespacedSecretStore(wrapping: secrets)
        var providers: [any LicenseProvider] = []
        if let polar {
            let adapter = PolarAdapter(
                organizationID: polar.organizationID,
                product: GraphLicensePolarConfig.product,
                benefits: polar.benefits,
                baseURL: polar.baseURL,
                activationLabel: "Graph Test",
                offlineGraceInterval: .licenseDays(30),
                activationMode: .activateOrValidate
            )
            providers = [RemoteLicenseProvider(
                adapter: adapter,
                transport: transport,
                retryPolicy: .none,
                clock: clock
            )]
        }
        return LicenseKitConfiguration(
            product: GraphLicensePolarConfig.product.id,
            verifier: RejectingVerifier(),
            store: store,
            providers: providers,
            validator: .connectedDefault(),
            machineIdentity: StaticMachineIdentity("graph-test-machine"),
            clock: clock,
            timeAnchor: DurableTimeAnchor(secrets: sharedSecrets),
            refreshPolicy: RefreshPolicy(startRefreshMode: .awaiting),
            maximumOfflineGrace: .licenseDays(30),
            trial: TrialConfiguration(
                duration: GraphLicensePolarConfig.trialDuration,
                entitlements: GraphEntitlement.proEntitlementSet,
                edition: "trial",
                secrets: sharedSecrets,
                startsAutomatically: false
            )
        )
    }
}

/// User-facing explanation and actionable remedies for a licensing error.
struct GraphLicenseErrorPresentation: Equatable, Sendable {
    let title: String
    let message: String
    let showsPortalAction: Bool
    let showsRetryAction: Bool

    static func describe(_ error: LicenseKitError) -> GraphLicenseErrorPresentation {
        switch error {
        case .provider(.licenseNotFound):
            return GraphLicenseErrorPresentation(
                title: "License key not recognized",
                message: "Double-check the key from your Polar receipt email and try again.",
                showsPortalAction: true,
                showsRetryAction: false
            )
        case .provider(.seatLimitReached):
            return GraphLicenseErrorPresentation(
                title: "All device seats are in use",
                message: "Deactivate Graph on another Mac, or release an old device in the Polar Customer Portal.",
                showsPortalAction: true,
                showsRetryAction: false
            )
        case .provider(.rateLimited(let retryAfter)):
            let wait = retryAfter.map { "in \(max(1, Int($0.rounded()))) seconds" } ?? "shortly"
            return GraphLicenseErrorPresentation(
                title: "Too many attempts",
                message: "Polar temporarily rate-limited verification. Please try again \(wait).",
                showsPortalAction: false,
                showsRetryAction: true
            )
        case .provider(.unreachable), .provider(.timedOut), .provider(.server):
            return GraphLicenseErrorPresentation(
                title: "Couldn’t reach Polar",
                message: "Check your internet connection and try again. Existing licenses keep working during the offline grace window.",
                showsPortalAction: false,
                showsRetryAction: true
            )
        case .provider(.rejected(let reason)):
            return GraphLicenseErrorPresentation(
                title: "License key not accepted",
                message: reason.prefix(1).uppercased() + reason.dropFirst(),
                showsPortalAction: true,
                showsRetryAction: false
            )
        case .validation(let report):
            if report.failures.contains(where: { if case .expired = $0 { true } else { false } }) {
                return GraphLicenseErrorPresentation(
                    title: "License expired",
                    message: "Renew your subscription in the Polar Customer Portal to restore Graph Pro.",
                    showsPortalAction: true,
                    showsRetryAction: false
                )
            }
            if report.failures.contains(.revoked) {
                return GraphLicenseErrorPresentation(
                    title: "License revoked",
                    message: "This license key is no longer active. Check your billing status in the Polar Customer Portal.",
                    showsPortalAction: true,
                    showsRetryAction: false
                )
            }
            return GraphLicenseErrorPresentation(
                title: "License validation failed",
                message: report.summary,
                showsPortalAction: false,
                showsRetryAction: true
            )
        case .misconfigured:
            return GraphLicenseErrorPresentation(
                title: "Polar isn’t configured in this build",
                message: "Add your Polar organization and benefit IDs to .env.release to test activation.",
                showsPortalAction: false,
                showsRetryAction: false
            )
        default:
            return GraphLicenseErrorPresentation(
                title: "Licensing error",
                message: error.localizedDescription,
                showsPortalAction: false,
                showsRetryAction: true
            )
        }
    }
}
