import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Center toolbar pill: shows the active branch, dirty marker, and ahead/behind counts,
/// opening the branch switcher on click (and hosting the ⇧⌘O repository switcher popover).
struct RepositorySwitcherPill: View {
    @Bindable var store: RepositoryStore
    @Bindable var workspace: WorkspaceStore

    @State private var isHovered = false

    private var branchLabel: String {
        store.status.branch ?? store.headSHA.map { "detached @ \($0.prefix(8))" } ?? "Detached HEAD"
    }

    private var pillMinWidth: CGFloat { store.isCompactWindow ? 150 : 190 }

    var body: some View {
        let button = Button {
            store.showRepoSwitcher = false
            store.showBranchSwitcher.toggle()
        } label: {
            pillLabel
        }
        .pointingHandCursor()
        .help("Switch branch (⇧⌘O to switch repository)")
        .popover(isPresented: $store.showBranchSwitcher, arrowEdge: .bottom) {
            BranchSwitcherPopover(store: store)
        }
        .popover(isPresented: $store.showRepoSwitcher, arrowEdge: .bottom) {
            RepositorySwitcherPopover(store: store, workspace: workspace)
        }

        if #available(macOS 26.0, *) {
            button
        } else {
            button
                .buttonStyle(.plain)
                .onHover { isHovered = $0 }
        }
    }

    @ViewBuilder
    private var pillLabel: some View {
        let content = HStack(spacing: Spacing.s) {
            if store.busyOperation != nil {
                ProgressView().controlSize(.mini)
            } else {
                Image(systemName: "arrow.triangle.branch")
                    .appFont(.caption)
                    .foregroundStyle(.secondary)
            }

            Text(store.busyOperation ?? branchLabel)
                .appFont(.control, .semibold)
                .foregroundStyle(.primary)
                .lineLimit(1)
                .truncationMode(.middle)

            if !store.status.isClean {
                Circle()
                    .fill(Palette.warning)
                    .frame(width: 6, height: 6)
            }

            if store.status.ahead > 0 {
                Text("↑\(store.status.ahead)")
                    .appFont(.label, .semibold)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
            if store.status.behind > 0 {
                Text("↓\(store.status.behind)")
                    .appFont(.label, .semibold)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }

            Image(systemName: "chevron.down")
                .appFont(.nano, .semibold)
                .foregroundStyle(.tertiary)
        }

        if #available(macOS 26.0, *) {
            content
                .padding(.horizontal, Spacing.s)
                .frame(minWidth: pillMinWidth, maxWidth: 300)
        } else {
            content
                .padding(.horizontal, Spacing.l)
                .padding(.vertical, Spacing.xs)
                .frame(minWidth: pillMinWidth, maxWidth: 300, minHeight: 28)
                .background {
                    Capsule()
                        .fill(.quaternary.opacity(isHovered || store.showRepoSwitcher || store.showBranchSwitcher ? 0.65 : 0.45))
                }
                .contentShape(Capsule())
        }
    }
}

/// Popover for switching between recent repositories or opening, cloning, or creating one in a tab.
struct RepositorySwitcherPopover: View {
    @Bindable var store: RepositoryStore
    @Bindable var workspace: WorkspaceStore

    @Environment(AppState.self) private var appState

    @State private var filter = ""
    @State private var selectedURL: URL?
    @State private var hoveredURL: URL?
    @FocusState private var searchFocused: Bool

    private var openURLs: Set<URL> {
        Set(workspace.tabs.compactMap { $0.url?.standardizedFileURL })
    }

    private var query: String { filter.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }

    private var filteredRepositories: [URL] {
        guard !query.isEmpty else { return appState.recentRepositories }
        return appState.recentRepositories.filter { url in
            url.lastPathComponent.lowercased().contains(query) ||
            url.path.lowercased().contains(query)
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            searchBar
                .padding(.horizontal, Spacing.l)
                .padding(.top, Spacing.l)
                .padding(.bottom, Spacing.m)

            Divider()

            repositoryList

            Divider()

            actionFooter
                .padding(Spacing.m)
        }
        .frame(width: 340)
        .onAppear {
            selectedURL = filteredRepositories.first {
                $0.standardizedFileURL == store.repo.url.standardizedFileURL
            } ?? filteredRepositories.first
            searchFocused = true
        }
        .onChange(of: filter) { _, _ in
            if let selectedURL, filteredRepositories.contains(selectedURL) { return }
            selectedURL = filteredRepositories.first
        }
        .onKeyPress(.upArrow) {
            moveSelection(by: -1)
            return .handled
        }
        .onKeyPress(.downArrow) {
            moveSelection(by: 1)
            return .handled
        }
        .onKeyPress(.return) {
            if let target = selectedURL ?? filteredRepositories.first {
                switchTo(target)
                return .handled
            }
            return .ignored
        }
    }

