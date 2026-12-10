import Foundation

extension GitRepository {
    // MARK: - Remote access

    static let accessCheckTimeout: TimeInterval = 20

    /// Asks the remote for its branches without prompting, to learn whether git can get in. Proves read
    /// access only. `directory` decides which repository settings apply.
    static func checkAccess(url: String, sshCommand: String? = nil, config: [String] = [],
                            directory: URL = FileManager.default.temporaryDirectory,
                            timeout: TimeInterval = accessCheckTimeout) async throws {
        var args = config.flatMap { ["-c", $0] }
        if let sshCommand { args += ["-c", "core.sshCommand=\(sshCommand)"] }
        args += ["ls-remote", "--heads", "--", url.trimmingCharacters(in: .whitespacesAndNewlines)]
        try await GitRunner(workingDirectory: directory).runCancellable(args, timeout: timeout)
    }

    /// Access check inside this repository, trying out a key choice that may not be saved yet.
    func checkAccess(url: String, using choice: SSHKeyChoice) async throws {
        let command: String? = switch choice {
        case .key(let path): SSHKey.command(for: path)
        case .custom(let command): command
        // Override a saved repository key with what would apply without it.
        case .automatic: try await config("core.sshCommand", scope: ["--global", "--includes"]) ?? "ssh"
        }
        try await Self.checkAccess(url: url, sshCommand: command, directory: self.url)
    }

    func sshKeyChoice() async throws -> SSHKeyChoice {
        SSHKeyChoice(localCommand: try await config("core.sshCommand", scope: ["--local"]))
    }

    /// Writes the repository's `core.sshCommand`. It applies to every remote and linked worktree.
    func setSSHKeyChoice(_ choice: SSHKeyChoice) async throws {
        switch choice {
        case .key(let path): try await raw(["config", "--local", "core.sshCommand", SSHKey.command(for: path)])
        case .custom(let command): try await raw(["config", "--local", "core.sshCommand", command])
        // Exit code 5: there was nothing to remove.
        case .automatic: _ = try await raw(["config", "--local", "--unset-all", "core.sshCommand"], allowedExitCodes: [0, 5])
        }
    }

    private func config(_ key: String, scope: [String]) async throws -> String? {
        let value = try await raw(["config"] + scope + ["--get", key], allowedExitCodes: [0, 1])
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return value.isEmpty ? nil : value
    }
}
