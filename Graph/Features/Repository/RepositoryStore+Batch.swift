import Foundation

/// Carries a batch's per-item outcome out of `perform`'s `@Sendable` operation. Written once inside it and read after
/// it returns, never at the same time.
private final class OutcomeBox<Value: Sendable>: @unchecked Sendable {
    var value: Value
    init(_ value: Value) { self.value = value }
}

/// Batch actions for rows picked together in the sidebar. Each runs as one `perform`: one progress label, one reload,
/// one toast and one Undo, however many items it touches.
extension RepositoryStore {
    var sidebarBatch: SidebarMultiSelection {
        get { sessionState.sidebar.batch }
        set { sessionState.sidebar.batch = newValue }
    }

    // MARK: - Resolving the selection

    static func batchKind(of ref: GitRef) -> SidebarBatchKind? {
        switch ref.kind {
        case .localBranch: .localBranch
        case .remoteBranch: .remoteBranch
        case .tag: .tag
        case .head, .stash: nil
        }
    }

    /// Selected refs of one kind, in the order git lists them.
    func batchRefs(_ selection: SidebarMultiSelection, kind: SidebarBatchKind) -> [GitRef] {
        refs.filter { ref in
            Self.batchKind(of: ref) == kind && selection.contains(SidebarBatchKey(kind: kind, value: ref.fullName))
        }
    }

    func batchStashes(_ selection: SidebarMultiSelection) -> [Stash] {
        stashes.filter { selection.contains(SidebarBatchKey(kind: .stash, value: $0.sha)) }
    }

    func batchWorktrees(_ selection: SidebarMultiSelection) -> [GitWorktree] {
        worktrees.filter { selection.contains(SidebarBatchKey(kind: .worktree, value: $0.path)) }
    }

    /// Whether a selected row still exists after a reload.
    func batchKeyExists(_ key: SidebarBatchKey) -> Bool {
        switch key.kind {
        case .localBranch, .remoteBranch:
            sidebarRefs.switcher.positions[key.value].map {
                Self.batchKind(of: sidebarRefs.switcher.refs[$0]) == key.kind
            } ?? false
        case .tag: sidebarRefs.tagIDs.contains(key.value)
        case .stash: stashes.contains { $0.sha == key.value }
        case .worktree: worktrees.contains { $0.path == key.value }
        }
    }

    /// Selects every local branch already merged into HEAD that git would let you delete: the usual clean-up.
    /// Default and long-lived branches (main, master, develop, each remote's HEAD) are never picked.
    func selectMergedBranches() async {
        let merged: Set<String>
        do { merged = try await repo.mergedLocalBranches() } catch { show(error); return }
        let protected = await repo.protectedBranchNames()
        let picked = SidebarBatchPlanner.mergedCleanup(localBranches, merged: merged, protected: protected)
        let into = status.branch ?? "HEAD"
        guard !picked.isEmpty else {
            info("No other branches are merged into \(into).")
            return
        }
        sessionState.sidebar.expansion.branches = true
        sessionState.sidebar.expansion.unlimitedLists.insert(.section(.branches))
        sidebarBatch.selectAll(picked.map { SidebarBatchKey(kind: .localBranch, value: $0.fullName) })
        info("Selected \(picked.count) \(SidebarBatchKind.localBranch.noun(picked.count)) merged into \(into). Default branches like main are left out.")
    }

    // MARK: - Local branches

