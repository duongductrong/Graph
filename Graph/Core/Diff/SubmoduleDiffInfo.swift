import Foundation

/// How a submodule gitlink changed between side A and side B.
enum SubmoduleDiffDirection: String, Equatable, Sendable {
    case added
    case removed
    case fastForward
    case rewound
    case diverged
    case dirtyOnly
    case unchanged
}

/// Compact metadata for a commit referenced by a submodule gitlink diff.
struct SubmoduleCommitSummary: Identifiable, Hashable, Sendable {
    var id: String { sha }
    let sha: String
    let subject: String
    let authorName: String
    let date: Date

    var shortSHA: String { String(sha.prefix(8)) }
}

/// Rich diff representation for a Git submodule (mode `160000` gitlink).
struct SubmoduleDiffPayload: Equatable, Sendable {
    let path: String
    let url: String?
    let oldSHA: String?
    let newSHA: String?
    let oldCommit: SubmoduleCommitSummary?
    let newCommit: SubmoduleCommitSummary?
    let commits: [SubmoduleCommitSummary]
    let direction: SubmoduleDiffDirection
    let isDirty: Bool
    let hasUntracked: Bool
    let isUninitialized: Bool

    var displayName: String { (path as NSString).lastPathComponent }

    var statusLabel: String {
        if isUninitialized { return "Uninitialized" }
        switch direction {
        case .added: return "Added"
        case .removed: return "Removed"
        case .fastForward: return "Updated"
        case .rewound: return "Rewound"
        case .diverged: return "Diverged"
        case .dirtyOnly: return "Dirty Working Tree"
        case .unchanged: return "Unchanged"
        }
    }

    var deltaLabel: String? {
        if isUninitialized { return nil }
        switch direction {
        case .fastForward where !commits.isEmpty:
            return "+\(commits.count) commit\(commits.count == 1 ? "" : "s")"
        case .rewound where !commits.isEmpty:
            return "−\(commits.count) commit\(commits.count == 1 ? "" : "s")"
        case .diverged where !commits.isEmpty:
            return "\(commits.count) commit\(commits.count == 1 ? "" : "s")"
        case .dirtyOnly:
            if isDirty && hasUntracked { return "Modified & untracked" }
            if hasUntracked { return "Untracked files" }
            return "Uncommitted changes"
        default:
            return nil
        }
    }
}
