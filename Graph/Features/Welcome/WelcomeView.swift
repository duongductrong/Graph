import SwiftUI

struct WelcomeView: View {
    @Environment(AppState.self) private var appState
    @Environment(\.openWindow) private var openWindow
    @Environment(\.dismissWindow) private var dismissWindow
    @State private var hovered: URL?

    var body: some View {
        HStack(spacing: 0) {
            // Left: brand + actions
            VStack(spacing: 18) {
                Spacer()
                AppMark()
                    .frame(width: 112, height: 112)
                VStack(spacing: 4) {
                    Text("Graph").appFont(.hero, .bold, design: .rounded)
                    Text("Version \(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0")")
                        .appFont(.control).foregroundStyle(.secondary)
                }
                Spacer().frame(height: 8)
                GlassGroup(spacing: 10) {
                    VStack(spacing: 10) {
                        Button { openFolder() } label: {
                            Label("Open Repository…", systemImage: "folder").frame(maxWidth: .infinity)
                        }
                        .glassButtonStyle(prominent: true)
                        .controlSize(.large)
                        .keyboardShortcut("o")
                    }
                }
                .frame(width: 240)
                Spacer()
            }
            .frame(width: 380)
            .padding(.vertical, 30)

            // Right: recent repositories
            VStack(alignment: .leading, spacing: 8) {
                Text("Recent Repositories")
                    .appFont(.body, .bold).foregroundStyle(.secondary)
                    .padding(.horizontal, 8).padding(.top, 34)
                if appState.recentRepositories.isEmpty {
                    ContentUnavailableView("No Recent Repositories", systemImage: "clock",
                                           description: Text("Open a folder that contains a Git repository."))
                        .frame(maxHeight: .infinity)
                } else {
                    ScrollView {
                        VStack(spacing: 4) {
                            ForEach(appState.recentRepositories, id: \.self) { url in
                                recentRow(url)
                            }
                        }
                        .padding(.horizontal, 6)
                    }
                }
            }
            .frame(width: 320)
            .padding(.bottom, 16)
            .glassCard(cornerRadius: Radius.sheet)
            .padding(12)
        }
        .frame(height: 440)
        .background(.background.opacity(0.4))
        .onAppear(perform: openLaunchArgument)
        .openDesignSystemOnLaunch()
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
        Button { open(url) } label: {
            HStack(spacing: 10) {
                Image(systemName: "point.3.connected.trianglepath.dotted")
                    .appFont(.heading).foregroundStyle(Palette.accent)
                    .frame(width: 28)
                VStack(alignment: .leading, spacing: 1) {
                    Text(url.lastPathComponent).appFont(.body, .medium).lineLimit(1)
                    Text(url.deletingLastPathComponent().path.replacingOccurrences(of: NSHomeDirectory(), with: "~"))
                        .appFont(.micro).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                }
                Spacer()
            }
            .padding(.horizontal, 10).padding(.vertical, 7)
            .background(hovered == url ? Color.primary.opacity(0.08) : .clear, in: RoundedRectangle(cornerRadius: Radius.row, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 ? url : (hovered == url ? nil : hovered) }
        .contextMenu {
            Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
            Button("Remove from Recents") { appState.removeRecent(url) }
        }
    }

    private func openFolder() {
        if let url = appState.chooseFolder() { open(url) }
    }

    private func open(_ url: URL) {
        openWindow(id: "repo", value: url.path)
        dismissWindow(id: "welcome")
    }
}

/// App mark: three connected commits on lanes, drawn in SwiftUI.
struct AppMark: View {
    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: Radius.appIcon, style: .continuous)
                .fill(LinearGradient(colors: [Color(red: 0.36, green: 0.22, blue: 0.85), Color(red: 0.12, green: 0.50, blue: 0.95)],
                                     startPoint: .topLeading, endPoint: .bottomTrailing))
            Canvas { ctx, size in
                let w = size.width, h = size.height
                var trunk = Path()
                trunk.move(to: CGPoint(x: w * 0.36, y: h * 0.18)); trunk.addLine(to: CGPoint(x: w * 0.36, y: h * 0.82))
                ctx.stroke(trunk, with: .color(.white), style: StrokeStyle(lineWidth: w * 0.07, lineCap: .round))
                var branch = Path()
                branch.move(to: CGPoint(x: w * 0.36, y: h * 0.70))
                branch.addCurve(to: CGPoint(x: w * 0.66, y: h * 0.40), control1: CGPoint(x: w * 0.66, y: h * 0.66), control2: CGPoint(x: w * 0.66, y: h * 0.52))
                ctx.stroke(branch, with: .color(.white.opacity(0.85)), style: StrokeStyle(lineWidth: w * 0.07, lineCap: .round))
                for (p, r) in [(CGPoint(x: w * 0.36, y: h * 0.26), 0.09), (CGPoint(x: w * 0.36, y: h * 0.74), 0.09), (CGPoint(x: w * 0.66, y: h * 0.36), 0.10)] {
                    let rr = w * r
                    ctx.fill(Path(ellipseIn: CGRect(x: p.x - rr, y: p.y - rr, width: rr * 2, height: rr * 2)), with: .color(.white))
                }
            }
        }
        .shadow(color: Palette.accent.opacity(0.4), radius: 16, y: 8)
    }
}
