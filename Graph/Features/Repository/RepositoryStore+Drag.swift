import Foundation

/// What drag and drop in the commit graph needs from the store. Every drop ends in the same store calls the context
/// menus use, so toasts, conflicts, Undo and reloads behave the same.
extension RepositoryStore {
    /// The state a drag is judged against, read once when it starts.
    var graphDropContext: GraphDropContext {
        GraphDropContext(repositoryPath: repo.url.path, currentBranch: status.branch, headSHA: headSHA,
                         operationInProgress: status.operation != nil, isBusy: isBusy,
                         branchesInOtherWorktrees: Set(localBranches.filter(\.isCheckedOutElsewhere).map(\.name)))
    }

    /// Ancestry between the dragged commit and the drop target. Unknown parts stay nil when git can't tell.
    func graphDropFacts(for item: GraphDragItem, on target: GraphDropTarget) async -> GraphDropFacts {
        guard DropActionResolver.needsFacts(item, on: target) else { return .unknown }
        let repo = repo
        let source = item.sha, destination = target.sha
        async let contains = try? repo.isAncestor(source, of: destination)
        async let containedBy = try? repo.isAncestor(destination, of: source)
        return GraphDropFacts(targetContainsSource: await contains, sourceContainsTarget: await containedBy)
    }

    /// Points a branch that isn't checked out elsewhere, with Undo.
    func moveBranch(_ name: String, to sha: String, from previousSHA: String, success: String? = nil) async {
        let ok = await perform("Moving \(name)…") { try await $0.moveBranch(name, to: sha, expected: previousSHA) }
        guard ok else { return }
        let action = UndoableAction.moveBranch(name: name, previousSHA: previousSHA, newSHA: sha)
        recordUndo(action)
        toast = Toast(kind: .success, message: success ?? "Moved \(name) to \(sha.prefix(8))",
                      actions: [.undoAction(action.id)])
    }

    func merge(_ source: String, fastForwardOnly: Bool = false, noFastForward: Bool = false) async {
        let into = status.branch ?? "HEAD"
        let label = fastForwardOnly ? "Fast-forwarding…" : "Merging…"
        let success = fastForwardOnly ? "Fast-forwarded \(into) to \(source)" : "Merged \(source) into \(into)"
        await perform(label, success: success) {
            try await $0.merge(source, fastForwardOnly: fastForwardOnly, noFastForward: noFastForward)
        }
    }

    func cherryPick(_ sha: String) async {
        await perform("Cherry-picking…", success: "Cherry-picked \(sha.prefix(8))") { try await $0.cherryPick(sha) }
    }

    func revert(_ sha: String) async {
        await perform("Reverting…", success: "Reverted \(sha.prefix(8))") { try await $0.revert(sha) }
    }

    /// Pushes a local branch to a remote under the same name, with progress and Cancel like the Push button.
    func push(branch: String, to remote: String) async {
        if branch == status.branch, remote == (try? await repo.defaultRemote(for: branch)) {
            await push()
            return
        }
        await performRemote(.push, "Pushing \(branch)…", success: "Pushed \(branch) to \(remote)", remote: remote) {
            try await $0.push(branch: branch, remote: remote, progress: $1)
        }
    }

    /// Checks `branch` out, then runs `work` only if the checkout happened. A checkout that waits on the
    /// "stash your changes?" question doesn't continue: the user picks the next step there.
    func checkoutThen(_ branch: String, _ work: () async -> Void) async {
        if status.branch != branch {
            await checkout(.local(branch))
            guard status.branch == branch else { return }
        }
        await work()
    }
}
