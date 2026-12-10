import Foundation

/// A recoverable destructive Git operation recorded before execution so it can be undone in one click.
enum UndoableAction: Identifiable, Hashable, Sendable {
    case reset(id: UUID = UUID(), previousSHA: String, targetSHA: String, branch: String?, date: Date = .now)
    case rebase(id: UUID = UUID(), previousSHA: String, branch: String?, summary: String, date: Date = .now)
    case deleteBranch(id: UUID = UUID(), name: String, sha: String, date: Date = .now)
    case dropStash(id: UUID = UUID(), sha: String, message: String, date: Date = .now)
    /// A branch that isn't checked out was pointed elsewhere (drag and drop).
    case moveBranch(id: UUID = UUID(), name: String, previousSHA: String, newSHA: String, date: Date = .now)
    /// Several branches deleted together from the sidebar; one Undo restores them all.
    case deleteBranches(id: UUID = UUID(), branches: [DeletedBranch], date: Date = .now)
    /// Several stashes dropped together, in the order they were dropped (highest index first).
    case dropStashes(id: UUID = UUID(), stashes: [DroppedStash], date: Date = .now)

    struct DeletedBranch: Hashable, Sendable {
        let name: String
        let sha: String
    }

    struct DroppedStash: Hashable, Sendable {
        let sha: String
        let message: String
    }

    var id: UUID {
        switch self {
        case .reset(let id, _, _, _, _),
             .rebase(let id, _, _, _, _),
             .deleteBranch(let id, _, _, _),
             .dropStash(let id, _, _, _),
             .moveBranch(let id, _, _, _, _),
             .deleteBranches(let id, _, _),
             .dropStashes(let id, _, _):
            id
        }
    }

    var date: Date {
        switch self {
        case .reset(_, _, _, _, let date),
             .rebase(_, _, _, _, let date),
             .deleteBranch(_, _, _, let date),
             .dropStash(_, _, _, let date),
             .moveBranch(_, _, _, _, let date),
             .deleteBranches(_, _, let date),
             .dropStashes(_, _, let date):
            date
        }
    }

    /// Short title for menu items (e.g. "Undo Reset to abc1234", "Undo Delete Branch “feat”").
    var menuTitle: String {
        switch self {
        case .reset(_, _, let target, _, _):
            return "Undo Reset to \(target.prefix(7))"
        case .rebase(_, _, _, let summary, _):
            return summary.isEmpty ? "Undo Rebase" : "Undo Rebase (\(summary))"
        case .deleteBranch(_, let name, _, _):
            return "Restore Branch “\(name)”"
        case .moveBranch(_, let name, let previous, _, _):
            return "Move “\(name)” Back to \(previous.prefix(7))"
        case .dropStash(_, _, let message, _):
            let short = message.isEmpty ? "Dropped Stash" : message
            return "Restore Stash “\(short.prefix(28))”"
        case .deleteBranches(_, let branches, _):
            return "Restore \(branches.count) Branches"
        case .dropStashes(_, let stashes, _):
            return "Restore \(stashes.count) Stashes"
        }
    }

    /// Human-readable description shown in the Reflog recovery banner and toasts.
    var summary: String {
        switch self {
        case .reset(_, let prev, let target, let branch, _):
            let on = branch.map { " on \($0)" } ?? ""
            return "Reset\(on) from \(prev.prefix(7)) to \(target.prefix(7))"
        case .rebase(_, let prev, let branch, _, _):
            let on = branch.map { " on \($0)" } ?? ""
            return "Rebased\(on) from \(prev.prefix(7))"
        case .deleteBranch(_, let name, let sha, _):
            return "Deleted branch “\(name)” (\(sha.prefix(7)))"
        case .dropStash(_, let sha, let message, _):
            return "Dropped stash (\(sha.prefix(7))): \(message)"
        case .moveBranch(_, let name, let previous, let new, _):
            return "Moved branch “\(name)” from \(previous.prefix(7)) to \(new.prefix(7))"
        case .deleteBranches(_, let branches, _):
            return "Deleted \(branches.count) branches: \(branches.map(\.name).joined(separator: ", "))"
        case .dropStashes(_, let stashes, _):
            return "Dropped \(stashes.count) stashes"
        }
    }

    var restoredToastMessage: String {
        switch self {
        case .reset(_, let prev, _, _, _):
            "Restored HEAD to \(prev.prefix(7))"
        case .rebase(_, let prev, _, _, _):
            "Undid rebase — restored to \(prev.prefix(7))"
        case .deleteBranch(_, let name, _, _):
            "Restored branch “\(name)”"
        case .dropStash:
            "Restored dropped stash"
        case .moveBranch(_, let name, let previous, _, _):
            "Moved “\(name)” back to \(previous.prefix(7))"
        case .deleteBranches(_, let branches, _):
            "Restored \(branches.count) branches"
        case .dropStashes(_, let stashes, _):
            "Restored \(stashes.count) stashes"
        }
    }

    var targetSHA: String {
        switch self {
        case .reset(_, let prev, _, _, _): prev
        case .rebase(_, let prev, _, _, _): prev
        case .deleteBranch(_, _, let sha, _): sha
        case .dropStash(_, let sha, _, _): sha
        case .moveBranch(_, _, let previous, _, _): previous
        case .deleteBranches(_, let branches, _): branches.first?.sha ?? ""
        case .dropStashes(_, let stashes, _): stashes.first?.sha ?? ""
        }
    }
}

/// Bounded LIFO stack of recoverable actions for one repository session.
struct UndoStack: Equatable, Sendable {
    private let limit: Int
    private(set) var items: [UndoableAction] = []

    init(limit: Int = 20) {
        self.limit = max(1, limit)
    }

    var isEmpty: Bool { items.isEmpty }
    var latest: UndoableAction? { items.last }

    mutating func push(_ action: UndoableAction) {
        items.append(action)
        if items.count > limit {
            items.removeFirst(items.count - limit)
        }
    }

    @discardableResult
    mutating func pop() -> UndoableAction? {
        items.popLast()
    }

    mutating func remove(id: UUID) {
        items.removeAll { $0.id == id }
    }

    mutating func clear() {
        items.removeAll()
    }
}
