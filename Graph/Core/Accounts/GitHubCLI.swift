import Foundation

struct GitHubAccount: Identifiable, Equatable, Sendable {
    var id: String { "\(host)/\(login)" }
    let host: String
    let login: String
    let isActive: Bool
    var scopes: String? = nil
    /// Why `gh` couldn't confirm the sign-in, such as an expired token or no network.
    var problem: String? = nil
}

/// A credential helper that signs in as one GitHub CLI account, whichever is active. Written to a
/// repository's settings for one URL; the token is asked of `gh` each time and never saved.
struct GitHubCLIPin: Equatable, Sendable {
    /// Full path: git may run with a PATH that lacks `gh`.
    let executable: String
    let host: String
    let login: String

    /// Nil for names that aren't plain: git runs the helper through a shell.
    init?(executable: String, host: String, login: String) {
        func isPlain(_ s: String, _ punctuation: String) -> Bool {
            !s.isEmpty && !s.hasPrefix("-") && s.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || punctuation.contains($0)) }
        }
        guard executable.hasPrefix("/"), !executable.contains(where: \.isNewline),
              isPlain(host, ".-"), isPlain(login, "-_") else { return nil }
        self.executable = executable
        self.host = host
        self.login = login
    }

    /// Answers nothing when `gh` has no token, so git goes on to ask instead of sending an empty password.
    var command: String {
        "!f() { test \"$1\" = get || return 0; "
            + "t=$(\(SSHKey.quoted(executable)) auth token --hostname '\(host)' --user '\(login)' 2>/dev/null); "
            + "test -n \"$t\" || return 0; printf 'username=%s\\npassword=%s\\n' '\(login)' \"$t\"; }; f"
    }

    /// Reads back a command written by `command`; nil for anything else.
    init?(command: String) {
        let pattern = #"t=\$\('(.+)' auth token --hostname '([^']+)' --user '([^']+)' "#
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: command, range: NSRange(command.startIndex..., in: command)) else { return nil }
        let parts = (1...3).compactMap { Range(match.range(at: $0), in: command).map { String(command[$0]) } }
        guard parts.count == 3 else { return nil }
        self.init(executable: parts[0].replacingOccurrences(of: "'\\''", with: "'"), host: parts[1], login: parts[2])
        guard self.command == command else { return nil }
    }
}

/// What GitHub CLI says about its accounts. Graph never asks it for a token: a pinned repository's git does.
enum GitHubCLI {
    enum Status: Equatable, Sendable {
        case notInstalled
        case accounts([GitHubAccount])
        case unavailable(String)

        func accounts(for host: String) -> [GitHubAccount] {
            guard case .accounts(let all) = self else { return [] }
            // gist.github.com signs in with the github.com account.
            let host = host == "gist.github.com" ? "github.com" : host
            return all.filter { $0.host.caseInsensitiveCompare(host) == .orderedSame }
        }
    }

    struct Failure: LocalizedError {
        let message: String
        var errorDescription: String? { message }
    }

    static func status(executable: String? = nil, environment: [String: String] = [:]) async throws -> Status {
        guard let path = await resolve(executable) else { return .notInstalled }
        do {
            let output = try await run(path, ["auth", "status", "--json", "hosts"], environment: environment)
            // Read even after a failure exit: a bad account still comes with the list.
            if let accounts = parse(output.stdout) { return .accounts(accounts) }
            if output.stderr.contains("unknown flag") {
                return .unavailable("This version of GitHub CLI can't list accounts. Update it to see them here.")
            }
            return .unavailable(firstLine(output.stderr) ?? "GitHub CLI didn't answer.")
        } catch let error as ProcessRunError {
            return .unavailable(error.localizedDescription)
        }
    }

    /// The helper that signs in as `login`.
    static func pin(host: String, login: String, executable: String? = nil) async throws -> GitHubCLIPin {
        guard let path = await resolve(executable) else { throw Failure(message: "GitHub CLI isn't installed.") }
        guard let pin = GitHubCLIPin(executable: path, host: host, login: login) else {
            throw Failure(message: "Graph can't use the account \(login) on \(host): its name has unexpected characters.")
        }
        return pin
    }

    /// Makes `login` the account GitHub CLI uses for `host`, in every repository and in Terminal.
    static func switchAccount(host: String, login: String, executable: String? = nil,
                              environment: [String: String] = [:]) async throws {
        guard let path = await resolve(executable) else { throw Failure(message: "GitHub CLI isn't installed.") }
        let output = try await run(path, ["auth", "switch", "--hostname", host, "--user", login], environment: environment)
        guard output.status == 0 else {
            throw Failure(message: firstLine(output.stderr) ?? "gh auth switch failed.")
        }
    }

    static func parse(_ json: String) -> [GitHubAccount]? {
        struct Payload: Decodable {
            struct Entry: Decodable {
                let state: String?
                let error: String?
                let active: Bool?
                let host: String
                let login: String
                let scopes: String?
            }
            let hosts: [String: [Entry]]
        }
        guard let payload = try? JSONDecoder().decode(Payload.self, from: Data(json.utf8)) else { return nil }
        return payload.hosts.keys.sorted().flatMap { host in
            (payload.hosts[host] ?? []).filter { !$0.login.isEmpty }.map { entry in
                GitHubAccount(host: entry.host, login: entry.login, isActive: entry.active ?? false,
                              scopes: entry.scopes.flatMap { $0.isEmpty ? nil : $0 },
                              problem: entry.state == "success" ? nil : entry.error ?? "Not confirmed")
            }
        }
    }

    private static func resolve(_ executable: String?) async -> String? {
        if let executable { return executable }
        return await ExecutableLocator.shared.resolve("gh")
    }

    private static func run(_ path: String, _ arguments: [String],
                            environment: [String: String]) async throws -> ProcessOutput {
        var env = ProcessInfo.processInfo.environment
        env["PATH"] = await ExecutableLocator.shared.childPATH()
        env["GH_PROMPT_DISABLED"] = "1"
        env.merge(environment) { $1 }
        return try await ProcessRunner.run(executable: path, arguments: arguments, environment: env, timeout: 20)
    }

    private static func firstLine(_ text: String) -> String? {
        text.split(whereSeparator: \.isNewline).first.map(String.init)
    }
}
