import Foundation

/// A concrete version of a file that can be shown in pane A or B.
enum DiffRevision: Hashable, Sendable, Codable {
    case workingTree
    case index
    case commit(String)
    case tree(String)
    case blob(String)
    case empty

    var label: String {
        switch self {
        case .workingTree: "Working Copy"
        case .index: "Index"
        case .commit(let sha): String(sha.prefix(8))
        case .tree(let oid): "Tree \(oid.prefix(8))"
        case .blob(let oid): "Blob \(oid.prefix(8))"
        case .empty: "Empty"
        }
    }
    var commitID: String? { if case .commit(let s) = self { return s } else { return nil } }
}

struct DiffSide: Hashable, Sendable, Codable {
    var revision: DiffRevision
    var path: String
    var fileName: String { (path as NSString).lastPathComponent }
}

/// Info about one side after loading.
struct DiffSideInfo: Sendable, Equatable {
    var exists: Bool
    var lineCount: Int
}

enum DiffLoadResult: Sendable {
    case document(DiffDocument, a: DiffSideInfo, b: DiffSideInfo)
    case binary(BinaryDiffPayload)
    case svg(DiffDocument, a: DiffSideInfo, b: DiffSideInfo, binary: BinaryDiffPayload)
    case submodule(SubmoduleDiffPayload)
    case notFound
    case failed(String)
}

enum DiffLoader {
    /// Lines above which the in-process diff is skipped in favour of git's own diff.
    static let largeFileLineLimit = 40_000

    /// Resolves the A/B sides for a diff source (commit parents, HEAD, renames).
    static func sides(for source: DiffSource, repo: GitRepository) async -> (DiffSide, DiffSide) {
        switch source {
        case .workingTree(let p):
            return (DiffSide(revision: .index, path: p), DiffSide(revision: .workingTree, path: p))
        case .staged(let p):
            let head = try? await repo.headSHA()
            return (DiffSide(revision: head.map { .commit($0) } ?? .empty, path: p), DiffSide(revision: .index, path: p))
        case .commit(let sha, let p):
            return await previousSides(of: sha, path: p, repo: repo)
        case .compare(let a, let b, let p, let oldPath):
            return (DiffSide(revision: revision(a), path: oldPath ?? p), DiffSide(revision: revision(b), path: p))
        case .snapshots(let a, let b):
            return (a, b)
        }
    }

    /// Sides for "commit vs its first parent" (follows a rename inside that commit).
    static func previousSides(of sha: String, path p: String, repo: GitRepository) async -> (DiffSide, DiffSide) {
        let commit = try? await repo.commit(sha)
        let full = commit?.id ?? sha
        var oldPath = p
        if let files = try? await repo.commitFiles(full), let f = files.first(where: { $0.path == p }), let op = f.oldPath {
            oldPath = op
        }
        let a: DiffRevision = commit?.parents.first.map { .commit($0) } ?? .empty
        return (DiffSide(revision: a, path: oldPath), DiffSide(revision: .commit(full), path: p))
    }

    private static func revision(_ s: String) -> DiffRevision {
        switch s {
        case "": .workingTree
        case ":": .index
        default: .commit(s)
        }
    }

    /// Returns raw bytes + metadata for one side, or `.missing` when absent.
    static func blob(_ side: DiffSide, repo: GitRepository,
                     maxBytes: Int64 = BinaryDiffPayload.defaultMaxPreviewBytes,
                     computeSHA256: Bool = false) async throws -> BinarySideData {
        switch side.revision {
        case .empty:
            return .missing
        case .workingTree:
            return try await repo.fileBlob(path: side.path, revision: nil, maxBytes: maxBytes, computeSHA256: computeSHA256)
        case .index:
            return try await repo.fileBlob(path: side.path, revision: ":", maxBytes: maxBytes, computeSHA256: computeSHA256)
        case .commit(let sha):
            return try await repo.fileBlob(path: side.path, revision: sha, maxBytes: maxBytes, computeSHA256: computeSHA256)
        case .tree(let oid):
            guard let tree = GitObjectID(oid) else { throw GitInspectionError.invalidOutput("tree object") }
            let entry = try await repo.snapshotTree(tree, path: GitPath(side.path)).first
            return try await repo.snapshotBlob(entry?.object, mode: entry?.mode ?? "000000", maxBytes: maxBytes)
        case .blob(let oid):
            guard let object = GitObjectID(oid) else { throw GitInspectionError.invalidOutput("blob object") }
            return try await repo.snapshotBlob(object, maxBytes: maxBytes)
        }
    }

