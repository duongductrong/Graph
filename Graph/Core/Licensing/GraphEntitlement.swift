import Foundation
import LicenseKit

/// Capability identifiers gated by Graph Pro.
///
/// Named after capabilities rather than pricing tiers so pricing changes on
/// Polar never require auditing feature call sites. Core Git functionality
/// (Commit Graph, Diff, Working Copy, Staging, Branches, Stashes, Blame,
/// Reflog, Submodules, Multi-tab workspace, and `graph open`) is always free.
enum GraphEntitlement: String, CaseIterable, Identifiable, Hashable, Sendable {
    case aiCommit = "ai.commit"
    case quickCommit = "workflow.quickCommit"
    case mergeResolver = "git.mergeResolver"
    case interactiveRebase = "git.interactiveRebase"
    case worktrees = "git.worktrees"
    case compare = "git.compare"
    case pullRequests = "pr.review"

    var id: String { rawValue }

    var entitlementID: EntitlementID { EntitlementID(rawValue: rawValue) }

    var title: String {
        switch self {
        case .aiCommit: "Local AI Commit Agents"
        case .quickCommit: "Quick Commit & Companion"
        case .mergeResolver: "3-Way Merge Conflict Resolver"
        case .interactiveRebase: "Visual Interactive Rebase"
        case .worktrees: "Git Worktrees Management"
        case .compare: "Branch & Commit Compare"
        case .pullRequests: "Pull Requests & Review"
        }
    }

    var summary: String {
        switch self {
        case .aiCommit:
            "Commit messages and split suggestions from Claude Code, Codex, and other local CLIs."
        case .quickCommit:
            "Commit from anywhere with a global shortcut, the menu bar, or the graph CLI."
        case .mergeResolver:
            "Resolve conflicts side by side across current, incoming, and base."
        case .interactiveRebase:
            "Reorder, squash, reword, and drop commits without editing a todo file."
        case .worktrees:
            "Work on several branches at once in parallel checkouts."
        case .compare:
            "Compare any two branches, tags, or commits in one window."
        case .pullRequests:
            "Inspect pull requests and review diffs natively inside Graph."
        }
    }

    /// Short promise shown under the title in upgrade sheets.
    var tagline: String {
        switch self {
        case .aiCommit: "Messages from your local CLI."
        case .quickCommit: "Commit from anywhere."
        case .mergeResolver: "Ours, theirs, and base."
        case .interactiveRebase: "Drag to reorder and squash."
        case .worktrees: "Many branches, one repo."
        case .compare: "Any two refs, one window."
        case .pullRequests: "Review pull requests inside Graph."
        }
    }

    var symbol: String {
        switch self {
        case .aiCommit: "sparkles"
        case .quickCommit: "bolt.fill"
        case .mergeResolver: "arrow.triangle.merge"
        case .interactiveRebase: "arrow.up.arrow.down.circle"
        case .worktrees: "square.stack.3d.up"
        case .compare: "arrow.left.arrow.right.square"
        case .pullRequests: "arrow.triangle.pull"
        }
    }

    /// Capabilities currently shipped in this build (shown in upgrade sheets).
    static var shippedProFeatures: [GraphEntitlement] {
        [.aiCommit, .quickCommit, .mergeResolver, .interactiveRebase, .worktrees, .compare]
    }

    /// Full entitlement set granted by every Graph Pro license and Pro Trial.
    static var proEntitlementSet: EntitlementSet {
        EntitlementSet(allCases.map { Entitlement(id: $0.entitlementID) })
    }
}
