import SwiftUI

@main
struct GraphApp: App {
    @State private var appState = AppState.shared

    var body: some Scene {
        Window("Welcome to Graph", id: "welcome") {
            WelcomeView()
                .environment(appState)
        }
        .windowStyle(.hiddenTitleBar)
        .windowResizability(.contentSize)
        .defaultPosition(.center)

        WindowGroup("Repository", id: "repo", for: String.self) { $path in
            if let path {
                RepositoryWindow(url: URL(fileURLWithPath: path)) { newURL in
                    $path.wrappedValue = newURL.path
                }
                .environment(appState)
            }
        }
        .defaultSize(width: 1440, height: 900)
        .windowToolbarStyle(.unified(showsTitle: false))
        .commands {
            GraphCommands()
            RepositoryCommands()
            ViewCommands()
            #if DEBUG
            DesignSystemCommands()
            #endif
        }

        WindowGroup("Diff", id: "diff", for: DiffWindowRequest.self) { $request in
            if let request {
                DiffWindow(request: request)
            }
        }
        .defaultSize(width: 1400, height: 860)
        .windowToolbarStyle(.unified(showsTitle: true))

        #if DEBUG
        Window("Design System", id: DesignSystemWindow.id) { DesignSystemView() }
            .defaultSize(width: 900, height: 700)
        #endif

        Settings { SettingsView() }
    }
}

struct GraphCommands: Commands {
    @Environment(\.openWindow) private var openWindow

    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            Button("Open Repository…") {
                if let url = AppState.shared.chooseFolder() {
                    openWindow(id: "repo", value: url.path)
                }
            }
            .keyboardShortcut("o")
            Button("Welcome Window") { openWindow(id: "welcome") }
                .keyboardShortcut("1", modifiers: [.command, .shift])
        }
        // No printing; frees ⇧⌘P (Page Setup) for Push.
        CommandGroup(replacing: .printItem) {}
    }
}
