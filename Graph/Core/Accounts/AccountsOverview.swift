import Foundation

/// What this Mac signs in with, for the Accounts settings. Gathered without running any credential helper
/// or reading any secret.
struct AccountsOverview: Equatable, Sendable {
    struct HelperRule: Identifiable, Equatable, Sendable {
        var id: String { context ?? "" }
        /// The URL the rule is limited to; nil for every other host.
        let context: String?
        let helpers: [CredentialHelper]
    }

    struct Key: Identifiable, Equatable, Sendable {
        var id: String { key.path }
        let key: SSHKey
        let isInAgent: Bool
    }

    var github: GitHubCLI.Status
    var rules: [HelperRule]
    var usesHttpPath: Bool
    var agent: SSHAgent.State
    var keys: [Key]
    /// Agent keys with no matching file in `~/.ssh`, such as those of a password manager.
    var otherAgentKeys: [SSHAgentKey]

    /// The helpers that apply everywhere, then those of each URL the configuration singles out.
    static func rules(from entries: [CredentialConfigEntry]) -> [HelperRule] {
        let general = entries.filter { $0.context == nil && $0.name == "helper" }
        let fallback = URL(string: "https://unlisted.invalid")!
        var rules = [HelperRule(context: nil, helpers: CredentialHelper.effective(from: general, url: fallback))]
        var seen = Set<String>()
        for context in entries.filter({ $0.name == "helper" }).compactMap(\.context) where seen.insert(context).inserted {
            let text = context.contains("://") ? context : "https://" + context
            // A wildcard rule is matched by putting a plain label where the star is.
            guard let url = URL(string: text.replacingOccurrences(of: "*", with: "any")) else { continue }
            rules.append(HelperRule(context: context, helpers: CredentialHelper.effective(from: entries, url: url)))
        }
        return rules
    }

    static func load(sshDirectory: URL = SSHKey.defaultDirectory) async throws -> AccountsOverview {
        // Outside any repository, so only the user's and the system's settings apply.
        let entries = try await CredentialConfigEntry.read(in: FileManager.default.temporaryDirectory)
        async let github = GitHubCLI.status()
        let agent = try await SSHAgent.state()
        let held = if case .keys(let keys) = agent { keys } else { [SSHAgentKey]() }
        var keys: [Key] = [], matched = Set<String>()
        for key in SSHKey.discover(in: sshDirectory) {
            let fingerprint = try await SSHAgent.fingerprint(of: key)
            let isInAgent = held.contains { $0.fingerprint == fingerprint }
            if isInAgent, let fingerprint { matched.insert(fingerprint) }
            keys.append(Key(key: key, isInAgent: isInAgent))
        }
        let usesHttpPath = entries.last { $0.context == nil && $0.name == "usehttppath" }
            .map { $0.value.map { ["true", "yes", "on", "1"].contains($0.lowercased()) } ?? true } ?? false
        return try await AccountsOverview(github: github, rules: rules(from: entries), usesHttpPath: usesHttpPath,
                                          agent: agent, keys: keys,
                                          otherAgentKeys: held.filter { !matched.contains($0.fingerprint) })
    }
}