    static func isBinary(_ s: String) -> Bool {
        var n = 0
        for u in s.utf8 {
            if u == 0 { return true }
            n += 1
            if n > 8000 { break }
        }
        return false
    }

    /// Loads and diffs the two sides.
    ///
    /// Highlighting is the slowest step, so when part of it isn't cached and `preview` is given, the finished diff
    /// is handed to `preview` first without (or with only the cached) syntax colours, and the fully highlighted
    /// result is returned afterwards.
    static func load(repo: GitRepository, a: DiffSide, b: DiffSide, ignoreWhitespace: Bool, highlight: Bool = false,
                     preloadedBlobs: (BinarySideData, BinarySideData)? = nil,
                     preloadedPatch: FileDiffPatch? = nil,
                     preview: (@MainActor (DiffLoadResult) async -> Void)? = nil) async -> DiffLoadResult {
        do {
            let blobA: BinarySideData
            let blobB: BinarySideData
            if let preloadedBlobs {
                (blobA, blobB) = preloadedBlobs
            } else {
                async let ba = blob(a, repo: repo)
                async let bb = blob(b, repo: repo)
                (blobA, blobB) = try await (ba, bb)
            }
            if !blobA.exists && !blobB.exists {
                if let subPayload = await loadSubmoduleDiff(repo: repo, a: a, b: b) {
                    return .submodule(subPayload)
                }
                return .notFound
            }

            let ext = ((b.path as NSString).pathExtension.isEmpty ? (a.path as NSString).pathExtension : (b.path as NSString).pathExtension).lowercased()
            let detectedKind = BinaryAssetKind.detect(
                path: b.path,
                fallbackPath: a.path,
                dataA: blobA.data,
                dataB: blobB.data,
                tooLargeA: blobA.isTooLargeForPreview,
                tooLargeB: blobB.isTooLargeForPreview
            )

            if let kind = detectedKind, kind != .svg {
                return .binary(BinaryDiffPayload(kind: kind, fileExtension: ext, a: blobA.ensuringSHA256(), b: blobB.ensuringSHA256()))
            }

            let svgPayload: BinaryDiffPayload? = detectedKind == .svg
                ? BinaryDiffPayload(kind: .svg, fileExtension: ext.isEmpty ? "svg" : ext, a: blobA.ensuringSHA256(), b: blobB.ensuringSHA256())
                : nil

            let tabWidth = AppearanceSettings.tabWidth()
            let oldText: String? = blobA.exists ? blobA.data.map { String(decoding: $0, as: UTF8.self) } : nil
            let newText: String? = blobB.exists ? blobB.data.map { String(decoding: $0, as: UTF8.self) } : nil
            let old = DiffDocument.splitLines(oldText ?? "", tabWidth: tabWidth)
            let new = DiffDocument.splitLines(newText ?? "", tabWidth: tabWidth)
            var oldSource = SyntaxSource.lines(oldText ?? ""), newSource = SyntaxSource.lines(newText ?? "")
            try Task.checkCancellation()

            var oldLines = old, newLines = new
            var ops: [DiffOp]
            if !ignoreWhitespace,
               let preloadedPatch,
               let fastOps = HunkPatch.editScript(from: preloadedPatch, old: old, new: new, tabWidth: tabWidth) {
                ops = fastOps
            } else {
                var largePatch: UnifiedDiffFile?
                if old.count + new.count > largeFileLineLimit, let source = gitSource(a: a, b: b) {
                    do {
                        let text = try await repo.diff(source, context: 100_000_000, ignoreWhitespace: ignoreWhitespace)
                        largePatch = DiffParser.parse(text).first
                        if source.isObjectSnapshot, !text.isEmpty, largePatch?.hunks.isEmpty != false {
                            throw GitInspectionError.invalidOutput("large snapshot diff")
                        }
                    } catch {
                        // Snapshot inspection must not silently switch to an unbounded in-process diff.
                        if source.isObjectSnapshot { throw error }
                    }
                }
                if let file = largePatch, !file.isBinary, !file.hunks.isEmpty {
                    let script = DiffParser.editScript(from: file)
                    oldLines = script.old.map { expandTabs($0, tabWidth: tabWidth) }
                    newLines = script.new.map { expandTabs($0, tabWidth: tabWidth) }
                    oldSource = script.old
                    newSource = script.new
                    ops = script.ops
                } else {
                    ops = LineDiff.diffLines(old, new, ignoreWhitespace: ignoreWhitespace)
                }
            }
            try Task.checkCancellation()

            let wordDiff = oldLines.count + newLines.count <= largeFileLineLimit * 2
            let infoA = DiffSideInfo(exists: oldText != nil, lineCount: oldLines.count)
            let infoB = DiffSideInfo(exists: newText != nil, lineCount: newLines.count)
            func wrap(_ doc: DiffDocument) -> DiffLoadResult {
                if let svgPayload {
                    return .svg(doc, a: infoA, b: infoB, binary: svgPayload)
                }
                return .document(doc, a: infoA, b: infoB)
            }
            func result(_ oldSyntax: [[SyntaxSpan]]?, _ newSyntax: [[SyntaxSpan]]?) -> DiffLoadResult {
                let doc = DiffDocument.build(old: oldLines, new: newLines, ops: ops, wordDiff: wordDiff,
                                             oldSyntax: SyntaxSource.displaySpans(oldSyntax, lines: oldSource, tabWidth: tabWidth),
                                             newSyntax: SyntaxSource.displaySpans(newSyntax, lines: newSource, tabWidth: tabWidth))
                return wrap(doc)
            }

            guard highlight else { return result(nil, nil) }
            let oldLanguage = SyntaxLanguage.detect(path: a.path, firstLine: oldSource.first)
            let newLanguage = SyntaxLanguage.detect(path: b.path, firstLine: newSource.first)
            guard oldLanguage != nil || newLanguage != nil else { return result(nil, nil) }
            let cache = SyntaxCache.shared
            let oldKey = oldLanguage.map { SyntaxCache.key(lines: oldSource, language: $0) }
            let newKey = newLanguage.map { SyntaxCache.key(lines: newSource, language: $0) }
            let cachedOld = oldKey.flatMap { cache.entry(for: $0) }, cachedNew = newKey.flatMap { cache.entry(for: $0) }
            let baseDoc = DiffDocument.build(
                old: oldLines, new: newLines, ops: ops, wordDiff: wordDiff,
                oldSyntax: SyntaxSource.displaySpans(cachedOld?.spans, lines: oldSource, tabWidth: tabWidth),
                newSyntax: SyntaxSource.displaySpans(cachedNew?.spans, lines: newSource, tabWidth: tabWidth)
            )
            if (oldKey == nil || cachedOld != nil), (newKey == nil || cachedNew != nil) {
                return wrap(baseDoc)
            }

            if let preview {
                await preview(wrap(baseDoc))
                try Task.checkCancellation()
            }
            async let o = Self.spans(oldSource, oldLanguage, key: oldKey, cached: cachedOld)
            async let n = Self.spans(newSource, newLanguage, key: newKey, cached: cachedNew)
            let (oldSyntax, newSyntax) = await (o, n)
            try Task.checkCancellation()
            return wrap(baseDoc.attachingSyntax(
                old: SyntaxSource.displaySpans(oldSyntax, lines: oldSource, tabWidth: tabWidth),
                new: SyntaxSource.displaySpans(newSyntax, lines: newSource, tabWidth: tabWidth)
            ))
        } catch is CancellationError {
            return .failed("Cancelled")
        } catch {
            return .failed(error.localizedDescription)
        }
    }

