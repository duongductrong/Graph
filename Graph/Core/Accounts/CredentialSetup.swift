import Foundation

/// One `credential.*` line of git's configuration.
struct CredentialConfigEntry: Equatable, Sendable {
    /// The URL the line is limited to; nil when it applies everywhere.
    let context: String?
    /// Lowercased variable name: `helper`, `username`, `usehttppath`.
    let name: String
    /// Nil for a bare `name` line, which git reads as true.
    let value: String?
    /// Where git read it, such as `file:/Users/me/.gitconfig`.
    let origin: String

    var file: String? {
        origin.hasPrefix("file:") ? String(origin.dropFirst("file:".count)) : nil
    }

    /// Parses `git config -z --show-origin --get-regexp ^credential\.`: origin, NUL, key, newline, value, NUL.
    static func parse(_ output: String) -> [CredentialConfigEntry] {
        let fields = output.split(separator: "\0", omittingEmptySubsequences: false).map(String.init)
        return stride(from: 0, to: fields.count - 1, by: 2).compactMap { index in
            let pair = fields[index + 1]
            let newline = pair.firstIndex(of: "\n")
            let key = newline.map { String(pair[..<$0]) } ?? pair
            let value = newline.map { String(pair[pair.index(after: $0)...]) }
            guard key.lowercased().hasPrefix("credential."), let dot = key.lastIndex(of: ".") else { return nil }
            let start = key.index(key.startIndex, offsetBy: "credential.".count)
            return CredentialConfigEntry(context: dot > start ? String(key[start..<dot]) : nil,
                                         name: String(key[key.index(after: dot)...]).lowercased(),
                                         value: value, origin: fields[index])
        }
    }

    static func read(in directory: URL, environment: [String: String] = [:]) async throws -> [CredentialConfigEntry] {
        do {
            return parse(try await GitRunner(workingDirectory: directory)
                .runCancellable(["config", "-z", "--show-origin", "--get-regexp", #"^credential\."#],
                                environment: environment, timeout: 10))
        } catch let error as GitError where error.status == 1 {
            return []
        }
    }

    /// Whether git applies this line when talking to `url`, following its URL matching: same scheme, host
    /// (`*` stands for one label) and port, the same user if the line names one, and a leading part of the path.
    func applies(to url: URL) -> Bool {
        guard let context else { return true }
        guard let target = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return false }
        let hasScheme = context.contains("://")
        guard let pattern = URLComponents(string: hasScheme ? context : "any://" + context) else { return false }
        if hasScheme, pattern.scheme?.lowercased() != target.scheme?.lowercased() { return false }
        let wanted = (pattern.host ?? "").lowercased().split(separator: ".")
        let actual = (target.host ?? "").lowercased().split(separator: ".")
        guard wanted.count == actual.count, zip(wanted, actual).allSatisfy({ $0 == "*" || $0 == $1 }) else { return false }
        func port(_ parts: URLComponents) -> Int? {
            parts.port ?? (target.scheme?.lowercased() == "http" ? 80 : 443)
        }
        guard port(pattern) == port(target) else { return false }
        if let user = pattern.user, user != target.user { return false }
        let prefix = pattern.path.split(separator: "/")
        return target.path.split(separator: "/").starts(with: prefix)
    }
}

/// A program git asks for sign-ins.
struct CredentialHelper: Equatable, Sendable {
    enum Kind: Equatable, Sendable { case gitHubCLI, pinnedGitHubAccount, keychain, manager, store, cache, other }

    let command: String
    let origin: String

    var kind: Kind {
        if GitHubCLIPin(command: command) != nil { return .pinnedGitHubAccount }
        if command.contains("gh auth git-credential") || command.contains("gh' auth git-credential") { return .gitHubCLI }
        let program = command.split(separator: " ").first.map { ($0 as NSString).lastPathComponent } ?? ""
        switch program {
        case "osxkeychain", "git-credential-osxkeychain": return .keychain
        case "manager", "manager-core", "git-credential-manager", "git-credential-manager-core": return .manager
        case "store", "git-credential-store": return .store
        case "cache", "git-credential-cache": return .cache
        default: return .other
        }
    }

    var displayName: String {
        switch kind {
        case .gitHubCLI: "GitHub CLI"
        case .pinnedGitHubAccount: "GitHub CLI as \(GitHubCLIPin(command: command)?.login ?? "one account")"
        case .keychain: "macOS Keychain"
        case .manager: "Git Credential Manager"
        case .store: "git's plain-text store"
        case .cache: "git's in-memory cache"
        case .other: command
        }
    }

    /// The helpers git asks for `url`, in order. An empty value drops those listed before it.
    static func effective(from entries: [CredentialConfigEntry], url: URL) -> [CredentialHelper] {
        entries.filter { $0.name == "helper" && $0.applies(to: url) }.reduce(into: []) { list, entry in
            if let command = entry.value, !command.isEmpty { list.append(.init(command: command, origin: entry.origin)) }
            else { list = [] }
        }
    }
}

