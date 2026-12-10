import Foundation

/// One progress line of `git clone / fetch / pull / push --progress`, such as
/// `Writing objects:  45% (9/20), 5.73 MiB | 17.09 MiB/s`.
struct TransferProgress: Equatable, Sendable {
    var phase: String
    /// 0...1, or nil for count-only lines (`Enumerating objects: 32`).
    var fraction: Double?
    var current: Int? = nil
    var total: Int? = nil
    var throughput: String? = nil
    /// Set by the caller for multi-remote fetches (`Fetching <remote>`).
    var remote: String? = nil

    /// Phase and percent, with the remote's prefix (`remote: `) dropped.
    private static let percentPattern = try! NSRegularExpression(
        pattern: #"^(?:remote: )?([A-Z][A-Za-z ]+):\s+(\d{1,3})%(?:\s*\((\d+)/(\d+)\))?"#)
    private static let countPattern = try! NSRegularExpression(
        pattern: #"^(?:remote: )?([A-Z][A-Za-z ]+):\s+(\d+)(?:,|\s*$)"#)
    private static let throughputPattern = try! NSRegularExpression(
        pattern: #"\|\s*([\d.]+\s*[KMGT]?i?B/s)"#)

    /// Parses one line (no `\r` / `\n` inside). Nil for anything that isn't progress.
    static func parse(line raw: String) -> TransferProgress? {
        let line = raw.trimmingCharacters(in: .whitespaces)
        let range = NSRange(line.startIndex..., in: line)
        func group(_ m: NSTextCheckingResult, _ i: Int) -> String? {
            Range(m.range(at: i), in: line).map { String(line[$0]) }
        }
        if let m = percentPattern.firstMatch(in: line, range: range),
           let phase = group(m, 1), let percent = group(m, 2).flatMap(Double.init) {
            var p = TransferProgress(phase: phase, fraction: min(percent / 100, 1))
            p.current = group(m, 3).flatMap { Int($0) }
            p.total = group(m, 4).flatMap { Int($0) }
            if let t = throughputPattern.firstMatch(in: line, range: range) { p.throughput = group(t, 1) }
            return p
        }
        if let m = countPattern.firstMatch(in: line, range: range),
           let phase = group(m, 1), phase.hasSuffix("objects"), let count = group(m, 2).flatMap({ Int($0) }) {
            return TransferProgress(phase: phase, fraction: nil, current: count)
        }
        return nil
    }

    /// The last progress line in a chunk of output (git redraws a line with carriage returns).
    static func latest(in chunk: String) -> TransferProgress? {
        for line in chunk.split(whereSeparator: { $0 == "\r" || $0 == "\n" || $0 == "\r\n" }).reversed() {
            if let p = parse(line: String(line)) { return p }
        }
        return nil
    }

    /// Output without progress lines, so an error shows only what went wrong.
    static func removing(from stderr: String) -> String {
        // `\r` counts as a line break: git redraws progress with it.
        stderr.split(whereSeparator: { $0 == "\r" || $0 == "\n" || $0 == "\r\n" })
            .filter { parse(line: String($0)) == nil }
            .joined(separator: "\n")
    }

    /// The phase git prints when the line is final (`…, done.`).
    static func isFinal(_ line: String) -> Bool { line.hasSuffix("done.") || line.hasSuffix("done") }
}

/// Clone and submodule-add progress (phase + percent). Kept as its own name for the clone sheets.
struct CloneProgress: Equatable, Sendable {
    let phase: String
    let fraction: Double

    static func latest(in chunk: String) -> CloneProgress? {
        for line in chunk.split(whereSeparator: { $0 == "\r" || $0 == "\n" || $0 == "\r\n" }).reversed() {
            if let p = TransferProgress.parse(line: String(line)), let fraction = p.fraction {
                return CloneProgress(phase: p.phase, fraction: fraction)
            }
        }
        return nil
    }

    static func removing(from stderr: String) -> String { TransferProgress.removing(from: stderr) }
}

/// Joins chunks read from a pipe into whole lines. `\r` and `\n` both end a line, and either can arrive split
/// from the text before it.
struct LineAssembler: Sendable {
    private var partial = ""

    mutating func feed(_ chunk: String) -> [String] {
        var lines: [String] = []
        for ch in chunk {
            if ch == "\r" || ch == "\n" || ch == "\r\n" {
                if !partial.isEmpty { lines.append(partial) }
                partial = ""
            } else {
                partial.append(ch)
            }
        }
        return lines
    }

    /// Whatever is left after the last line break.
    mutating func flush() -> String? {
        defer { partial = "" }
        return partial.isEmpty ? nil : partial
    }
}

/// What a remote operation reports while it runs. Every string is already redacted.
enum RemoteOpEvent: Equatable, Sendable {
    case progress(TransferProgress)
    /// A whole output line worth keeping in the log: messages, hook output, and the final line of each phase.
    case log(String)
    /// `fetch --all` moved on to another remote.
    case remote(String)
}

typealias RemoteOpHandler = @Sendable (RemoteOpEvent) -> Void

/// Turns a running git's stdout and stderr chunks into `RemoteOpEvent`s. Both pipes are read on their own
/// threads, so state is behind a lock.
final class RemoteOutputParser: @unchecked Sendable {
    private let lock = NSLock()
    private var err = LineAssembler()
    private var out = LineAssembler()
    private var remote: String?
    private let handler: RemoteOpHandler

    init(handler: @escaping RemoteOpHandler) { self.handler = handler }

    func stderr(_ chunk: String) { lock.withLock { for line in err.feed(chunk) { handle(line) } } }
    func stdout(_ chunk: String) { lock.withLock { for line in out.feed(chunk) { handle(line) } } }

    /// Emits what is left after the process exits.
    func finish() {
        lock.withLock {
            if let line = err.flush() { handle(line) }
            if let line = out.flush() { handle(line) }
        }
    }

    private func handle(_ rawLine: String) {
        let line = RemoteURL.redactingCredentials(in: rawLine).trimmingCharacters(in: .whitespaces)
        guard !line.isEmpty else { return }
        if let name = Self.fetchingRemote(line) {
            remote = name
            handler(.remote(name))
            handler(.log(line))
            return
        }
        if var progress = TransferProgress.parse(line: line) {
            progress.remote = remote
            handler(.progress(progress))
            if TransferProgress.isFinal(line) { handler(.log(line)) }
            return
        }
        handler(.log(line))
    }

    /// `Fetching origin` (printed on stdout by `fetch --all`).
    static func fetchingRemote(_ line: String) -> String? {
        guard line.hasPrefix("Fetching ") else { return nil }
        let name = line.dropFirst("Fetching ".count)
        guard !name.isEmpty, !name.contains(" ") else { return nil }
        return String(name)
    }
}
