import Foundation

/// The kinds of sidebar rows that can be selected together and acted on in one go.
enum SidebarBatchKind: String, Hashable, Sendable {
    case localBranch, remoteBranch, tag, stash, worktree

    func noun(_ count: Int) -> String {
        let one = count == 1
        switch self {
        case .localBranch: return one ? "branch" : "branches"
        case .remoteBranch: return one ? "remote branch" : "remote branches"
        case .tag: return one ? "tag" : "tags"
        case .stash: return one ? "stash" : "stashes"
        case .worktree: return one ? "worktree" : "worktrees"
        }
    }
}

/// Identifies one selectable sidebar row by something that survives reloads: a ref's full name, a stash's SHA
/// (its `stash@{n}` shifts as stashes come and go) or a worktree's path.
struct SidebarBatchKey: Hashable, Sendable {
    let kind: SidebarBatchKind
    let value: String
}

extension SidebarRow {
    var batchKey: SidebarBatchKey? {
        switch self {
        case .localBranch(let ref): SidebarBatchKey(kind: .localBranch, value: ref.fullName)
        case .remoteBranch(let ref, _): SidebarBatchKey(kind: .remoteBranch, value: ref.fullName)
        case .tag(let ref): SidebarBatchKey(kind: .tag, value: ref.fullName)
        case .stash(let stash): SidebarBatchKey(kind: .stash, value: stash.sha)
        case .worktree(let worktree): SidebarBatchKey(kind: .worktree, value: worktree.path)
        case .sectionHeader, .submodule, .remoteGroup, .remoteEmptyHint, .emptyHint, .listToggle: nil
        }
    }
}

extension SidebarItem {
    /// The batch key of the row this single selection points at, if it is one that can be batched.
    var batchKey: SidebarBatchKey? {
        switch self {
        case .branch(let ref):
            switch ref.kind {
            case .localBranch: SidebarBatchKey(kind: .localBranch, value: ref.fullName)
            case .remoteBranch: SidebarBatchKey(kind: .remoteBranch, value: ref.fullName)
            case .tag: SidebarBatchKey(kind: .tag, value: ref.fullName)
            case .head, .stash: nil
            }
        case .tag(let ref): SidebarBatchKey(kind: .tag, value: ref.fullName)
        case .stash(let stash): SidebarBatchKey(kind: .stash, value: stash.sha)
        case .changes, .history, .conflicts, .reflog: nil
        }
    }
}

/// Rows picked with click, ⌘-click and ⇧-click. Always one kind at a time: a batch of branches and stashes has no
/// action that makes sense for both, so picking a row of another kind starts over.
struct SidebarMultiSelection: Equatable, Sendable {
    private(set) var keys: Set<SidebarBatchKey> = []
    /// Where ⇧-click ranges start: the last row clicked without ⇧.
    private(set) var anchor: SidebarBatchKey?

    var kind: SidebarBatchKind? { anchor?.kind ?? keys.first?.kind }
    var count: Int { keys.count }
    var isEmpty: Bool { keys.isEmpty }
    /// More than one row: context menus and the batch bar switch to acting on all of them.
    var isBatch: Bool { keys.count > 1 }

    func contains(_ key: SidebarBatchKey) -> Bool { keys.contains(key) }

    /// Plain click: just this row.
    mutating func select(_ key: SidebarBatchKey) {
        keys = [key]
        anchor = key
    }

    /// ⌘-click: adds or removes the row. A row of another kind starts a new selection.
    mutating func toggle(_ key: SidebarBatchKey) {
        if let kind, kind != key.kind {
            select(key)
            return
        }
        if keys.contains(key) {
            keys.remove(key)
            if keys.isEmpty { anchor = nil }
        } else {
            keys.insert(key)
            anchor = key
        }
    }

