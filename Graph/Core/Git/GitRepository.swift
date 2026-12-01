import Foundation

/// High-level async API on top of the git CLI. Stateless apart from the path; safe to use from any task.
struct GitRepository: Sendable {
    let url: URL
    private let git: GitRunner

    var name: String { url.lastPathComponent }

    init(url: URL) {
        self.url = url
        self.git = GitRunner(workingDirectory: url)
    }

    /// Resolves the top-level working tree for any folder inside a repository.
    static func open(_ folder: URL) async throws -> GitRepository {
        let top = try await GitRunner(workingDirectory: folder).run(["rev-parse", "--show-toplevel"])
        return GitRepository(url: URL(fileURLWithPath: top.trimmingCharacters(in: .whitespacesAndNewlines)))
    }

    func raw(_ args: [String], allowedExitCodes: Set<Int32> = [0]) async throws -> String {
        try await git.run(args, allowedExitCodes: allowedExitCodes)
    }

    // MARK: - History

    private static let fieldSep = "\u{1f}"
    private static let recordSep = "\u{1e}"

    /// Commits in topological order. `all` includes every ref (local, remote, tags).
    func log(limit: Int = 2000, all: Bool = true, includeRemotes: Bool = true, ref: String? = nil, path: String? = nil, follow: Bool = false) async throws -> [Commit] {
        var args = ["log", "--topo-order", "-n", String(limit),
                    "--format=%H\u{1f}%P\u{1f}%an\u{1f}%ae\u{1f}%at\u{1f}%s\u{1f}%b\u{1e}"]
        if let ref { args.append(ref) }
        else if all {
            args += includeRemotes ? ["--branches", "--tags", "--remotes"] : ["--branches", "--tags"]
            args.append("HEAD")
        }
        if follow { args.append("--follow") }
        if let path { args += ["--", path] }
        let out = try await git.run(args, allowedExitCodes: [0, 128])
        return Self.parseLog(out)
    }

    static func parseLog(_ out: String) -> [Commit] {
        out.components(separatedBy: recordSep).compactMap { rec in
            let r = rec.trimmingCharacters(in: .newlines)
            guard !r.isEmpty else { return nil }
            let f = r.components(separatedBy: fieldSep)
            guard f.count >= 7 else { return nil }
            return Commit(id: f[0],
                          parents: f[1].split(separator: " ").map(String.init),
                          authorName: f[2], authorEmail: f[3],
                          date: Date(timeIntervalSince1970: TimeInterval(f[4]) ?? 0),
                          subject: f[5],
                          body: f[6].trimmingCharacters(in: .whitespacesAndNewlines))
        }
    }

    func commit(_ sha: String) async throws -> Commit? {
        try await log(limit: 1, all: false, ref: sha).first
    }

    /// Files changed by a commit (relative to its first parent; root commits vs empty tree).
    func commitFiles(_ sha: String) async throws -> [CommitFile] {
        let nameStatus = try await git.run(["show", "--format=", "--name-status", "-M", "--first-parent", sha])
        let numstat = try await git.run(["show", "--format=", "--numstat", "-M", "--first-parent", sha])
        var stats: [String: (Int, Int)] = [:]
        for line in numstat.split(separator: "\n") {
            let p = line.split(separator: "\t", maxSplits: 2).map(String.init)
            guard p.count == 3 else { continue }
            let path = p[2].contains(" => ") ? Self.resolveRenamePath(p[2]) : p[2]
            stats[path] = (Int(p[0]) ?? 0, Int(p[1]) ?? 0)
        }
        return nameStatus.split(separator: "\n").compactMap { line in
            let p = line.split(separator: "\t").map(String.init)
            guard p.count >= 2, let c = p[0].first else { return nil }
            let status = FileStatusCode(rawValue: c) ?? .modified
            let path = p.count >= 3 ? p[2] : p[1]
            let s = stats[path] ?? (0, 0)
            return CommitFile(path: path, oldPath: p.count >= 3 ? p[1] : nil, status: status, additions: s.0, deletions: s.1)
        }
    }

    /// `dir/{a => b}/file` → `dir/b/file`
    static func resolveRenamePath(_ s: String) -> String {
        if let open = s.firstIndex(of: "{"), let close = s.firstIndex(of: "}") {
            let inner = s[s.index(after: open)..<close]
            let newPart = inner.components(separatedBy: " => ").last ?? ""
            let joined = String(s[..<open]) + newPart + String(s[s.index(after: close)...])
            return joined.replacingOccurrences(of: "//", with: "/")
        }
        return s.components(separatedBy: " => ").last ?? s
    }

