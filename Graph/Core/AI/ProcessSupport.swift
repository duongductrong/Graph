import Darwin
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

final class DataBox: @unchecked Sendable {
    private let lock = NSLock()
    private var storage = Data()
    var data: Data { lock.lock(); defer { lock.unlock() }; return storage }
    func append(_ chunk: Data) { lock.lock(); storage.append(chunk); lock.unlock() }
}

extension DispatchGroup {
    /// Runs blocking work on its own thread, tracked by this group. For work that a blocked dispatch-pool thread
    /// waits on: queued on the pool, it might never get a thread to run on.
    func spawnThread(_ work: @escaping () -> Void) {
        enter()
        Thread.detachNewThread {
            autoreleasepool {
                work()
            }
            self.leave()
        }
    }
}

/// Incremental UTF-8 decoder that holds back trailing incomplete multi-byte code point prefixes across pipe chunks.
struct UTF8StreamDecoder: Sendable {
    private var pending = Data()

    mutating func decode(_ chunk: Data) -> String {
        guard !chunk.isEmpty else { return "" }
        pending.append(chunk)
        let splitIndex = Self.completePrefixLength(in: pending)
        guard splitIndex > 0 else { return "" }
        let ready = pending.prefix(splitIndex)
        let text = String(decoding: ready, as: UTF8.self)
        pending.removeSubrange(0..<splitIndex)
        return text
    }

    mutating func finish() -> String {
        guard !pending.isEmpty else { return "" }
        defer { pending.removeAll() }
        return String(decoding: pending, as: UTF8.self)
    }

    private static func completePrefixLength(in data: Data) -> Int {
        let count = data.count
        guard count > 0 else { return 0 }
        var contCount = 0
        var idx = count - 1
        while contCount < 3, idx >= 0, (data[idx] & 0xC0) == 0x80 {
            contCount += 1
            idx -= 1
        }
        guard idx >= 0 else { return count }
        let lead = data[idx]
        let expectedLen: Int
        switch lead {
        case 0xC2...0xDF: expectedLen = 2
        case 0xE0...0xEF: expectedLen = 3
        case 0xF0...0xF4: expectedLen = 4
        default: expectedLen = 1
        }
        let available = 1 + contCount
        if expectedLen > available {
            return idx
        }
        return count
    }
}

/// Cancellation / timeout coordination for one child process.
final class ProcessControl: @unchecked Sendable {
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

    func detach() { lock.lock(); process = nil; lock.unlock() }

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
        let rootPID = p.processIdentifier
        // Collected first: once the parent exits, its children are re-parented and can't be found. A surviving
        // child (git's ssh) would keep the pipes open.
        let children = Self.descendants(of: rootPID)
        let tracked: [(pid: pid_t, start: (UInt64, UInt64)?)] = ([rootPID] + children).map {
            ($0, Self.startTimestamp(of: $0))
        }
        p.terminate()
        for pid in children { kill(pid, SIGTERM) }
        // Escalate if the CLI or any reparented descendant ignores SIGTERM, verifying start timestamps against PID reuse.
        DispatchQueue.global().asyncAfter(deadline: .now() + 3) {
            let liveChildren = p.isRunning ? Self.descendants(of: rootPID) : []
            for entry in tracked {
                if let expected = entry.start,
                   let current = Self.startTimestamp(of: entry.pid),
                   current.0 == expected.0 && current.1 == expected.1 {
                    kill(entry.pid, SIGKILL)
                } else if entry.pid == rootPID, p.isRunning {
                    kill(entry.pid, SIGKILL)
                }
            }
            for pid in liveChildren {
                kill(pid, SIGKILL)
            }
        }
    }

    static func descendants(of pid: pid_t) -> [pid_t] {
        let children = directChildren(of: pid)
        guard !children.isEmpty else { return [] }
        return children + children.flatMap { descendants(of: $0) }
    }

    private static func directChildren(of pid: pid_t) -> [pid_t] {
        var capacity = 256
        while capacity <= 65_536 {
            var buffer = [pid_t](repeating: 0, count: capacity)
            let count = proc_listchildpids(pid, &buffer, Int32(buffer.count * MemoryLayout<pid_t>.size))
            guard count > 0 else { return [] }
            let n = min(Int(count), buffer.count)
            if Int(count) < capacity || capacity == 65_536 {
                return buffer.prefix(n).filter { $0 > 0 }
            }
            capacity *= 2
        }
        return []
    }

    private static func startTimestamp(of pid: pid_t) -> (UInt64, UInt64)? {
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size else { return nil }
        return (info.pbi_start_tvsec, info.pbi_start_tvusec)
    }
}

enum ProcessRunner {
    private static let ignoreSIGPIPE: Void = { signal(SIGPIPE, SIG_IGN) }()

    static func ensureSIGPIPEIgnored() {
        _ = ignoreSIGPIPE
    }

