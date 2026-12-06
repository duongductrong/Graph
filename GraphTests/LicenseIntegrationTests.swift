import LicenseKit
import XCTest
@testable import Graph

final class LicenseIntegrationTests: XCTestCase {

    private var samplePolar: GraphLicensePolarConfig {
        GraphLicensePolarConfig(
            organizationID: "org-graph-test",
            benefits: GraphLicensePolarConfig.buildBenefits(
                personalID: "ben-personal",
                lifetimeID: "ben-lifetime",
                teamID: "ben-team"
            ),
            baseURL: PolarAdapter.defaultBaseURL,
            checkoutURL: URL(string: "https://polar.sh/atcharm/checkout"),
            portalURL: URL(string: "https://polar.sh/atcharm/portal"),
            isSandbox: false
        )
    }

    func testProductionConfigurationHasZeroAuditRisks() throws {
        let config = try GraphLicenseFactory.makeProductionConfiguration(
            polar: samplePolar,
            secrets: InMemorySecretStore(),
            store: FileLicenseStore(
                url: FileManager.default.temporaryDirectory
                    .appendingPathComponent("graph-audit-\(UUID().uuidString).json"),
                serializer: AuthenticatedRecordSerializer(
                    installSecretIn: NamespacedSecretStore(wrapping: InMemorySecretStore()),
                    deviceBinding: GraphLicensePolarConfig.fingerprintSalt
                )
            ),
            transport: OfflineHTTPTransport()
        )

        let findings = config.audit()
        let risks = findings.filter { $0.severity == .risk }
        XCTAssertTrue(risks.isEmpty, "Production configuration has audit risks: \(risks)")
        XCTAssertTrue(findings.isEmpty, "Production configuration has audit findings: \(findings)")
    }

    func testInfoDictionaryParsingSkipsEmptyAndPlaceholderValues() {
        XCTAssertNil(GraphLicensePolarConfig.fromInfoDictionary([:]))
        XCTAssertNil(GraphLicensePolarConfig.fromInfoDictionary([
            "GraphPolarOrganizationID": "$(GRAPH_POLAR_ORG_ID)",
            "GraphPolarBenefitLifetimeID": "ben-1",
        ]))
        XCTAssertNil(GraphLicensePolarConfig.fromInfoDictionary([
            "GraphPolarOrganizationID": "org-1",
        ]))

        let parsed = GraphLicensePolarConfig.fromInfoDictionary([
            "GraphPolarOrganizationID": "org-1",
            "GraphPolarBenefitLifetimeID": "ben-life",
            "GraphPolarCheckoutURL": "https://polar.sh/checkout",
            "GraphPolarPortalURL": "https://polar.sh/atcharm/portal",
        ])
        XCTAssertEqual(parsed?.organizationID, "org-1")
        XCTAssertEqual(parsed?.benefits.count, 1)
        XCTAssertEqual(parsed?.benefits.first?.edition, "lifetime")
        XCTAssertEqual(parsed?.benefits.first?.kind, .perpetual)
        XCTAssertEqual(parsed?.checkoutURL?.absoluteString, "https://polar.sh/checkout")
        XCTAssertEqual(parsed?.portalURL?.absoluteString, "https://polar.sh/atcharm/portal")
    }

    func testActivateDeepLinkParsing() {
        XCTAssertEqual(
            GraphDeepLink.parse(URL(string: "graph://activate?key=GRAPH-1234-ABCD")!),
            .activateLicense(key: "GRAPH-1234-ABCD")
        )
        XCTAssertEqual(
            GraphDeepLink.parse(URL(string: "graph://license")!),
            .activateLicense(key: nil)
        )
    }

    private static func jsonResponse(_ json: String, status: Int = 200) -> HTTPResponse {
        HTTPResponse(
            status: status,
            headers: ["Content-Type": "application/json"],
            body: Data(json.utf8)
        )
    }

