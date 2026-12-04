import AppKit
import SwiftUI

struct RepositoryToolbar: ToolbarContent {
    @Bindable var store: RepositoryStore
    @Bindable var workspace: WorkspaceStore
    @AppStorage(GitSettings.pullModeKey) private var pullModeRaw = GitRepository.PullMode.merge.rawValue
    @FocusState private var branchNameFocused: Bool

    var body: some ToolbarContent {
        let isFetching = store.isRunning(.fetch)
        let isPulling = store.isRunning(.pull)
        let isPushing = store.isRunning(.push)
        let isStashing = store.isRunning(.stash)
        let isCreatingBranch = store.isRunning(.newBranch)
        let isRefreshing = store.isRunning(.refresh)

        QuickLaunchToolbar(store: store)

        ToolbarItem(placement: .principal) {
            RepositorySwitcherPill(store: store, workspace: workspace)
        }

        ToolbarItemGroup(placement: .primaryAction) {
            Button {
                Task { await store.fetch() }
            } label: {
                toolbarIcon("Fetch", symbol: "arrow.triangle.2.circlepath", loading: isFetching)
            }
            .disabled(isFetching)
            .overlay { toolbarSpinner(visible: isFetching) }
            .help(isFetching ? "Fetching…" : "Fetch all remotes (⇧⌘F)")
            .pointingHandCursor(!isFetching)

            Menu {
                ForEach(GitRepository.PullMode.allCases) { mode in
                    Button("Pull (\(mode.title))") { Task { await store.pull(mode) } }
                }
                Divider()
                Picker("Default Pull Behavior", selection: $pullModeRaw) {
                    ForEach(GitRepository.PullMode.allCases) { Text($0.title).tag($0.rawValue) }
                }
            } label: {
                remoteLabel("Pull", symbol: "arrow.down", count: store.status.behind, loading: isPulling)
            } primaryAction: {
                Task { await store.pull() }
            }
            .disabled(isPulling)
            .overlay(alignment: .leading) { toolbarSpinner(visible: isPulling, leading: 10) }
            .help(isPulling ? "Pulling…" : pullHelp)
            .pointingHandCursor(!isPulling)

            Menu {
                Button("Push") { Task { await store.push() } }
                Button("Force Push (with Lease)…") { store.confirmForcePush = true }
                    .disabled(store.status.branch == nil)
            } label: {
                remoteLabel("Push", symbol: "arrow.up", count: store.status.ahead, loading: isPushing)
            } primaryAction: {
                Task { await store.push() }
            }
            .disabled(isPushing)
            .overlay(alignment: .leading) { toolbarSpinner(visible: isPushing, leading: 10) }
            .help(isPushing ? "Pushing…" : pushHelp)
            .pointingHandCursor(!isPushing)
        }

        ToolbarItemGroup(placement: .primaryAction) {
            if store.isCompactWindow {
                let isMoreBusy = isStashing || isCreatingBranch || isRefreshing
                Menu {
                    stashItems
                    Divider()
                    Button { store.showNewBranchPopover = true } label: { Label("New Branch…", systemImage: "arrow.branch") }
                        .disabled(isCreatingBranch)
                    Button { Task { await store.refresh() } } label: { Label("Refresh", systemImage: "arrow.clockwise") }
                        .disabled(isRefreshing)
                } label: {
                    toolbarIcon("More", symbol: "ellipsis.circle", loading: isMoreBusy)
                }
                .disabled(isMoreBusy)
                .overlay(alignment: .leading) { toolbarSpinner(visible: isMoreBusy, leading: 10) }
                .help(isMoreBusy ? "Working…" : "Stash, new branch, refresh")
                .pointingHandCursor(!isMoreBusy)
                .popover(isPresented: $store.showNewBranchPopover, arrowEdge: .bottom) { newBranchPopover }
            } else {
                Menu { stashItems } label: {
                    toolbarIcon("Stash", symbol: "tray.and.arrow.down", loading: isStashing)
                }
                .disabled(isStashing)
                .overlay(alignment: .leading) { toolbarSpinner(visible: isStashing, leading: 11) }
                .help(isStashing ? "Stashing…" : "Stash (⇧⌘S / ⌥⇧⌘S)")
                .pointingHandCursor(!isStashing)

                Button { store.showNewBranchPopover = true } label: {
                    toolbarIcon("New Branch", symbol: "arrow.branch", loading: isCreatingBranch)
                }
                .disabled(isCreatingBranch)
                .overlay { toolbarSpinner(visible: isCreatingBranch) }
                .help(isCreatingBranch ? "Creating branch…" : "Create a branch from HEAD (⌘N)")
                .pointingHandCursor(!isCreatingBranch)
                .popover(isPresented: $store.showNewBranchPopover, arrowEdge: .bottom) { newBranchPopover }

                Button {
                    Task { await store.refresh() }
                } label: {
                    toolbarIcon("Refresh", symbol: "arrow.clockwise", loading: isRefreshing)
                }
                .disabled(isRefreshing)
                .overlay { toolbarSpinner(visible: isRefreshing) }
                .help(isRefreshing ? "Refreshing…" : "Reload repository (⌘R)")
                .pointingHandCursor(!isRefreshing)
            }
        }
    }

