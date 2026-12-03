import Foundation

/// What a remote's URL says about how git will connect to it.
struct RemoteURL: Equatable, Sendable {
    enum Transport: Equatable, Sendable { case ssh, http }

    let transport: Transport
    let host: String
    var user: String? = nil
    var port: Int? = nil
    let path: String

    /// Nil for local paths, other transports and text that isn't a complete URL yet.
    init?(_ text: String) {
        let s = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !s.isEmpty, s.rangeOfCharacter(from: .whitespacesAndNewlines) == nil else { return nil }
        if s.contains("://") {
            guard let parts = URLComponents(string: s), let scheme = parts.scheme?.lowercased(),
                  let host = parts.host, !host.isEmpty else { return nil }
            switch scheme {
            case "http", "https": transport = .http
            case "ssh", "git+ssh", "ssh+git": transport = .ssh
            default: return nil
            }
            self.host = host
            user = parts.user
            port = parts.port
            path = String(parts.path.drop(while: { $0 == "/" }))
        } else {
            // scp-like `user@host:path`. A slash before the colon means a local path.
            guard let colon = s.firstIndex(of: ":") else { return nil }
            let head = s[..<colon]
            guard !head.isEmpty, !head.contains("/") else { return nil }
            transport = .ssh
            if let at = head.lastIndex(of: "@") {
                user = String(head[..<at])
                host = String(head[head.index(after: at)...])
            } else {
                host = String(head)
            }
            path = String(s[s.index(after: colon)...])
            // `C:` style and `helper::address` are not SSH.
            guard host.count > 1, !path.hasPrefix(":") else { return nil }
        }
        guard !path.isEmpty else { return nil }
    }

    /// A command that connects once from a terminal, where ssh can show the fingerprint and ask to trust it.
    /// Nil when the URL holds anything that isn't safe to paste into a shell.
    var trustCommand: String? {
        guard transport == .ssh else { return nil }
        func isPlain(_ s: String) -> Bool {
            !s.hasPrefix("-") && s.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || "._-".contains($0)) }
        }
        guard isPlain(host), user.map(isPlain) ?? true else { return nil }
        let target = user.map { "\($0)@\(host)" } ?? host
        return "ssh -T " + (port.map { "-p \($0) " } ?? "") + target
    }

    /// A credential URL as git words it in a prompt, without the user name it adds.
    static func redactingUser(in url: String) -> String { AskpassPrompt.target(of: url) }

    /// Replaces the secret part of `scheme://user:secret@host` wherever it appears in `text`. Over HTTP a
    /// lone user name is often a token, so it goes too; an SSH user name such as `git` is kept.
    static func redactingCredentials(in text: String) -> String {
        guard text.contains("@") else { return text }
        return text
            .replacingOccurrences(of: #"(?i)\b(https?://)[^/\s'"]+@"#, with: "$1***@", options: .regularExpression)
            .replacingOccurrences(of: #"(?i)\b([a-z][a-z0-9+.-]*://[^/\s'":@]+):[^/\s'"]+@"#, with: "$1:***@",
                                  options: .regularExpression)
    }
}

/// A password or token pasted as part of an HTTP URL, where git would store it in plain text in `.git/config`.
struct EmbeddedCredential: Equatable, Sendable {
    let scheme: String
    let host: String                 // includes the port
    let path: String
    let username: String
    let secret: String
    let cleanURL: String

    init?(_ text: String) {
        let s = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard var parts = URLComponents(string: s), let scheme = parts.scheme?.lowercased(),
              scheme == "https" || scheme == "http", let host = parts.host, !host.isEmpty,
              let user = parts.user, !user.isEmpty else { return nil }
        if let password = parts.password, !password.isEmpty {
            username = user
            secret = password
        } else if ["ghp_", "gho_", "ghu_", "ghs_", "github_pat_", "glpat-"].contains(where: user.hasPrefix) {
            // A token in place of the user name. Plain user names are fine to keep.
            username = "oauth2"
            secret = user
        } else {
            return nil
        }
        self.scheme = scheme
        self.host = parts.port.map { "\(host):\($0)" } ?? host
        path = String(parts.path.drop(while: { $0 == "/" }))
        parts.user = nil
        parts.password = nil
        guard let clean = parts.string else { return nil }
        cleanURL = clean
    }

    /// A sign-in to `url`, for asking git whether a helper kept it.
    init?(url: String, username: String, secret: String) {
        guard var parts = URLComponents(string: url), let scheme = parts.scheme?.lowercased(),
              let host = parts.host, !host.isEmpty else { return nil }
        self.scheme = scheme
        self.host = parts.port.map { "\(host):\($0)" } ?? host
        path = String(parts.path.drop(while: { $0 == "/" }))
        self.username = username
        self.secret = secret
        parts.user = nil
        parts.password = nil
        guard let clean = parts.string else { return nil }
        cleanURL = clean
    }

    private var query: String { "protocol=\(scheme)\nhost=\(host)\npath=\(path)\nusername=\(username)\n" }

    /// Whether git's helpers give this secret back, asking without any prompt.
    func isStored(in directory: URL, environment: [String: String] = [:]) async throws -> Bool {
        do {
            let stored = try await GitRunner(workingDirectory: directory)
                .runCancellable(["-c", "core.askPass=", "credential", "fill"], stdin: query + "\n",
                                environment: environment, timeout: 30)
            return stored.components(separatedBy: "\n").contains("password=\(secret)")
        } catch is GitError {
            return false
        }
    }

    /// Hands the credential to git's helper, then reads it back: some helpers (`gh`) accept and discard it.
    /// Returns false when it was not kept, in which case the clean URL would fail to sign in.
    func store(in directory: URL = FileManager.default.temporaryDirectory,
               environment: [String: String] = [:]) async throws -> Bool {
        try await GitRunner(workingDirectory: directory)
            .runCancellable(["credential", "approve"], stdin: query + "password=\(secret)\n\n",
                            environment: environment, timeout: 30)
        return try await isStored(in: directory, environment: environment)
    }
}