extension [CredentialHelper] {
    /// "GitHub CLI", or "macOS Keychain and git's plain-text store": each helper named once.
    var names: String {
        var seen = Set<String>()
        return map(\.displayName).filter { seen.insert($0).inserted }.formatted(.list(type: .and))
    }
}

/// How git would sign in to one HTTP remote, read from its configuration. Reading it runs no helper.
struct CredentialSetup: Equatable, Sendable {
    /// The remote URL without user name or password.
    let url: String
    let helpers: [CredentialHelper]
    /// The user name written into the remote URL, which wins over any setting.
    let urlUsername: String?
    /// What `credential.<url>.username` in the repository's own settings says.
    let localUsername: String?
    /// The user name git ends up with.
    let username: String?
    /// The account this repository's own settings pin for exactly this URL.
    let localPin: GitHubCLIPin?
    /// True when git keeps a separate sign-in for each repository path.
    let usesHttpPath: Bool

    var host: String { URLComponents(string: url).flatMap { parts in parts.host.map { h in parts.port.map { "\(h):\($0)" } ?? h } } ?? url }
    /// GitHub CLI answers first, so its active account is the one that signs in.
    var isManagedByGitHubCLI: Bool { helpers.first?.kind == .gitHubCLI }
    /// The GitHub CLI account that signs in instead of the active one.
    var pinnedAccount: GitHubCLIPin? { helpers.first.flatMap { GitHubCLIPin(command: $0.command) } }
    /// The account is chosen among GitHub CLI's.
    var usesGitHubCLI: Bool { isManagedByGitHubCLI || pinnedAccount != nil }
    /// True when a saved user name would decide the account: GitHub CLI ignores it, and one in the URL wins.
    var asksForUsername: Bool { !usesGitHubCLI && urlUsername == nil }

    /// How git would sign in to a repository that isn't cloned yet. Nil unless HTTP.
    static func forClone(url remoteURL: String, environment: [String: String] = [:]) async throws -> CredentialSetup? {
        guard target(of: remoteURL) != nil else { return nil }
        // Outside any repository, so only the user's and the system's settings apply.
        let entries = try await CredentialConfigEntry.read(in: FileManager.default.temporaryDirectory,
                                                           environment: environment)
        return CredentialSetup(remoteURL: remoteURL, entries: entries, localUsername: nil)
    }

    /// What erasing the saved sign-in will ask for, naming the same user as the request itself (`username`).
    var forgetWarning: String {
        let place = usesHttpPath ? url : host
        let what = if let username {
            "git asks \(helpers.names) to erase the sign-in saved for \(place) for the user \(username)."
        } else {
            "git asks \(helpers.names) to erase what is saved for \(place). No user name is set, so this may remove every sign-in saved there."
        }
        return what + " This can't be undone: you'll have to sign in again."
    }

    /// Splits a remote URL into the URL git is configured by and the user name it carries. Nil unless HTTP.
    static func target(of remoteURL: String) -> (url: URL, user: String?)? {
        let text = remoteURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard RemoteURL(text)?.transport == .http, var parts = URLComponents(string: text) else { return nil }
        let user = parts.user
        parts.user = nil
        parts.password = nil
        return parts.url.map { ($0, user) }
    }

    init?(remoteURL: String, entries: [CredentialConfigEntry], localUsername: String?, localPin: GitHubCLIPin? = nil) {
        guard let target = Self.target(of: remoteURL) else { return nil }
        var matching = URLComponents(url: target.url, resolvingAgainstBaseURL: false)
        matching?.user = target.user
        let full = matching?.url ?? target.url
        let applicable = entries.filter { $0.applies(to: full) }
        url = target.url.absoluteString
        helpers = CredentialHelper.effective(from: entries, url: full)
        urlUsername = target.user
        self.localUsername = localUsername
        self.localPin = localPin
        username = target.user ?? applicable.last { $0.name == "username" }?.value
        usesHttpPath = Self.usesHttpPath(applicable)
    }

    /// The last of the lines that apply decides, as in git.
    static func usesHttpPath(_ applicable: [CredentialConfigEntry]) -> Bool {
        applicable.last { $0.name == "usehttppath" }.map { entry in
            entry.value.map { ["true", "yes", "on", "1"].contains($0.lowercased()) } ?? true
        } ?? false
    }
}

extension GitRepository {
    // MARK: - HTTPS sign-ins

    func credentialSetup(for remoteURL: String, environment: [String: String] = [:]) async throws -> CredentialSetup? {
        guard let target = CredentialSetup.target(of: remoteURL) else { return nil }
        let entries = try await CredentialConfigEntry.read(in: url, environment: environment)
        let local = try await raw(["config", "--local", "--get", Self.usernameKey(target.url.absoluteString)],
                                  allowedExitCodes: [0, 1])
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let pin = Self.pin(in: try await localHelpers(for: target.url.absoluteString))
        return CredentialSetup(remoteURL: remoteURL, entries: entries, localUsername: local.isEmpty ? nil : local,
                               localPin: pin)
    }