    func deleteBranches(_ refs: [GitRef], force: Bool) async {
        guard !refs.isEmpty else { return }
        if refs.count == 1 { await deleteBranch(refs[0], force: force); return }
        let names = refs.map(\.name)
        let shas = Dictionary(refs.map { ($0.name, $0.target) }, uniquingKeysWith: { first, _ in first })
        let box = OutcomeBox(BatchOutcome<String>())
        let ok = await perform("Deleting \(names.count) branches…") { box.value = await $0.deleteBranches(names, force: force) }
        guard ok else { return }
        let outcome = box.value
        sidebarBatch.clear()

        var actions: [ToastAction] = []
        if !outcome.succeeded.isEmpty {
            let deleted = outcome.succeeded.map { UndoableAction.DeletedBranch(name: $0, sha: shas[$0] ?? "") }
            let action: UndoableAction = deleted.count == 1
                ? .deleteBranch(name: deleted[0].name, sha: deleted[0].sha)
                : .deleteBranches(branches: deleted)
            recordUndo(action)
            actions.append(.undoAction(action.id))
        }
        guard !outcome.failed.isEmpty else {
            toast = Toast(kind: .success, message: "Deleted \(outcome.succeeded.count) branches", actions: actions)
            return
        }
        let failed = refs.filter { outcome.failedItems.contains($0.name) }
        let unmerged = outcome.failed.filter { $0.message.contains("not fully merged") }.count
        var message = outcome.succeeded.isEmpty
            ? "Couldn't delete \(failed.count) \(SidebarBatchKind.localBranch.noun(failed.count))."
            : "Deleted \(outcome.succeeded.count) of \(refs.count) branches."
        if unmerged == outcome.failed.count {
            message += " Not fully merged: \(SidebarBatchPlanner.nameList(failed.map(\.name), limit: 5))."
        } else {
            message += " Not deleted: \(SidebarBatchPlanner.nameList(failed.map(\.name), limit: 5)). \(outcome.failed[0].message)"
        }
        if !force { actions.append(.followUp("Force Delete \(failed.count)")) }
        actions.append(.copyDetails)
        var retry: (@MainActor () async -> Void)?
        if !force { retry = { [weak self] in await self?.deleteBranches(failed, force: true) } }
        toast = Toast(kind: .error, message: message, actions: actions,
                      details: Self.details(outcome.failed.map { ($0.item, $0.message) }), retry: retry)
    }

    // MARK: - Remote branches and tags

    func deleteRemoteBranches(_ refs: [GitRef]) async {
        guard !refs.isEmpty else { return }
        let names = refs.map(\.name)
        let remotes = Set(refs.compactMap(\.remoteName))
        let noun = SidebarBatchKind.remoteBranch.noun(names.count)
        let ok = await perform("Deleting \(names.count) \(noun)…", success: "Deleted \(names.count) \(noun)",
                               remote: remotes.count == 1 ? remotes.first : nil) {
            try await $0.deleteRemoteBranches(names)
        }
        if ok { sidebarBatch.clear() }
    }

    func deleteTags(_ refs: [GitRef], alsoRemote: Bool) async {
        guard !refs.isEmpty else { return }
        if refs.count == 1 {
            await deleteTag(refs[0], alsoRemote: alsoRemote)
            sidebarBatch.clear()
            return
        }
        let names = refs.map(\.name)
        let noun = SidebarBatchKind.tag.noun(names.count)
        let ok = await perform("Deleting \(names.count) \(noun)…") {
            try await $0.deleteTags(names, alsoRemote: alsoRemote)
        }
        if ok {
            sidebarBatch.clear()
            if alsoRemote {
                toast = Toast(kind: .success, message: "Deleted \(names.count) \(noun) locally and on the remote")
            } else {
                let deleted = refs.map { UndoableAction.DeletedTag(name: $0.name, sha: $0.target) }
                let action = UndoableAction.deleteTags(tags: deleted)
                recordUndo(action)
                toast = Toast(kind: .success, message: "Deleted \(names.count) \(noun)", actions: [.undoAction(action.id)])
            }
        }
    }

    func pushTags(_ refs: [GitRef]) async {
        guard !refs.isEmpty else { return }
        let names = refs.map(\.name)
        let noun = SidebarBatchKind.tag.noun(names.count)
        await perform("Pushing \(names.count) \(noun)…", success: "Pushed \(names.count) \(noun)") {
            try await $0.pushTags(names)
        }
    }

    // MARK: - Stashes

