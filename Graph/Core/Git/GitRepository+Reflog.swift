import Foundation

extension GitRepository {
    /// Returns reflog entries for `ref` (defaults to `"HEAD"`), newest first.
    func reflog(ref: String = "HEAD", limit: Int = 200) async throws -> [ReflogEntry] {
        let out = try await raw([
            "log", "-g", "-n", String(limit), "--date=unix",
            "--format=%H\u{1f}%gd\u{1f}%gs\u{1f}%an\u{1f}%s\u{1f}%ct\u{1e}",
            ref,
        ], allowedExitCodes: [0, 128])
        return ReflogParser.parse(out, ref: ref)
    }

    /// Restores a previously deleted branch pointing at `sha` (without checking it out).
    func restoreBranch(name: String, at sha: String) async throws {
        _ = try await raw(["branch", name, sha])
    }

    /// Re-attaches a previously dropped stash commit SHA back onto `refs/stash`.
    func restoreDroppedStash(sha: String, message: String) async throws {
        let label = message.trimmingCharacters(in: .whitespacesAndNewlines)
        var args = ["stash", "store"]
        if !label.isEmpty {
            args += ["-m", label]
        }
        args.append(sha)
        _ = try await raw(args)
    }
}
