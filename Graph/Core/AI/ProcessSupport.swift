import Foundation

// MARK: - Process runner

struct ProcessOutput: Sendable {
    let status: Int32
    let stdout: String
    let stderr: String
}

enum ProcessRunError: LocalizedError, Sendable {
    case launchFailed(String)
    case timedOut(TimeInterval)

    var errorDescription: String? {
        switch self {
        case .launchFailed(let why): return "Couldn't launch the command: \(why)"
        case .timedOut(let s): return "The command did not finish within \(Int(s)) seconds and was stopped."
        }
    }
}

private final class DataBox: @unchecked Sendable {
    var data = Data()
}

/// Cancellation / timeout coordination for one child process.
private final class ProcessControl: @unchecked Sendable {
    enum Outcome { case normal, cancelled, timedOut }

    private let lock = NSLock()
    private var process: Process?
    private var launched = false
    private var cancelled = false
    private var timedOut = false

    var outcome: Outcome {
        lock.lock(); defer { lock.unlock() }
        if cancelled { return .cancelled }
        if timedOut { return .timedOut }
        return .normal
    }

    var isCancelled: Bool { lock.lock(); defer { lock.unlock() }; return cancelled }

    func attach(_ p: Process) { lock.lock(); process = p; lock.unlock() }

    /// Called right after `run()` succeeded; honours a cancel/timeout that raced the launch.
    func didLaunch() {
        lock.lock(); launched = true; let stop = cancelled || timedOut; lock.unlock()
        if stop { terminate() }
    }

    func cancel() {
        lock.lock(); cancelled = true; let go = launched; lock.unlock()
        if go { terminate() }
    }

    func timeout() {
        lock.lock(); timedOut = true; let go = launched; lock.unlock()
        if go { terminate() }
    }

    private func terminate() {
        lock.lock(); let p = process; lock.unlock()
        guard let p, p.isRunning else { return }
        p.terminate()
        // Escalate if the CLI ignores SIGTERM.
        DispatchQueue.global().asyncAfter(deadline: .now() + 3) {
            if p.isRunning { kill(p.processIdentifier, SIGKILL) }
        }
    }
}

enum ProcessRunner {
    private static let ignoreSIGPIPE: Void = { signal(SIGPIPE, SIG_IGN) }()

    /// Runs a child process off the main actor. Cancelling the calling task terminates the process
    /// and throws `CancellationError`; exceeding `timeout` terminates it and throws `ProcessRunError.timedOut`.
    static func run(executable: String,
                    arguments: [String],
                    environment: [String: String],
                    directory: URL? = nil,
                    stdin: String? = nil,
                    timeout: TimeInterval) async throws -> ProcessOutput {
        _ = ignoreSIGPIPE
        try Task.checkCancellation()
        let control = ProcessControl()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (cont: CheckedContinuation<ProcessOutput, Error>) in
                DispatchQueue.global(qos: .userInitiated).async {
                    if control.isCancelled { cont.resume(throwing: CancellationError()); return }

                    let process = Process()
                    process.executableURL = URL(fileURLWithPath: executable)
                    process.arguments = arguments
                    process.currentDirectoryURL = directory
                    process.environment = environment
                    let out = Pipe(), err = Pipe(), inPipe = Pipe()
                    process.standardOutput = out
                    process.standardError = err
                    process.standardInput = stdin != nil ? inPipe : FileHandle.nullDevice
                    control.attach(process)

                    do { try process.run() } catch {
                        cont.resume(throwing: ProcessRunError.launchFailed(error.localizedDescription))
                        return
                    }
                    control.didLaunch()

                    let timer = DispatchWorkItem { control.timeout() }
                    DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: timer)

                    // Drain both pipes concurrently so large output cannot deadlock the child.
                    let outBox = DataBox(), errBox = DataBox()
                    let group = DispatchGroup()
                    group.enter()
                    DispatchQueue.global().async { outBox.data = out.fileHandleForReading.readDataToEndOfFile(); group.leave() }
                    group.enter()
                    DispatchQueue.global().async { errBox.data = err.fileHandleForReading.readDataToEndOfFile(); group.leave() }
                    if let stdin {
                        DispatchQueue.global().async {
                            // EPIPE (child exited early) is ignored: SIGPIPE is disabled above.
                            try? inPipe.fileHandleForWriting.write(contentsOf: Data(stdin.utf8))
                            try? inPipe.fileHandleForWriting.close()
                        }
                    }

                    process.waitUntilExit()
                    group.wait()
                    timer.cancel()

                    switch control.outcome {
                    case .cancelled: cont.resume(throwing: CancellationError())
                    case .timedOut: cont.resume(throwing: ProcessRunError.timedOut(timeout))
                    case .normal:
                        cont.resume(returning: ProcessOutput(status: process.terminationStatus,
                                                             stdout: String(decoding: outBox.data, as: UTF8.self),
                                                             stderr: String(decoding: errBox.data, as: UTF8.self)))
                    }
                }
            }
        } onCancel: {
            control.cancel()
        }
    }
}

