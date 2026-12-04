import Foundation
import Observation

/// State and loader for the multi-file comparison window between two commits/branches (or a ref and the working copy).
@MainActor
@Observable
final class CompareViewModel {
    let repo: GitRepository
    var baseRef: String
    var baseLabel: String
    var targetRef: String
    var targetLabel: String
    var mode: CompareMode

    private(set) var files: [CommitFile] = []
    private(set) var commits: [Commit] = []
    /// Effective revision passed to pane A of `DiffContentView` (equals `mergeBase` when `mode == .threeDot`).
    private(set) var resolvedBaseRef: String
    private(set) var isLoading = false
    private(set) var errorMessage: String?
    private(set) var noMergeBaseNotice = false

    var selectedPath: String?
    var filterText = ""
    var showTree = true

    @ObservationIgnored private var loadTask: Task<Void, Never>?

    init(request: CompareRequest) {
        self.repo = GitRepository(url: URL(fileURLWithPath: request.repoPath))
        self.baseRef = request.baseRef
        self.baseLabel = request.baseLabel
        self.targetRef = request.targetRef
        self.targetLabel = request.targetLabel
        self.mode = request.isComparingWorkingTree ? .twoDot : request.mode
        self.resolvedBaseRef = request.baseRef
    }

    var isComparingWorkingTree: Bool { targetRef.isEmpty }
    var canSwap: Bool { !isComparingWorkingTree }

    var windowTitle: String { "\(baseLabel) ↔ \(targetLabel)" }

    var totalAdditions: Int { files.reduce(0) { $0 + $1.additions } }
    var totalDeletions: Int { files.reduce(0) { $0 + $1.deletions } }

    var filteredFiles: [CommitFile] {
        let q = filterText.trimmingCharacters(in: .whitespaces).lowercased()
        guard !q.isEmpty else { return files }
        return files.filter { $0.path.lowercased().contains(q) || ($0.oldPath?.lowercased().contains(q) ?? false) }
    }

    var selectedFile: CommitFile? {
        guard let selectedPath else { return nil }
        return files.first { $0.path == selectedPath }
    }

    var activeDiffSource: DiffSource? {
        guard let file = selectedFile else { return nil }
        return .compare(a: resolvedBaseRef, b: targetRef, path: file.path, oldPath: file.oldPath)
    }

    func apply(request: CompareRequest) {
        baseRef = request.baseRef
        baseLabel = request.baseLabel
        targetRef = request.targetRef
        targetLabel = request.targetLabel
        mode = request.isComparingWorkingTree ? .twoDot : request.mode
        reload()
    }

    func swapSides() {
        guard canSwap else { return }
        swap(&baseRef, &targetRef)
        swap(&baseLabel, &targetLabel)
        reload()
    }

    func setMode(_ newMode: CompareMode) {
        guard !isComparingWorkingTree, newMode != mode else { return }
        mode = newMode
        reload()
    }

    func reload() {
        loadTask?.cancel()
        let repo = self.repo
        let base = baseRef
        let target = targetRef
        let mode = isComparingWorkingTree ? .twoDot : self.mode

        isLoading = true
        errorMessage = nil
        noMergeBaseNotice = false

        loadTask = Task { [weak self] in
            do {
                let effectiveBase: String
                var missingBase = false
                if mode == .threeDot && !target.isEmpty {
                    if let mb = try await repo.mergeBase(base, target) {
                        effectiveBase = mb
                    } else {
                        effectiveBase = base
                        missingBase = true
                    }
                } else {
                    effectiveBase = base
                }

                let effectiveMode: CompareMode = missingBase ? .twoDot : mode
                async let loadedFiles = repo.compareFiles(from: base, to: target, mode: effectiveMode)
                async let loadedCommits = repo.commitsBetween(from: base, to: target)
                let (fileList, commitList) = try await (loadedFiles, loadedCommits)
                guard !Task.isCancelled, let self else { return }

                self.resolvedBaseRef = effectiveBase
                self.noMergeBaseNotice = missingBase
                self.files = fileList
                self.commits = commitList
                if let sel = self.selectedPath, fileList.contains(where: { $0.path == sel }) {
                    // keep current file selection
                } else {
                    self.selectedPath = fileList.first?.path
                }
                self.isLoading = false
            } catch is CancellationError {
                // superseded
            } catch {
                guard let self else { return }
                self.files = []
                self.commits = []
                self.selectedPath = nil
                self.errorMessage = error.localizedDescription
                self.isLoading = false
            }
        }
    }

    func cancel() {
        loadTask?.cancel()
        loadTask = nil
    }
}

/// Tree/flat row model for the Compare window's file list.
enum CompareFileRow: Identifiable, Equatable {
    case folder(name: String, fullPath: String, depth: Int)
    case file(CommitFile, name: String, directory: String, depth: Int)

    var id: String {
        switch self {
        case .folder(_, let fullPath, _): "dir:\(fullPath)"
        case .file(let f, _, _, _): "file:\(f.path)"
        }
    }

    static func build(from files: [CommitFile], tree: Bool) -> [CompareFileRow] {
        guard !files.isEmpty else { return [] }
        if !tree {
            return files
                .sorted { $0.path.localizedStandardCompare($1.path) == .orderedAscending }
                .map { f in
                    let ns = f.path as NSString
                    return .file(f, name: ns.lastPathComponent, directory: ns.deletingLastPathComponent, depth: 0)
                }
        }
        final class Node {
            let name: String
            let fullPath: String
            var folders: [String: Node] = [:]
            var files: [(String, CommitFile)] = []
            init(name: String, fullPath: String) { self.name = name; self.fullPath = fullPath }
        }
        let root = Node(name: "", fullPath: "")
        for f in files {
            let parts = f.path.split(separator: "/").map(String.init)
            guard let name = parts.last else { continue }
            var cur = root
            var prefix = ""
            for dir in parts.dropLast() {
                prefix = prefix.isEmpty ? dir : "\(prefix)/\(dir)"
                if let existing = cur.folders[dir] { cur = existing }
                else {
                    let created = Node(name: dir, fullPath: prefix)
                    cur.folders[dir] = created
                    cur = created
                }
            }
            cur.files.append((name, f))
        }
        var out: [CompareFileRow] = []
        func walk(_ node: Node, depth: Int) {
            for key in node.folders.keys.sorted(by: { $0.localizedStandardCompare($1) == .orderedAscending }) {
                var child = node.folders[key]!
                var label = child.name
                while child.files.isEmpty && child.folders.count == 1, let only = child.folders.values.first {
                    label += " / " + only.name
                    child = only
                }
                out.append(.folder(name: label, fullPath: child.fullPath, depth: depth))
                walk(child, depth: depth + 1)
            }
            for (name, f) in node.files.sorted(by: { $0.0.localizedStandardCompare($1.0) == .orderedAscending }) {
                out.append(.file(f, name: name, directory: (f.path as NSString).deletingLastPathComponent, depth: depth))
            }
        }
        walk(root, depth: 0)
        return out
    }
}
