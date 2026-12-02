import SwiftUI

/// Root of a repository window: resolves the repo, then shows the split view.
struct RepositoryWindow: View {
    let url: URL
    var onSwitchRepository: (URL) -> Void = { _ in }
    @Environment(AppState.self) private var appState
    @State private var store: RepositoryStore?
    @State private var error: String?

    var body: some View {
        Group {
            if let store {
                RepositoryContentView(store: store, onSwitchRepository: onSwitchRepository)
            } else if let error {
                ContentUnavailableView("Not a Git Repository", systemImage: "exclamationmark.triangle", description: Text(error))
                    .frame(minWidth: Sizing.repositoryLoading.width, minHeight: Sizing.repositoryLoading.height)
            } else {
                ProgressView().frame(minWidth: Sizing.repositoryLoading.width, minHeight: Sizing.repositoryLoading.height)
            }
        }
        .openDesignSystemOnLaunch()
        .task(id: url) {
            error = nil
            do {
                let repo = try await GitRepository.open(url)
                appState.noteOpened(repo.url)
                let s = RepositoryStore(repo: repo)
                store = s
                await s.reload()
            } catch {
                store = nil
                self.error = error.localizedDescription
            }
        }
    }
}

struct RepositoryContentView: View {
    @Bindable var store: RepositoryStore
    var onSwitchRepository: (URL) -> Void = { _ in }
    @Environment(AppState.self) private var appState
    @Environment(\.openWindow) private var openWindow
    @Environment(\.controlActiveState) private var activeState

    var body: some View {
        NavigationSplitView(columnVisibility: $store.columnVisibility) {
            SidebarView(store: store)
                .navigationSplitViewColumnWidth(min: Sizing.sidebarWidth.min, ideal: Sizing.sidebarWidth.ideal, max: Sizing.sidebarWidth.max)
        } detail: {
            detail
                .frame(minWidth: Sizing.repositoryMin.width,
                       minHeight: Sizing.repositoryMin.height)
        }
        .onGeometryChange(for: Bool.self) { $0.size.width < Sizing.compactToolbarBelow } action: { compact in
            // Hop out of the layout pass before touching observable state.
            Task { @MainActor in store.isCompactWindow = compact }
        }
        .navigationTitle(store.name)
        .navigationSubtitle(subtitle)
        .toolbar { RepositoryToolbar(store: store, onSwitchRepository: onSwitchRepository) }
        .sheet(item: $store.activeRepoSheet) { sheet in
            let defaultParent = store.repo.url.deletingLastPathComponent()
            switch sheet {
            case .clone:
                CloneRepositorySheet(defaultParentDirectory: defaultParent) { newURL in
                    appState.noteOpened(newURL)
                    onSwitchRepository(newURL)
                }
            case .create:
                CreateRepositorySheet(defaultParentDirectory: defaultParent) { newURL in
                    appState.noteOpened(newURL)
                    onSwitchRepository(newURL)
                }
            }
        }
        .overlay(alignment: .bottom) {
            if let toast = store.toast {
                ToastView(toast: toast)
                    .padding(.bottom, 18)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                    .task(id: toast.id) {
                        try? await Task.sleep(for: .seconds(toast.kind == .error ? 6 : 3))
                        withAnimation { if store.toast?.id == toast.id { store.toast = nil } }
                    }
                    .onTapGesture { withAnimation { store.toast = nil } }
            }
        }
        .animation(.spring(duration: 0.35), value: store.toast)
        .focusedSceneValue(\.repositoryStore, store)
        .confirmationDialog("Local changes would be overwritten",
                            isPresented: Binding(get: { store.pendingStashCheckout != nil },
                                                 set: { if !$0 { store.pendingStashCheckout = nil } }),
                            titleVisibility: .visible) {
            Button("Stash & Checkout") {
                if let target = store.pendingStashCheckout { Task { await store.stashAndCheckout(target) } }
            }
            Button("Cancel", role: .cancel) { store.pendingStashCheckout = nil }
        } message: {
            Text("Checking out \(store.pendingStashCheckout?.label ?? "") would overwrite your uncommitted changes. Stash them (kept in the stash list) and switch?")
        }
        .confirmationDialog("Force push with lease?", isPresented: $store.confirmForcePush, titleVisibility: .visible) {
            Button("Force Push", role: .destructive) { Task { await store.push(forceWithLease: true) } }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This overwrites \(store.status.upstream ?? "the remote branch") with your local \(store.status.branch ?? "branch"). It is refused if someone else pushed commits you haven't fetched.")
        }
        .confirmationDialog("This commit is already on a remote", isPresented: $store.confirmUndoPublishedCommit, titleVisibility: .visible) {
            Button("Undo Anyway", role: .destructive) { Task { await store.undoLastCommit(confirmed: true) } }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Undoing a pushed commit rewrites history. You'll need to force push afterwards, and anyone who pulled it will be affected.")
        }
        .onChange(of: store.diffRequest) { _, source in
            guard let source else { return }
            openWindow(id: "diff", value: DiffWindowRequest(repoPath: store.repo.url.path, source: source))
            store.diffRequest = nil
        }
        .onChange(of: activeState) { _, state in
            // Pick up changes made outside the app when the window becomes key again.
            if state == .key { Task { await store.reload() } }
        }
    }

    private var subtitle: String {
        var parts: [String] = []
        if let b = store.status.branch { parts.append(b) } else if let h = store.headSHA { parts.append("detached @ \(h.prefix(8))") }
        if store.status.ahead > 0 { parts.append("↑\(store.status.ahead)") }
        if store.status.behind > 0 { parts.append("↓\(store.status.behind)") }
        return parts.joined(separator: "  ")
    }

    @ViewBuilder
    private var detail: some View {
        switch store.sidebarSelection {
        case .changes:
            ChangesView(store: store)
        case .conflicts:
            MergeConflictView(store: store)
        case .branch, .tag, .history, .none:
            CommitGraphView(store: store)
        case .stash(let stash):
            StashDetailView(store: store, stash: stash)
        }
    }
}