    private var searchBar: some View {
        HStack(spacing: Spacing.s) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.secondary)
                .appFont(.caption)
            TextField("Filter repositories…", text: $filter)
                .textFieldStyle(.plain)
                .appFont(.control)
                .focused($searchFocused)
                .onKeyPress(.escape) {
                    if !filter.isEmpty {
                        filter = ""
                    } else {
                        store.showRepoSwitcher = false
                    }
                    return .handled
                }
            if !filter.isEmpty {
                Button { filter = "" } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                        .appFont(.caption)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear repository filter")
                .pointingHandCursor()
            }
        }
        .padding(.horizontal, Spacing.l)
        .padding(.vertical, Spacing.s)
        .glassCapsule()
    }

    @ViewBuilder
    private var repositoryList: some View {
        let items = filteredRepositories
        if items.isEmpty {
            VStack(spacing: Spacing.s) {
                Text(appState.recentRepositories.isEmpty ? "No recent repositories" : "No matching repositories")
                    .appFont(.control)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity)
            .frame(height: 110)
        } else {
            ScrollView {
                LazyVStack(spacing: Spacing.xxs) {
                    ForEach(items, id: \.self) { url in
                        repositoryRow(url)
                    }
                }
                .padding(Spacing.m)
            }
            .frame(maxHeight: 260)
        }
    }

    private static let cachedFolderIcon: NSImage = NSWorkspace.shared.icon(for: .folder)

    private func repositoryRow(_ url: URL) -> some View {
        let isCurrent = url.standardizedFileURL == store.repo.url.standardizedFileURL
        let isOpenInTab = !isCurrent && openURLs.contains(url.standardizedFileURL)
        let isSelected = selectedURL == url
        let isHovered = hoveredURL == url && !isSelected

        return HStack(spacing: Spacing.l) {
            Button { switchTo(url) } label: {
                HStack(spacing: Spacing.l) {
                    Image(nsImage: Self.cachedFolderIcon)
                        .resizable()
                        .interpolation(.high)
                        .frame(width: 24, height: 24)

                    VStack(alignment: .leading, spacing: Spacing.xxs) {
                        Text(url.lastPathComponent)
                            .appFont(.row, .semibold)
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                        Text(abbreviatedParentPath(url))
                            .appFont(.label)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }

                    Spacer(minLength: 0)

                    if isCurrent {
                        Image(systemName: "checkmark")
                            .appFont(.caption, .semibold)
                            .foregroundStyle(Palette.accent)
                    } else if isOpenInTab {
                        Text("Open")
                            .appFont(.micro, .medium)
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, Spacing.s)
                            .padding(.vertical, Spacing.xxs)
                            .background(Capsule().fill(Color.primary.opacity(0.08)))
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .pointingHandCursor()
        }
        .padding(.horizontal, Spacing.m)
        .padding(.vertical, Spacing.s)
        .background {
            if isSelected {
                RoundedRectangle(cornerRadius: Radius.row, style: .continuous)
                    .fill(Color.primary.opacity(0.11))
            } else if isHovered {
                RoundedRectangle(cornerRadius: Radius.row, style: .continuous)
                    .fill(Color.primary.opacity(0.06))
            }
        }
        .contentShape(RoundedRectangle(cornerRadius: Radius.row, style: .continuous))
        .onHover { inside in
            hoveredURL = inside ? url : (hoveredURL == url ? nil : hoveredURL)
        }
        .contextMenu {
            Button(isOpenInTab ? "Switch to Tab" : "Open in Tab") { switchTo(url) }
            Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
            Button("Copy Path") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(url.path, forType: .string)
            }
            Divider()
            Button("Remove from Recents") { appState.removeRecent(url) }
        }
    }

    private var actionFooter: some View {
        VStack(spacing: Spacing.xxs) {
            actionRow(title: "Open Existing Repository…", symbol: "folder") {
                store.showRepoSwitcher = false
                if let chosen = appState.chooseFolder() {
                    workspace.openRepository(chosen)
                }
            }
            actionRow(title: "Clone Repository…", symbol: "square.and.arrow.down") {
                store.showRepoSwitcher = false
                workspace.activeSheet = .clone
            }
            actionRow(title: "Create New Repository…", symbol: "plus.rectangle.on.folder") {
                store.showRepoSwitcher = false
                workspace.activeSheet = .create
            }
        }
    }

    private func actionRow(title: String, symbol: String, action: @escaping () -> Void) -> some View {
        ActionFooterButton(title: title, symbol: symbol, action: action)
    }

    private func abbreviatedParentPath(_ url: URL) -> String {
        url.deletingLastPathComponent().path.replacingOccurrences(of: NSHomeDirectory(), with: "~")
    }

    private func moveSelection(by delta: Int) {
        let items = filteredRepositories
        guard !items.isEmpty else { return }
        guard let current = selectedURL, let idx = items.firstIndex(of: current) else {
            selectedURL = items.first
            return
        }
        let next = min(max(idx + delta, 0), items.count - 1)
        selectedURL = items[next]
    }

    private func switchTo(_ url: URL) {
        store.showRepoSwitcher = false
        guard url.standardizedFileURL != store.repo.url.standardizedFileURL else { return }
        workspace.openRepository(url)
    }
}

