import AppKit
import SwiftUI

/// Left-side toolbar menu for opening the repository in Finder, Terminal,
/// installed code editors (VS Code, Cursor, etc.), or any chosen application.
struct QuickLaunchToolbar: ToolbarContent {
    @Bindable var store: RepositoryStore
    @State private var launcher = QuickLaunchStore.shared

    var body: some ToolbarContent {
        ToolbarItem(placement: .navigation) {
            let lastApp = launcher.lastApp
            Menu {
                Button {
                    launcher.openInFinder(store.repo.url)
                } label: {
                    Label("Open in Finder", systemImage: "folder")
                }

                if !launcher.terminals.isEmpty {
                    Divider()
                    ForEach(launcher.terminals) { app in
                        appMenuButton(app)
                    }
                }

                if !launcher.editors.isEmpty {
                    Divider()
                    ForEach(launcher.editors) { app in
                        appMenuButton(app)
                    }
                }

                if !launcher.customApps.isEmpty {
                    Divider()
                    ForEach(launcher.customApps) { app in
                        appMenuButton(app)
                    }
                    Menu("Remove Custom App") {
                        ForEach(launcher.customApps) { app in
                            Button(app.name) {
                                launcher.removeCustomApp(app)
                            }
                        }
                    }
                }

                Divider()

                Button {
                    chooseAndOpenOtherApp()
                } label: {
                    Label("Other App…", systemImage: "plus.app")
                }

                Button {
                    copyRepoPath()
                } label: {
                    Label("Copy Repository Path", systemImage: "doc.on.doc")
                }
            } label: {
                QuickLaunchIcon(app: lastApp)
            } primaryAction: {
                if let lastApp { launch(lastApp) } else { launcher.openInFinder(store.repo.url) }
            }
            .help("Open in \(lastApp?.name ?? "Finder"). Click the arrow for other apps.")
            .pointingHandCursor()
        }
    }

    private func appMenuButton(_ app: QuickLaunchApp) -> some View {
        Button {
            launch(app)
        } label: {
            Label {
                Text(app.name)
            } icon: {
                Image(nsImage: app.menuIcon(size: 16))
            }
        }
    }

    private func launch(_ app: QuickLaunchApp) {
        let repoURL = store.repo.url
        Task {
            do {
                try await launcher.open(repoURL, with: app)
            } catch {
                store.toast = Toast(kind: .error, message: "Could not open \(app.name): \(error.localizedDescription)")
            }
        }
    }

    private func chooseAndOpenOtherApp() {
        guard let appURL = launcher.chooseCustomApp(for: store.name) else { return }
        let app = launcher.addCustomApp(url: appURL)
        launch(app)
    }

    private func copyRepoPath() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(store.repo.url.path, forType: .string)
        store.toast = Toast(kind: .info, message: "Copied repository path")
    }
}

/// The Open button's face: the icon of the app a click launches. `nil` is Finder.
struct QuickLaunchIcon: View {
    let app: QuickLaunchApp?

    private static let finder = QuickLaunchApp(
        url: URL(fileURLWithPath: "/System/Library/CoreServices/Finder.app"), name: "Finder", category: .custom
    )

    var body: some View {
        Image(nsImage: (app ?? Self.finder).menuIcon(size: 18))
            .accessibilityLabel("Open in \(app?.name ?? "Finder")")
    }
}