    @MainActor
    func testFullFreemiumTrialAndPolarActivationLifecycle() async throws {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let clock = FixedLicenseClock(now)
        let transport = StubHTTPTransport { request in
            if request.url.path.hasSuffix("/activate") {
                let body = request.body.flatMap { String(data: $0, encoding: .utf8) } ?? ""
                if body.contains("SEATS-FULL") {
                    return Self.jsonResponse(#"{"detail": "License key activation limit already reached"}"#, status: 403)
                }
                if body.contains("RURU-KEY") {
                    return Self.jsonResponse("""
                        {
                          "id": "act-ruru",
                          "license_key": {
                            "id": "key-ruru",
                            "organization_id": "org-graph-test",
                            "benefit_id": "ben-ruru-other-app",
                            "status": "granted"
                          }
                        }
                        """)
                }
                return Self.jsonResponse("""
                    {
                      "id": "act-graph-1",
                      "license_key": {
                        "id": "key-graph-1",
                        "organization_id": "org-graph-test",
                        "benefit_id": "ben-lifetime",
                        "display_key": "GRAPH-****-1111",
                        "status": "granted",
                        "limit_activations": 2,
                        "expires_at": null,
                        "customer": {"id": "cus-1", "email": "dev@example.com"}
                      }
                    }
                    """)
            }
            return HTTPResponse(status: 204)
        }

        let config = GraphLicenseFactory.makeTestConfiguration(
            polar: samplePolar,
            transport: transport,
            clock: clock
        )
        let controller = ObservableLicenseController(configuration: config)
        let store = Graph.LicenseStore(controller: controller, polarConfig: samplePolar)

        await controller.startAndWait(refreshMode: .awaiting)

        // 1. Fresh install starts in Free mode; Pro features request upgrade sheet.
        XCTAssertFalse(store.hasProAccess)
        XCTAssertEqual(store.trialEligibility, .eligible)
        XCTAssertFalse(store.require(.aiCommit))
        XCTAssertEqual(store.paywallRequest, .aiCommit)

        // 2. Starting 14-day Pro Trial unlocks all Pro capabilities and dismisses paywall.
        let trialStarted = await store.startTrial()
        XCTAssertTrue(trialStarted)
        XCTAssertTrue(store.isTrial)
        XCTAssertNil(store.paywallRequest)
        for feature in GraphEntitlement.shippedProFeatures {
            XCTAssertTrue(store.isEntitled(to: feature), "Trial should unlock \(feature.rawValue)")
        }

        // 3. Seat limit failure surfaces actionable Polar Portal guidance while keeping trial intact.
        let seatFull = await store.activate(key: "SEATS-FULL")
        XCTAssertFalse(seatFull)
        XCTAssertEqual(store.errorPresentation?.showsPortalAction, true)
        XCTAssertTrue(store.isTrial)

        // 4. Key belonging to another app in the same Polar org (e.g. RURU) is rejected.
        let wrongProduct = await store.activate(key: "RURU-KEY")
        XCTAssertFalse(wrongProduct)
        XCTAssertTrue(store.isTrial)

        // 5. Valid Polar Lifetime key replaces trial cleanly and enables deactivation.
        let activated = await store.activate(key: "  GRAPH-REAL-1111 \n")
        XCTAssertTrue(activated)
        XCTAssertTrue(store.hasProAccess)
        XCTAssertFalse(store.isTrial)
        XCTAssertEqual(store.planTitle, "Graph Pro · Lifetime")
        XCTAssertEqual(store.maskedKey, "GRAPH-****-1111")
        XCTAssertTrue(store.canDeactivate)
        XCTAssertEqual(store.trialEligibility, .converted)

        // 6. Deactivating releases the seat and returns to Free mode (without resurrecting trial).
        let deactivated = await store.deactivate()
        XCTAssertTrue(deactivated)
        XCTAssertFalse(store.hasProAccess)
        XCTAssertFalse(store.canDeactivate)
        controller.stop()
    }

    func testLicenseSummaryAndChoreographyContracts() {
        let choreography = ActivationChoreography.standard
        // Ring leads, check overlaps after bloom starts, and text/pills/action cascade in reading order.
        XCTAssertLessThan(choreography.delay(for: .ring), choreography.delay(for: .bloom))
        XCTAssertLessThan(choreography.delay(for: .bloom), choreography.delay(for: .check))
        XCTAssertLessThan(choreography.delay(for: .title), choreography.delay(for: .subtitle))
        XCTAssertLessThan(choreography.delay(for: .subtitle), choreography.delay(for: .pills))
        XCTAssertLessThan(choreography.delay(for: .pills), choreography.delay(for: .action))

        let teamRecord = LicenseRecord(
            license: License(
                id: LicenseID("lic-team-1"),
                key: LicenseKey("GRAPH-1234-5678-90AB"),
                product: ProductReference(id: ProductID("com.atcharm.Graph"), name: "Graph", edition: "team"),
                subject: LicenseSubject(name: "Alice", email: "alice@acme.dev", organization: "Acme Labs"),
                policy: LicensePolicy(
                    kind: .subscription,
                    seats: SeatPolicy(maxActivations: 5)
                ),
                entitlements: GraphEntitlement.proEntitlementSet,
                issuance: IssuanceInfo(issuer: "polar", issuedAt: Date(timeIntervalSince1970: 1_800_000_000)),
                metadata: ["polar.displayKey": .string("GRAPH-****-90AB")]
            ),
            origin: LicenseOrigin(provider: ProviderID("polar"), medium: .remote, retrievedAt: Date(timeIntervalSince1970: 1_800_000_000)),
            providerState: ProviderStateSnapshot(status: .active)
        )

        // Organization outranks email; active subscription says "Renews"; display key preferred.
        XCTAssertEqual(LicenseSummary.ownerLine(for: teamRecord), "Licensed to Acme Labs")
        XCTAssertEqual(LicenseSummary.planWord(for: teamRecord), "Team")
        XCTAssertEqual(LicenseSummary.devices(for: teamRecord), "Up to 5 Macs")
        XCTAssertEqual(LicenseSummary.displayKey(for: teamRecord), "GRAPH-****-90AB")
        XCTAssertEqual(LicenseSummary.renewalLabel(for: teamRecord), "Renews")
    }
}