    /// Runs a child process off the main actor. Cancelling the calling task terminates the process
    /// and throws `CancellationError`; exceeding `timeout` terminates it and throws `ProcessRunError.timedOut`.
    /// `onErrorOutput` and `onOutput` receive stderr and stdout as they arrive (progress), on background threads.
    static func run(executable: String,
                    arguments: [String],
                    environment: [String: String],
                    directory: URL? = nil,
                    stdin: String? = nil,
                    timeout: TimeInterval?,
                    isTimeoutPaused: (@Sendable () -> Bool)? = nil,
                    onErrorOutput: (@Sendable (String) -> Void)? = nil,
                    onOutput: (@Sendable (String) -> Void)? = nil) async throws -> ProcessOutput {
        ensureSIGPIPEIgnored()
        try Task.checkCancellation()
        let control = ProcessControl()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (cont: CheckedContinuation<ProcessOutput, Error>) in
                DispatchQueue.global(qos: .userInitiated).async {
                    // The pipes are autoreleased, and a busy pool thread may not drain its own pool for a long time:
                    // without this every finished run keeps its descriptors open, until the app has none left.
                    autoreleasepool {
                        if control.isCancelled { cont.resume(throwing: CancellationError()); return }

                        let process = Process()
                        process.executableURL = URL(fileURLWithPath: executable)
                        process.arguments = arguments
                        process.currentDirectoryURL = directory
                        process.environment = environment
                        let out = Pipe(), err = Pipe()
                        let inPipe: Pipe? = stdin != nil ? Pipe() : nil
                        process.standardOutput = out
                        process.standardError = err
                        if let inPipe { process.standardInput = inPipe } else { process.standardInput = FileHandle.nullDevice }
                        control.attach(process)

                        do { try process.run() } catch {
                            cont.resume(throwing: ProcessRunError.launchFailed(error.localizedDescription))
                            return
                        }
                        control.didLaunch()

                        let timer = DispatchSource.makeTimerSource(queue: .global())
                        if let timeout {
                            timer.schedule(deadline: .now() + timeout)
                            timer.setEventHandler { [weak timer] in
                                if isTimeoutPaused?() == true { timer?.schedule(deadline: .now() + timeout) }
                                else { control.timeout() }
                            }
                        }
                        timer.activate()

                        // Drain both pipes concurrently so large output cannot deadlock the child.
                        let outBox = DataBox(), errBox = DataBox()
                        let group = DispatchGroup()
                        // Not on the dispatch pool: this block holds one of its threads while it waits for them.
                        group.spawnThread {
                            if let onOutput {
                                var decoder = UTF8StreamDecoder()
                                while true {
                                    let chunk = out.fileHandleForReading.availableData
                                    if chunk.isEmpty { break }
                                    outBox.append(chunk)
                                    let text = decoder.decode(chunk)
                                    if !text.isEmpty { onOutput(text) }
                                }
                                let tail = decoder.finish()
                                if !tail.isEmpty { onOutput(tail) }
                            } else {
                                outBox.append(out.fileHandleForReading.readDataToEndOfFile())
                            }
                        }
                        group.spawnThread {
                            var decoder = UTF8StreamDecoder()
                            while true {
                                let chunk = err.fileHandleForReading.availableData
                                if chunk.isEmpty { break }
                                errBox.append(chunk)
                                if let onErrorOutput {
                                    let text = decoder.decode(chunk)
                                    if !text.isEmpty { onErrorOutput(text) }
                                }
                            }
                            if let onErrorOutput {
                                let tail = decoder.finish()
                                if !tail.isEmpty { onErrorOutput(tail) }
                            }
                        }
                        if let inPipe, let stdin {
                            Thread.detachNewThread {
                                // EPIPE (child exited early) is ignored: SIGPIPE is disabled above.
                                try? inPipe.fileHandleForWriting.write(contentsOf: Data(stdin.utf8))
                                try? inPipe.fileHandleForWriting.close()
                            }
                        }

                        process.waitUntilExit()
                        timer.cancel()
                        // A stopped process may leave a straggler holding a pipe; don't make the caller wait for it.
                        if control.outcome == .normal { group.wait() } else { _ = group.wait(timeout: .now() + 2) }
                        let termStatus = process.terminationStatus
                        control.detach()
                        try? out.fileHandleForReading.close()
                        try? err.fileHandleForReading.close()

                        switch control.outcome {
                        case .cancelled: cont.resume(throwing: CancellationError())
                        case .timedOut: cont.resume(throwing: ProcessRunError.timedOut(timeout ?? 0))
                        case .normal:
                            cont.resume(returning: ProcessOutput(status: termStatus,
                                                                 stdout: String(decoding: outBox.data, as: UTF8.self),
                                                                 stderr: String(decoding: errBox.data, as: UTF8.self)))
                        }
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
        return parseProbeOutput(out.stdout) { fm.isExecutableFile(atPath: $0) }
    }

    static func parseProbeOutput(
        _ stdout: String,
        isExecutable: (String) -> Bool = { FileManager.default.isExecutableFile(atPath: $0) }
    ) -> ShellEnvironment {
        var env = ShellEnvironment()
        // Profiles may print noise around our markers, so only look at marker lines.
        for line in stdout.components(separatedBy: .newlines) {
            if let r = line.range(of: "GRAPH_PATH=") {
                env.pathEntries = line[r.upperBound...].split(separator: ":").map(String.init)
            } else if let r = line.range(of: "GRAPH_BIN:") {
                let pair = line[r.upperBound...]
                guard let eq = pair.firstIndex(of: "=") else { continue }
                let name = String(pair[..<eq]), path = String(pair[pair.index(after: eq)...])
                if path.hasPrefix("/"), isExecutable(path) { env.executables[name] = path }
            }
        }
        return env
    }
}
