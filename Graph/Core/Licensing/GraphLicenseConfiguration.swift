import Foundation
import LicenseKit

/// Polar licensing settings resolved from build configuration (`Info.plist`) or,
/// in Debug builds only, from local Polar Sandbox environment / `.env.release`.
struct GraphLicensePolarConfig: Equatable, Sendable {
    let organizationID: String
    let benefits: [PolarBenefitProfile]
    let baseURL: URL
    let checkoutURL: URL?
    let portalURL: URL?
    let isSandbox: Bool

    static let product = ProductReference(id: "com.trongduong.graph", name: "Graph")
    static let fingerprintSalt = "com.trongduong.graph.license.v1"
    static let keychainService = "com.trongduong.graph"
    static let keychainLabel = "Graph License"
    static let trialDuration: TimeInterval = .licenseDays(14)

    /// Reads Polar settings from an `Info.plist` dictionary (Release source of truth).
    static func fromInfoDictionary(_ info: [String: Any]) -> GraphLicensePolarConfig? {
        func read(_ key: String) -> String? {
            guard let raw = info[key] as? String else { return nil }
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, !trimmed.hasPrefix("$(") else { return nil }
            return trimmed
        }

        guard let orgID = read("GraphPolarOrganizationID") else { return nil }

        let benefits = buildBenefits(
            personalID: read("GraphPolarBenefitPersonalID"),
            lifetimeID: read("GraphPolarBenefitLifetimeID"),
            teamID: read("GraphPolarBenefitTeamID")
        )
        guard !benefits.isEmpty else { return nil }

        return GraphLicensePolarConfig(
            organizationID: orgID,
            benefits: benefits,
            baseURL: PolarAdapter.defaultBaseURL,
            checkoutURL: read("GraphPolarCheckoutURL").flatMap(URL.init(string:)),
            portalURL: read("GraphPolarPortalURL").flatMap(URL.init(string:)),
            isSandbox: false
        )
    }

    static func buildBenefits(
        personalID: String?,
        lifetimeID: String?,
        teamID: String?
    ) -> [PolarBenefitProfile] {
        var result: [PolarBenefitProfile] = []
        let entitlements = GraphEntitlement.proEntitlementSet

        if let personalID, !personalID.isEmpty {
            result.append(PolarBenefitProfile(
                benefitID: personalID,
                edition: "personal",
                kind: .subscription,
                entitlements: entitlements,
                offlineGraceInterval: .licenseDays(14),
                expiryGraceInterval: .licenseDays(5)
            ))
        }
        if let lifetimeID, !lifetimeID.isEmpty {
            result.append(PolarBenefitProfile(
                benefitID: lifetimeID,
                edition: "lifetime",
                kind: .perpetual,
                entitlements: entitlements,
                offlineGraceInterval: .licenseDays(30)
            ))
        }
        if let teamID, !teamID.isEmpty {
            result.append(PolarBenefitProfile(
                benefitID: teamID,
                edition: "team",
                kind: .subscription,
                entitlements: entitlements,
                offlineGraceInterval: .licenseDays(30),
                expiryGraceInterval: .licenseDays(5)
            ))
        }
        return result
    }

    #if DEBUG
    /// Debug-only fallback that reads `POLAR_SANDBOX_*` / `POLAR_*_URL` from the
    /// process environment or the repository's gitignored `.env.release` so local
    /// development talks to `https://sandbox-api.polar.sh` without touching
    /// production `project.yml` settings.
    static func fromDebugSandbox(
        environment: [String: String] = ProcessInfo.processInfo.environment,
        envFileURL: URL? = defaultLocalEnvFileURL()
    ) -> GraphLicensePolarConfig? {
        var values = envFileURL.flatMap(parseDotEnv(at:)) ?? [:]
        for (k, v) in environment where !v.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            values[k] = v
        }

        func read(_ key: String) -> String? {
            guard let raw = values[key]?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !raw.isEmpty else { return nil }
            return raw
        }

