import Foundation

/// Drives `SubmoduleEditorSheet`.
enum SubmoduleEditorMode: Identifiable, Equatable {
    case add
    case edit(GitSubmodule)

    var id: String {
        switch self {
        case .add: "add"
        case .edit(let sub): "edit:\(sub.path)"
        }
    }
}

extension RepositoryStore {
    func presentAddSubmodule() {
        submoduleEditor = .add
    }

    func presentEditSubmodule(_ submodule: GitSubmodule) {
        submoduleEditor = .edit(submodule)
    }

    /// Opens an initialized submodule repository in a tab of this workspace window.
    func openSubmodule(at path: String) {
        let dotGit = URL(fileURLWithPath: path).appendingPathComponent(".git").path
        guard FileManager.default.fileExists(atPath: path),
              FileManager.default.fileExists(atPath: dotGit) else {
            info("This submodule is not initialized yet. Run Update to initialize it first.")
            return
        }
        guard GitRepository.canonicalPath(path) != GitRepository.canonicalPath(repo.url.path) else { return }
        workspace?.openSubmodule(URL(fileURLWithPath: path))
    }

    /// Adds a submodule and reloads. Throws so `SubmoduleEditorSheet` can show failures inline.
    func addSubmodule(url remoteURL: String, path: String, branch: String?,
                      askScope: AskpassScope = .window,
                      progress: (@Sendable (CloneProgress) -> Void)? = nil) async throws {
        beginWatcherSuppression()
        defer {
            endWatcherSuppression()
            drainPendingWatchScope()
        }
        let repo = repo
        var unsavedHost: String?
        try await AskpassSession.interactive(scope: askScope, label: "\(name) · Adding submodule…",
                                             onUnsaved: { unsavedHost = $0 }) {
            try await repo.addSubmodule(url: remoteURL, path: path, branch: branch, progress: progress)
        }
        await reload()
        submoduleEditor = nil
        if let unsavedHost {
            toast = .unsavedSignIn(host: unsavedHost)
        } else {
            toast = Toast(kind: .success, message: "Added submodule \((path as NSString).lastPathComponent)")
        }
    }

    func updateSubmodule(at path: String, remote: Bool = false) async {
        let label = remote ? "Updating submodule to remote…" : "Updating submodule…"
        let success = remote ? "Updated \((path as NSString).lastPathComponent) to remote" : "Updated \((path as NSString).lastPathComponent)"
        await perform(label, success: success) {
            try await $0.updateSubmodules(paths: [path], initSubmodules: true, recursive: true, remote: remote)
        }
    }

    func updateSubmodule(_ submodule: GitSubmodule, remote: Bool = false) async {
        await updateSubmodule(at: submodule.path, remote: remote)
    }

    func updateAllSubmodules(remote: Bool = false) async {
        let label = remote ? "Updating submodules to remote…" : "Updating submodules…"
        let success = remote ? "Updated all submodules to remote" : "Updated all submodules"
        await perform(label, success: success) {
            try await $0.updateSubmodules(paths: [], initSubmodules: true, recursive: true, remote: remote)
        }
    }

    func syncSubmodules(paths: [String] = []) async {
        let label = paths.count == 1 ? "Syncing submodule…" : "Syncing submodules…"
        let success = paths.count == 1 ? "Synced \((paths[0] as NSString).lastPathComponent)" : "Synced all submodules"
        await perform(label, success: success) {
            try await $0.syncSubmodules(paths: paths, recursive: true)
        }
    }

    /// Saves URL and/or tracking branch changes for an existing submodule. Throws so the sheet can show errors inline.
    func editSubmodule(_ submodule: GitSubmodule, url newURL: String, branch newBranch: String?, sync: Bool) async throws {
        let trimmedURL = newURL.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedBranch = newBranch?.trimmingCharacters(in: .whitespacesAndNewlines)
        let effectiveBranch = (trimmedBranch?.isEmpty == true) ? nil : trimmedBranch

        beginWatcherSuppression()
        defer {
            endWatcherSuppression()
            drainPendingWatchScope()
        }
        if trimmedURL != submodule.url {
            try await repo.setSubmoduleURL(path: submodule.path, url: trimmedURL, sync: sync)
        } else if sync {
            try await repo.syncSubmodules(paths: [submodule.path], recursive: false)
        }
        if effectiveBranch != submodule.branch {
            try await repo.setSubmoduleBranch(path: submodule.path, branch: effectiveBranch)
        }
        await reload()
        submoduleEditor = nil
        toast = Toast(kind: .success, message: "Updated submodule \(submodule.displayName)")
    }

    func deinitSubmodule(_ submodule: GitSubmodule, force: Bool) async {
        let ok = await perform("Deinitializing submodule…", success: "Deinitialized \(submodule.displayName)") {
            try await $0.deinitSubmodule(path: submodule.path, force: force)
        }
        if ok {
            workspace?.submodulesDidChange(from: self, removed: [submodule.absolutePath])
        }
    }

    func removeSubmodule(_ submodule: GitSubmodule, force: Bool) async {
        let ok = await perform("Removing submodule…", success: "Removed submodule \(submodule.displayName)") {
            try await $0.removeSubmodule(submodule, force: force)
        }
        if ok {
            workspace?.submodulesDidChange(from: self, removed: [submodule.absolutePath])
        }
    }

    /// Merges dirty flags already reported by `git status --porcelain=v2` into `submodules` with zero extra git calls.
    nonisolated static func applySubmoduleDirtyFlags(_ submodules: inout [GitSubmodule], from status: WorkingTreeStatus) {
        var dirtyPaths: Set<String> = []
        for change in status.unstaged where change.submoduleState?.isDirty == true {
            dirtyPaths.insert(change.path)
        }
        for change in status.staged where change.submoduleState?.isDirty == true {
            dirtyPaths.insert(change.path)
        }
        for i in submodules.indices {
            submodules[i].isDirty = dirtyPaths.contains(submodules[i].path)
        }
    }
}