    // MARK: - Refs

    func refs() async throws -> [GitRef] {
        let out = try await git.run(["for-each-ref",
            "--format=%(refname)\u{1f}%(refname:short)\u{1f}%(objectname)\u{1f}%(*objectname)\u{1f}%(HEAD)\u{1f}%(upstream:short)\u{1f}%(upstream:track,nobracket)",
            "refs/heads", "refs/remotes", "refs/tags"])
        return out.split(separator: "\n").compactMap { line in
            let f = line.components(separatedBy: Self.fieldSep)
            guard f.count >= 7 else { return nil }
            let full = f[0]
            if full.hasSuffix("/HEAD") { return nil }
            let kind: RefKind = full.hasPrefix("refs/heads/") ? .localBranch : full.hasPrefix("refs/remotes/") ? .remoteBranch : .tag
            let target = f[3].isEmpty ? f[2] : f[3]   // peel annotated tags
            var ahead = 0, behind = 0
            for part in f[6].components(separatedBy: ", ") {
                let kv = part.split(separator: " ")
                if kv.count == 2 {
                    if kv[0] == "ahead" { ahead = Int(kv[1]) ?? 0 }
                    if kv[0] == "behind" { behind = Int(kv[1]) ?? 0 }
                }
            }
            return GitRef(fullName: full, name: f[1], kind: kind, target: target,
                          isCurrent: f[4] == "*", upstream: f[5].isEmpty ? nil : f[5], ahead: ahead, behind: behind)
        }
    }

    func headSHA() async throws -> String? {
        let s = try await git.run(["rev-parse", "HEAD"], allowedExitCodes: [0, 128]).trimmingCharacters(in: .whitespacesAndNewlines)
        return s.count == 40 ? s : nil
    }

    func currentBranch() async throws -> String? {
        let s = try await git.run(["symbolic-ref", "--short", "-q", "HEAD"], allowedExitCodes: [0, 1, 128])
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return s.isEmpty ? nil : s
    }

    func remotes() async throws -> [String] {
        try await git.run(["remote"]).split(separator: "\n").map(String.init)
    }

    func stashes() async throws -> [Stash] {
        let out = try await git.run(["stash", "list", "--format=%gd\u{1f}%H\u{1f}%at\u{1f}%s"])
        return out.split(separator: "\n").compactMap { line in
            let f = line.components(separatedBy: Self.fieldSep)
            guard f.count >= 4 else { return nil }
            return Stash(ref: f[0], sha: f[1], message: f[3], date: Date(timeIntervalSince1970: TimeInterval(f[2]) ?? 0))
        }
    }

    // MARK: - Status

    func status() async throws -> WorkingTreeStatus {
        let out = try await git.run(["status", "--porcelain=v2", "--branch", "-z", "--untracked-files=all"])
        var st = Self.parseStatus(out)
        let gitDir = try await git.run(["rev-parse", "--git-dir"]).trimmingCharacters(in: .whitespacesAndNewlines)
        let gd = gitDir.hasPrefix("/") ? URL(fileURLWithPath: gitDir) : url.appendingPathComponent(gitDir)
        let fm = FileManager.default
        st.mergeInProgress = fm.fileExists(atPath: gd.appendingPathComponent("MERGE_HEAD").path)
        st.rebaseInProgress = fm.fileExists(atPath: gd.appendingPathComponent("rebase-merge").path)
            || fm.fileExists(atPath: gd.appendingPathComponent("rebase-apply").path)
        // line counts
        let unstagedNum = try await git.run(["diff", "--numstat"])
        let stagedNum = try await git.run(["diff", "--cached", "--numstat"])
        func apply(_ num: String, to list: inout [FileChange]) {
            var map: [String: (Int, Int)] = [:]
            for l in num.split(separator: "\n") {
                let p = l.split(separator: "\t", maxSplits: 2).map(String.init)
                if p.count == 3 { map[Self.resolveRenamePath(p[2])] = (Int(p[0]) ?? 0, Int(p[1]) ?? 0) }
            }
            for i in list.indices { if let s = map[list[i].path] { list[i].additions = s.0; list[i].deletions = s.1 } }
        }
        apply(unstagedNum, to: &st.unstaged)
        apply(stagedNum, to: &st.staged)
        return st
    }

