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
            "Generate commit messages, change summaries, and split suggestions with Claude Code, Codex, Gemini CLI, OpenCode, or custom local CLIs."
        case .quickCommit:
            "Summon the floating Quick Commit panel via global shortcut, menu bar companion, or `graph quick` / `graph commit`."
        case .mergeResolver:
            "Resolve merge conflicts visually across Current (A), Live Result, and Incoming (B) with Base comparison."
        case .interactiveRebase:
            "Reorder, squash, fixup, reword, and drop commits visually without wrestling with editor scripts."
        case .worktrees:
            "Create, switch, and manage parallel Git worktrees for multi-branch and multi-agent workflows."
        case .compare:
            "Compare any two branches, tags, or commits side by side in a dedicated multi-file window."
        case .pullRequests:
            "Inspect pull requests and review diffs natively inside Graph."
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
