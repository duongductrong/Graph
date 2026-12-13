import AppKit
import UniformTypeIdentifiers

/// Carries a value out of `perform`'s `@Sendable` operation. Written once inside it, read after it returns.
private final class PatchBox<Value: Sendable>: @unchecked Sendable {
    var value: Value?
}

/// Exporting commits as patches, applying patches, and `rebase --onto`.
extension RepositoryStore {
    enum PatchStyle: Sendable {
        /// `git format-patch`: author, date and message travel with the diff, for `git am`.
        case mailbox
        /// A bare diff, for `git apply` or pasting into a review.
        case diff
    }

    // MARK: - Export

    func copyPatch(for commit: Commit, style: PatchStyle) async {
        guard !commit.isMerge else {
            info("A merge commit can’t be exported as a single patch.")
            return
        }
        let sha = commit.id
        let box = PatchBox<Data>()
        let ok = await perform("Creating patch…", reload: .workingTree) { repo in
            box.value = style == .mailbox ? try await repo.formatPatch(sha) : try await repo.diffPatch(sha)
        }
        guard ok, let data = box.value else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(GitRepository.decodePatch(data), forType: .string)
        toast = Toast(kind: .success, message: style == .mailbox
                      ? "Copied \(commit.shortID) as a format-patch"
                      : "Copied \(commit.shortID) as a diff")
    }

    /// Asks where to save, then writes `git format-patch` output for the commit.
    func savePatch(for commit: Commit) async {
        guard !commit.isMerge else {
            info("A merge commit can’t be exported as a single patch.")
            return
        }
        let panel = NSSavePanel()
        panel.title = "Save Patch"
        panel.nameFieldStringValue = Self.patchFileName(for: commit)
        panel.allowedContentTypes = [UTType(filenameExtension: "patch") ?? .plainText]
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let sha = commit.id
        _ = await perform("Saving patch…", success: "Saved \(url.lastPathComponent)", reload: .workingTree) { repo in
            try await repo.formatPatch(sha).write(to: url, options: .atomic)
        }
    }

    /// Asks for a folder, then writes one numbered `.patch` file per commit from `commit` through HEAD.
    func savePatchSeries(from commit: Commit) async {
        // `sha^..HEAD` for a commit off HEAD's history would export HEAD's own commits instead.
        guard (try? await repo.isAncestor(commit.id, of: "HEAD")) == true else {
            info("\(commit.shortID) isn’t in the current branch’s history.")
            return
        }
        let panel = NSOpenPanel()
        panel.title = "Export Patches"
        panel.message = "Choose a folder for the patch files from \(commit.shortID) through HEAD."
        panel.prompt = "Export"
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let folder = panel.url else { return }
        // `sha^..HEAD` misses a root commit; `--root` covers history from the very start.
        let revisions = commit.parents.isEmpty ? ["--root", "HEAD"] : ["\(commit.id)^..HEAD"]
        let box = PatchBox<Int>()
        let ok = await perform("Exporting patches…", reload: .workingTree) { repo in
            box.value = try await repo.formatPatches(revisions, to: folder).count
        }
        guard ok, let count = box.value else { return }
        toast = Toast(kind: .success, message: count == 1
                      ? "Exported 1 patch to \(folder.lastPathComponent)"
                      : "Exported \(count) patches to \(folder.lastPathComponent)")
    }

    static func patchFileName(for commit: Commit) -> String {
        let slug = commit.subject.lowercased()
            .map { $0.isLetter || $0.isNumber ? $0 : "-" }
            .reduce(into: "") { s, c in if !(c == "-" && s.last == "-") { s.append(c) } }
            .trimmingCharacters(in: CharacterSet(charactersIn: "-"))
        return "\(commit.id.prefix(7))-\(slug.prefix(52)).patch"
    }

    // MARK: - Apply

    func applyPatchFromClipboard() async {
        guard let text = NSPasteboard.general.string(forType: .string), !text.isEmpty else {
            info("The clipboard has no text to apply.")
            return
        }
        let data = Data(text.utf8)
        if PatchFormat.detect(data) == .unknown {
            info("The clipboard doesn’t contain a patch.")
            return
        }
        await apply { try await $0.applyPatch(data) }
    }

    func applyPatchFile() async {
        let panel = NSOpenPanel()
        panel.title = "Apply Patch"
        panel.message = "format-patch files are committed with git am; plain diffs are staged with git apply."
        panel.prompt = "Apply"
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.allowedContentTypes = ["patch", "diff", "mbox", "eml", "txt"].compactMap { UTType(filenameExtension: $0) }
        guard panel.runModal() == .OK, !panel.urls.isEmpty else { return }
        // Numbered format-patch files (0001-…, 0002-…) must go in order.
        let urls = panel.urls.sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
        await apply { try await $0.applyPatchFiles(urls) }
    }

    private func apply(_ op: @escaping @Sendable (GitRepository) async throws -> PatchFormat) async {
        guard status.operation == nil else {
            info("Finish or abort the current \(status.operation?.noun ?? "operation") before applying a patch.")
            return
        }
        let box = PatchBox<PatchFormat>()
        let ok = await perform("Applying patch…") { repo in box.value = try await op(repo) }
        if ok {
            toast = Toast(kind: .success, message: box.value == .mailbox
                          ? "Patch applied as new commits"
                          : "Patch applied and staged")
        }
        // On failure `perform`'s error toast carries git's message; a paused `am` shows the operation banner.
    }

    // MARK: - Rebase --onto

    func presentRebaseOnto(newBase: String? = nil, upstream: String? = nil) {
        guard status.branch != nil else {
            info("Check out a branch before rebasing.")
            return
        }
        guard status.operation == nil else {
            info("Finish or abort the current \(status.operation?.noun ?? "operation") before rebasing.")
            return
        }
        rebaseOntoRequest = RebaseOntoRequest(newBase: newBase ?? "", upstream: upstream ?? "")
    }

    /// `git rebase --onto newBase upstream` on the current branch, with Undo.
    @discardableResult
    func rebase(onto newBase: String, upstream: String) async -> Bool {
        let previousSHA = headSHA
        let branch = status.branch
        let summary = "\(upstream.prefix(12))..\(branch ?? "HEAD") onto \(newBase)"
        let ok = await perform("Rebasing…") { try await $0.rebase(onto: newBase, upstream: upstream) }
        guard ok else { return false }
        if let previousSHA, previousSHA != headSHA {
            let action = UndoableAction.rebase(previousSHA: previousSHA, branch: branch, summary: summary, targetSHA: headSHA)
            recordUndo(action)
            toast = Toast(kind: .success, message: "Rebased onto \(newBase)", actions: [.undoAction(action.id)])
        } else {
            toast = Toast(kind: .success, message: "Rebased onto \(newBase)")
        }
        return true
    }
}

struct RebaseOntoRequest: Identifiable, Equatable {
    let id = UUID()
    /// Where the moved commits land.
    var newBase: String
    /// The old base: commits after it (`upstream..HEAD`) move. Empty means "the merge base with `newBase`".
    var upstream: String
}