    /// Highlights off the caller's executor so both sides run in parallel (coalescing with any in-flight highlight for the same key).
    private static func spans(_ lines: [String], _ language: SyntaxLanguage?, key: SyntaxCache.Key?,
                              cached: SyntaxCache.Entry?) async -> [[SyntaxSpan]]? {
        if let cached { return cached.spans }
        guard let language, let key, !Task.isCancelled else { return nil }
        return await SyntaxCache.shared.highlightOrJoin(key: key, lines: lines, language: language)
    }

    /// Pairs git's hunks for a working-copy file with the document's change blocks.
    static func hunkEntries(source: DiffSource, repo: GitRepository, document: DiffDocument,
                            preloadedPatch: FileDiffPatch? = nil) async -> [Int: HunkEntry] {
        guard !document.blocks.isEmpty else { return [:] }
        let patch: FileDiffPatch
        if let preloadedPatch {
            patch = preloadedPatch
        } else {
            let staged: Bool
            switch source {
            case .workingTree: staged = false
            case .staged: staged = true
            default: return [:]
            }
            guard let loaded = try? await repo.hunkDiff(path: source.path, staged: staged) else { return [:] }
            patch = loaded
        }
        guard !patch.isBinary else { return [:] }
        if patch.isUntracked { return [0: HunkEntry(block: 0, hunk: nil)] }
        var entries: [Int: HunkEntry] = [:]
        for (block, h) in HunkPatch.anchors(hunks: patch.hunks, spans: document.blockSpans()) {
            entries[block] = HunkEntry(block: block, hunk: patch.hunks[h])
        }
        return entries
    }

