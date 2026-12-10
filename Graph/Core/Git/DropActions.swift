import Foundation

// What can be dragged in the commit graph, where it can land, and what a drop may do. Pure Foundation: the graph view
// asks `DropActionResolver` for the menu it shows, so every rule of the drag-and-drop matrix lives (and is tested) here.

/// Something picked up in the graph. Carried on the pasteboard as JSON.
enum GraphDragItem: Equatable, Hashable, Sendable, Codable {
    case branch(name: String, sha: String)
    /// `origin/main`.
    case remoteBranch(name: String, sha: String)
    case tag(name: String, sha: String)
    case commit(sha: String, subject: String)

    var sha: String {
        switch self {
        case .branch(_, let sha), .remoteBranch(_, let sha), .tag(_, let sha), .commit(let sha, _): sha
        }
    }

    /// Ref name, or short SHA for a commit.
    var label: String {
        switch self {
        case .branch(let name, _), .remoteBranch(let name, _), .tag(let name, _): name
        case .commit(let sha, _): String(sha.prefix(7))
        }
    }

    /// What another app receives: the ref name, or the full SHA.
    var plainText: String {
        switch self {
        case .branch(let name, _), .remoteBranch(let name, _), .tag(let name, _): name
        case .commit(let sha, _): sha
        }
    }

    var isRef: Bool { if case .commit = self { false } else { true } }
}

/// The pasteboard payload: the item plus the repository it came from, so another tab's graph can refuse it.
struct GraphDragPayload: Equatable, Sendable, Codable {
    let repositoryPath: String
    let item: GraphDragItem
}

/// Where a drag is over.
enum GraphDropTarget: Equatable, Hashable, Sendable {
    /// A local branch badge.
    case branch(name: String, sha: String)
    /// A remote branch badge, or a remote pill attached to a local badge (`origin` next to `main` → `origin/main`).
    case remoteBranch(name: String, sha: String)
    /// The detached HEAD badge.
    case detachedHead(sha: String)
    /// A commit row outside its badges.
    case commit(sha: String)

    var sha: String {
        switch self {
        case .branch(_, let sha), .remoteBranch(_, let sha), .detachedHead(let sha), .commit(let sha): sha
        }
    }

    var label: String {
        switch self {
        case .branch(let name, _), .remoteBranch(let name, _): name
        case .detachedHead: "HEAD"
        case .commit(let sha): String(sha.prefix(7))
        }
    }
}

/// The repository state a drop is judged against. Read from the store once per drag, never per mouse move.
struct GraphDropContext: Equatable, Sendable {
    var repositoryPath: String
    var currentBranch: String?
    var headSHA: String?
    /// A merge, rebase, cherry-pick or revert is stopped half-way.
    var operationInProgress: Bool = false
    /// Another git command of this tab is running.
    var isBusy: Bool = false
    /// Local branches checked out in another worktree: git there would see its HEAD move under its files.
    var branchesInOtherWorktrees: Set<String> = []
}

/// Ancestry between what is dragged and where it lands, learned with git when the drop menu opens. Nil while unknown:
/// the resolver then offers only what doesn't depend on it.
struct GraphDropFacts: Equatable, Sendable {
    /// The target already contains the dragged commit (merging or cherry-picking would change nothing).
    var targetContainsSource: Bool?
    /// The dragged commit already contains the target (the target can be fast-forwarded to it, or a branch moved to
    /// the target would lose commits).
    var sourceContainsTarget: Bool?

    static let unknown = GraphDropFacts()
}

