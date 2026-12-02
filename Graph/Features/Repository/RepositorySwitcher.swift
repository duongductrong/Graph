import AppKit
import SwiftUI

/// Center toolbar pill: shows the active repository, dirty marker, branch switcher,
/// and ahead/behind counts, and opens the repository switcher popover.
struct RepositorySwitcherPill: View {
    @Bindable var store: RepositoryStore
    let onSwitchRepository: (URL) -> Void

    @State private var isHovered = false

    private var branchLabel: String {
        store.status.branch ?? store.headSHA.map { "detached @ \($0.prefix(8))" } ?? "Detached HEAD"
    }

    private var pillMinWidth: CGFloat { store.isCompactWindow ? 190 : 240 }

    var body: some View {
        HStack(spacing: Spacing.m) {
            leadingTrigger
            centerContent
            trailingTrigger
        }
        .padding(.horizontal, Spacing.l)
        .padding(.vertical, Spacing.xs)
        .frame(minWidth: pillMinWidth, maxWidth: 320, minHeight: 32)
        .background { pillBackground }
        .contentShape(RoundedRectangle(cornerRadius: Radius.control, style: .continuous))
        .onHover { isHovered = $0 }
        .pointingHandCursor()
        .help("Switch repository (⇧⌘O)")
        .popover(isPresented: $store.showRepoSwitcher, arrowEdge: .bottom) {
            RepositorySwitcherPopover(
                store: store,
                onSwitchRepository: onSwitchRepository
            )
        }
    }