    private static func expandTabs(_ s: String, tabWidth: Int) -> String {
        guard s.contains("\t") else { return s }
        return s.replacingOccurrences(of: "\t", with: String(repeating: " ", count: max(1, tabWidth)))
    }

    /// Expresses a pair of sides as a git `DiffSource` when possible (for the large-file fallback, including renames).
    static func gitSource(a: DiffSide, b: DiffSide) -> DiffSource? {
        switch (a.revision, b.revision) {
        case (.tree, _), (_, .tree), (.blob, _), (_, .blob): return .snapshots(a: a, b: b)
        default: break
        }
        switch (a.revision, b.revision) {
        case (.index, .workingTree) where a.path == b.path:
            return .workingTree(path: b.path)
        case (.commit, .index) where a.path == b.path:
            return .staged(path: b.path)
        case (.commit(let x), .commit(let y)):
            return .compare(a: x, b: y, path: b.path, oldPath: a.path == b.path ? nil : a.path)
        case (.empty, .commit(let y)) where a.path == b.path:
            return .commit(sha: y, path: b.path)
        default:
            return nil
        }
    }

    // MARK: - Submodule (gitlink) diff

    private static func gitlinkSHA(_ side: DiffSide, repo: GitRepository) async -> String? {
        switch side.revision {
        case .empty: return nil
        case .workingTree: return try? await repo.gitlinkSHA(path: side.path, revision: nil)
        case .index: return try? await repo.gitlinkSHA(path: side.path, revision: ":")
        case .commit(let sha): return try? await repo.gitlinkSHA(path: side.path, revision: sha)
        case .tree(let oid):
            guard let tree = GitObjectID(oid),
                  let entry = try? await repo.snapshotTree(tree, path: GitPath(side.path)).first,
                  entry.mode == "160000" else { return nil }
            return entry.object.value
        case .blob: return nil
        }
    }

