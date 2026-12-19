import Foundation

/// What the New Worktree sheet starts from.
enum WorktreeEditorMode: Identifiable, Equatable {
    case create
    /// A local branch that no worktree holds yet.
    case branch(String)
    /// "Review in New Worktree" on a remote branch.
    case review(GitRef)

    var id: String {
        switch self {
        case .create: "create"
        case .branch(let name): "branch:\(name)"
        case .review(let ref): "review:\(ref.fullName)"
        }
    }
}

extension RepositoryStore {
    var mainWorktree: GitWorktree? { worktrees.first(where: \.isMain) }

    func presentNewWorktree(_ mode: WorktreeEditorMode = .create) {
        worktreeEditor = mode
    }

    /// Opens a remote branch for review: jumps to the worktree that already holds its local branch,
    /// otherwise asks where to create one.
    func reviewInNewWorktree(_ ref: GitRef) {
        let local = Self.localName(ofRemoteBranch: ref.name)
        if let held = localBranches.first(where: { $0.name == local }), held.isCheckedOutElsewhere,
           let path = held.worktreePath {
            openWorktree(at: path)
        } else {
            presentNewWorktree(.review(ref))
        }
    }

    nonisolated static func localName(ofRemoteBranch name: String) -> String {
        name.split(separator: "/").dropFirst().joined(separator: "/")
    }

    /// Shows the worktree at `path` in a tab of this window.
    func openWorktree(at path: String) {
        guard FileManager.default.fileExists(atPath: path) else {
            info("The worktree folder \(path) is missing. Prune it from the Worktrees section.")
            return
        }
        guard GitRepository.canonicalPath(path) != GitRepository.canonicalPath(repo.url.path) else { return }
        workspace?.openWorktree(URL(fileURLWithPath: path))
    }

    /// Creates a worktree and reloads. Throws so the sheet can show the error in place.
    func addWorktree(at path: String, source: GitRepository.WorktreeSource, open: Bool) async throws {
        try await repo.addWorktree(at: path, source: source)
        await reload()
        workspace?.worktreesDidChange(from: self)
        // Close the sheet before switching tabs, or it comes back on the next visit to this one.
        worktreeEditor = nil
        if open { openWorktree(at: path) }
        else { toast = Toast(kind: .success, message: "Created worktree \((path as NSString).lastPathComponent)") }
    }

    func removeWorktree(_ worktree: GitWorktree, force: Bool) async {
        await perform("Removing worktree…", success: "Removed worktree \(worktree.name)") {
            try await $0.removeWorktree(at: worktree.path, force: force)
        }
        let removed = !worktrees.contains { $0.path == worktree.path }
        workspace?.worktreesDidChange(from: self, removed: removed ? [worktree.path] : [])
    }

    func setWorktreeLocked(_ worktree: GitWorktree, _ locked: Bool) async {
        await perform(locked ? "Locking worktree…" : "Unlocking worktree…",
                      success: "\(locked ? "Locked" : "Unlocked") \(worktree.name)") {
            if locked { try await $0.lockWorktree(at: worktree.path) }
            else { try await $0.unlockWorktree(at: worktree.path) }
        }
        workspace?.worktreesDidChange(from: self)
    }

    func pruneWorktrees() async {
        let missing = worktrees.filter(\.isPrunable).map(\.path)
        await perform("Pruning worktrees…", success: "Pruned missing worktrees") { try await $0.pruneWorktrees() }
        let left = Set(worktrees.map(\.path))
        workspace?.worktreesDidChange(from: self, removed: missing.filter { !left.contains($0) })
    }

    /// Updates the dirty flag for one linked worktree. Run by its sidebar row when it appears, so only
    /// worktrees on screen cost a `git status`. The open one uses this store's own status instead.
    func checkWorktreeChanges(_ worktree: GitWorktree, reuseRecent: Bool = false) async {
        guard worktree.canOpen, !Task.isCancelled else { return }
        let version = worktreeCheckVersion
        let path = worktree.path
        if reuseRecent, let last = worktreeLastChecked[path], last.duration(to: .now) < .seconds(2) { return }
        // Let transient rows disappear before consuming a worker. Each row owns its timer.
        if reuseRecent, let moved = sessionState.sidebar.scroll.lastMovement,
           moved.duration(to: .now) < .milliseconds(80), worktreeChecks.scrollDelay > .zero {
            do { try await Task.sleep(for: worktreeChecks.scrollDelay) } catch { return }
            guard version == worktreeCheckVersion else { return }
            if let last = worktreeLastChecked[path], last.duration(to: .now) < .seconds(2) { return }
        }
        guard let dirty = await worktreeChecks.read(path: path, version: version),
              !Task.isCancelled, version == worktreeCheckVersion else { return }
        worktreeLastChecked[path] = .now
        let flag = worktreeFlag(for: path)
        if flag.dirty != dirty { flag.dirty = dirty }
    }
}

/// Per-store FIFO. A recycled row can join an existing process. Cancelling one subscriber
/// must neither cancel the others nor release a slot before the process actually exits.
@MainActor
final class WorktreeChecks {
    private struct Key: Hashable {
        let path: String
        let version: Int
    }
    private let workers: Int
    var scrollDelay: Duration = .milliseconds(80)
    private let check: @MainActor (String) async throws -> Bool
    private var waiting: [Key: [UUID: CheckedContinuation<Bool?, Never>]] = [:]
    private var pending: [Key] = []
    private var running: Set<Key> = []
    private(set) var launches = 0
    var isIdle: Bool { running.isEmpty && pending.isEmpty }

    init(workers: Int, check: @escaping @MainActor (String) async throws -> Bool = { path in
        try await GitRepository(url: URL(fileURLWithPath: path)).hasUncommittedChanges()
    }) {
        self.workers = min(2, max(1, workers))
        self.check = check
    }

    func read(path: String, version: Int) async -> Bool? {
        guard !Task.isCancelled else { return nil }
        let key = Key(path: path, version: version)
        let id = UUID()
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                if waiting[key] == nil && !running.contains(key) { pending.append(key) }
                waiting[key, default: [:]][id] = continuation
                pump()
            }
        } onCancel: {
            Task { @MainActor in
                self.waiting[key]?.removeValue(forKey: id)?.resume(returning: nil)
                if self.waiting[key]?.isEmpty == true {
                    self.waiting[key] = nil
                    self.pending.removeAll { $0 == key }
                }
            }
        }
    }

    func invalidate() {
        for subscribers in waiting.values {
            for subscriber in subscribers.values { subscriber.resume(returning: nil) }
        }
        waiting.removeAll()
        pending.removeAll()
    }

    private func pump() {
        while running.count < workers, !pending.isEmpty {
            let key = pending.removeFirst()
            running.insert(key)
            Task {
                let result: Bool?
                if waiting[key] != nil {
                    launches += 1
                    result = try? await check(key.path)
                } else {
                    result = nil
                }
                running.remove(key)
                if let subscribers = waiting.removeValue(forKey: key) {
                    for subscriber in subscribers.values { subscriber.resume(returning: result) }
                }
                pump()
            }
        }
    }
}