    private var leadingTrigger: some View {
        Button {
            store.showBranchSwitcher = false
            store.showRepoSwitcher.toggle()
        } label: {
            Group {
                if store.busyOperation != nil {
                    ProgressView().controlSize(.mini)
                } else {
                    Image(systemName: "line.3.horizontal")
                        .appFont(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .frame(width: 16, height: 22)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .pointingHandCursor()
    }

    private var centerContent: some View {
        VStack(spacing: 1) {
            Button {
                store.showBranchSwitcher = false
                store.showRepoSwitcher.toggle()
            } label: {
                HStack(spacing: Spacing.xxs) {
                    Text(store.name)
                        .appFont(.control, .semibold)
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    if !store.status.isClean {
                        Text("*")
                            .appFont(.control, .semibold)
                            .foregroundStyle(Palette.warning)
                    }
                }
                .frame(maxWidth: .infinity)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .pointingHandCursor()

            if let op = store.busyOperation {
                Text(op)
                    .appFont(.label)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            } else {
                branchMenu
            }
        }
        .frame(maxWidth: .infinity)
    }

    private var branchMenu: some View {
        Button {
            store.showRepoSwitcher = false
            store.showBranchSwitcher.toggle()
        } label: {
            HStack(spacing: Spacing.xs) {
                Image(systemName: "arrow.triangle.branch")
                    .appFont(.micro)
                    .foregroundStyle(.secondary)
                Text(branchLabel)
                    .appFont(.label)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Image(systemName: "chevron.down")
                    .appFont(.nano, .semibold)
                    .foregroundStyle(.tertiary)
            }
            .padding(.horizontal, Spacing.xs)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .fixedSize(horizontal: true, vertical: false)
        .pointingHandCursor()
        .help("Switch branch")
        .popover(isPresented: $store.showBranchSwitcher, arrowEdge: .bottom) {
            BranchSwitcherPopover(store: store)
        }
    }

    private var trailingTrigger: some View {
        Button {
            store.showBranchSwitcher = false
            store.showRepoSwitcher.toggle()
        } label: {
            HStack(spacing: Spacing.xs) {
                if store.status.ahead > 0 {
                    Text("↑\(store.status.ahead)")
                        .font(Font.app(.label, .semibold).monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                if store.status.behind > 0 {
                    Text("↓\(store.status.behind)")
                        .font(Font.app(.label, .semibold).monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                if store.status.ahead == 0 && store.status.behind == 0 {
                    Image(systemName: "chevron.up.chevron.down")
                        .appFont(.micro, .semibold)
                        .foregroundStyle(.tertiary)
                }
            }
            .frame(minWidth: 16, minHeight: 22)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .pointingHandCursor()
    }

    @ViewBuilder
    private var pillBackground: some View {
        if #available(macOS 26.0, *) {
            if isHovered || store.showRepoSwitcher || store.showBranchSwitcher {
                RoundedRectangle(cornerRadius: Radius.control, style: .continuous)
                    .fill(Color.primary.opacity(0.06))
            }
        } else {
            RoundedRectangle(cornerRadius: Radius.control, style: .continuous)
                .fill(.quaternary.opacity(isHovered || store.showRepoSwitcher || store.showBranchSwitcher ? 0.65 : 0.45))
        }
    }
}

/// Popover for switching between recent repositories or opening, cloning, or creating one.
struct RepositorySwitcherPopover: View {
    @Bindable var store: RepositoryStore
    let onSwitchRepository: (URL) -> Void

    @Environment(AppState.self) private var appState
    @Environment(\.openWindow) private var openWindow

    @State private var filter = ""
    @State private var selectedURL: URL?
    @State private var hoveredURL: URL?
    @FocusState private var searchFocused: Bool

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

    private func repositoryRow(_ url: URL) -> some View {
        let isCurrent = url.standardizedFileURL == store.repo.url.standardizedFileURL
        let isSelected = selectedURL == url
        let isHovered = hoveredURL == url && !isSelected

        return HStack(spacing: Spacing.l) {
            Button { switchTo(url) } label: {
                HStack(spacing: Spacing.l) {
                    Image(nsImage: NSWorkspace.shared.icon(forFile: url.path))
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
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .pointingHandCursor()

            if !isCurrent && (hoveredURL == url || isSelected) {
                Button { openInNewWindow(url) } label: {
                    Image(systemName: "macwindow.badge.plus")
                        .appFont(.caption)
                        .foregroundStyle(.secondary)
                        .frame(width: 22, height: 22)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .pointingHandCursor()
                .help("Open in New Window")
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
        .onHover { inside in
            hoveredURL = inside ? url : (hoveredURL == url ? nil : hoveredURL)
        }
        .contextMenu {
            Button("Switch to Repository") { switchTo(url) }
            Button("Open in New Window") { openInNewWindow(url) }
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
                    appState.noteOpened(chosen)
                    onSwitchRepository(chosen)
                }
            }
            actionRow(title: "Clone Repository…", symbol: "square.and.arrow.down") {
                store.showRepoSwitcher = false
                store.activeRepoSheet = .clone
            }
            actionRow(title: "Create New Repository…", symbol: "plus.rectangle.on.folder") {
                store.showRepoSwitcher = false
                store.activeRepoSheet = .create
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
        appState.noteOpened(url)
        onSwitchRepository(url)
    }

    private func openInNewWindow(_ url: URL) {
        store.showRepoSwitcher = false
        openWindow(id: "repo", value: url.path)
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

    private var allRemoteBranches: [GitRef] {
        store.remoteBranches.filter { !$0.name.hasSuffix("/HEAD") }
    }

    private var filteredLocalBranches: [GitRef] {
        store.localBranches
            .filter { query.isEmpty || $0.name.lowercased().contains(query) }
            .sorted { ($0.isCurrent ? 0 : 1, $0.name.lowercased()) < ($1.isCurrent ? 0 : 1, $1.name.lowercased()) }
    }

    private var filteredRemoteBranches: [GitRef] {
        allRemoteBranches
            .filter { query.isEmpty || $0.name.lowercased().contains(query) }
            .sorted { $0.name.lowercased() < $1.name.lowercased() }
    }

    private var allVisibleBranches: [GitRef] {
        filteredLocalBranches + filteredRemoteBranches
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
        .onAppear {
            selectedBranchID = filteredLocalBranches.first(where: \.isCurrent)?.id ?? allVisibleBranches.first?.id
            searchFocused = true
        }
        .onChange(of: filter) { _, _ in
            let visible = allVisibleBranches
            if let selectedBranchID, visible.contains(where: { $0.id == selectedBranchID }) { return }
            selectedBranchID = visible.first?.id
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
            let visible = allVisibleBranches
            if let target = visible.first(where: { $0.id == selectedBranchID }) ?? visible.first {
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
                .pointingHandCursor()
            }
        }
        .padding(.horizontal, Spacing.l)
        .padding(.vertical, Spacing.s)
        .glassCapsule()
    }

    @ViewBuilder
    private var branchList: some View {
        let locals = filteredLocalBranches
        let remotes = filteredRemoteBranches
        if locals.isEmpty && remotes.isEmpty {
            VStack(spacing: Spacing.s) {
                Text((store.localBranches.isEmpty && allRemoteBranches.isEmpty) ? "No branches" : "No matching branches")
                    .appFont(.control)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity)
            .frame(height: 100)
        } else {
            ScrollViewReader { proxy in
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
                        .font(Font.app(.micro, .medium).monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                if ref.behind > 0 {
                    Text("↓\(ref.behind)")
                        .font(Font.app(.micro, .medium).monospacedDigit())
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
        let items = allVisibleBranches
        guard !items.isEmpty else { return }
        guard let current = selectedBranchID, let idx = items.firstIndex(where: { $0.id == current }) else {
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
