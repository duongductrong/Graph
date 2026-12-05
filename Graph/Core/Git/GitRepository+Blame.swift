import Foundation

extension GitRepository {
    /// Runs `git blame --porcelain -M -C` (and `-w` when `ignoreWhitespace` is true) on `path` at `revision`.
    /// Passing `nil` for `revision` blames the working-tree file against `HEAD`.
    func blame(path: String, revision: String? = nil, ignoreWhitespace: Bool = true) async throws -> BlameDocument {
        var args = ["blame", "--porcelain", "-M", "-C"]
        if ignoreWhitespace { args.append("-w") }
        if let revision, !revision.isEmpty {
            args.append(revision)
        }
        args += ["--", path]
        let out = try await raw(args)
        return BlameParser.parse(out, path: path, revision: revision)
    }
}
