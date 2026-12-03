import Foundation

/// Where a token typed into Settings belongs: an HTTP server, or one repository on it.
struct TokenAddress: Equatable, Sendable {
    struct Invalid: LocalizedError, Equatable {
        let message: String
        var errorDescription: String? { message }
    }

    let url: String
    let scheme: String
    /// Includes the port.
    let host: String
    /// Empty for a whole server.
    let path: String

    var server: String { "\(scheme)://\(host)" }

    /// Reads a server name or a repository URL; `https://` is assumed when no scheme is given.
    init(_ text: String) throws {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let full = trimmed.contains("://") ? trimmed : "https://" + trimmed
        guard !trimmed.isEmpty, trimmed.rangeOfCharacter(from: .whitespacesAndNewlines) == nil,
              var parts = URLComponents(string: full), let scheme = parts.scheme?.lowercased(),
              let name = parts.host, !name.isEmpty, parts.query == nil, parts.fragment == nil else {
            throw Invalid(message: "Enter a server such as gitlab.example.com, or a repository's HTTPS URL.")
        }
        guard scheme == "https" || scheme == "http" else {
            throw Invalid(message: "Tokens are for HTTPS. SSH remotes sign in with a key.")
        }
        guard parts.user == nil, parts.password == nil else {
            // Also what `git@host:path` turns into.
            throw Invalid(message: "Leave the user name and token out of the address. SSH remotes sign in with a key.")
        }
        var path = parts.path[...]
        while path.hasPrefix("/") { path = path.dropFirst() }
        while path.hasSuffix("/") { path = path.dropLast() }
        parts.scheme = scheme
        parts.path = path.isEmpty ? "" : "/" + path
        guard let url = parts.string else { throw Invalid(message: "This address can't be read.") }
        self.url = url
        self.scheme = scheme
        host = parts.port.map { "\(name):\($0)" } ?? name
        self.path = String(path)
    }
}

/// What git would do with a token saved for an address, read from the user's and the system's settings.
struct TokenDestination: Equatable, Sendable {
    enum Obstacle: Equatable, Sendable {
        /// Nothing would keep the token.
        case noHelper
        /// GitHub CLI accepts a token from git and discards it.
        case gitHubCLI
        /// git keeps a sign-in per repository here, so one saved for the server alone is never used.
        case needsRepository
    }

    let address: TokenAddress
    let helpers: [CredentialHelper]
    let usesHttpPath: Bool

    var obstacle: Obstacle? {
        if helpers.isEmpty { return .noHelper }
        if helpers.first?.kind == .gitHubCLI || helpers.first?.kind == .pinnedGitHubAccount { return .gitHubCLI }
        if usesHttpPath, address.path.isEmpty { return .needsRepository }
        return nil
    }

    /// The setting that makes one sign-in serve every repository on the server.
    var serverWideKey: String { "credential.\(address.server).useHttpPath" }
    var serverWideCommand: String { "git config --global \(SSHKey.quoted(serverWideKey)) false" }

    static func read(for address: TokenAddress, environment: [String: String] = [:]) async throws -> TokenDestination {
        // Outside any repository: a repository's own settings can't be known here.
        let entries = try await CredentialConfigEntry.read(in: FileManager.default.temporaryDirectory,
                                                           environment: environment)
        guard let url = URL(string: address.url) else { throw TokenAddress.Invalid(message: "This address can't be read.") }
        // Not `CredentialSetup`, which describes a remote and so needs a repository path.
        return TokenDestination(address: address, helpers: CredentialHelper.effective(from: entries, url: url),
                                usesHttpPath: CredentialSetup.usesHttpPath(entries.filter { $0.applies(to: url) }))
    }

    /// Writes `serverWideCommand`, then reads the settings again: one listed later in the file can still win.
    func useOneSignInForServer(environment: [String: String] = [:]) async throws -> TokenDestination {
        try await GitRunner(workingDirectory: FileManager.default.temporaryDirectory)
            .runCancellable(["config", "--global", serverWideKey, "false"], environment: environment, timeout: 10)
        return try await Self.read(for: address, environment: environment)
    }
}

/// Hands a typed token to git's credential helpers. Graph keeps no copy.
enum TokenSaving {
    enum Outcome: Equatable, Sendable {
        case saved
        /// Kept, but without a user name git gets a different sign-in for this address.
        case savedBehindAnother(username: String?)
        case notKept
    }

    static func save(username: String, token: String, to destination: TokenDestination,
                     environment: [String: String] = [:]) async throws -> Outcome {
        let address = destination.address
        let username = username.trimmingCharacters(in: .whitespacesAndNewlines)
        let token = token.trimmingCharacters(in: .whitespacesAndNewlines)
        // git's credential protocol is line based: a newline would start another field.
        guard !username.isEmpty, !token.isEmpty,
              (username + token).rangeOfCharacter(from: .newlines.union(.controlCharacters)) == nil,
              let credential = EmbeddedCredential(url: address.url, username: username, secret: token) else {
            throw TokenAddress.Invalid(message: "Enter a user name and a token, each on one line.")
        }
        // A helper with its own sign-in window must not open it while being read back.
        let environment = ["GCM_INTERACTIVE": "never"].merging(environment) { $1 }
        let directory = FileManager.default.temporaryDirectory
        guard try await credential.store(in: directory, environment: environment) else { return .notKept }

        // What a clone or fetch gets: git asks without naming the user.
        let offered: [String: String]
        do {
            let output = try await GitRunner(workingDirectory: directory)
                .runCancellable(["-c", "core.askPass=", "credential", "fill"], stdin: "url=\(address.url)\n\n",
                                environment: environment, timeout: 30)
            offered = Dictionary(output.split(separator: "\n").compactMap { line in
                line.firstIndex(of: "=").map { (String(line[..<$0]), String(line[line.index(after: $0)...])) }
            }) { $1 }
        } catch is GitError {
            return .savedBehindAnother(username: nil)
        }
        return offered["password"] == token ? .saved : .savedBehindAnother(username: offered["username"])
    }
}