// MARK: - Executable lookup

/// What the user's login shell knows about: its PATH and where the agent CLIs live.
struct ShellEnvironment: Sendable {
    var pathEntries: [String] = []
    var executables: [String: String] = [:]
}

/// GUI apps don't inherit the interactive shell's PATH, so ask the login shell once and cache the answer.
actor ExecutableLocator {
    static let shared = ExecutableLocator()
    static let knownNames = ["opencode", "claude", "codex", "gemini"]

    private var probe: Task<ShellEnvironment, Never>?

    func shellEnvironment() async -> ShellEnvironment {
        if let probe { return await probe.value }
        let task = Task.detached(priority: .userInitiated) { await Self.probeLoginShell() }
        probe = task
        return await task.value
    }

    /// Forgets the cache and probes again (the "Re-detect" button).
    func refresh() async {
        probe = nil
        _ = await shellEnvironment()
    }

    /// Absolute path of `name`, or nil when it isn't installed anywhere we know about.
    func resolve(_ name: String) async -> String? {
        let fm = FileManager.default
        if name.contains("/") { return fm.isExecutableFile(atPath: name) ? name : nil }
        let env = await shellEnvironment()
        if let p = env.executables[name] { return p }
        var dirs = env.pathEntries
        dirs.append(contentsOf: Self.fallbackDirectories())
        return dirs.map { ($0 as NSString).appendingPathComponent(name) }.first { fm.isExecutableFile(atPath: $0) }
    }

    /// PATH for child processes: login-shell PATH, well-known tool dirs, then whatever we inherited.
    func childPATH() async -> String {
        let env = await shellEnvironment()
        let inherited = (ProcessInfo.processInfo.environment["PATH"] ?? "").split(separator: ":").map(String.init)
        var seen = Set<String>(), result: [String] = []
        for d in env.pathEntries + Self.fallbackDirectories() + inherited + ["/usr/bin", "/bin", "/usr/sbin", "/sbin"]
        where !d.isEmpty && seen.insert(d).inserted { result.append(d) }
        return result.joined(separator: ":")
    }

    static func fallbackDirectories() -> [String] {
        let home = NSHomeDirectory()
        var dirs = ["\(home)/.opencode/bin", "\(home)/.local/bin", "\(home)/.claude/local", "\(home)/.bun/bin",
                    "/opt/homebrew/bin", "/usr/local/bin"]
        let nvm = "\(home)/.nvm/versions/node"
        if let versions = try? FileManager.default.contentsOfDirectory(atPath: nvm) {
            dirs.append(contentsOf: versions.sorted { $0.compare($1, options: .numeric) == .orderedDescending }
                .map { "\(nvm)/\($0)/bin" })
        }
        return dirs
    }

    private static func probeLoginShell() async -> ShellEnvironment {
        let fm = FileManager.default
        let shell = ProcessInfo.processInfo.environment["SHELL"].flatMap { fm.isExecutableFile(atPath: $0) ? $0 : nil } ?? "/bin/zsh"
        let names = knownNames.joined(separator: " ")
        let script: String
        if (shell as NSString).lastPathComponent == "fish" {
            script = "printf 'GRAPH_PATH=%s\\n' (string join : $PATH); for c in \(names); printf 'GRAPH_BIN:%s=%s\\n' $c (command -v $c 2>/dev/null); end"
        } else {
            script = "printf 'GRAPH_PATH=%s\\n' \"$PATH\"; for c in \(names); do printf 'GRAPH_BIN:%s=%s\\n' \"$c\" \"$(command -v $c 2>/dev/null)\"; done"
        }
        guard let out = try? await ProcessRunner.run(executable: shell, arguments: ["-lic", script],
                                                    environment: ProcessInfo.processInfo.environment,
                                                    timeout: 10) else { return ShellEnvironment() }
        var env = ShellEnvironment()
        // Profiles may print noise around our markers, so only look at marker lines.
        for line in out.stdout.components(separatedBy: .newlines) {
            if let r = line.range(of: "GRAPH_PATH=") {
                env.pathEntries = line[r.upperBound...].split(separator: ":").map(String.init)
            } else if let r = line.range(of: "GRAPH_BIN:") {
                let pair = line[r.upperBound...]
                guard let eq = pair.firstIndex(of: "=") else { continue }
                let name = String(pair[..<eq]), path = String(pair[pair.index(after: eq)...])
                if path.hasPrefix("/"), fm.isExecutableFile(atPath: path) { env.executables[name] = path }
            }
        }
        return env
    }
}