    static func parseStatus(_ out: String) -> WorkingTreeStatus {
        var st = WorkingTreeStatus()
        var entries = out.components(separatedBy: "\0")[...]
        while let entry = entries.popFirst() {
            guard !entry.isEmpty else { continue }
            if entry.hasPrefix("# branch.head ") {
                let b = String(entry.dropFirst("# branch.head ".count)); st.branch = b == "(detached)" ? nil : b
            } else if entry.hasPrefix("# branch.upstream ") {
                st.upstream = String(entry.dropFirst("# branch.upstream ".count))
            } else if entry.hasPrefix("# branch.ab ") {
                let p = entry.dropFirst("# branch.ab ".count).split(separator: " ")
                if p.count == 2 { st.ahead = Int(p[0].dropFirst()) ?? 0; st.behind = Int(p[1].dropFirst()) ?? 0 }
            } else if entry.hasPrefix("1 ") || entry.hasPrefix("2 ") {
                let isRename = entry.hasPrefix("2 ")
                let parts = entry.split(separator: " ", maxSplits: isRename ? 9 : 8, omittingEmptySubsequences: false).map(String.init)
                guard parts.count >= (isRename ? 10 : 9) else { continue }
                let xy = Array(parts[1])
                let path = parts.last!
                var oldPath: String? = nil
                if isRename { oldPath = entries.popFirst() }
                if xy[0] != "." { st.staged.append(FileChange(path: path, oldPath: oldPath, status: FileStatusCode(rawValue: xy[0]) ?? .modified, staged: true)) }
                if xy[1] != "." { st.unstaged.append(FileChange(path: path, oldPath: oldPath, status: FileStatusCode(rawValue: xy[1]) ?? .modified, staged: false)) }
            } else if entry.hasPrefix("u ") {
                let parts = entry.split(separator: " ", maxSplits: 10, omittingEmptySubsequences: false).map(String.init)
                if let path = parts.last { st.conflicted.append(FileChange(path: path, oldPath: nil, status: .unmerged, staged: false)) }
            } else if entry.hasPrefix("? ") {
                st.unstaged.append(FileChange(path: String(entry.dropFirst(2)), oldPath: nil, status: .untracked, staged: false))
            }
        }
        return st
    }

    // MARK: - Diff

    /// Unified diff text for a source. `context` lines of context (use a large value to get the full file).
    func diff(_ source: DiffSource, context: Int = 3, ignoreWhitespace: Bool = false) async throws -> String {
        var args = ["diff", "--no-ext-diff", "--no-color", "-M", "-U\(context)"]
        if ignoreWhitespace { args.append("-w") }
        switch source {
        case .workingTree(let path):
            // Untracked files: diff against /dev/null.
            let tracked = try await git.run(["ls-files", "--error-unmatch", "--", path], allowedExitCodes: [0, 1])
            if tracked.isEmpty {
                return try await git.run(["diff", "--no-color", "--no-index", "-U\(context)", "--", "/dev/null", path], allowedExitCodes: [0, 1])
            }
            args += ["--", path]
        case .staged(let path):
            args += ["--cached", "--", path]
        case .commit(let sha, let path):
            let parents = try await commit(sha)?.parents ?? []
            if let p = parents.first { args += [p, sha, "--", path] }
            else { args = ["show", "--format=", "--no-color", "-U\(context)", sha, "--", path] }
        case .compare(let a, let b, let path):
            args += [a, b, "--", path]
        }
        return try await git.run(args)
    }

    /// File contents at a revision (`nil` = working tree, ":" = index, ":1:"/":2:"/":3:" = merge stages).
    func fileContents(path: String, revision: String?) async throws -> String {
        guard let revision else {
            let data = (try? Data(contentsOf: url.appendingPathComponent(path))) ?? Data()
            return String(decoding: data, as: UTF8.self)
        }
        let spec = revision.hasPrefix(":") ? "\(revision)\(path)" : "\(revision):\(path)"
        return try await git.run(["show", spec], allowedExitCodes: [0, 128])
    }

    /// Commits that touched a path (follows renames).
    func fileHistory(path: String, limit: Int = 300) async throws -> [Commit] {
        try await log(limit: limit, all: false, ref: "HEAD", path: path, follow: true)
    }

    // MARK: - Working copy