/// One choice in the drop menu.
struct GraphDropAction: Equatable, Hashable, Sendable {
    enum Kind: Equatable, Hashable, Sendable {
        /// `git merge` into the current branch, after checking out `into` when it isn't current.
        case merge(source: String, into: String, checkoutFirst: Bool, noFastForward: Bool)
        /// Fast-forward the current branch (`merge --ff-only`).
        case fastForwardCurrent(to: String)
        /// Move a branch that isn't checked out forward, without a checkout.
        case fastForwardBranch(name: String, toSHA: String, fromSHA: String, sourceLabel: String)
        /// Rebase `branch` onto `onto`, after checking it out when it isn't current.
        case rebase(branch: String, onto: String, checkoutFirst: Bool)
        /// Point a branch that isn't checked out at another commit. `losesCommits` asks for confirmation.
        case moveBranch(name: String, toSHA: String, fromSHA: String, losesCommits: Bool)
        /// Reset the current branch: `--soft`, `--mixed` or `--hard` (the last one is confirmed as today).
        case resetCurrent(toSHA: String, mode: String)
        case cherryPick(sha: String, onto: String?, checkoutFirst: Bool)
        case revert(sha: String)
        /// Push a local branch to the remote of the remote badge it was dropped on.
        case push(branch: String, remote: String)
        case compare(String, String)
        /// Shown greyed out, to say why nothing else is offered.
        case note
    }

    let kind: Kind
    let title: String
    var isEnabled = true
    /// Ends in "…": a confirmation or sheet follows.
    var confirms = false
    /// Changes the working tree, refs or history (everything but compare and notes).
    var isMutating: Bool {
        switch kind {
        case .compare, .note: false
        default: true
        }
    }
}

enum DropActionResolver {
    /// Whether a drop is possible at all: cheap, for every mouse move. Doesn't need facts.
    static func accepts(_ item: GraphDragItem, on target: GraphDropTarget, context: GraphDropContext) -> Bool {
        actions(for: item, on: target, context: context, facts: .unknown).contains { $0.isEnabled }
    }

    /// The drop menu, default first. Empty when the drop isn't possible.
    static func actions(for item: GraphDragItem, on target: GraphDropTarget, context: GraphDropContext,
                        facts: GraphDropFacts) -> [GraphDropAction] {
        var all = candidates(for: item, on: target, context: context, facts: facts)
        // A branch another worktree holds can't be moved or checked out from here.
        let blocked = all.compactMap { touchedBranch($0.kind) }.filter { context.branchesInOtherWorktrees.contains($0) }
        if let branch = blocked.first {
            all.removeAll { touchedBranch($0.kind).map(context.branchesInOtherWorktrees.contains) == true }
            all.append(GraphDropAction(kind: .note, title: "“\(branch)” is checked out in another worktree", isEnabled: false))
        }
        // While another command runs or one is stopped half-way, only what doesn't touch the repository.
        if context.operationInProgress || context.isBusy {
            let safe = all.filter { !$0.isMutating && $0.kind != .note }
            guard safe.isEmpty, all.contains(where: \.isMutating) else { return safe }
            let why = context.operationInProgress ? "Finish or abort the operation in progress first" : "Wait for the running operation to finish"
            return [GraphDropAction(kind: .note, title: why, isEnabled: false)]
        }
        return all
    }

    // MARK: - Matrix

    private static func candidates(for item: GraphDragItem, on target: GraphDropTarget, context: GraphDropContext,
                                   facts: GraphDropFacts) -> [GraphDropAction] {
        // Dropped on itself.
        switch (item, target) {
        case (.branch(let a, _), .branch(let b, _)) where a == b: return []
        case (.remoteBranch(let a, _), .remoteBranch(let b, _)) where a == b: return []
        default: break
        }
        if item.sha == target.sha {
            // Same commit: only pushing a branch whose remote is at the same commit makes no sense either.
            if case .commit = item { return [] }
            if case .commit = target { return [] }
        }

        switch item {
        case .branch(let name, let sha):
            return branchActions(source: name, sourceSHA: sha, sourceIsLocal: true, target: target,
                                 context: context, facts: facts)
        case .remoteBranch(let name, let sha), .tag(let name, let sha):
            return branchActions(source: name, sourceSHA: sha, sourceIsLocal: false, target: target,
                                 context: context, facts: facts)
        case .commit(let sha, _):
            return commitActions(sha: sha, target: target, context: context, facts: facts)
        }
    }

