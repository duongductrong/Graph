import AppKit
import SwiftUI

@main
struct GraphApp: App {
    @State private var appState = AppState.shared
    @State private var workspace = WorkspaceStore.shared

    var body: some Scene {
        // The first scene is the one opened at launch (and on a Dock click with no windows open): the tabbed
        // workspace, which restores the previous session or starts on a New Tab picker.
        Window("Graph", id: "workspace") {
            WorkspaceWindow()
                .environment(appState)
                .environment(workspace)
        }
        .defaultSize(width: 1440, height: 900)
        .windowToolbarStyle(.unified(showsTitle: false))
        .commands {
            GraphCommands(sharedWorkspace: workspace)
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
    let sharedWorkspace: WorkspaceStore
    @Environment(\.openWindow) private var openWindow
    @Environment(\.dismissWindow) private var dismissWindow
    @FocusedValue(\.workspaceStore) private var workspace

    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            Button("New Tab…") {
                WorkspaceStore.shared.presentOpenRepository()
                openWindow(id: "workspace")
            }
            .keyboardShortcut("t")

            Button("Reopen Closed Tab") {
                let target = workspace ?? sharedWorkspace
                if target.reopenClosedTab() {
                    openWindow(id: "workspace")
                }
            }
            .keyboardShortcut("t", modifiers: [.command, .shift])
            .disabled(!(workspace ?? sharedWorkspace).canReopenClosedTab)

            Button("Open Repository…") {
                if let url = AppState.shared.chooseFolder() {
                    WorkspaceStore.shared.openRepositoryReplacingNewTab(url)
                    openWindow(id: "workspace")
                }
            }
            .keyboardShortcut("o")

            Button("Clone Repository…") {
                WorkspaceStore.shared.activeSheet = .clone
                openWindow(id: "workspace")
            }
            .keyboardShortcut("c", modifiers: [.command, .option])

            Button("New Repository…") {
                WorkspaceStore.shared.activeSheet = .create
                openWindow(id: "workspace")
            }
            .keyboardShortcut("n", modifiers: [.command, .option])

            Divider()

            Button(workspace != nil ? "Close Tab" : "Close Window") {
                if let workspace, let activeID = workspace.activeTab?.id {
                    if !workspace.closeTab(activeID) {
                        dismissWindow(id: "workspace")
                    }
                } else {
                    NSApp.keyWindow?.performClose(nil)
                }
            }
            .keyboardShortcut("w")
        }
        // No printing; frees ⇧⌘P (Page Setup) for Push.
        CommandGroup(replacing: .printItem) {}
    }
}
