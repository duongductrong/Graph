import Foundation

struct SSHAgentKey: Identifiable, Equatable, Sendable {
    var id: String { fingerprint }
    let fingerprint: String
    let comment: String
    let type: String

    /// `256 SHA256:… comment words (ED25519)`
    init?(line: String) {
        let fields = line.split(separator: " ")
        guard fields.count >= 3, Int(fields[0]) != nil, fields[1].contains(":"),
              let last = fields.last, last.hasPrefix("("), last.hasSuffix(")") else { return nil }
        fingerprint = String(fields[1])
        comment = fields.dropFirst(2).dropLast().joined(separator: " ")
        type = String(last.dropFirst().dropLast())
    }
}

/// The keys the ssh agent holds, as `ssh-add` reports them.
enum SSHAgent {
    enum State: Equatable, Sendable {
        case unreachable
        case keys([SSHAgentKey])
    }

    static func state(environment: [String: String] = [:]) async throws -> State {
        var env = ProcessInfo.processInfo.environment
        env.merge(environment) { $1 }
        let output = try await ProcessRunner.run(executable: "/usr/bin/ssh-add", arguments: ["-l"],
                                                 environment: env, timeout: 10)
        // 1: the agent answered and holds nothing. 2: there is no agent to ask.
        switch output.status {
        case 0: return .keys(output.stdout.components(separatedBy: "\n").compactMap(SSHAgentKey.init(line:)))
        case 1: return .keys([])
        default: return .unreachable
        }
    }

    /// The fingerprint of a key, from its public half only, so nothing asks for a passphrase.
    static func fingerprint(of key: SSHKey) async throws -> String? {
        let publicKey = key.path + ".pub"
        guard FileManager.default.fileExists(atPath: publicKey) else { return nil }
        let output = try await ProcessRunner.run(executable: "/usr/bin/ssh-keygen", arguments: ["-l", "-f", publicKey],
                                                 environment: ProcessInfo.processInfo.environment, timeout: 10)
        let fields = output.stdout.split(separator: " ")
        return output.status == 0 && fields.count > 1 ? String(fields[1]) : nil
    }
}