    // MARK: - Pinned GitHub CLI accounts

    /// The `-c` settings that sign in to `remoteURL` with `pin`: drop the helpers listed before, then add it.
    /// Empty unless the URL is HTTP.
    static func pinConfig(_ pin: GitHubCLIPin?, for remoteURL: String) -> [String] {
        guard let pin, let target = CredentialSetup.target(of: remoteURL) else { return [] }
        let key = helperKey(target.url.absoluteString)
        return ["\(key)=", "\(key)=\(pin.command)"]
    }

    /// Pins the account for `url` in the repository's own settings, replacing an earlier pin or user name.
    func setGitHubPin(_ pin: GitHubCLIPin, for url: String) async throws {
        let existing = try await localHelpers(for: url)
        guard existing.isEmpty || Self.pin(in: existing) != nil else {
            throw GitHubCLI.Failure(message: "This repository already has its own credential helper for \(url). Remove it from .git/config to choose an account here.")
        }
        let key = Self.helperKey(url)
        _ = try await raw(["config", "--local", "--replace-all", key, ""])
        _ = try await raw(["config", "--local", "--add", key, pin.command])
        try await setCredentialUsername(nil, for: url)
    }

    /// Removes the pin for `url`. A helper written by hand stays.
    func removeGitHubPin(for url: String) async throws {
        guard Self.pin(in: try await localHelpers(for: url)) != nil else { return }
        _ = try await raw(["config", "--local", "--unset-all", Self.helperKey(url)])
    }

    private func localHelpers(for url: String) async throws -> [String] {
        // Each value ends in NUL, so an empty one is kept.
        let output = try await raw(["config", "--local", "--null", "--get-all", Self.helperKey(url)],
                                   allowedExitCodes: [0, 1])
        return output.split(separator: "\0", omittingEmptySubsequences: false).dropLast().map(String.init)
    }

    /// The pin, when `helpers` are exactly what `setGitHubPin` writes.
    private static func pin(in helpers: [String]) -> GitHubCLIPin? {
        helpers.count == 2 && helpers[0].isEmpty ? GitHubCLIPin(command: helpers[1]) : nil
    }

    /// Writes or, with an empty name, removes `credential.<url>.username` in the repository's own settings.
    func setCredentialUsername(_ username: String?, for url: String) async throws {
        let key = Self.usernameKey(url)
        if let username, !username.isEmpty {
            _ = try await raw(["config", "--local", "--replace-all", key, username])
        } else {
            // Exit code 5: there was nothing to remove.
            _ = try await raw(["config", "--local", "--unset-all", key], allowedExitCodes: [0, 5])
        }
    }

    /// Access check trying a user name that isn't saved yet. Empty means without the repository's settings.
    func checkAccess(url remoteURL: String, tryingUsername username: String) async throws {
        let config = Self.usernameConfig(username, for: remoteURL)
        guard !config.isEmpty else { return try await Self.checkAccess(url: remoteURL) }
        try await Self.checkAccess(url: remoteURL, config: config, directory: url)
    }

    /// The `-c` setting that signs in to `remoteURL` as `username`. Empty without a name, unless the URL is
    /// HTTP, and when it already names a user.
    static func usernameConfig(_ username: String?, for remoteURL: String) -> [String] {
        let name = username?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !name.isEmpty, let target = CredentialSetup.target(of: remoteURL), target.user == nil else { return [] }
        return ["\(usernameKey(target.url.absoluteString))=\(name)"]
    }

    /// Has git's helpers erase the sign-in saved for `url`, then asks them again. False when one is still
    /// offered: some helpers ignore the request, and others may hold a second account.
    func forgetSignIn(for url: String, username: String?, environment: [String: String] = [:]) async throws -> Bool {
        var query = "url=\(url)\n"
        if let username, !username.isEmpty { query += "username=\(username)\n" }
        let runner = GitRunner(workingDirectory: self.url)
        try await runner.runCancellable(["-c", "core.askPass=", "credential", "reject"], stdin: query + "\n",
                                        environment: environment, timeout: 30)
        do {
            // The answer holds the secret: only whether there is one leaves this function.
            let answer = try await runner.runCancellable(["-c", "core.askPass=", "credential", "fill"],
                                                         stdin: query + "\n", environment: environment, timeout: 30)
            return !answer.components(separatedBy: "\n").contains { $0.hasPrefix("password=") }
        } catch is GitError {
            return true
        }
    }

    private static func usernameKey(_ url: String) -> String { "credential.\(url).username" }
    private static func helperKey(_ url: String) -> String { "credential.\(url).helper" }
}