/// Popover for searching and switching local or remote branches.
struct BranchSwitcherPopover: View {
    @Bindable var store: RepositoryStore

    @State private var filter = ""
    @State private var selectedBranchID: String?
    @State private var hoveredBranchID: String?
    @FocusState private var searchFocused: Bool

    private var query: String { filter.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }

    private struct Search: Equatable {
        let repo: ObjectIdentifier
        let version: Int
        let query: String
    }
    @State private var result: (search: Search, choices: BranchChoices)?
    private var search: Search {
        Search(repo: store.id, version: store.sidebarRefsVersion, query: query)
    }
    private var visible: BranchChoices? {
        if query.isEmpty { return store.sidebarRefs.switcher }
        return result?.search == search ? result?.choices : nil
    }

    var body: some View {
        VStack(spacing: 0) {
            searchBar
                .padding(.horizontal, Spacing.l)
                .padding(.top, Spacing.l)
                .padding(.bottom, Spacing.m)

            Divider()

            branchList

            Divider()

            ActionFooterButton(title: "New Branch…", symbol: "arrow.branch") {
                store.showBranchSwitcher = false
                store.showNewBranchPopover = true
            }
            .padding(Spacing.m)
        }
        .frame(width: 300)
        .onAppear { searchFocused = true }
        .task(id: search) {
            let request = search
            let all = store.sidebarRefs.switcher
            let choices = request.query.isEmpty ? all : await all.matching(request.query)
            guard !Task.isCancelled, search == request else { return }
            result = request.query.isEmpty ? nil : (request, choices)
            if let selectedBranchID, choices.positions[selectedBranchID] != nil { return }
            selectedBranchID = choices.refs.first?.id
        }
        .onKeyPress(.upArrow) {
            moveSelection(by: -1)
            return .handled
        }
        .onKeyPress(.downArrow) {
            moveSelection(by: 1)
            return .handled
        }
        .onKeyPress(.return) {
            guard let visible else { return .handled }
            if let target = selectedBranchID.flatMap({ visible.positions[$0] }).map({ visible.refs[$0] }) ?? visible.refs.first {
                select(target)
                return .handled
            }
            return .ignored
        }
    }