    /// A branch, remote branch or tag (`sourceIsLocal` false for the last two: they can't be checked out or moved).
    private static func branchActions(source: String, sourceSHA: String, sourceIsLocal: Bool, target: GraphDropTarget,
                                      context: GraphDropContext, facts: GraphDropFacts) -> [GraphDropAction] {
        let sourceIsCurrent = sourceIsLocal && source == context.currentBranch
        switch target {
        case .branch(let name, let targetSHA):
            let targetIsCurrent = name == context.currentBranch
            if targetIsCurrent {
                return intoCurrent(source: source, current: name, facts: facts)
            }
            if sourceIsCurrent {
                // The current branch dropped on another: put it on top of that branch.
                var result: [GraphDropAction] = []
                if facts.sourceContainsTarget == true {
                    result.append(GraphDropAction(kind: .fastForwardBranch(name: name, toSHA: sourceSHA, fromSHA: targetSHA, sourceLabel: source),
                                                  title: "Fast-Forward \(name) to \(source)"))
                    result.append(GraphDropAction(kind: .note, title: "\(source) is already based on \(name)", isEnabled: false))
                    return result
                }
                result.append(GraphDropAction(kind: .rebase(branch: source, onto: name, checkoutFirst: false),
                                              title: "Rebase \(source) onto \(name)"))
                if facts.targetContainsSource != true {
                    result.append(GraphDropAction(kind: .merge(source: name, into: source, checkoutFirst: false, noFastForward: false),
                                                  title: "Merge \(name) into \(source)"))
                }
                return result
            }
            // Neither is checked out.
            if facts.targetContainsSource == true {
                return [GraphDropAction(kind: .note, title: "\(name) already contains \(source)", isEnabled: false)]
            }
            var result: [GraphDropAction] = []
            if facts.sourceContainsTarget == true {
                result.append(GraphDropAction(kind: .fastForwardBranch(name: name, toSHA: sourceSHA, fromSHA: targetSHA, sourceLabel: source),
                                              title: "Fast-Forward \(name) to \(source)"))
            }
            result.append(GraphDropAction(kind: .merge(source: source, into: name, checkoutFirst: true, noFastForward: false),
                                          title: "Check Out \(name), Then Merge \(source)"))
            if sourceIsLocal {
                result.append(GraphDropAction(kind: .rebase(branch: source, onto: name, checkoutFirst: true),
                                              title: "Check Out \(source), Then Rebase onto \(name)"))
            }
            return result

        case .detachedHead:
            return []

        case .remoteBranch(let remoteBranch, _):
            // Only a local branch onto its own remote counterpart: `main` → `origin/main`.
            guard sourceIsLocal, let slash = remoteBranch.firstIndex(of: "/"),
                  remoteBranch[remoteBranch.index(after: slash)...] == Substring(source) else { return [] }
            let remote = String(remoteBranch[..<slash])
            if facts.targetContainsSource == true {
                return [GraphDropAction(kind: .note, title: "\(remoteBranch) already contains \(source)", isEnabled: false)]
            }
            return [GraphDropAction(kind: .push(branch: source, remote: remote), title: "Push \(source) to \(remote)")]

        case .commit(let sha):
            guard sourceIsLocal else { return [] }
            if sourceIsCurrent {
                return [
                    GraphDropAction(kind: .resetCurrent(toSHA: sha, mode: "--mixed"), title: "Reset \(source) Here (Mixed)"),
                    GraphDropAction(kind: .resetCurrent(toSHA: sha, mode: "--soft"), title: "Reset \(source) Here (Soft)"),
                    GraphDropAction(kind: .resetCurrent(toSHA: sha, mode: "--hard"), title: "Reset \(source) Here (Hard)…", confirms: true),
                ]
            }
            // Moving to a commit the branch doesn't contain, or backwards, drops commits from it.
            let loses = facts.targetContainsSource != true
            return [GraphDropAction(kind: .moveBranch(name: source, toSHA: sha, fromSHA: sourceSHA, losesCommits: loses),
                                    title: "Move \(source) Here" + (loses ? "…" : ""), confirms: loses)]
        }
    }

