import Foundation

/// A recoverable destructive Git operation recorded before execution so it can be undone in one click.
enum UndoableAction: Identifiable, Hashable, Sendable {
    case reset(id: UUID = UUID(), previousSHA: String, targetSHA: String, branch: String?, date: Date = .now)
    case rebase(id: UUID = UUID(), previousSHA: String, branch: String?, summary: String, date: Date = .now)
    case deleteBranch(id: UUID = UUID(), name: String, sha: String, date: Date = .now)
    case dropStash(id: UUID = UUID(), sha: String, message: String, date: Date = .now)

    var id: UUID {
        switch self {
        case .reset(let id, _, _, _, _),
             .rebase(let id, _, _, _, _),
             .deleteBranch(let id, _, _, _),
             .dropStash(let id, _, _, _):
            id
        }
    }

    var date: Date {
        switch self {
        case .reset(_, _, _, _, let date),
             .rebase(_, _, _, _, let date),
             .deleteBranch(_, _, _, let date),
             .dropStash(_, _, _, let date):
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
        case .dropStash(_, _, let message, _):
            let short = message.isEmpty ? "Dropped Stash" : message
            return "Restore Stash “\(short.prefix(28))”"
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
        }
    }

    var targetSHA: String {
        switch self {
        case .reset(_, let prev, _, _, _): prev
        case .rebase(_, let prev, _, _, _): prev
        case .deleteBranch(_, _, let sha, _): sha
        case .dropStash(_, let sha, _, _): sha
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
