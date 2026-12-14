import Foundation

extension GitRepository {
    /// Every worktree of the repository, main one first. The one at `url` is flagged `isCurrent`.
    func worktrees() async throws -> [GitWorktree] {
        let out = try await raw(["worktree", "list", "--porcelain", "-z"])
        let current = Self.canonicalPath(url.path)
        return Self.parseWorktrees(out).map {
            var worktree = $0
            worktree.isCurrent = Self.canonicalPath(worktree.path) == current
            return worktree
        }
    }

    /// Parses `git worktree list --porcelain -z`: NUL-terminated attributes, an empty one closing each record.
    static func parseWorktrees(_ out: String) -> [GitWorktree] {
        var result: [GitWorktree] = []
        var current: GitWorktree?
        for line in out.components(separatedBy: "\0") {
            if line.isEmpty {
                if let done = current { result.append(done) }
                current = nil
                continue
            }
            let space = line.firstIndex(of: " ")
            let key = String(line[..<(space ?? line.endIndex)])
            let value = space.map { String(line[line.index(after: $0)...]) } ?? ""
            if key == "worktree" {
                current = GitWorktree(path: value, isMain: result.isEmpty)
                continue
            }
            switch key {
            case "HEAD": current?.head = value
            case "branch": current?.branch = value.hasPrefix("refs/heads/") ? String(value.dropFirst("refs/heads/".count)) : value
            case "bare": current?.isBare = true
            case "locked": current?.lockReason = value
            case "prunable": current?.prunableReason = value
            default: break
            }
        }
        if let current { result.append(current) }
        return result
    }

    /// Resolves symlinks so paths from git (`/private/tmp/…`) compare equal to paths from the file system (`/tmp/…`).
    /// A missing folder (just removed, or prunable) resolves through its closest existing parent.
    static func canonicalPath(_ path: String) -> String {
        let url = URL(fileURLWithPath: path)
        if FileManager.default.fileExists(atPath: path) || url.path == "/" {
            return url.resolvingSymlinksInPath().standardizedFileURL.path
        }
        let parent = canonicalPath(url.deletingLastPathComponent().path)
        return (parent as NSString).appendingPathComponent(url.lastPathComponent)
    }

    /// What a new worktree has checked out.
    enum WorktreeSource: Equatable, Sendable {
        case existingBranch(String)
        /// Creates `name` at `start`; `track` makes `start` (a remote branch) its upstream.
        case newBranch(name: String, start: String, track: Bool)
        case detached(String)
    }

    func addWorktree(at path: String, source: WorktreeSource) async throws {
        var args = ["worktree", "add"]
        switch source {
        case .existingBranch(let branch):
            args += ["--", path, branch]
        case .newBranch(let name, let start, let track):
            args += ["-b", name]
            if track { args.append("--track") }
            args += ["--", path, start]
        case .detached(let revision):
            args += ["--detach", "--", path, revision]
        }
        _ = try await raw(args)
    }

    /// Deletes the worktree's folder; its branch is kept. `force` also discards uncommitted and untracked files.
    func removeWorktree(at path: String, force: Bool = false) async throws {
        _ = try await raw(["worktree", "remove"] + (force ? ["--force"] : []) + ["--", path])
    }

    func lockWorktree(at path: String) async throws { _ = try await raw(["worktree", "lock", "--", path]) }
    func unlockWorktree(at path: String) async throws { _ = try await raw(["worktree", "unlock", "--", path]) }

    /// Forgets every worktree whose folder no longer exists (locked ones are kept).
    func pruneWorktrees() async throws { _ = try await raw(["worktree", "prune"]) }

    /// Whether this working tree has staged, unstaged or untracked changes.
    func hasUncommittedChanges() async throws -> Bool {
        try await !rawData(["status", "--porcelain", "--untracked-files=normal"]).isEmpty
    }
}