    /// Something dropped on the checked-out branch.
    private static func intoCurrent(source: String, current: String, facts: GraphDropFacts) -> [GraphDropAction] {
        if facts.targetContainsSource == true {
            return [GraphDropAction(kind: .note, title: "\(current) already contains \(source)", isEnabled: false)]
        }
        if facts.sourceContainsTarget == true {
            return [
                GraphDropAction(kind: .fastForwardCurrent(to: source), title: "Fast-Forward \(current) to \(source)"),
                GraphDropAction(kind: .merge(source: source, into: current, checkoutFirst: false, noFastForward: true),
                                title: "Merge \(source) into \(current) (Merge Commit)"),
            ]
        }
        return [
            GraphDropAction(kind: .merge(source: source, into: current, checkoutFirst: false, noFastForward: false),
                            title: "Merge \(source) into \(current)"),
            GraphDropAction(kind: .rebase(branch: current, onto: source, checkoutFirst: false),
                            title: "Rebase \(current) onto \(source)"),
        ]
    }

    private static func commitActions(sha: String, target: GraphDropTarget, context: GraphDropContext,
                                      facts: GraphDropFacts) -> [GraphDropAction] {
        let short = String(sha.prefix(7))
        switch target {
        case .branch(let name, _) where name == context.currentBranch:
            return ontoHead(sha: sha, short: short, headLabel: name, facts: facts)
        case .detachedHead:
            return ontoHead(sha: sha, short: short, headLabel: "HEAD", facts: facts)
        case .branch(let name, _):
            if facts.targetContainsSource == true {
                return [GraphDropAction(kind: .note, title: "\(name) already contains \(short)", isEnabled: false)]
            }
            return [GraphDropAction(kind: .cherryPick(sha: sha, onto: name, checkoutFirst: true),
                                    title: "Check Out \(name), Then Cherry-Pick \(short)")]
        case .commit(let other):
            // The HEAD commit's row stands for HEAD; any other row is a comparison.
            var result = [GraphDropAction(kind: .compare(sha, other), title: "Compare \(short) with \(other.prefix(7))")]
            if other == context.headSHA {
                result.insert(contentsOf: ontoHead(sha: sha, short: short, headLabel: context.currentBranch ?? "HEAD", facts: facts), at: 0)
            }
            return result
        case .remoteBranch:
            return []
        }
    }

    private static func ontoHead(sha: String, short: String, headLabel: String, facts: GraphDropFacts) -> [GraphDropAction] {
        if facts.targetContainsSource == true {
            return [
                GraphDropAction(kind: .revert(sha: sha), title: "Revert \(short) on \(headLabel)"),
                GraphDropAction(kind: .note, title: "\(headLabel) already contains \(short)", isEnabled: false),
            ]
        }
        return [GraphDropAction(kind: .cherryPick(sha: sha, onto: nil, checkoutFirst: false),
                                title: "Cherry-Pick \(short) onto \(headLabel)")]
    }

    /// The branch an action moves or checks out, other than the current one.
    private static func touchedBranch(_ kind: GraphDropAction.Kind) -> String? {
        switch kind {
        case .fastForwardBranch(let name, _, _, _), .moveBranch(let name, _, _, _): name
        case .merge(_, let into, true, _): into
        case .rebase(let branch, _, true): branch
        case .cherryPick(_, let onto?, true): onto
        default: nil
        }
    }

    /// The facts worth asking git for, as (ancestor, descendant) pairs: `targetContainsSource` and
    /// `sourceContainsTarget`. Compare and notes need none.
    static func needsFacts(_ item: GraphDragItem, on target: GraphDropTarget) -> Bool {
        if case .commit = item, case .commit = target { return true } // HEAD row may stand for HEAD
        return item.sha != target.sha
    }
}