    @ViewBuilder
    private var stashItems: some View {
        Button("Stash Changes…") { store.presentStashSheet() }
            .disabled(store.status.isClean || store.isRunning(.stash))
        Button("Quick Stash") { Task { await store.stashChanges() } }
            .disabled(store.status.isClean || store.isRunning(.stash))
        Divider()
        Button("Pop Latest Stash") { Task { await store.popLatestStash() } }
            .disabled(store.stashes.isEmpty || store.isRunning(.stash))
    }

    @ViewBuilder
    private func toolbarIcon(_ title: String, symbol: String, loading: Bool) -> some View {
        if loading {
            Image(nsImage: Self.blankSymbol(symbol))
                .accessibilityLabel("\(title), in progress")
        } else {
            Label(title, systemImage: symbol)
        }
    }

    /// Icon plus the ahead/behind count, so remote state is visible without opening anything.
    private func remoteLabel(_ title: String, symbol: String, count: Int, loading: Bool) -> some View {
        HStack(spacing: 4) {
            if loading {
                Image(nsImage: Self.blankSymbol(symbol))
            } else {
                Image(systemName: symbol)
            }
            if count > 0 {
                Text("\(count)").appFont(.caption, .semibold).monospacedDigit()
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(loading ? "\(title), in progress" : (count > 0 ? "\(title), \(count)" : title))
    }

    @ViewBuilder
    private func toolbarSpinner(visible: Bool, leading: CGFloat = 0) -> some View {
        if visible {
            ProgressView()
                .controlSize(.small)
                .padding(.leading, leading)
                .allowsHitTesting(false)
        }
    }

    /// Transparent placeholder matching the SF Symbol's exact bounds so AppKit toolbar controls
    /// (especially `Menu` / `NSSegmentedControl`, which drop `ProgressView` from their label) keep their
    /// width and draw nothing behind the overlaid spinner.
    @MainActor
    private static var blankSymbolCache: [String: NSImage] = [:]

    @MainActor
    private static func blankSymbol(_ name: String) -> NSImage {
        if let cached = blankSymbolCache[name] { return cached }
        let size = NSImage(systemSymbolName: name, accessibilityDescription: nil)?.size
            ?? NSSize(width: 16, height: 16)
        let image = NSImage(size: size)
        blankSymbolCache[name] = image
        return image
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
        Task { await store.perform("Creating \(name)…", success: "Created and switched to \(name)", toolbarAction: .newBranch) { try await $0.createBranch(name) } }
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
            let label = HStack(spacing: Spacing.s) {
                Image(systemName: "folder")
                    .appFont(.caption)
                    .foregroundStyle(.secondary)
                Text("No Repository")
                    .appFont(.control, .semibold)
            }

            if #available(macOS 26.0, *) {
                Button { workspace.presentOpenRepository() } label: {
                    label
                        .padding(.horizontal, Spacing.s)
                        .frame(minWidth: 190)
                }
                .pointingHandCursor()
                .help("Open a repository")
            } else {
                Button { workspace.presentOpenRepository() } label: {
                    label
                        .padding(.horizontal, Spacing.l)
                        .padding(.vertical, Spacing.xs)
                        .frame(minWidth: 190, minHeight: 28)
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .pointingHandCursor()
                .help("Open a repository")
            }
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