    private var searchBar: some View {
        HStack(spacing: Spacing.s) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.secondary)
                .appFont(.caption)
            TextField("Filter branches…", text: $filter)
                .textFieldStyle(.plain)
                .appFont(.control)
                .focused($searchFocused)
                .onKeyPress(.escape) {
                    if !filter.isEmpty {
                        filter = ""
                    } else {
                        store.showBranchSwitcher = false
                    }
                    return .handled
                }
            if !filter.isEmpty {
                Button { filter = "" } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                        .appFont(.caption)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear branch filter")
                .pointingHandCursor()
            }
        }
        .padding(.horizontal, Spacing.l)
        .padding(.vertical, Spacing.s)
        .glassCapsule()
    }

    @ViewBuilder
    private var branchList: some View {
        if let visible, !visible.refs.isEmpty {
            choicesList(visible)
        } else if visible == nil {
            ProgressView().controlSize(.small).frame(height: 100)
        } else {
            VStack(spacing: Spacing.s) {
                Text(store.sidebarRefs.switcher.refs.isEmpty ? "No branches" : "No matching branches")
                    .appFont(.control)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity)
            .frame(height: 100)
        }
    }

    private func choicesList(_ choices: BranchChoices) -> some View {
        let locals = choices.refs.prefix(choices.localCount)
        let remotes = choices.refs.dropFirst(choices.localCount)
        return ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: Spacing.xxs) {
                    if !locals.isEmpty {
                        sectionHeader("Local Branches")
                        ForEach(locals) { ref in
                            branchRow(ref)
                                .id(ref.id)
                        }
                    }
                    if !remotes.isEmpty {
                        sectionHeader("Remote Branches")
                            .padding(.top, locals.isEmpty ? 0 : Spacing.s)
                        ForEach(remotes) { ref in
                            branchRow(ref)
                                .id(ref.id)
                        }
                    }
                }
                .padding(Spacing.m)
            }
            .frame(maxHeight: 280)
            .onChange(of: selectedBranchID) { _, newID in
                guard let newID else { return }
                proxy.scrollTo(newID, anchor: .center)
            }
        }
    }

    private func sectionHeader(_ title: String) -> some View {
        Text(title)
            .appFont(.label, .semibold)
            .foregroundStyle(.secondary)
            .padding(.horizontal, Spacing.m)
            .padding(.vertical, Spacing.xs)
    }

    private func branchRow(_ ref: GitRef) -> some View {
        let isSelected = selectedBranchID == ref.id
        let isHovered = hoveredBranchID == ref.id && !isSelected

        return Button { select(ref) } label: {
            HStack(spacing: Spacing.m) {
                Image(systemName: ref.kind == .remoteBranch ? "cloud" : "arrow.triangle.branch")
                    .appFont(.caption)
                    .foregroundStyle(ref.isCurrent ? Palette.accent : .secondary)
                    .frame(width: 16)

                Text(ref.name)
                    .appFont(.control, ref.isCurrent ? .semibold : .regular)
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .truncationMode(.middle)

                Spacer(minLength: Spacing.s)

                if ref.ahead > 0 {
                    Text("↑\(ref.ahead)")
                        .appFont(.micro, .medium)
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }
                if ref.behind > 0 {
                    Text("↓\(ref.behind)")
                        .appFont(.micro, .medium)
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }
                if ref.isCurrent {
                    Image(systemName: "checkmark")
                        .appFont(.caption, .semibold)
                        .foregroundStyle(Palette.accent)
                }
            }
            .padding(.horizontal, Spacing.m)
            .padding(.vertical, Spacing.s)
            .background {
                if isSelected {
                    RoundedRectangle(cornerRadius: Radius.row, style: .continuous)
                        .fill(Color.primary.opacity(0.11))
                } else if isHovered {
                    RoundedRectangle(cornerRadius: Radius.row, style: .continuous)
                        .fill(Color.primary.opacity(0.06))
                }
            }
            .contentShape(RoundedRectangle(cornerRadius: Radius.row, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { inside in
            hoveredBranchID = inside ? ref.id : (hoveredBranchID == ref.id ? nil : hoveredBranchID)
        }
        .pointingHandCursor()
        .contextMenu {
            Button("Copy Branch Name") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(ref.name, forType: .string)
            }
        }
    }

    private func moveSelection(by delta: Int) {
        guard let visible else { return }
        let items = visible.refs
        guard !items.isEmpty else { return }
        guard let current = selectedBranchID, let idx = visible.positions[current] else {
            selectedBranchID = items.first?.id
            return
        }
        let next = min(max(idx + delta, 0), items.count - 1)
        selectedBranchID = items[next].id
    }

    private func select(_ ref: GitRef) {
        store.showBranchSwitcher = false
        guard !ref.isCurrent else { return }
        if ref.kind == .localBranch {
            Task { await store.checkout(.local(ref.name)) }
        } else {
            Task { await store.checkoutRemoteBranch(ref) }
        }
    }
}

private struct ActionFooterButton: View {
    let title: String
    let symbol: String
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: Spacing.m) {
                Image(systemName: symbol)
                    .appFont(.control)
                    .foregroundStyle(.secondary)
                    .frame(width: 18)
                Text(title)
                    .appFont(.control, .medium)
                    .foregroundStyle(.primary)
                Spacer()
            }
            .padding(.horizontal, Spacing.m)
            .padding(.vertical, Spacing.s)
            .background {
                if isHovered {
                    RoundedRectangle(cornerRadius: Radius.row, style: .continuous)
                        .fill(Color.primary.opacity(0.07))
                }
            }
            .contentShape(RoundedRectangle(cornerRadius: Radius.row, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .pointingHandCursor()
    }
}
