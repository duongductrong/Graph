import AppKit
import SwiftUI

struct WelcomeView: View {
    @Environment(AppState.self) private var appState
    @Environment(WorkspaceStore.self) private var workspace
    @Environment(\.openWindow) private var openWindow
    @Environment(\.dismissWindow) private var dismissWindow
    @State private var hovered: URL?
    @State private var selected: URL?
    @State private var isCloseHovered = false
    @Environment(\.controlActiveState) private var controlActiveState

    private var appVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0"
    }

    var body: some View {
        HStack(spacing: 0) {
            brandPane
                .frame(width: 440)

            recentsPanel
                .frame(width: 300)
                .padding(.vertical, 14)
                .padding(.trailing, 14)
        }
        .ignoresSafeArea()
        .frame(width: 754, height: 460)
        .background(WelcomeBackdrop().ignoresSafeArea())
        .background(WelcomeWindowConfigurator())
        .focusable()
        .focusEffectDisabled()
        .onKeyPress(.upArrow) {
            moveSelection(by: -1)
            return .handled
        }
        .onKeyPress(.downArrow) {
            moveSelection(by: 1)
            return .handled
        }
        .onKeyPress(.return) {
            if let selected {
                open(selected)
                return .handled
            }
            return .ignored
        }
        .onAppear {
            if selected == nil {
                selected = appState.recentRepositories.first
            }
            openLaunchArgument()
        }
        .openDesignSystemOnLaunch()
    }

    // MARK: - Left: brand + primary action

    private var brandPane: some View {
        ZStack(alignment: .topLeading) {
            VStack(spacing: 0) {
                Spacer()

                Image(nsImage: NSApp.applicationIconImage)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fit)
                    .frame(width: 128, height: 128)
                    .shadow(color: .black.opacity(0.25), radius: 18, y: 8)

                Spacer().frame(height: 14)

                VStack(spacing: 4) {
                    Text("Graph")
                        .appFont(.hero, .bold)
                    Text("Version \(appVersion)")
                        .appFont(.body)
                        .foregroundStyle(.secondary)
                }

                Spacer().frame(height: 34)

                Button { openFolder() } label: {
                    Label("Open Repository…", systemImage: "folder")
                        .appFont(.body, .semibold)
                        .frame(width: 230, height: 28)
                }
                .glassButtonStyle()
                .controlSize(.large)
                .keyboardShortcut("o")

                Spacer()
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            Button { dismissWindow(id: "welcome") } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(isCloseHovered ? .primary : .secondary)
                    .frame(width: 26, height: 26)
                    .glassCapsule(interactive: true)
            }
            .buttonStyle(.plain)
            .onHover { isCloseHovered = $0 }
            .padding(14)
        }
    }

    // MARK: - Right: recent repositories on a glass panel

    private var recentsPanel: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Recent")
                .appFont(.caption, .semibold)
                .foregroundStyle(.secondary)
                .textCase(.uppercase)
                .padding(.horizontal, 18)
                .padding(.top, 16)
                .padding(.bottom, 6)

            if appState.recentRepositories.isEmpty {
                ContentUnavailableView(
                    "No Recent Repositories",
                    systemImage: "clock",
                    description: Text("Open a folder that contains a Git repository.")
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing: 2) {
                        ForEach(appState.recentRepositories, id: \.self) { url in
                            recentRow(url)
                        }
                    }
                    .padding(.horizontal, 8)
                    .padding(.bottom, 8)
                }
                .scrollIndicators(.never)
            }
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .glassCard(cornerRadius: 22)
    }

    /// Supports `open -a Graph --env GRAPH_OPEN_REPO=/path/to/repo`.
    private func openLaunchArgument() {
        var isDir: ObjCBool = false
        guard let path = ProcessInfo.processInfo.environment["GRAPH_OPEN_REPO"],
              FileManager.default.fileExists(atPath: path, isDirectory: &isDir), isDir.boolValue else { return }
        let url = URL(fileURLWithPath: path)
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(300))
            open(url)
        }
    }

    private func recentRow(_ url: URL) -> some View {
        let isSelected = selected == url
        let isHovered = hovered == url && !isSelected

        return Button {
            selected = url
            open(url)
        } label: {
            HStack(spacing: 10) {
                Image(nsImage: NSWorkspace.shared.icon(forFile: url.path))
                    .resizable()
                    .interpolation(.high)
                    .frame(width: 32, height: 32)

                VStack(alignment: .leading, spacing: 2) {
                    Text(url.lastPathComponent)
                        .appFont(.body, .semibold)
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    Text(abbreviatedPath(url))
                        .appFont(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }

                Spacer()
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background {
                if isSelected {
                    RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.primary.opacity(controlActiveState == .inactive ? 0.06 : 0.12))
                } else if isHovered {
                    RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.primary.opacity(0.07))
                }
            }
            .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 ? url : (hovered == url ? nil : hovered) }
        .contextMenu {
            Button("Open") { open(url) }
            Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
            Divider()
            Button("Remove from Recents") { removeRecent(url) }
        }
    }

    private func abbreviatedPath(_ url: URL) -> String {
        url.deletingLastPathComponent().path.replacingOccurrences(of: NSHomeDirectory(), with: "~")
    }

    private func moveSelection(by delta: Int) {
        let items = appState.recentRepositories
        guard !items.isEmpty else { return }
        guard let current = selected, let idx = items.firstIndex(of: current) else {
            selected = items.first
            return
        }
        let next = min(max(idx + delta, 0), items.count - 1)
        selected = items[next]
    }

    private func removeRecent(_ url: URL) {
        let wasSelected = selected == url
        appState.removeRecent(url)
        if wasSelected {
            selected = appState.recentRepositories.first
        }
    }

    private func openFolder() {
        if let url = appState.chooseFolder() { open(url) }
    }

    private func open(_ url: URL) {
        workspace.openRepository(url)
        openWindow(id: "workspace")
        dismissWindow(id: "welcome")
    }
}

/// Neutral behind-window blur, so the glass surfaces pick up the desktop like a native sidebar.
private struct WelcomeBackdrop: View {
    var body: some View {
        BehindWindowBlur()
            .allowsHitTesting(false)
    }
}

private struct BehindWindowBlur: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = .sidebar
        view.blendingMode = .behindWindow
        view.state = .active
        return view
    }

    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {}
}

private struct WelcomeWindowConfigurator: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        DispatchQueue.main.async {
            configure(window: view.window)
        }
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        DispatchQueue.main.async {
            configure(window: nsView.window)
        }
    }

    private func configure(window: NSWindow?) {
        guard let window else { return }
        window.isMovableByWindowBackground = true
        window.isOpaque = false
        window.backgroundColor = .clear
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.styleMask.insert(.fullSizeContentView)
        window.standardWindowButton(.closeButton)?.isHidden = true
        window.standardWindowButton(.miniaturizeButton)?.isHidden = true
        window.standardWindowButton(.zoomButton)?.isHidden = true
    }
}
