import SwiftUI

private struct RepositoryStoreKey: FocusedValueKey {
    typealias Value = RepositoryStore
}

private struct DiffWindowActionsKey: FocusedValueKey {
    typealias Value = DiffWindowCommandActions
}

struct DiffWindowCommandActions {
    let currentMode: DiffViewMode
    let setMode: @MainActor (DiffViewMode) -> Void
    let toggleHistory: @MainActor () -> Void
    let toggleInfo: @MainActor () -> Void
    let focusFilter: @MainActor () -> Void
}

extension FocusedValues {
    /// The store of the focused repository window.
    var repositoryStore: RepositoryStore? {
        get { self[RepositoryStoreKey.self] }
        set { self[RepositoryStoreKey.self] = newValue }
    }

    /// Actions of the focused standalone diff window.
    var diffWindowActions: DiffWindowCommandActions? {
        get { self[DiffWindowActionsKey.self] }
        set { self[DiffWindowActionsKey.self] = newValue }
    }
}

/// "Repository" menu: remote, branch, stash, staging, and refresh operations with their keyboard shortcuts.
struct RepositoryCommands: Commands {
    @FocusedValue(\.repositoryStore) private var store

    var body: some Commands {
        CommandMenu("Repository") {
            Button("Switch Repository…") { store?.showRepoSwitcher = true }
                .keyboardShortcut("o", modifiers: [.command, .shift])
                .disabled(store == nil)
            Divider()
            Button("Fetch All") { run { await $0.fetch() } }
                .keyboardShortcut("f", modifiers: [.command, .shift])
                .disabled(store == nil)
            Button("Pull") { run { await $0.pull() } }
                .keyboardShortcut("l", modifiers: [.command, .shift])
                .disabled(store == nil)
            Menu("Pull Using") {
                ForEach(GitRepository.PullMode.allCases) { mode in
                    Button(mode.title) { run { await $0.pull(mode) } }
                }
            }
            .disabled(store == nil)
            Button("Push") { run { await $0.push() } }
                .keyboardShortcut("p", modifiers: [.command, .shift])
                .disabled(store == nil)
            Button("Force Push (with Lease)…") { store?.confirmForcePush = true }
                .disabled(store?.status.branch == nil)
            Divider()
            Button("New Branch…") { store?.showNewBranchPopover = true }
                .keyboardShortcut("n")
                .disabled(store == nil)
            Button("Stash Changes") { run { await $0.stashChanges() } }
                .keyboardShortcut("s", modifiers: [.command, .shift])
                .disabled(store?.status.isClean ?? true)
            Button("Pop Latest Stash") { run { await $0.popLatestStash() } }
                .keyboardShortcut("s", modifiers: [.command, .shift, .option])
                .disabled(store?.stashes.isEmpty ?? true)
            Divider()
            Button("Stage All") { run { await $0.stageAllChanges() } }
                .keyboardShortcut("a", modifiers: [.command, .shift])
                .disabled(store?.status.unstaged.isEmpty ?? true)
            Button("Unstage All") { run { await $0.unstageAllChanges() } }
                .keyboardShortcut("u", modifiers: [.command, .shift])
                .disabled(store?.status.staged.isEmpty ?? true)
            Button("Undo Last Commit") { run { await $0.undoLastCommit() } }
                .keyboardShortcut("z", modifiers: [.command, .option])
                .disabled(store?.headSHA == nil)
            Divider()
            Button("Refresh") { run { await $0.reload() } }
                .keyboardShortcut("r")
                .disabled(store == nil)
        }
    }

    private func run(_ action: @escaping @MainActor (RepositoryStore) async -> Void) {
        guard let store else { return }
        Task { await action(store) }
    }
}

/// "View" menu: sidebar, inspector, workspace/diff tabs, search, and navigation shortcuts.
struct ViewCommands: Commands {
    @FocusedValue(\.repositoryStore) private var store
    @FocusedValue(\.diffWindowActions) private var diffActions

    var body: some Commands {
        CommandGroup(replacing: .sidebar) {
            Button("Toggle Sidebar") { store?.toggleLeftSidebar() }
                .keyboardShortcut("b")
                .disabled(store == nil)
            Button("Toggle Inspector") {
                if let diffActions {
                    diffActions.toggleHistory()
                } else {
                    store?.toggleRightInspector()
                }
            }
            .keyboardShortcut("b", modifiers: [.command, .shift])
            .disabled(diffActions == nil && !(store?.isShowingHistory ?? false))
        }

        CommandGroup(after: .sidebar) {
            Divider()
            Button(diffActions != nil ? "Side by Side" : "Changes") {
                if let diffActions { diffActions.setMode(.sideBySide) }
                else { store?.sidebarSelection = .changes }
            }
            .keyboardShortcut("1")
            .disabled(diffActions == nil && store == nil)

            Button(diffActions != nil ? "Blocks" : "History") {
                if let diffActions { diffActions.setMode(.blocks) }
                else { store?.sidebarSelection = .history }
            }
            .keyboardShortcut("2")
            .disabled(diffActions == nil && store == nil)

            Button(diffActions != nil ? "Unified" : "Conflicts") {
                if let diffActions { diffActions.setMode(.unified) }
                else { store?.sidebarSelection = .conflicts }
            }
            .keyboardShortcut("3")
            .disabled(diffActions == nil && (store?.status.conflicted.isEmpty ?? true))

            Divider()
            Button("Find…") {
                if let diffActions { diffActions.focusFilter() }
                else { store?.focusHistorySearch() }
            }
            .keyboardShortcut("f")
            .disabled(diffActions == nil && store == nil)

            Button("Filter Sidebar…") { store?.focusSidebarFilter() }
                .keyboardShortcut("f", modifiers: [.command, .option])
                .disabled(store == nil)

            Button("Focus Commit Message") { store?.focusCommitSummary() }
                .keyboardShortcut("k")
                .disabled(store == nil)

            Button("Toggle Amend") { store?.toggleAmendToken += 1 }
                .keyboardShortcut("a", modifiers: [.command, .option])
                .disabled(store?.sidebarSelection != .changes)

            Divider()
            Button("Jump to HEAD") { store?.jumpToHead() }
                .keyboardShortcut("h", modifiers: [.command, .shift])
                .disabled(store?.headSHA == nil)

            Button("Copy Commit SHA") { store?.copySelectedCommitSHA() }
                .keyboardShortcut("c", modifiers: [.command, .shift])
                .disabled(!(store?.isShowingHistory ?? false) || store?.selectedCommitID == nil)

            Button("Comparison Info") { diffActions?.toggleInfo() }
                .keyboardShortcut("i")
                .disabled(diffActions == nil)
        }
    }
}