    func stage(_ paths: [String]) async throws { try await git.run(["add", "--"] + paths) }
    func stageAll() async throws { try await git.run(["add", "-A"]) }
    func unstage(_ paths: [String]) async throws {
        if try await headSHA() == nil { try await git.run(["rm", "--cached", "-r", "--"] + paths) }
        else { try await git.run(["reset", "-q", "HEAD", "--"] + paths) }
    }
    func unstageAll() async throws { try await git.run(["reset", "-q"], allowedExitCodes: [0, 128]) }

    func discard(_ changes: [FileChange]) async throws {
        let untracked = changes.filter { $0.status == .untracked }.map(\.path)
        let tracked = changes.filter { $0.status != .untracked }.map(\.path)
        if !tracked.isEmpty { try await git.run(["checkout", "--"] + tracked) }
        for p in untracked { try? FileManager.default.removeItem(at: url.appendingPathComponent(p)) }
    }

    func commit(message: String, amend: Bool = false) async throws {
        var args = ["commit", "-F", "-"]
        if amend { args.append("--amend") }
        try await git.run(args, stdin: message)
    }

    // MARK: - Branches / remotes

    func checkout(_ ref: String) async throws { try await git.run(["checkout", ref]) }

    /// Checks out a remote branch as a new local tracking branch.
    func checkoutRemote(_ remoteBranch: String) async throws {
        let local = remoteBranch.split(separator: "/").dropFirst().joined(separator: "/")
        try await git.run(["checkout", "-b", local, "--track", remoteBranch])
    }

    func createBranch(_ name: String, from start: String? = nil, checkout: Bool = true) async throws {
        if checkout { try await git.run(["checkout", "-b", name] + (start.map { [$0] } ?? [])) }
        else { try await git.run(["branch", name] + (start.map { [$0] } ?? [])) }
    }

    func deleteBranch(_ name: String, force: Bool = false) async throws {
        try await git.run(["branch", force ? "-D" : "-d", name])
    }

    func createTag(_ name: String, at sha: String) async throws { try await git.run(["tag", name, sha]) }

    func fetch() async throws { try await git.run(["fetch", "--all", "--prune"]) }
    func pull() async throws { try await git.run(["pull", "--ff", "--no-rebase"]) }
    func push(setUpstream branch: String? = nil) async throws {
        if let branch { try await git.run(["push", "-u", "origin", branch]) }
        else { try await git.run(["push"]) }
    }

    func merge(_ ref: String) async throws { try await git.run(["merge", "--no-edit", ref]) }
    func mergeAbort() async throws { try await git.run(["merge", "--abort"]) }
    func cherryPick(_ sha: String) async throws { try await git.run(["cherry-pick", sha]) }
    func revert(_ sha: String) async throws { try await git.run(["revert", "--no-edit", sha]) }
    func reset(to sha: String, mode: String = "--mixed") async throws { try await git.run(["reset", mode, sha]) }

    // MARK: - Stash

    func stashPush(message: String? = nil, includeUntracked: Bool = true) async throws {
        var args = ["stash", "push"]
        if includeUntracked { args.append("-u") }
        if let message, !message.isEmpty { args += ["-m", message] }
        try await git.run(args)
    }
    func stashPop(_ ref: String = "stash@{0}") async throws { try await git.run(["stash", "pop", ref]) }
    func stashApply(_ ref: String) async throws { try await git.run(["stash", "apply", ref]) }
    func stashDrop(_ ref: String) async throws { try await git.run(["stash", "drop", ref]) }

    // MARK: - Merge conflicts

    /// Info about the in-progress merge: (ours sha, theirs sha, merge message).
    func mergeHeads() async throws -> (ours: String?, theirs: String?, message: String?) {
        let ours = try await headSHA()
        let theirs = try await git.run(["rev-parse", "-q", "--verify", "MERGE_HEAD"], allowedExitCodes: [0, 1, 128])
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let gitDir = try await git.run(["rev-parse", "--git-dir"]).trimmingCharacters(in: .whitespacesAndNewlines)
        let gd = gitDir.hasPrefix("/") ? URL(fileURLWithPath: gitDir) : url.appendingPathComponent(gitDir)
        let msg = try? String(contentsOf: gd.appendingPathComponent("MERGE_MSG"), encoding: .utf8)
        return (ours, theirs.isEmpty ? nil : theirs, msg?.components(separatedBy: "\n").first)
    }

    /// Writes resolved content to the working tree and stages it.
    func resolveConflict(path: String, content: String) async throws {
        try Data(content.utf8).write(to: url.appendingPathComponent(path))
        try await git.run(["add", "--", path])
    }
}