    func dropStashes(_ stashes: [Stash]) async {
        guard !stashes.isEmpty else { return }
        if stashes.count == 1 { await dropStash(stashes[0]); return }
        let box = OutcomeBox(BatchOutcome<Stash>())
        let ok = await perform("Dropping \(stashes.count) stashes…") { box.value = await $0.dropStashes(stashes) }
        guard ok else { return }
        let outcome = box.value
        sidebarBatch.clear()

        var actions: [ToastAction] = []
        if !outcome.succeeded.isEmpty {
            let dropped = outcome.succeeded.map { UndoableAction.DroppedStash(sha: $0.sha, message: $0.message) }
            let action: UndoableAction = dropped.count == 1
                ? .dropStash(sha: dropped[0].sha, message: dropped[0].message)
                : .dropStashes(stashes: dropped)
            recordUndo(action)
            actions.append(.undoAction(action.id))
        }
        if outcome.failed.isEmpty {
            toast = Toast(kind: .success, message: "Dropped \(outcome.succeeded.count) stashes", actions: actions)
        } else {
            actions.append(.copyDetails)
            toast = Toast(kind: .error,
                          message: "Dropped \(outcome.succeeded.count) of \(stashes.count) stashes. \(outcome.failed[0].message)",
                          actions: actions,
                          details: Self.details(outcome.failed.map { ($0.item.ref, $0.message) }))
        }
    }

    // MARK: - Worktrees

    func removeWorktrees(_ worktrees: [GitWorktree], force: Bool) async {
        guard !worktrees.isEmpty else { return }
        if worktrees.count == 1 { await removeWorktree(worktrees[0], force: force); return }
        let paths = worktrees.map(\.path)
        let box = OutcomeBox(BatchOutcome<String>())
        let ok = await perform("Removing \(paths.count) worktrees…") { box.value = await $0.removeWorktrees(paths, force: force) }
        let left = Set(self.worktrees.map(\.path))
        workspace?.worktreesDidChange(from: self, removed: paths.filter { !left.contains($0) })
        guard ok else { return }
        let outcome = box.value
        sidebarBatch.clear()

        guard !outcome.failed.isEmpty else {
            toast = Toast(kind: .success, message: "Removed \(outcome.succeeded.count) worktrees")
            return
        }
        let failed = worktrees.filter { outcome.failedItems.contains($0.path) }
        let names = SidebarBatchPlanner.nameList(failed.map(\.name), limit: 5)
        var message = outcome.succeeded.isEmpty
            ? "Couldn't remove \(failed.count) \(SidebarBatchKind.worktree.noun(failed.count)): \(names)."
            : "Removed \(outcome.succeeded.count) of \(worktrees.count) worktrees. Not removed: \(names)."
        message += " \(outcome.failed[0].message)"
        var actions: [ToastAction] = []
        if !force { actions.append(.followUp("Force Remove \(failed.count)")) }
        actions.append(.copyDetails)
        var retry: (@MainActor () async -> Void)?
        if !force { retry = { [weak self] in await self?.removeWorktrees(failed, force: true) } }
        toast = Toast(kind: .error, message: message, actions: actions,
                      details: Self.details(outcome.failed.map { ($0.item, $0.message) }), retry: retry)
    }

    func setWorktreesLocked(_ worktrees: [GitWorktree], _ locked: Bool) async {
        let targets = worktrees.filter { !$0.isMain && $0.isLocked != locked }
        guard !targets.isEmpty else { return }
        let paths = targets.map(\.path)
        let noun = SidebarBatchKind.worktree.noun(paths.count)
        await perform(locked ? "Locking \(paths.count) \(noun)…" : "Unlocking \(paths.count) \(noun)…",
                      success: "\(locked ? "Locked" : "Unlocked") \(paths.count) \(noun)") { repo in
            var firstError: Error?
            for path in paths {
                do {
                    if locked { try await repo.lockWorktree(at: path) } else { try await repo.unlockWorktree(at: path) }
                } catch { firstError = firstError ?? error }
            }
            if let firstError { throw firstError }
        }
        workspace?.worktreesDidChange(from: self)
    }

    private static func details(_ failures: [(String, String)]) -> String {
        failures.map { "\($0.0): \($0.1)" }.joined(separator: "\n")
    }
}
