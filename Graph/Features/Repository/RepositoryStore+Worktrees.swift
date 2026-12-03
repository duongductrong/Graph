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

    /// Fills `worktreeDirty` for one linked worktree. Run by its sidebar row when it appears, so only
    /// worktrees on screen cost a `git status`. The open one uses this store's own status instead.
    /// Checks run one at a time: each git process holds dispatch threads while it runs, and a long list of
    /// worktrees must not take the whole pool.
    func checkWorktreeChanges(_ worktree: GitWorktree) async {
        guard worktree.canOpen else { return }
        let previous = worktreeCheck
        let check = Task { [weak self] in
            await previous?.value
            guard let dirty = try? await GitRepository(url: URL(fileURLWithPath: worktree.path)).hasUncommittedChanges(),
                  let self else { return }
            if self.worktreeDirty[worktree.path] != dirty { self.worktreeDirty[worktree.path] = dirty }
        }
        worktreeCheck = check
        await check.value
    }
}
