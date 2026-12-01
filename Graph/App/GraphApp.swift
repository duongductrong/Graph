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

        WindowGroup("Repository", id: "repo", for: URL.self) { $url in
            if let url {
                RepositoryWindow(url: url)
                    .environment(appState)
            }
        }
        .defaultSize(width: 1280, height: 820)
        .windowToolbarStyle(.unified)
        .commands { GraphCommands() }

        WindowGroup("Diff", id: "diff", for: DiffWindowRequest.self) { $request in
            if let request {
                DiffWindow(request: request)
            }
        }
        .defaultSize(width: 1400, height: 860)
        .windowToolbarStyle(.unified(showsTitle: true))
    }
}

struct GraphCommands: Commands {
    @Environment(\.openWindow) private var openWindow

    var body: some Commands {
        CommandGroup(after: .newItem) {
            Button("Open Repository…") {
                if let url = AppState.shared.chooseFolder() {
                    openWindow(id: "repo", value: url)
                }
            }
            .keyboardShortcut("o")
            Button("Welcome Window") { openWindow(id: "welcome") }
                .keyboardShortcut("1", modifiers: [.command, .shift])
        }
    }
}
