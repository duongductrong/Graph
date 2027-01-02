import AppKit
import SwiftUI

/// Sheet shown for ⌘T and the tab strip's + button: pick a recent repository, or open, clone or create one.
/// The chosen repository opens in a new tab (or focuses its tab if it is already open); Cancel leaves the tabs as
/// they were. Keyboard first: type to filter, ↑↓ to move, ↩ to open, Esc to cancel. A folder can be dropped on it.
struct OpenRepositoryDialog: View {
    @Bindable var workspace: WorkspaceStore

    @Environment(AppState.self) private var appState
    @Environment(\.dismiss) private var dismiss
    @State private var filter = ""
    @State private var selectedURL: URL?
    @State private var branches: [URL: String] = [:]
    @State private var isDropTargeted = false
    @State private var isResolvingFolder = false
    @State private var nonRepositoryFolder: URL?
    @State private var errorMessage: String?
    @FocusState private var searchFocused: Bool

    private var query: String {
        filter.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    /// Recents, followed by any repository open in a tab that is not among them yet.
    private var allRepositories: [URL] {
        let recents = appState.recentRepositories
        let known = Set(recents.map(\.standardizedFileURL))
        let others = workspace.tabs.compactMap(\.url).filter { !known.contains($0.standardizedFileURL) }
        return recents + others
    }

    private var filteredRepositories: [URL] {
        guard !query.isEmpty else { return allRepositories }
        return allRepositories.filter { url in
            url.lastPathComponent.lowercased().contains(query) ||
            url.path.lowercased().contains(query) ||
            (branches[url]?.lowercased().contains(query) ?? false)
        }
    }

    private var openURLs: Set<URL> {
        Set(workspace.tabs.compactMap { $0.url?.standardizedFileURL })
    }

    var body: some View {
        VStack(spacing: 0) {
            header
                .padding(.horizontal, Spacing.huge + Spacing.xs)
                .padding(.top, Spacing.huge + Spacing.xs)
                .padding(.bottom, Spacing.xl)

            Divider()

            repositoryList
                .frame(height: 320)

            Divider()

            footer
                .padding(.horizontal, Spacing.huge + Spacing.xs)
                .padding(.vertical, Spacing.xl)
        }
        .frame(width: 560)
        .overlay {
            if isDropTargeted {
                RoundedRectangle(cornerRadius: Radius.card, style: .continuous)
                    .strokeBorder(Palette.accent, lineWidth: 2)
                    .padding(Spacing.xs)
                    .allowsHitTesting(false)
            }
        }
        .dropDestination(for: URL.self) { urls, _ in
            guard let url = urls.first(where: isDirectory) else { return false }
            openFolder(url)
            return true
        } isTargeted: { isDropTargeted = $0 }
        .onAppear {
            selectedURL = filteredRepositories.first
            searchFocused = true
        }
        .task(id: allRepositories) { await loadBranches() }
        .onChange(of: filter) { _, _ in
            if let selectedURL, filteredRepositories.contains(selectedURL) { return }
            selectedURL = filteredRepositories.first
        }
        .alert(nonRepositoryTitle, isPresented: nonRepositoryBinding, presenting: nonRepositoryFolder) { folder in
            Button("Initialize Repository") { initializeRepository(at: folder) }
            Button("Choose Another Folder…") { chooseFolder() }
            Button("Cancel", role: .cancel) {}
        } message: { _ in
            Text("Graph can start tracking this folder with Git on a “main” branch. Your existing files are left as they are.")
        }
        .alert("Couldn't Open Repository", isPresented: errorBinding, presenting: errorMessage) { _ in
            Button("OK", role: .cancel) {}
        } message: { message in
            Text(message)
        }
    }

    // MARK: Header

    private var header: some View {
        VStack(alignment: .leading, spacing: Spacing.xl) {
            Text("Open Repository")
                .appFont(.heading, .semibold)

            HStack(spacing: Spacing.s) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(.secondary)
                    .appFont(.control)
                TextField("Filter by name, path or branch", text: $filter)
                    .textFieldStyle(.plain)
                    .appFont(.body)
                    .focused($searchFocused)
                    .onKeyPress(.upArrow) { moveSelection(by: -1); return .handled }
                    .onKeyPress(.downArrow) { moveSelection(by: 1); return .handled }
                    .onKeyPress(keys: [.delete]) { press in
                        // ⌘⌫ removes the highlighted repository from Recents; inside a non-empty field it keeps
                        // its usual "delete to start of line" meaning.
                        guard press.modifiers.contains(.command), filter.isEmpty, let selectedURL else { return .ignored }
                        removeRecent(selectedURL)
                        return .handled
                    }
                if !filter.isEmpty {
                    Button { filter = "" } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(.tertiary)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Clear Filter")
                }
            }
            .padding(.horizontal, Spacing.l)
            .padding(.vertical, Spacing.m)
            .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: Radius.control, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: Radius.control, style: .continuous).strokeBorder(Color.primary.opacity(0.08)))
        }
    }

    // MARK: List

    @ViewBuilder
    private var repositoryList: some View {
        let items = filteredRepositories
        if items.isEmpty {
            if allRepositories.isEmpty {
                ContentUnavailableView {
                    Label("No Recent Repositories", systemImage: "folder")
                } description: {
                    Text("Open a folder from this Mac, clone a remote, or create a new repository. You can also drop a folder here.")
                }
            } else {
                ContentUnavailableView.search(text: filter)
            }
        } else {
            ScrollViewReader { scroller in
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        Text("Recent")
                            .appFont(.caption, .semibold)
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, Spacing.l)
                            .padding(.top, Spacing.xs)
                            .padding(.bottom, Spacing.s)

                        ForEach(items, id: \.self) { url in
                            repositoryRow(url)
                                .id(url)
                        }
                    }
                    .padding(Spacing.m)
                }
                .onChange(of: selectedURL) { _, url in
                    guard let url else { return }
                    scroller.scrollTo(url)
                }
            }
        }
    }

    private func repositoryRow(_ url: URL) -> some View {
        let isOpen = openURLs.contains(url.standardizedFileURL)
        let isSelected = selectedURL == url

        return HStack(spacing: Spacing.l) {
            Image(systemName: "folder")
                .appFont(.subtitle)
                .foregroundStyle(.secondary)
                .frame(width: 22)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 1) {
                Text(url.lastPathComponent)
                    .appFont(.body, .medium)
                    .lineLimit(1)
                Text(subtitle(for: url))
                    .appFont(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }

            Spacer(minLength: Spacing.m)

            Group {
                if isOpen {
                    Text("Open in Tab")
                } else if let date = appState.lastOpenedDate(for: url) {
                    Text(date, format: .relative(presentation: .named))
                }
            }
            .appFont(.caption)
            .foregroundStyle(.tertiary)
            .lineLimit(1)
        }
        .padding(.horizontal, Spacing.l)
        .padding(.vertical, Spacing.s)
        .background {
            RoundedRectangle(cornerRadius: Radius.control, style: .continuous)
                .fill(Color.primary.opacity(isSelected ? 0.08 : 0))
        }
        .contentShape(Rectangle())
        // Hover drives the same highlight as the arrow keys, so there is only ever one.
        .onHover { inside in if inside { selectedURL = url } }
        .onTapGesture { open(url) }
        .help(url.path)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityHint(isOpen ? "Switches to its tab" : "Opens in a new tab")
        .accessibilityAction { open(url) }
        .contextMenu {
            Button(isOpen ? "Switch to Tab" : "Open") { open(url) }
            Divider()
            Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
            Button("Copy Path") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(url.path, forType: .string)
            }
            Divider()
            Button("Remove from Recents") { removeRecent(url) }
                .disabled(!appState.recentRepositories.contains(url))
        }
    }

    // MARK: Footer

    private var footer: some View {
        GlassGroup(spacing: Spacing.m) {
            HStack(spacing: Spacing.m) {
                Button("Open Folder…") { chooseFolder() }
                    .glassButtonStyle()
                    .help("Open a repository from this Mac (⌘O)")
                    .disabled(isResolvingFolder)
                    .pointingHandCursor(!isResolvingFolder)
                Button("Clone…") { workspace.activeSheet = .clone }
                    .glassButtonStyle()
                    .help("Clone a remote repository (⌥⌘C)")
                    .pointingHandCursor()
                Button("New…") { workspace.activeSheet = .create }
                    .glassButtonStyle()
                    .help("Create a new repository (⌥⌘N)")
                    .pointingHandCursor()

                Spacer(minLength: Spacing.l)

                if isResolvingFolder {
                    ProgressView().controlSize(.small)
                }
                Button("Cancel") { dismiss() }
                    .glassButtonStyle()
                    .keyboardShortcut(.cancelAction)
                    .pointingHandCursor()
                Button("Open") { openSelection() }
                    .glassButtonStyle(prominent: true)
                    .keyboardShortcut(.defaultAction)
                    .disabled(selectedURL == nil && filteredRepositories.isEmpty)
                    .pointingHandCursor(selectedURL != nil || !filteredRepositories.isEmpty)
            }
        }
        .controlSize(.regular)
    }

    // MARK: Behavior

    private var nonRepositoryTitle: String {
        "“\(nonRepositoryFolder?.lastPathComponent ?? "")” isn't a Git repository"
    }

    private var nonRepositoryBinding: Binding<Bool> {
        Binding(get: { nonRepositoryFolder != nil }, set: { if !$0 { nonRepositoryFolder = nil } })
    }

    private var errorBinding: Binding<Bool> {
        Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })
    }

    private func subtitle(for url: URL) -> String {
        let parent = url.deletingLastPathComponent().path.replacingOccurrences(of: NSHomeDirectory(), with: "~")
        guard let branch = branches[url] else { return parent }
        return "\(branch)  ·  \(parent)"
    }

    private func isDirectory(_ url: URL) -> Bool {
        var isDir: ObjCBool = false
        return FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir) && isDir.boolValue
    }

    private func moveSelection(by delta: Int) {
        let items = filteredRepositories
        guard !items.isEmpty else { return }
        guard let current = selectedURL, let idx = items.firstIndex(of: current) else {
            selectedURL = items.first
            return
        }
        selectedURL = items[min(max(idx + delta, 0), items.count - 1)]
    }

    private func openSelection() {
        if let target = selectedURL ?? filteredRepositories.first { open(target) }
    }

    private func removeRecent(_ url: URL) {
        guard appState.recentRepositories.contains(url) else { return }
        let index = filteredRepositories.firstIndex(of: url)
        appState.removeRecent(url)
        if selectedURL == url {
            let remaining = filteredRepositories
            selectedURL = index.flatMap { remaining.indices.contains($0) ? remaining[$0] : remaining.last }
        }
    }

    private func chooseFolder() {
        if let url = appState.chooseFolder() { openFolder(url) }
    }

    /// Opens a folder that did not come from the list: resolves it to its repository root (so picking a subfolder
    /// still works), or offers to initialize it when it is not inside a repository.
    private func openFolder(_ url: URL) {
        guard !isResolvingFolder else { return }
        isResolvingFolder = true
        Task { @MainActor in
            defer { isResolvingFolder = false }
            switch await WorkspaceStore.resolveFolder(url) {
            case .repository(let root): open(root)
            case .notARepository(let folder): nonRepositoryFolder = folder
            case .failed(_, let message): errorMessage = message
            }
        }
    }

    private func initializeRepository(at folder: URL) {
        Task { @MainActor in
            do {
                let repo = try await GitRepository.create(at: folder)
                open(repo.url)
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    private func open(_ url: URL) {
        workspace.openRepositoryReplacingNewTab(url)
        dismiss()
    }

    private func loadBranches() async {
        let urls = allRepositories
        branches = await Task.detached(priority: .utility) {
            var map: [URL: String] = [:]
            for url in urls {
                if let branch = RepositoryHeadReader.branch(at: url) { map[url] = branch }
            }
            return map
        }.value
    }
}

/// Shown in the window when no repository tab is open.
struct EmptyWorkspaceView: View {
    @Bindable var workspace: WorkspaceStore

    var body: some View {
        ContentUnavailableView {
            Label("No Repository Open", systemImage: "folder")
        } description: {
            Text("Open a repository to start browsing its history.")
        } actions: {
            Button("Open Repository…") { workspace.presentOpenRepository() }
                .glassButtonStyle(prominent: true)
                .keyboardShortcut(.defaultAction)
                .controlSize(.regular)
                .pointingHandCursor()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// Reads the checked-out branch straight from `.git/HEAD`, without spawning git, for the recents list.
enum RepositoryHeadReader {
    static func branch(at url: URL) -> String? {
        let fm = FileManager.default
        var gitDir = url.appendingPathComponent(".git")
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: gitDir.path, isDirectory: &isDir) else { return nil }
        if !isDir.boolValue {
            // Worktrees and submodules: `.git` is a file holding `gitdir: <path>`.
            guard let text = try? String(contentsOf: gitDir, encoding: .utf8),
                  let line = text.split(separator: "\n").first, line.hasPrefix("gitdir:") else { return nil }
            let path = line.dropFirst("gitdir:".count).trimmingCharacters(in: .whitespaces)
            gitDir = path.hasPrefix("/") ? URL(fileURLWithPath: path) : url.appendingPathComponent(path)
        }
        guard let head = try? String(contentsOf: gitDir.appendingPathComponent("HEAD"), encoding: .utf8) else { return nil }
        return parse(head: head)
    }

    static func parse(head: String) -> String? {
        let trimmed = head.trimmingCharacters(in: .whitespacesAndNewlines)
        let prefix = "ref: refs/heads/"
        if trimmed.hasPrefix(prefix) { return String(trimmed.dropFirst(prefix.count)) }
        guard trimmed.count >= 8, trimmed.allSatisfy(\.isHexDigit) else { return nil }
        return "detached @ \(trimmed.prefix(8))"
    }
}
