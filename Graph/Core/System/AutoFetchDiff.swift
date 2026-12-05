import Foundation

/// Detected upstream change after a background fetch.
struct AutoFetchUpdate: Equatable, Sendable {
    let repoPath: String
    let repoName: String
    let branch: String
    let upstream: String
    let upstreamSHA: String
    let newCommitCount: Int
    let totalBehind: Int

    var title: String { "\(repoName) · \(branch)" }

    var body: String {
        let noun = newCommitCount == 1 ? "new commit" : "new commits"
        if totalBehind > newCommitCount {
            return "\(newCommitCount) \(noun) on \(upstream) (\(totalBehind) behind total)"
        }
        return "\(newCommitCount) \(noun) on \(upstream)"
    }
}

/// Pure Foundation comparison and deduplication of upstream updates across background fetches.
struct AutoFetchTracker: Sendable {
    /// Last upstream commit SHA we already notified for, keyed by canonical repository path.
    private(set) var lastNotifiedUpstreamSHA: [String: String] = [:]

    /// Compares pre-fetch and post-fetch state and returns an `AutoFetchUpdate` only when the current branch's
    /// upstream moved forward with new commits that have not been notified yet.
    mutating func evaluate(
        repoPath: String,
        repoName: String,
        beforeStatus: WorkingTreeStatus,
        afterStatus: WorkingTreeStatus,
        beforeRefs: [GitRef],
        afterRefs: [GitRef]
    ) -> AutoFetchUpdate? {
        guard let branch = afterStatus.branch,
              let upstream = afterStatus.upstream,
              afterStatus.behind > 0 else { return nil }

        let upstreamRef = afterRefs.first { $0.kind == .remoteBranch && $0.name == upstream }
        let previousUpstreamRef = beforeRefs.first { $0.kind == .remoteBranch && $0.name == upstream }
        let targetSHA = upstreamRef?.target ?? ""
        guard !targetSHA.isEmpty else { return nil }

        // Only notify when the upstream tip actually changed since before this fetch.
        if previousUpstreamRef?.target == targetSHA { return nil }

        // Deduplicate against already-notified upstream SHAs for this repository.
        if lastNotifiedUpstreamSHA[repoPath] == targetSHA { return nil }

        let delta: Int
        if beforeStatus.branch == branch && beforeStatus.upstream == upstream {
            delta = max(1, afterStatus.behind - beforeStatus.behind)
        } else {
            delta = afterStatus.behind
        }

        lastNotifiedUpstreamSHA[repoPath] = targetSHA
        return AutoFetchUpdate(
            repoPath: repoPath,
            repoName: repoName,
            branch: branch,
            upstream: upstream,
            upstreamSHA: targetSHA,
            newCommitCount: delta,
            totalBehind: afterStatus.behind
        )
    }

    mutating func reset(repoPath: String? = nil) {
        if let repoPath {
            lastNotifiedUpstreamSHA.removeValue(forKey: repoPath)
        } else {
            lastNotifiedUpstreamSHA.removeAll()
        }
    }
}