    /// ⇧-click: every row of the anchor's kind between the anchor and `key`, in the order the sidebar shows them.
    /// Without an anchor of the same kind it acts like a plain click.
    mutating func extend(to key: SidebarBatchKey, in ordered: [SidebarBatchKey]) {
        guard let anchor, anchor.kind == key.kind else {
            select(key)
            return
        }
        let sameKind = ordered.filter { $0.kind == key.kind }
        guard let from = sameKind.firstIndex(of: anchor), let to = sameKind.firstIndex(of: key) else {
            toggle(key)
            return
        }
        keys = Set(sameKind[min(from, to)...max(from, to)])
    }

    /// Replaces the selection with `keys`, which must all be of one kind.
    mutating func selectAll(_ newKeys: [SidebarBatchKey]) {
        guard let first = newKeys.first else { clear(); return }
        let sameKind = newKeys.filter { $0.kind == first.kind }
        keys = Set(sameKind)
        anchor = sameKind.first
    }

    /// Drops rows that no longer exist after a reload.
    mutating func retain(where exists: (SidebarBatchKey) -> Bool) {
        keys = keys.filter(exists)
        if let anchor, !keys.contains(anchor) { self.anchor = keys.first }
    }

    mutating func clear() {
        keys = []
        anchor = nil
    }
}

/// What a batch action will do, worked out before asking: which items it acts on and which it leaves alone and why.
struct SidebarBatchPlan<Item: Sendable>: Sendable {
    var eligible: [Item] = []
    var skipped: [(name: String, reason: String)] = []

    var isEmpty: Bool { eligible.isEmpty }
}

enum SidebarBatchPlanner {
    /// Git refuses to delete the checked-out branch and branches another worktree holds.
    static func deleteBranches(_ refs: [GitRef]) -> SidebarBatchPlan<GitRef> {
        var plan = SidebarBatchPlan<GitRef>()
        for ref in refs {
            if ref.isCurrent {
                plan.skipped.append((ref.name, "checked out"))
            } else if ref.isCheckedOutElsewhere {
                plan.skipped.append((ref.name, "checked out in another worktree"))
            } else {
                plan.eligible.append(ref)
            }
        }
        return plan
    }

    /// Local branches a merged clean-up offers: merged, deletable, and not a default or long-lived branch.
    static func mergedCleanup(_ locals: [GitRef], merged: Set<String>, protected: Set<String>) -> [GitRef] {
        deleteBranches(locals.filter { merged.contains($0.name) && !protected.contains($0.name) }).eligible
    }

    static func removeWorktrees(_ worktrees: [GitWorktree]) -> SidebarBatchPlan<GitWorktree> {
        var plan = SidebarBatchPlan<GitWorktree>()
        for worktree in worktrees {
            if worktree.isMain {
                plan.skipped.append((worktree.name, "main worktree"))
            } else if worktree.isCurrent {
                plan.skipped.append((worktree.name, "open in this tab"))
            } else if worktree.isPrunable {
                plan.skipped.append((worktree.name, "missing, prune it instead"))
            } else if worktree.isLocked {
                plan.skipped.append((worktree.name, "locked"))
            } else {
                plan.eligible.append(worktree)
            }
        }
        return plan
    }

    /// A short list of names for a confirmation: the first few, then how many more.
    static func nameList(_ names: [String], limit: Int = 8) -> String {
        guard names.count > limit else { return names.joined(separator: ", ") }
        return names.prefix(limit).joined(separator: ", ") + " and \(names.count - limit) more"
    }

    /// "Skips main (checked out), dev (checked out in another worktree)."
    static func skippedSentence<Item>(_ plan: SidebarBatchPlan<Item>) -> String? {
        guard !plan.skipped.isEmpty else { return nil }
        let parts = plan.skipped.map { "\($0.name) (\($0.reason))" }
        return "Skips " + nameList(parts, limit: 5) + "."
    }
}

/// What happened to each item of a batch. Items fail one by one without stopping the rest.
struct BatchOutcome<Item: Sendable>: Sendable {
    var succeeded: [Item] = []
    var failed: [(item: Item, message: String)] = []

    var failedItems: [Item] { failed.map(\.item) }
}