    static func loadSubmoduleDiff(repo: GitRepository, a: DiffSide, b: DiffSide) async -> SubmoduleDiffPayload? {
        async let shaA = gitlinkSHA(a, repo: repo)
        async let shaB = gitlinkSHA(b, repo: repo)
        let (oldSHA, newSHA) = await (shaA, shaB)
        guard oldSHA != nil || newSHA != nil else { return nil }

        let path = b.path.isEmpty ? a.path : b.path
        let subURL = repo.url.appendingPathComponent(path)
        let dotGitExists = FileManager.default.fileExists(atPath: subURL.appendingPathComponent(".git").path)
        let dirExists = FileManager.default.fileExists(atPath: subURL.path)
        let isUninitialized = b.revision == .workingTree && oldSHA != nil && newSHA == nil && !dotGitExists

        // Look up configured URL from `.gitmodules` if present.
        var configuredURL: String? = nil
        let gitmodulesPath = repo.url.appendingPathComponent(".gitmodules").path
        if FileManager.default.fileExists(atPath: gitmodulesPath),
           let cfg = try? await repo.raw(["config", "--file", ".gitmodules", "--null", "--list"], allowedExitCodes: [0, 1]) {
            let entries = GitRepository.parseGitmodulesConfig(cfg)
            if let match = entries.first(where: { $0.path == path }), !match.url.isEmpty {
                configuredURL = match.url
            }
        }

        var oldCommit: SubmoduleCommitSummary? = nil
        var newCommit: SubmoduleCommitSummary? = nil
        var commits: [SubmoduleCommitSummary] = []
        var isDirty = false
        var hasUntracked = false
        var direction: SubmoduleDiffDirection = .unchanged

        if dotGitExists && dirExists {
            let subRepo = GitRepository(url: subURL)
            if b.revision == .workingTree,
               let porcelain = try? await subRepo.raw(["status", "--porcelain"], allowedExitCodes: [0, 128]),
               !porcelain.isEmpty {
                for line in porcelain.split(whereSeparator: \.isNewline) {
                    if line.hasPrefix("??") { hasUntracked = true }
                    else { isDirty = true }
                }
            }

            if let oldSHA { oldCommit = await submoduleCommitSummary(sha: oldSHA, in: subRepo) }
            if let newSHA { newCommit = await submoduleCommitSummary(sha: newSHA, in: subRepo) }

            if let oldSHA, let newSHA {
                if oldSHA == newSHA {
                    direction = (isDirty || hasUntracked) ? .dirtyOnly : .unchanged
                } else {
                    let forward = await submoduleCommitRange(from: oldSHA, to: newSHA, in: subRepo)
                    let backward = await submoduleCommitRange(from: newSHA, to: oldSHA, in: subRepo)
                    if !forward.isEmpty && backward.isEmpty {
                        direction = .fastForward
                        commits = forward
                    } else if forward.isEmpty && !backward.isEmpty {
                        direction = .rewound
                        commits = backward
                    } else if !forward.isEmpty {
                        direction = .diverged
                        commits = forward
                    } else {
                        direction = .diverged
                    }
                }
            } else if oldSHA == nil && newSHA != nil {
                direction = .added
            } else if oldSHA != nil && newSHA == nil {
                direction = isUninitialized ? .unchanged : .removed
            }
        } else {
            if isUninitialized {
                direction = .unchanged
            } else if oldSHA == nil && newSHA != nil {
                direction = .added
            } else if oldSHA != nil && newSHA == nil {
                direction = .removed
            } else if oldSHA != newSHA {
                direction = .fastForward
            } else {
                direction = .unchanged
            }
        }

        return SubmoduleDiffPayload(
            path: path,
            url: configuredURL,
            oldSHA: oldSHA,
            newSHA: newSHA,
            oldCommit: oldCommit,
            newCommit: newCommit,
            commits: commits,
            direction: direction,
            isDirty: isDirty,
            hasUntracked: hasUntracked,
            isUninitialized: isUninitialized
        )
    }

    private static func submoduleCommitSummary(sha: String, in subRepo: GitRepository) async -> SubmoduleCommitSummary? {
        guard let out = try? await subRepo.raw(
            ["show", "-s", "--format=%H\u{1f}%an\u{1f}%at\u{1f}%s", sha],
            allowedExitCodes: [0, 128]
        ) else { return nil }
        let line = out.trimmingCharacters(in: .whitespacesAndNewlines)
        let parts = line.components(separatedBy: "\u{1f}")
        guard parts.count >= 4, !parts[0].isEmpty else { return nil }
        let ts = TimeInterval(parts[2]) ?? 0
        return SubmoduleCommitSummary(sha: parts[0], subject: parts[3], authorName: parts[1], date: Date(timeIntervalSince1970: ts))
    }

    private static func submoduleCommitRange(from base: String, to tip: String, in subRepo: GitRepository, limit: Int = 50) async -> [SubmoduleCommitSummary] {
        guard let out = try? await subRepo.raw(
            ["log", "--no-merges", "-n", String(limit), "--format=%H\u{1f}%an\u{1f}%at\u{1f}%s", "\(base)..\(tip)"],
            allowedExitCodes: [0, 128]
        ) else { return [] }
        return out.split(whereSeparator: \.isNewline).compactMap { rawLine in
            let parts = String(rawLine).components(separatedBy: "\u{1f}")
            guard parts.count >= 4, !parts[0].isEmpty else { return nil }
            let ts = TimeInterval(parts[2]) ?? 0
            return SubmoduleCommitSummary(sha: parts[0], subject: parts[3], authorName: parts[1], date: Date(timeIntervalSince1970: ts))
        }
    }
}