        guard let orgID = read("POLAR_SANDBOX_ORG_ID") ?? read("GRAPH_POLAR_ORG_ID") else {
            return nil
        }

        let isSandbox = read("POLAR_SANDBOX_ORG_ID") != nil
        var benefits = buildBenefits(
            personalID: read("GRAPH_POLAR_BENEFIT_PERSONAL_ID"),
            lifetimeID: read("GRAPH_POLAR_BENEFIT_LIFETIME_ID"),
            teamID: read("GRAPH_POLAR_BENEFIT_TEAM_ID")
        )
        if let sandboxBenefit = read("POLAR_SANDBOX_BENEFIT_ID"),
           !benefits.contains(where: { $0.benefitID == sandboxBenefit }) {
            benefits.append(PolarBenefitProfile(
                benefitID: sandboxBenefit,
                edition: "sandbox",
                kind: .perpetual,
                entitlements: GraphEntitlement.proEntitlementSet,
                offlineGraceInterval: .licenseDays(30)
            ))
        }
        guard !benefits.isEmpty else { return nil }

        let checkoutRaw = read("POLAR_CHECKOUT_URL") ?? read("GRAPH_POLAR_CHECKOUT_URL")
        let portalRaw = read("POLAR_PORTAL_URL") ?? read("GRAPH_POLAR_PORTAL_URL")

        return GraphLicensePolarConfig(
            organizationID: orgID,
            benefits: benefits,
            baseURL: isSandbox ? PolarAdapter.sandboxBaseURL : PolarAdapter.defaultBaseURL,
            checkoutURL: checkoutRaw.flatMap(URL.init(string:)),
            portalURL: portalRaw.flatMap(URL.init(string:)),
            isSandbox: isSandbox
        )
    }

    private static func defaultLocalEnvFileURL() -> URL? {
        // `#filePath` resolves inside `<repo>/Graph/Core/Licensing/GraphLicenseConfiguration.swift`.
        let file = URL(fileURLWithPath: #filePath)
        let repoRoot = file
            .deletingLastPathComponent() // Licensing
            .deletingLastPathComponent() // Core
            .deletingLastPathComponent() // Graph
            .deletingLastPathComponent() // repo root
        let candidate = repoRoot.appendingPathComponent(".env.release")
        return FileManager.default.fileExists(atPath: candidate.path) ? candidate : nil
    }

    static func parseDotEnv(at url: URL) -> [String: String]? {
        guard let text = try? String(contentsOf: url, encoding: .utf8) else { return nil }
        var result: [String: String] = [:]
        for rawLine in text.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !line.isEmpty, !line.hasPrefix("#") else { continue }
            let cleaned = line.hasPrefix("export ") ? String(line.dropFirst(7)) : line
            guard let eq = cleaned.firstIndex(of: "=") else { continue }
            let key = cleaned[..<eq].trimmingCharacters(in: .whitespaces)
            var value = cleaned[cleaned.index(after: eq)...].trimmingCharacters(in: .whitespaces)
            if (value.hasPrefix("\"") && value.hasSuffix("\""))
                || (value.hasPrefix("'") && value.hasSuffix("'")),
               value.count >= 2 {
                value = String(value.dropFirst().dropLast())
            }
            if !key.isEmpty { result[key] = value }
        }
        return result
    }
    #endif
}

/// Optional debug-only license override driven by `GRAPH_LICENSE_OVERRIDE`.
enum GraphLicenseDebugOverride: String, CaseIterable, Sendable {
    case free
    case trial
    case trialEnding = "trial-ending"
    case trialExpired = "trial-expired"
    case pro
    case proGrace = "pro-grace"
    case revoked

    static func current(environment: [String: String] = ProcessInfo.processInfo.environment) -> GraphLicenseDebugOverride? {
        #if DEBUG
        guard let raw = environment["GRAPH_LICENSE_OVERRIDE"]?
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        else { return nil }
        return GraphLicenseDebugOverride(rawValue: raw)
        #else
        return nil
        #endif
    }
}
