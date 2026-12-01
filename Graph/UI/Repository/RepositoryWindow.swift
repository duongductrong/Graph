import SwiftUI

/// Root of a repository window: resolves the repo, then shows the split view.
struct RepositoryWindow: View {
    let url: URL
    @Environment(AppState.self) private var appState
    @State private var store: RepositoryStore?
    @State private var error: String?

    var body: some View {
        Group {
            if let store {
                RepositoryContentView(store: store)
            } else if let error {
                ContentUnavailableView("Not a Git Repository", systemImage: "exclamationmark.triangle", description: Text(error))
                    .frame(minWidth: 600, minHeight: 400)
            } else {
                ProgressView().frame(minWidth: 600, minHeight: 400)
            }
        }
        .task(id: url) {
            do {
                let repo = try await GitRepository.open(url)
                appState.noteOpened(repo.url)
                let s = RepositoryStore(repo: repo)
                store = s
                await s.reload()
            } catch {
                self.error = error.localizedDescription
            }
        }
    }
}

struct RepositoryContentView: View {
    @Bindable var store: RepositoryStore
    @Environment(\.openWindow) private var openWindow
    @Environment(\.controlActiveState) private var activeState

    var body: some View {
        NavigationSplitView {
            SidebarView(store: store)
                .navigationSplitViewColumnWidth(min: 220, ideal: 250, max: 340)
        } detail: {
            detail
                .frame(minWidth: 700, minHeight: 480)
        }
        .navigationTitle(store.name)
        .navigationSubtitle(subtitle)
        .toolbar { RepositoryToolbar(store: store) }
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
        .background {
            // Keyboard navigation between workspace sections (⌘1 / ⌘2 / ⌘3).
            Group {
                Button("Changes") { store.sidebarSelection = .changes }.keyboardShortcut("1")
                Button("History") { store.sidebarSelection = .history }.keyboardShortcut("2")
                Button("Conflicts") { store.sidebarSelection = .conflicts }.keyboardShortcut("3")
                    .disabled(store.status.conflicted.isEmpty)
            }
            .opacity(0).frame(width: 0, height: 0).accessibilityHidden(true)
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
