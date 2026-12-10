import Foundation
import Observation

/// A fetch, pull or push the user started: its latest progress, its log, and the handle to stop it.
@MainActor
@Observable
final class RemoteOperation {
    let action: RepositoryStore.ToolbarAction
    let label: String
    let startedAt = Date()

    private(set) var progress: TransferProgress?
    /// The remote being fetched, for `fetch --all`.
    private(set) var remote: String?
    /// The last message that isn't progress, e.g. a pre-push hook's output.
    private(set) var statusLine: String?
    /// False once a pull has its objects and is merging or rebasing: stopping it then would leave a half-applied
    /// state.
    private(set) var canCancel = true
    /// Set by Cancel, so a stop is told apart from a dismissed sign-in (both end in `CancellationError`).
    private(set) var cancelledByUser = false

    @ObservationIgnored private var stop: (() -> Void)?
    /// A pull's `FETCH_HEAD`. git rewrites it when the fetch half is done, even when it fetched nothing and printed
    /// nothing (objects an auto-fetch already brought in), so it is the one sure sign that merging may have begun.
    @ObservationIgnored var fetchHead: URL?
    @ObservationIgnored let buffer: RemoteOperationBuffer

    init(action: RepositoryStore.ToolbarAction, label: String) {
        self.action = action
        self.label = label
        buffer = RemoteOperationBuffer(watchesPullTransfer: action == .pull)
        buffer.owner = self
    }

    var title: String {
        switch action {
        case .fetch: "Fetch"
        case .pull: "Pull"
        case .push: "Push"
        default: label
        }
    }

    /// For the event handler passed to git. Runs on any thread.
    nonisolated var handler: RemoteOpHandler {
        let buffer = buffer
        return { buffer.receive($0) }
    }

    /// How to stop the running git.
    func attach(cancel: @escaping () -> Void) { stop = cancel }

    func cancel() {
        // The buffer sees the end of the transfer before the next UI update does.
        guard canCancel, !cancelledByUser else { return }
        if buffer.hasLeftTransfer || fetchHalfFinished {
            canCancel = false
            return
        }
        cancelledByUser = true
        buffer.append(line: "Cancelled by user.")
        stop?()
    }

    /// Applies what arrived since the last update.
    fileprivate func apply(_ events: [RemoteOpEvent]) {
        for event in events {
            switch event {
            case .progress(let p):
                progress = p
                if let r = p.remote { remote = r }
                if action == .pull, canCancel, !Self.transferPhases.contains(p.phase) { canCancel = false }
            case .remote(let name):
                remote = name
                progress = nil
            case .log(let line):
                if TransferProgress.parse(line: line) == nil { statusLine = line }
                if action == .pull, canCancel, Self.pullLeftTransfer(line) { canCancel = false }
            }
        }
    }

    private var fetchHalfFinished: Bool {
        guard action == .pull, let fetchHead,
              let modified = (try? FileManager.default.attributesOfItem(atPath: fetchHead.path))?[.modificationDate] as? Date
        else { return false }
        return modified >= startedAt
    }

    /// Progress phases of the transfer itself. Anything else in a pull (`Updating files`) is the local half.
    nonisolated static let transferPhases: Set<String> = [
        "Enumerating objects", "Counting objects", "Compressing objects", "Receiving objects", "Resolving deltas",
        "Unpacking objects",
    ]

    /// A pull's fetch prints `From <url>` and ref updates once its objects are in; anything after that is the
    /// local merge or rebase.
    nonisolated static func pullLeftTransfer(_ line: String) -> Bool {
        line.hasPrefix("From ") || line.contains(" -> ") || line.hasPrefix("Already up to date")
            || line.hasPrefix("Updating ") || line.hasPrefix("Fast-forward") || line.hasPrefix("Merge ")
            || line.hasPrefix("Auto-merging") || line.hasPrefix("CONFLICT") || line.hasPrefix("Rebasing")
            || line.hasPrefix("Successfully rebased") || line.hasPrefix("Created autostash")
    }

    var log: RemoteOperationLog {
        RemoteOperationLog(title: "\(title) Log", lines: buffer.lines, startedAt: startedAt)
    }
}

/// Collects events from git's reader threads and hands them to the main actor at most ~30 times a second, so a
/// fast local push doesn't flood SwiftUI. Also keeps the full log.
final class RemoteOperationBuffer: @unchecked Sendable {
    static let maxLines = 2_000
    private static let interval: TimeInterval = 1.0 / 30

    private let lock = NSLock()
    private let watchesPullTransfer: Bool
    private var leftTransfer = false
    private var pending: [RemoteOpEvent] = []
    private var flushScheduled = false
    private var storage: [String] = []
    private var dropped = 0
    @MainActor weak var owner: RemoteOperation?

    init(watchesPullTransfer: Bool) { self.watchesPullTransfer = watchesPullTransfer }

    var hasLeftTransfer: Bool { lock.withLock { leftTransfer } }

    var lines: [String] {
        lock.withLock { dropped > 0 ? ["… \(dropped) earlier lines omitted"] + storage : storage }
    }

    func append(line: String) {
        lock.withLock {
            storage.append(line)
            if storage.count > Self.maxLines {
                let excess = storage.count - Self.maxLines
                storage.removeFirst(excess)
                dropped += excess
            }
        }
    }

    func receive(_ event: RemoteOpEvent) {
        switch event {
        case .log(let line):
            append(line: line)
            if watchesPullTransfer, RemoteOperation.pullLeftTransfer(line) { lock.withLock { leftTransfer = true } }
        case .progress(let p):
            if watchesPullTransfer, !RemoteOperation.transferPhases.contains(p.phase) { lock.withLock { leftTransfer = true } }
        case .remote:
            break
        }
        let schedule: Bool = lock.withLock {
            // Only the latest progress matters between two updates.
            if case .progress = event, case .progress = pending.last { pending.removeLast() }
            pending.append(event)
            defer { flushScheduled = true }
            return !flushScheduled
        }
        guard schedule else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.interval) { [self] in
            MainActor.assumeIsolated { flush() }
        }
    }

    @MainActor private func flush() {
        let events: [RemoteOpEvent] = lock.withLock {
            defer { pending = []; flushScheduled = false }
            return pending
        }
        owner?.apply(events)
    }
}

/// The output of a finished or running remote operation, for the log sheet. Already redacted.
struct RemoteOperationLog: Identifiable, Equatable {
    let id = UUID()
    let title: String
    let lines: [String]
    let startedAt: Date

    var text: String { lines.isEmpty ? "git printed nothing." : lines.joined(separator: "\n") }
}
