import Foundation

struct GitError: LocalizedError, Sendable {
    let command: String
    let status: Int32
    let stderr: String

    /// Raw git output (trimmed), never rewritten.
    var rawMessage: String {
        let msg = stderr.trimmingCharacters(in: .whitespacesAndNewlines)
        return msg.isEmpty ? "git \(command) failed (\(status))" : msg
    }

    enum Failure: Equatable, Sendable {
        case authentication, nonFastForward, staleLease, noUpstream, noRemote, network, localChangesOverwritten, branchInWorktree, other
    }

    /// Classifies well-known failures so the UI can explain them and suggest a next step.
    var failure: Failure {
        let s = stderr.lowercased()
        func has(_ needles: String...) -> Bool { needles.contains { s.contains($0) } }
        if has("authentication failed", "could not read username", "could not read password",
               "permission denied (publickey", "terminal prompts disabled", "invalid username or password",
               "support for password authentication was removed", "returned error: 403", "returned error: 401",
               "permission to ") { return .authentication }
        if has("stale info") { return .staleLease }
        if has("non-fast-forward", "fetch first", "updates were rejected", "[rejected]", "failed to push some refs")
            && !has("pre-receive hook declined", "protected branch") { return .nonFastForward }
        if has("no tracking information", "has no upstream branch", "no upstream configured") { return .noUpstream }
        if has("does not appear to be a git repository", "no such remote", "no configured push destination", "no remote is configured") { return .noRemote }
        if has("could not resolve host", "failed to connect", "connection timed out", "network is unreachable",
               "unable to access") { return .network }
        if has("would be overwritten by checkout", "would be overwritten by merge") { return .localChangesOverwritten }
        if has("is already used by worktree at", "is already checked out at", "used by worktree at", "checked out at '") { return .branchInWorktree }
        return .other
    }

    var errorDescription: String? {
        switch failure {
        case .authentication:
            return "Authentication failed. Check your credentials, SSH key or Git credential helper, then try again."
        case .nonFastForward:
            return "Push rejected: the remote has commits you don't have yet. Pull first (⇧⌘L), then push again."
        case .staleLease:
            return "Force push rejected: the remote branch changed since your last fetch. Fetch and review the new commits first."
        case .noUpstream:
            return "This branch has no upstream. Push it once (⇧⌘P) to publish it and set tracking."
        case .noRemote:
            return "No usable remote is configured for this repository."
        case .network:
            return "Couldn't reach the remote. Check your network connection and the remote URL."
        case .branchInWorktree:
            return "That branch is checked out in another worktree. \(rawMessage)"
        case .localChangesOverwritten, .other:
            return rawMessage
        }
    }
}

/// Runs the system `git` binary. All calls are async and run off the main actor.
struct GitRunner: Sendable {
    let workingDirectory: URL

    static let gitPath: String = {
        for path in ["/usr/bin/git", "/opt/homebrew/bin/git", "/usr/local/bin/git"]
        where FileManager.default.isExecutableFile(atPath: path) { return path }
        return "/usr/bin/git"
    }()

    @discardableResult
    func run(_ args: [String], stdin: String? = nil, environment: [String: String] = [:],
             allowedExitCodes: Set<Int32> = [0]) async throws -> String {
        let data = try await runData(args, stdin: stdin.map { Data($0.utf8) }, environment: environment, allowedExitCodes: allowedExitCodes)
        return String(decoding: data, as: UTF8.self)
    }

    /// `stdin` is raw bytes so patches containing non-UTF-8 content can be piped through unchanged.
    @discardableResult
    func runData(_ args: [String], stdin: Data? = nil, environment: [String: String] = [:],
                 allowedExitCodes: Set<Int32> = [0]) async throws -> Data {
        let cwd = workingDirectory
        return try await withCheckedThrowingContinuation { cont in
            DispatchQueue.global(qos: .userInitiated).async {
                let process = Process()
                process.executableURL = URL(fileURLWithPath: GitRunner.gitPath)
                process.arguments = ["-c", "core.quotepath=off", "-c", "color.ui=false"] + args
                process.currentDirectoryURL = cwd
                var env = ProcessInfo.processInfo.environment
                env["GIT_TERMINAL_PROMPT"] = "0"
                env["GIT_OPTIONAL_LOCKS"] = "0"
                env["LANG"] = "en_US.UTF-8"
                // Never let git block on an editor: there is no terminal to type into.
                env["GIT_EDITOR"] = "true"
                env["GIT_SEQUENCE_EDITOR"] = "true"
                env["PATH"] = "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:" + (env["PATH"] ?? "")
                for (k, v) in environment { env[k] = v }
                process.environment = env

                let out = Pipe(), err = Pipe()
                process.standardOutput = out
                process.standardError = err
                let inPipe: Pipe? = stdin != nil ? Pipe() : nil
                if let inPipe { process.standardInput = inPipe } else { process.standardInput = FileHandle.nullDevice }

                // Launch before starting the readers: after a failed launch (a missing working directory, such as a
                // removed worktree) nothing closes the pipes, and two blocked readers would leak per attempt until
                // the dispatch pool ran out and every git call hung.
                do {
                    try process.run()
                } catch {
                    cont.resume(throwing: GitError(command: args.joined(separator: " "), status: -1, stderr: error.localizedDescription))
                    return
                }

                // Read pipes concurrently to avoid deadlocks on large output.
                var outData = Data(), errData = Data()
                let group = DispatchGroup()
                group.enter()
                DispatchQueue.global().async { outData = out.fileHandleForReading.readDataToEndOfFile(); group.leave() }
                group.enter()
                DispatchQueue.global().async { errData = err.fileHandleForReading.readDataToEndOfFile(); group.leave() }
                if let inPipe, let stdin {
                    try? inPipe.fileHandleForWriting.write(contentsOf: stdin)
                    try? inPipe.fileHandleForWriting.close()
                }
                process.waitUntilExit()
                group.wait()
                if allowedExitCodes.contains(process.terminationStatus) {
                    cont.resume(returning: outData)
                } else {
                    // Some failures (nothing to commit, merge conflicts) are reported on stdout only.
                    let detail = errData.isEmpty ? outData : errData
                    cont.resume(throwing: GitError(command: args.joined(separator: " "),
                                                   status: process.terminationStatus,
                                                   stderr: String(decoding: detail, as: UTF8.self)))
                }
            }
        }
    }
}
