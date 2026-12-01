import Foundation
import SwiftUI
import Observation

enum SidebarItem: Hashable {
    case changes
    case history
    case conflicts
    case branch(GitRef)
    case tag(GitRef)
    case stash(Stash)
}

struct Toast: Identifiable, Equatable {
    enum Kind { case info, success, error }
    let id = UUID()
    let kind: Kind
    let message: String
}

/// Main state for one open repository window.
@MainActor
@Observable
final class RepositoryStore {
    let repo: GitRepository

    var commits: [Commit] = []
    var refs: [GitRef] = []
    var stashes: [Stash] = []
    var status = WorkingTreeStatus()
    var headSHA: String?

    var sidebarSelection: SidebarItem? = .history
    var selectedCommitID: String?
    var showRemoteBranches = true
    var branchFilter: String? = nil        // nil = show all
    var searchText = ""

    var isLoading = false
    var busyOperation: String?             // "Fetching…" etc.
    var toast: Toast?

    /// Diff window request (opened from history / changes).
    var diffRequest: DiffSource?

    init(repo: GitRepository) {
        self.repo = repo
    }

    var name: String { repo.name }
    var localBranches: [GitRef] { refs.filter { $0.kind == .localBranch } }
    var remoteBranches: [GitRef] { refs.filter { $0.kind == .remoteBranch } }
    var tags: [GitRef] { refs.filter { $0.kind == .tag } }
    var currentBranch: GitRef? { refs.first { $0.isCurrent } }

    var selectedCommit: Commit? {
        guard let id = selectedCommitID else { return nil }
        return commits.first { $0.id == id }
    }

    // MARK: - Loading

    func reload() async {
        isLoading = true
        defer { isLoading = false }
        do {
            async let r = repo.refs()
            async let s = repo.status()
            async let st = repo.stashes()
            async let h = repo.headSHA()
            let (refs, status, stashes, head) = try await (r, s, st, h)
            self.refs = refs
            self.status = status
            self.stashes = stashes
            self.headSHA = head
            await reloadCommits()
            if !status.conflicted.isEmpty, sidebarSelection == .history || sidebarSelection == nil {
                sidebarSelection = .conflicts
            }
        } catch {
            show(error)
        }
    }

    func reloadCommits() async {
        do {
            var list: [Commit]
            if let filter = branchFilter {
                list = try await repo.log(all: false, ref: filter)
            } else {
                list = try await repo.log(all: true, includeRemotes: showRemoteBranches)
            }
            var byTarget: [String: [GitRef]] = [:]
            for ref in refs where showRemoteBranches || ref.kind != .remoteBranch {
                byTarget[ref.target, default: []].append(ref)
            }
            for i in list.indices { list[i].refs = byTarget[list[i].id] ?? [] }
            commits = list
        } catch {
            show(error)
        }
    }

    func refreshStatus() async {
        do { status = try await repo.status() } catch { show(error) }
    }

    // MARK: - Actions

    /// Runs a mutating git operation, shows progress + errors, then reloads.
    func perform(_ label: String, success: String? = nil, _ op: @escaping @Sendable (GitRepository) async throws -> Void) async {
        busyOperation = label
        defer { busyOperation = nil }
        do {
            try await op(repo)
            if let success { toast = Toast(kind: .success, message: success) }
        } catch {
            show(error)
        }
        await reload()
    }

    func show(_ error: Error) {
        toast = Toast(kind: .error, message: error.localizedDescription)
    }

    func info(_ message: String) {
        toast = Toast(kind: .info, message: message)
    }
}
