import AppKit
import SwiftUI

/// Root of the multi-tab workspace window: renders the Liquid Glass tab bar and the active tab's content.
struct WorkspaceWindow: View {
    @Environment(AppState.self) private var appState
    @Environment(WorkspaceStore.self) private var workspace
    @Environment(LicenseStore.self) private var licensing
    @Environment(\.controlActiveState) private var activeState
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        @Bindable var workspace = workspace
        @Bindable var licensing = licensing

        // One view for every state, so the split view, toolbar and tab strip stay alive across tab switches.
        RepositoryContentView(store: workspace.activeStore, workspace: workspace)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .safeAreaInset(edge: .top, spacing: 0) {
                if let banner = licensing.statusBanner {
                    LicenseStatusBanner(banner: banner)
                }
            }
            .openDesignSystemOnLaunch()
        .background(WorkspaceWindowAccessor(workspace: workspace))
        .focusedSceneValue(\.repositoryStore, workspace.activeStore)
        .focusedSceneValue(\.workspaceStore, workspace)
        .onAppear {
            QuickCommitController.shared.openWorkspaceAction = { openWindow(id: "workspace") }
            QuickCommitController.shared.openSettingsAction = { SettingsWindowController.shared.show() }
            licensing.openSettingsAction = { SettingsWindowController.shared.show(pane: .license) }
            if workspace.tabs.isEmpty {
                workspace.presentOpenRepository()
            } else {
                // Every restored tab gets its store now (cheap); only the visible one loads history.
                workspace.hydrateStores()
                workspace.syncWatchers()
            }
            openLaunchArgument()
        }
        .onDisappear {
            workspace.isWindowKey = false
            workspace.stopAllWatchers()
        }
        .onChange(of: activeState, initial: true) { _, state in
            workspace.isWindowKey = (state == .key)
        }
        .onChange(of: activeState) { _, state in
            // Pick up changes made outside the app when the window becomes key again: reload the visible tab
            // now and flag the others, which refresh on their next selection.
            if state == .key {
                workspace.markBackgroundTabsStale()
                if let store = workspace.activeStore {
                    Task { await store.reload() }
                }
            }
        }
        // On a view of its own, so it doesn't compete with the sheets below.
        .background(Color.clear.askpassPrompts(.window))
        .background(
            Color.clear
                .sheet(item: $licensing.paywallRequest) { feature in
                    ProUpgradeSheet(feature: feature)
                        .environment(licensing)
                }
        )
        .background(
            Color.clear
                .sheet(isPresented: Binding(
                    get: { licensing.pendingDeepLinkKey != nil },
                    set: { if !$0 { licensing.pendingDeepLinkKey = nil } }
                )) {
                    if let key = licensing.pendingDeepLinkKey {
                        DeepLinkActivationSheet(key: key)
                            .environment(licensing)
                    }
                }
        )
        .sheet(item: $workspace.activeSheet) { sheet in
            let defaultParent = workspace.activeStore?.repo.url.deletingLastPathComponent()
                ?? appState.recentRepositories.first?.deletingLastPathComponent()
                ?? FileManager.default.homeDirectoryForCurrentUser
            let replacingID = workspace.activeTab?.isNewTab == true ? workspace.activeTabID : nil

            switch sheet {
            case .open:
                OpenRepositoryDialog(workspace: workspace)
            case .clone:
                CloneRepositorySheet(defaultParentDirectory: defaultParent) { newURL, unsavedHost in
                    workspace.openRepository(newURL, replacingTabID: replacingID)
                    if let unsavedHost { workspace.notify(.unsavedSignIn(host: unsavedHost), for: newURL) }
                }
            case .create:
                CreateRepositorySheet(defaultParentDirectory: defaultParent) { newURL in
                    workspace.openRepository(newURL, replacingTabID: replacingID)
                }
            }
        }
    }

    @MainActor private static var handledLaunchArgument = false

    /// Supports `open -a Graph --env GRAPH_OPEN_REPO=/path/to/repo`.
    private func openLaunchArgument() {
        guard !Self.handledLaunchArgument else { return }
        Self.handledLaunchArgument = true
        var isDir: ObjCBool = false
        guard let path = ProcessInfo.processInfo.environment["GRAPH_OPEN_REPO"],
              FileManager.default.fileExists(atPath: path, isDirectory: &isDir), isDir.boolValue else { return }
        workspace.openRepositoryReplacingNewTab(URL(fileURLWithPath: path))
    }
}

