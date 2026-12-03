import SwiftUI

struct RepositoryToolbar: ToolbarContent {
    @Bindable var store: RepositoryStore
    @Bindable var workspace: WorkspaceStore
    @AppStorage(GitSettings.pullModeKey) private var pullModeRaw = GitRepository.PullMode.merge.rawValue
    @FocusState private var branchNameFocused: Bool

    var body: some ToolbarContent {
        QuickLaunchToolbar(store: store)

        ToolbarItem(placement: .principal) {
            RepositorySwitcherPill(store: store, workspace: workspace)
        }

        ToolbarItemGroup(placement: .primaryAction) {
            Button {
                Task { await store.fetch() }
            } label: { Label("Fetch", systemImage: "arrow.triangle.2.circlepath") }
            .help("Fetch all remotes (⇧⌘F)")
            .pointingHandCursor()

            Menu {
                ForEach(GitRepository.PullMode.allCases) { mode in
                    Button("Pull (\(mode.title))") { Task { await store.pull(mode) } }
                }
                Divider()
                Picker("Default Pull Behavior", selection: $pullModeRaw) {
                    ForEach(GitRepository.PullMode.allCases) { Text($0.title).tag($0.rawValue) }
                }
            } label: {
                remoteLabel("Pull", symbol: "arrow.down", count: store.status.behind)
            } primaryAction: {
                Task { await store.pull() }
            }
            .help(pullHelp)
            .pointingHandCursor()

            Menu {
                Button("Push") { Task { await store.push() } }
                Button("Force Push (with Lease)…") { store.confirmForcePush = true }
                    .disabled(store.status.branch == nil)
            } label: {
                remoteLabel("Push", symbol: "arrow.up", count: store.status.ahead)
            } primaryAction: {
                Task { await store.push() }
            }
            .help(pushHelp)
            .pointingHandCursor()
        }

        ToolbarItemGroup(placement: .primaryAction) {
            if store.isCompactWindow {
                Menu {
                    stashItems
                    Divider()
                    Button { store.showNewBranchPopover = true } label: { Label("New Branch…", systemImage: "arrow.branch") }
                    Button { Task { await store.reload() } } label: { Label("Refresh", systemImage: "arrow.clockwise") }
                } label: {
                    Label("More", systemImage: "ellipsis.circle")
                }
                .help("Stash, new branch, refresh")
                .pointingHandCursor()
                .popover(isPresented: $store.showNewBranchPopover, arrowEdge: .bottom) { newBranchPopover }
            } else {
                Menu { stashItems } label: { Label("Stash", systemImage: "tray.and.arrow.down") }
                    .help("Stash (⇧⌘S / ⌥⇧⌘S)")
                    .pointingHandCursor()

                Button { store.showNewBranchPopover = true } label: { Label("New Branch", systemImage: "arrow.branch") }
                    .help("Create a branch from HEAD (⌘N)")
                    .pointingHandCursor()
                    .popover(isPresented: $store.showNewBranchPopover, arrowEdge: .bottom) { newBranchPopover }

                Button {
                    Task { await store.reload() }
                } label: { Label("Refresh", systemImage: "arrow.clockwise") }
                .help("Reload repository (⌘R)")
                .pointingHandCursor()
            }
        }
    }

    @ViewBuilder
    private var stashItems: some View {
        Button("Stash Changes") { Task { await store.stashChanges() } }
            .disabled(store.status.isClean)
        Button("Pop Latest Stash") { Task { await store.popLatestStash() } }
            .disabled(store.stashes.isEmpty)
    }

    /// Icon plus the ahead/behind count, so remote state is visible without opening anything.
    private func remoteLabel(_ title: String, symbol: String, count: Int) -> some View {
        HStack(spacing: 4) {
            Image(systemName: symbol)
            if count > 0 {
                Text("\(count)").appFont(.caption, .semibold).monospacedDigit()
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(count > 0 ? "\(title), \(count)" : title)
    }

    private var pullHelp: String {
        let n = store.status.behind
        let mode = GitRepository.PullMode(rawValue: pullModeRaw)?.title.lowercased() ?? "merge"
        return (n > 0 ? "Pull \(n) incoming commit\(n == 1 ? "" : "s")" : "Pull") + " using \(mode) (⇧⌘L). Click and hold for other modes."
    }

    private var pushHelp: String {
        if store.status.branch != nil, store.status.upstream == nil { return "Publish this branch and set its upstream (⇧⌘P)" }
        let n = store.status.ahead
        return (n > 0 ? "Push \(n) outgoing commit\(n == 1 ? "" : "s")" : "Push") + " (⇧⌘P). Click and hold for force push."
    }

    private var newBranchPopover: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("New Branch").appFont(.body, .bold)
            TextField("branch-name", text: $store.newBranchDraft)
                .textFieldStyle(.roundedBorder)
                .frame(width: 240)
                .focused($branchNameFocused)
                .onAppear { branchNameFocused = true }
                .onSubmit(createBranch)
            HStack {
                Spacer()
                GlassGroup(spacing: Spacing.m) {
                    HStack(spacing: Spacing.m) {
                        Button("Cancel") { store.showNewBranchPopover = false }
                            .glassButtonStyle()
                            .keyboardShortcut(.cancelAction)
                            .pointingHandCursor()
                        Button("Create", action: createBranch)
                            .glassButtonStyle(prominent: true)
                            .keyboardShortcut(.defaultAction)
                            .disabled(store.newBranchDraft.trimmingCharacters(in: .whitespaces).isEmpty)
                            .pointingHandCursor(!store.newBranchDraft.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                }
            }
        }
        .padding(16)
    }

    private func createBranch() {
        let name = store.newBranchDraft.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: " ", with: "-")
        guard !name.isEmpty else { return }
        store.showNewBranchPopover = false
        store.newBranchDraft = ""
        Task { await store.perform("Creating \(name)…", success: "Created and switched to \(name)") { try await $0.createBranch(name) } }
    }
}

/// The toolbar while no repository is shown: `RepositoryToolbar`'s items in the same places. Only the center pill
/// does anything, since everything else needs a repository.
struct PlaceholderToolbar: ToolbarContent {
    let workspace: WorkspaceStore

    var body: some ToolbarContent {
        ToolbarItem(placement: .navigation) {
            Menu {} label: {
                Text("Open")
                    .appFont(.control, .medium)
                    .padding(.horizontal, Spacing.l)
                    .accessibilityLabel("Open In")
            }
            .disabled(true)
        }

        ToolbarItem(placement: .principal) {
            Button { workspace.presentOpenRepository() } label: {
                HStack(spacing: Spacing.s) {
                    Image(systemName: "folder")
                        .appFont(.caption)
                        .foregroundStyle(.secondary)
                    Text("No Repository")
                        .appFont(.control, .semibold)
                }
                .padding(.horizontal, Spacing.l)
                .padding(.vertical, Spacing.xs)
                .frame(minWidth: 190, minHeight: 28)
                .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .pointingHandCursor()
            .help("Open a repository")
        }

        ToolbarItemGroup(placement: .primaryAction) {
            inert("Fetch", symbol: "arrow.triangle.2.circlepath")
            inert("Pull", symbol: "arrow.down")
            inert("Push", symbol: "arrow.up")
        }

        ToolbarItemGroup(placement: .primaryAction) {
            inert("Stash", symbol: "tray.and.arrow.down")
            inert("New Branch", symbol: "arrow.branch")
            inert("Refresh", symbol: "arrow.clockwise")
        }
    }

    private func inert(_ title: String, symbol: String) -> some View {
        Button {} label: { Label(title, systemImage: symbol) }
            .disabled(true)
    }
}
