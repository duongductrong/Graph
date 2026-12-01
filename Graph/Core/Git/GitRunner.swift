import Foundation

struct GitError: LocalizedError, Sendable {
    let command: String
    let status: Int32
    let stderr: String

    var errorDescription: String? {
        let msg = stderr.trimmingCharacters(in: .whitespacesAndNewlines)
        return msg.isEmpty ? "git \(command) failed (\(status))" : msg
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
    func run(_ args: [String], stdin: String? = nil, allowedExitCodes: Set<Int32> = [0]) async throws -> String {
        let data = try await runData(args, stdin: stdin, allowedExitCodes: allowedExitCodes)
        return String(decoding: data, as: UTF8.self)
    }

    func runData(_ args: [String], stdin: String? = nil, allowedExitCodes: Set<Int32> = [0]) async throws -> Data {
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
                env["PATH"] = "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:" + (env["PATH"] ?? "")
                process.environment = env

                let out = Pipe(), err = Pipe()
                process.standardOutput = out
                process.standardError = err
                let inPipe: Pipe? = stdin != nil ? Pipe() : nil
                if let inPipe { process.standardInput = inPipe } else { process.standardInput = FileHandle.nullDevice }

                // Read pipes concurrently to avoid deadlocks on large output.
                var outData = Data(), errData = Data()
                let group = DispatchGroup()
                group.enter()
                DispatchQueue.global().async { outData = out.fileHandleForReading.readDataToEndOfFile(); group.leave() }
                group.enter()
                DispatchQueue.global().async { errData = err.fileHandleForReading.readDataToEndOfFile(); group.leave() }

                do {
                    try process.run()
                } catch {
                    cont.resume(throwing: GitError(command: args.joined(separator: " "), status: -1, stderr: error.localizedDescription))
                    return
                }
                if let inPipe, let stdin {
                    inPipe.fileHandleForWriting.write(Data(stdin.utf8))
                    try? inPipe.fileHandleForWriting.close()
                }
                process.waitUntilExit()
                group.wait()
                if allowedExitCodes.contains(process.terminationStatus) {
                    cont.resume(returning: outData)
                } else {
                    cont.resume(throwing: GitError(command: args.joined(separator: " "),
                                                   status: process.terminationStatus,
                                                   stderr: String(decoding: errData, as: UTF8.self)))
                }
            }
        }
    }
}
