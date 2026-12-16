import Foundation

extension WorkingTreeStatus {
    func commitAuthorRef(amending: Bool, head: String?) -> String? {
        if amending { return head ?? "HEAD" }
        return operation == .cherryPick ? "CHERRY_PICK_HEAD" : nil
    }
}

/// Git's identity for the pending commit. Amend can preserve a different author.
struct CommitIdentity: Equatable, Sendable {
    let author: String
    let committer: String
}

struct CommitIdentitySettings: Sendable {
    enum Field: String, CaseIterable, Sendable {
        case name = "user.name"
        case email = "user.email"

        var title: String { self == .name ? "Name" : "Email" }
    }

    struct Setting: Sendable {
        let value: String
        let scope: String
        let origin: String
    }

    struct Configuration: Sendable {
        /// Entries physically present in the file Git would write at the selected scope.
        let direct: [Field: String]
        /// The winning value for each identity key, including conditional includes and worktree config.
        let effective: [String: Setting]
        let environmentKeys: [String]
    }

    /// A nil repository selects the global configuration, even without an open workspace.
    let repository: URL?
    var environment: [String: String] = [:]
    private var git: GitRunner { GitRunner(workingDirectory: repository ?? URL(fileURLWithPath: "/")) }
    private var scope: String { repository == nil ? "--global" : "--local" }

    func configuration() async throws -> Configuration {
        async let direct = readSettings(scopeArguments: [scope, "--no-includes"])
        async let effective = readSettings(scopeArguments: ["--includes"])
        let env = ProcessInfo.processInfo.environment.merging(environment) { _, override in override }
        let identityKeys = ["GIT_AUTHOR_NAME", "GIT_AUTHOR_EMAIL", "GIT_COMMITTER_NAME", "GIT_COMMITTER_EMAIL", "EMAIL"]
        let entries = try await direct
        var editable: [Field: String] = [:]
        for field in Field.allCases { editable[field] = entries[field.rawValue]?.value }
        return try await Configuration(direct: editable, effective: effective,
                                       environmentKeys: identityKeys.filter { env[$0] != nil })
    }

    private func readSettings(scopeArguments: [String]) async throws -> [String: Setting] {
        let args = ["config"] + scopeArguments + ["--null", "--show-scope", "--show-origin", "--get-regexp",
                                                  #"^(user|author|committer)\.(name|email)$"#]
        let output = try await git.run(args, environment: environment, allowedExitCodes: [0, 1])
        // Each record contains scope NUL origin NUL key LF value NUL. Values can contain tabs or newlines.
        let parts = output.split(separator: "\0")
        var settings: [String: Setting] = [:]
        for index in stride(from: 0, to: parts.count, by: 3) where index + 2 < parts.count {
            let entry = parts[index + 2].split(separator: "\n", maxSplits: 1, omittingEmptySubsequences: false)
            let value = entry.count == 2 ? String(entry[1]) : ""
            settings[String(entry[0])] = Setting(value: value, scope: String(parts[index]), origin: String(parts[index + 1]))
        }
        return settings
    }

    func set(_ field: Field, to value: String?) async throws {
        if let value {
            try await git.run(["config", scope, "--replace-all", field.rawValue, value], environment: environment)
        } else {
            // Exit 5 means there was no direct entry left to remove.
            try await git.run(["config", scope, "--unset-all", field.rawValue], environment: environment, allowedExitCodes: [0, 5])
        }
    }

    func resolved(authorFrom ref: String? = nil) async throws -> CommitIdentity {
        async let committer = identityVariable("GIT_COMMITTER_IDENT")
        let author: String
        if let ref {
            author = try await git.run(["show", "--no-patch", "--no-show-signature", "--format=format:%an <%ae>", ref, "--"],
                                       environment: environment)
        } else {
            author = try await identityVariable("GIT_AUTHOR_IDENT")
        }
        return try await CommitIdentity(author: author, committer: committer)
    }

    private func identityVariable(_ variable: String) async throws -> String {
        let output = try await git.run(["var", variable], environment: environment)
        // git var appends the timestamp and timezone after the address.
        guard let end = output.lastIndex(of: ">") else {
            throw GitError(command: "var \(variable)", status: 1, stderr: "Git returned an unreadable commit identity.")
        }
        return String(output[...end])
    }
}