/// Reports the hosting `NSWindow` to the workspace and claims ⌘W for it while this view is installed.
private struct WorkspaceWindowAccessor: NSViewRepresentable {
    let workspace: WorkspaceStore

    func makeNSView(context: Context) -> WindowObserverView {
        WindowObserverView(workspace: workspace)
    }

    func updateNSView(_ nsView: WindowObserverView, context: Context) {}

    static func dismantleNSView(_ nsView: WindowObserverView, coordinator: ()) {
        nsView.removeKeyMonitor()
    }

    final class WindowObserverView: NSView {
        private let workspace: WorkspaceStore
        private var keyMonitor: Any?
        private var flagsMonitor: Any?
        private var resignObserver: NSObjectProtocol?

        init(workspace: WorkspaceStore) {
            self.workspace = workspace
            super.init(frame: .zero)
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            removeKeyMonitor()
            guard let window else { return }
            workspace.window = window
            if QuickCommitController.shared.consumeSuppressInitialWorkspaceWindow() {
                window.orderOut(nil)
            }
            keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [workspace] event in
                MainActor.assumeIsolated {
                    workspace.shortcutHints.hide()
                    return GraphCommands.handleCloseShortcut(event, workspace: workspace) ? nil : event
                }
            }
            // Local monitors are app-wide: only the key window reacts, the others stay clear.
            flagsMonitor = NSEvent.addLocalMonitorForEvents(matching: .flagsChanged) { [workspace, weak window] event in
                MainActor.assumeIsolated {
                    if window?.isKeyWindow == true {
                        workspace.shortcutHints.flagsChanged(event.modifierFlags)
                    } else {
                        workspace.shortcutHints.hide()
                    }
                    return event
                }
            }
            resignObserver = NotificationCenter.default.addObserver(
                forName: NSWindow.didResignKeyNotification, object: window, queue: .main
            ) { [workspace] _ in
                MainActor.assumeIsolated { workspace.shortcutHints.hide() }
            }
        }

        func removeKeyMonitor() {
            if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
            keyMonitor = nil
            if let flagsMonitor { NSEvent.removeMonitor(flagsMonitor) }
            flagsMonitor = nil
            if let resignObserver { NotificationCenter.default.removeObserver(resignObserver) }
            resignObserver = nil
            workspace.shortcutHints.hide()
        }
    }
}

/// The window's split view. Without a `store` (New Tab, no tabs, loading, error) the sidebar and toolbar are
/// inert placeholders and the detail column explains why.
struct RepositoryContentView: View {
    let store: RepositoryStore?
    @Bindable var workspace: WorkspaceStore
    @AppStorage(CommitInspectorStyle.storageKey) private var inspectorStyleRaw = CommitInspectorStyle.rightPanel.rawValue
    /// Last measured compact state. `onGeometryChange` only fires when it flips, so a store that takes over this
    /// view on a tab switch is told explicitly.
    @State private var isCompact = false

    private var inspectorStyle: CommitInspectorStyle {
        CommitInspectorStyle(rawValue: inspectorStyleRaw) ?? .rightPanel
    }

