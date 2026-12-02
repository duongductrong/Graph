import AppKit
import SwiftUI

/// Inline repository picker displayed inside a newly opened tab.
struct NewTabView: View {
    @Bindable var workspace: WorkspaceStore
    let tabID: UUID

    @Environment(AppState.self) private var appState
    @State private var filter = ""
    @State private var selectedURL: URL?
    @State private var hoveredURL: URL?
    @FocusState private var searchFocused: Bool

    private var query: String {
        filter.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    private var filteredRepositories: [URL] {
        guard !query.isEmpty else { return appState.recentRepositories }
        return appState.recentRepositories.filter { url in
            url.lastPathComponent.lowercased().contains(query) ||
            url.path.lowercased().contains(query)
        }
    }

    private var openURLs: Set<URL> {
        Set(workspace.tabs.compactMap { $0.url?.standardizedFileURL })
    }

    var body: some View {
        VStack(spacing: 0) {
            Spacer(minLength: Spacing.huge)

            VStack(spacing: 0) {
                header
                    .padding(.horizontal, Spacing.huge)
                    .padding(.top, Spacing.huge)
                    .padding(.bottom, Spacing.l)

                searchBar
                    .padding(.horizontal, Spacing.huge)
                    .padding(.bottom, Spacing.l)

                Divider()

                repositoryList

                Divider()

                footerActions
                    .padding(Spacing.l)
            }
            .frame(width: 460)
            .frame(maxHeight: 480)
            .glassCard(cornerRadius: Radius.sheet)

            Spacer(minLength: Spacing.huge)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onAppear {
            selectedURL = filteredRepositories.first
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
                open(target)
                return .handled
            }
            return .ignored
        }
    }

    private var header: some View {
        HStack {
            Text("Open Repository")
                .appFont(.subtitle, .semibold)
                .foregroundStyle(.primary)
            Spacer()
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
                        return .handled
                    }
                    return .ignored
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
            ContentUnavailableView(
                appState.recentRepositories.isEmpty ? "No Recent Repositories" : "No Matching Repositories",
                systemImage: "folder",
                description: Text("Open an existing folder, clone a remote repository, or create a new one.")
            )
            .frame(maxWidth: .infinity)
            .frame(height: 220)
        } else {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: Spacing.xxs) {
                        ForEach(items, id: \.self) { url in
                            repositoryRow(url)
                                .id(url)
                        }
                    }
                    .padding(Spacing.m)
                }
                .frame(maxHeight: 280)
                .onChange(of: selectedURL) { _, newURL in
                    guard let newURL else { return }
                    proxy.scrollTo(newURL, anchor: .center)
                }
            }
        }
    }

    private func repositoryRow(_ url: URL) -> some View {
        let isOpen = openURLs.contains(url.standardizedFileURL)
        let isSelected = selectedURL == url
        let isHovered = hoveredURL == url && !isSelected

        return Button {
            open(url)
        } label: {
            HStack(spacing: Spacing.l) {
                Image(nsImage: NSWorkspace.shared.icon(forFile: url.path))
                    .resizable()
                    .interpolation(.high)
                    .frame(width: 28, height: 28)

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

                Spacer(minLength: Spacing.s)

                if isOpen {
                    Text("Open")
                        .appFont(.micro, .medium)
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, Spacing.s)
                        .padding(.vertical, Spacing.xxs)
                        .background(Capsule().fill(Color.primary.opacity(0.08)))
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
            hoveredURL = inside ? url : (hoveredURL == url ? nil : hoveredURL)
        }
        .pointingHandCursor()
        .contextMenu {
            Button(isOpen ? "Switch to Tab" : "Open") { open(url) }
            Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
            Divider()
            Button("Remove from Recents") { appState.removeRecent(url) }
        }
    }

    private var footerActions: some View {
        GlassGroup(spacing: Spacing.m) {
            HStack(spacing: Spacing.m) {
                Button {
                    if let chosen = appState.chooseFolder() {
                        open(chosen)
                    }
                } label: {
                    Label("Open Folder…", systemImage: "folder")
                        .appFont(.control, .medium)
                        .frame(maxWidth: .infinity)
                }
                .glassButtonStyle()
                .pointingHandCursor()

                Button {
                    workspace.activeSheet = .clone
                } label: {
                    Label("Clone…", systemImage: "square.and.arrow.down")
                        .appFont(.control, .medium)
                        .frame(maxWidth: .infinity)
                }
                .glassButtonStyle()
                .pointingHandCursor()

                Button {
                    workspace.activeSheet = .create
                } label: {
                    Label("Create New…", systemImage: "plus.rectangle.on.folder")
                        .appFont(.control, .medium)
                        .frame(maxWidth: .infinity)
                }
                .glassButtonStyle()
                .pointingHandCursor()
            }
        }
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

    private func open(_ url: URL) {
        withAnimation(.spring(duration: 0.25, bounce: 0.15)) {
            workspace.openRepository(url, replacingTabID: tabID)
        }
    }
}