    var body: some View {
        NavigationSplitView(columnVisibility: $workspace.columnVisibility) {
            Group {
                if let store {
                    // One instance per recently used repository, kept mounted and only shown for the active one, so
                    // a tab switch flips visibility instead of rebuilding the branch list.
                    RetainedStoreViews(active: store, warm: warmStores, isLive: isOpenInWorkspace) { SidebarView(store: $0) }
                        .environment(workspace.shortcutHints)
                } else {
                    PlaceholderSidebarView()
                }
            }
            .navigationSplitViewColumnWidth(min: Sizing.sidebarWidth.min, ideal: Sizing.sidebarWidth.ideal, max: Sizing.sidebarWidth.max)
        } detail: {
            VStack(spacing: 0) {
                WorkspaceTabBar(workspace: workspace)
                Group {
                    if let store {
                        RetainedStoreViews(active: store, warm: warmStores, isLive: isOpenInWorkspace) { detail(for: $0) }
                    } else {
                        placeholderDetail
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            // Attached to the whole detail column (tab strip included) so the panel runs up to the toolbar
            // and the tab strip only spans the content beside it.
            .inspector(isPresented: inspectorBinding) {
                if let store {
                    // Reads the selection itself, so moving it re-evaluates this panel and not the whole split view.
                    CommitInspectorHost(store: store)
                        .inspectorColumnWidth(
                            min: Sizing.commitInspectorWidth.min,
                            ideal: Sizing.commitInspectorWidth.ideal,
                            max: Sizing.commitInspectorWidth.max
                        )
                }
            }
            // The minimum goes on the column *including* the inspector. Put before `.inspector`, it would apply to
            // the content beside the panel only, so the window minimum became sidebar + 780 + inspector width: a
            // wide sidebar and inspector pushed the window past the screen edge and it could not be shrunk back.
            .frame(minWidth: Sizing.repositoryMin.width,
                   minHeight: Sizing.repositoryMin.height)
        }
        .onGeometryChange(for: Bool.self) { $0.size.width < Sizing.compactToolbarBelow } action: { compact in
            // Hop out of the layout pass before touching observable state.
            Task { @MainActor in
                isCompact = compact
                store?.isCompactWindow = compact
            }
        }
        .onChange(of: store.map(ObjectIdentifier.init), initial: true) {
            if let store, store.isCompactWindow != isCompact { store.isCompactWindow = isCompact }
        }
        .navigationTitle(store?.name ?? workspace.activeTab?.repoName ?? "Graph")
        .navigationSubtitle(store.map(subtitle) ?? "")
        .toolbar {
            if let store {
                RepositoryToolbar(store: store, workspace: workspace)
            } else {
                PlaceholderToolbar(workspace: workspace)
            }
        }
        // On a layer of their own, so the split view keeps its identity when a repository comes or goes.
        .overlay {
            if let store { RepositoryPrompts(store: store) }
        }
    }

    @ViewBuilder
    private var placeholderDetail: some View {
        if case .repository(_, _, let error) = workspace.activeTab?.content {
            if let error {
                ContentUnavailableView("Not a Git Repository", systemImage: "exclamationmark.triangle", description: Text(error))
            } else {
                ProgressView()
            }
        } else {
            // A New Tab, or every tab closed: the window stays until ⌘W is pressed again.
            EmptyWorkspaceView(workspace: workspace)
        }
    }

    private var inspectorBinding: Binding<Bool> {
        Binding(
            get: {
                guard let store else { return false }
                return inspectorStyle == .rightPanel
                    && store.isShowingHistory
                    && store.showCommitInspector
                    && store.hasSelectedCommit
            },
            set: { newValue in
                if inspectorStyle == .rightPanel {
                    store?.showCommitInspector = newValue
                }
            }
        )
    }

    private func subtitle(for store: RepositoryStore) -> String {
        var parts: [String] = []
        if let b = store.status.branch { parts.append(b) } else if let h = store.headSHA { parts.append("detached @ \(h.prefix(8))") }
        if store.status.ahead > 0 { parts.append("↑\(store.status.ahead)") }
        if store.status.behind > 0 { parts.append("↓\(store.status.behind)") }
        return parts.joined(separator: "  ")
    }

    private func isOpenInWorkspace(_ candidate: RepositoryStore) -> Bool {
        workspace.tabs.contains { $0.store === candidate }
    }

    /// Stores of the tabs nearest the active one, in the order they are likely to be visited next.
    private var warmStores: [RepositoryStore] {
        let tabs = workspace.tabs
        guard let index = tabs.firstIndex(where: { $0.store === store }) else { return [] }
        var result: [RepositoryStore] = []
        for distance in 1..<max(tabs.count, 1) {
            for candidate in [index + distance, index - distance] where tabs.indices.contains(candidate) {
                if let other = tabs[candidate].store { result.append(other) }
            }
        }
        return result
    }

    @ViewBuilder
    private func detail(for store: RepositoryStore) -> some View {
        switch store.sidebarSelection {
        case .changes:
            ChangesView(store: store)
        case .conflicts:
            if LicenseStore.shared.isEntitled(to: .mergeResolver) {
                MergeConflictView(store: store)
            } else {
                ProFeatureGateView(
                    feature: .mergeResolver,
                    secondaryActionTitle: "View in Changes",
                    secondaryAction: { store.sidebarSelection = .changes }
                )
            }
        case .reflog:
            ReflogView(store: store)
        case .branch, .tag, .history, .none:
            CommitGraphView(store: store)
        case .stash(let stash):
            StashDetailView(store: store, stash: stash)
        }
    }
}

/// Inspector content for the selected commit. A view of its own so that `selectedCommit` is read here and the window's
/// body (split view, toolbar, tab strip) does not depend on which commit is selected.
private struct CommitInspectorHost: View {
    let store: RepositoryStore
    @AppStorage(CommitInspectorStyle.storageKey) private var inspectorStyleRaw = CommitInspectorStyle.rightPanel.rawValue

    var body: some View {
        // The split view builds inspector content even while the panel is closed (inline style); don't build the
        // detail then. Only the style is checked: the panel's own presentation state decides when it slides shut.
        if inspectorStyleRaw == CommitInspectorStyle.rightPanel.rawValue, let commit = store.selectedCommit {
            CommitDetailView(store: store, commit: commit, accent: store.selectedCommitAccent)
        }
    }
}

extension RepositoryStore: Identifiable {
    nonisolated var id: ObjectIdentifier { ObjectIdentifier(self) }
}

/// The active repository's toast, confirmations and sheets.
private struct RepositoryPrompts: View {
    @Bindable var store: RepositoryStore
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        toastLayer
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
            .sheet(item: $store.remoteEditor) { mode in
                RemoteEditorSheet(store: store, mode: mode)
            }
            .sheet(item: $store.sshKeyRequest) { request in
                SSHKeySheet(store: store, request: request)
            }
            .sheet(item: $store.accountRequest) { request in
                AccountSheet(store: store, request: request)
            }
            .sheet(item: $store.worktreeEditor) { mode in
                if LicenseStore.shared.isEntitled(to: .worktrees) {
                    WorktreeEditorSheet(store: store, mode: mode)
                } else {
                    ProUpgradeSheet(feature: .worktrees)
                        .environment(LicenseStore.shared)
                }
            }
            .sheet(item: $store.submoduleEditor) { mode in
                SubmoduleEditorSheet(store: store, mode: mode)
            }
            .sheet(item: $store.stashSheetRequest) { request in
                StashSheet(store: store, request: request)
            }
            .sheet(item: $store.interactiveRebaseRequest) { request in
                if LicenseStore.shared.isEntitled(to: .interactiveRebase) {
                    InteractiveRebaseSheet(store: store, request: request)
                } else {
                    ProUpgradeSheet(feature: .interactiveRebase)
                        .environment(LicenseStore.shared)
                }
            }
            .onChange(of: store.diffRequest) { _, source in
                guard let source else { return }
                let showBlame = store.diffRequestShowBlame
                store.diffRequestShowBlame = false
                openWindow(id: "diff", value: DiffWindowRequest(repoPath: store.repo.url.path, source: source, showBlame: showBlame))
                store.diffRequest = nil
            }
            .onChange(of: store.compareRequest) { _, request in
                guard let request else { return }
                store.compareRequest = nil
                guard LicenseStore.shared.require(.compare) else { return }
                openWindow(id: "compare", value: request)
            }
    }

    /// Fills the window without taking clicks, except on the toast itself.
    private var toastLayer: some View {
        ZStack(alignment: .bottom) {
            Color.clear.allowsHitTesting(false)
            if let toast = store.toast {
                ToastView(toast: toast,
                          onAction: { store.perform($0, from: toast) },
                          onDismiss: { withAnimation { store.toast = nil } })
                    .padding(.bottom, 18)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                    .task(id: toast.id) {
                        guard toast.actions.isEmpty || toast.kind == .success else { return }
                        let delay: Int = !toast.actions.isEmpty ? 8 : (toast.kind == .error ? 6 : 3)
                        try? await Task.sleep(for: .seconds(delay))
                        withAnimation { if store.toast?.id == toast.id { store.toast = nil } }
                    }
            }
        }
        .animation(.spring(duration: 0.35), value: store.toast)
    }
}

/// Keeps the views built for the most recently used repositories mounted and shows only the active one.
///
/// Building the sidebar, history and toolbar of a repository costs far more than a 90 fps frame, so rebuilding them
/// on every tab switch is what made switching feel slow. Here a switch to a recently used tab only moves layers: the
/// active one into view, the others out of it, and each layer keeps its scroll position and view state. A repository
/// that is not mounted yet shows an empty surface for the first frame and mounts on the next run-loop turn, so the tab
/// strip animates unblocked. Neighbouring tabs (`warm`) are mounted one at a time in the background once the active
/// tab has settled. Keyboard focus is dropped on every switch, so keys never reach a layer that is out of view.
struct RetainedStoreViews<Content: View>: View {
    let active: RepositoryStore
    var warm: [RepositoryStore] = []
    var isLive: (RepositoryStore) -> Bool = { _ in true }
    @ViewBuilder var content: (RepositoryStore) -> Content

    private static var hiddenOffset: CGFloat { 100_000 }

    /// How many repositories keep a mounted layer; the rest are rebuilt when visited.
    static var limit: Int {
        #if DEBUG
        if let raw = ProcessInfo.processInfo.environment["GRAPH_RETAINED_TABS"], let n = Int(raw) { return max(1, n) }
        #endif
        return 3
    }

    @State private var ready: Set<ObjectIdentifier> = []
    /// Most recently used first.
    @State private var recent: [RepositoryStore] = []

    private var mounted: [RepositoryStore] {
        var result: [RepositoryStore] = []
        if ready.contains(active.id) { result.append(active) }
        for store in recent where store !== active && ready.contains(store.id) && isLive(store) {
            result.append(store)
        }
        return Array(result.prefix(Self.limit))
    }

    var body: some View {
        // Hiding a layer must not touch anything its subtree reads: `.opacity(0)`, `.disabled`, `.allowsHitTesting`
        // and `.accessibilityHidden` each re-evaluate the whole tree when flipped, which cost more than rebuilding
        // it did. Moving the layer out of the visible area is a pure geometry change. Trade-off: VoiceOver can still
        // reach hidden layers.
        ZStack {
            ForEach(mounted) { store in
                let isActive = store === active
                content(store)
                    .offset(x: isActive ? 0 : Self.hiddenOffset)
                    .zIndex(isActive ? 1 : 0)
            }
            if !ready.contains(active.id) {
                Palette.surface
            }
        }
        .clipped()
        .onChange(of: active.id) {
            // The previous layer is only moved away, not destroyed, so a focused list or search field in it would
            // keep receiving keys. Resigning is what `.id` used to do implicitly by destroying that layer.
            NSApp.keyWindow?.makeFirstResponder(nil)
        }
        .task(id: active.id) {
            // Let the tab strip and chrome paint first, then mount this repository's content.
            await Task.yield()
            ready.insert(active.id)
            recent.removeAll { $0 === active }
            recent.insert(active, at: 0)
            recent = recent.filter(isLive)
            if recent.count > Self.limit { recent.removeLast(recent.count - Self.limit) }
            // Forget stores that lost their layer, so visiting one again gets the staged mount instead of a
            // synchronous rebuild inside the switch frame.
            let kept = Set(recent.map(\.id))
            ready.formIntersection(kept)

            // Background mounts only when someone can still use them, and one per turn so none stalls a frame.
            try? await Task.sleep(for: .milliseconds(500))
            // Only into free slots: a warm layer beyond `limit` would be marked ready without being mounted, and the
            // later visit would then rebuild it inside the switch frame.
            for store in warm where !Task.isCancelled && recent.count < Self.limit && !ready.contains(store.id) {
                ready.insert(store.id)
                if !recent.contains(where: { $0 === store }) { recent.append(store) }
                try? await Task.sleep(for: .milliseconds(250))
            }
        }
    }
}
