import AppKit
import SwiftUI

/// The panes of the Settings window, in toolbar order.
enum SettingsPane: String, CaseIterable, Identifiable {
    case general, appearance, history, diff, git, accounts, ai, license, licenses

    static let storageKey = "graph.settings.pane"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .general: "General"
        case .appearance: "Appearance"
        case .history: "Commit Graph"
        case .diff: "Diff"
        case .git: "Git"
        case .accounts: "Accounts"
        case .ai: "AI"
        case .license: "License"
        case .licenses: "Open Source"
        }
    }

    var symbol: String {
        switch self {
        case .general: "gearshape"
        case .appearance: "paintbrush"
        case .history: "point.3.connected.trianglepath.dotted"
        case .diff: "plusminus"
        case .git: "arrow.triangle.branch"
        case .accounts: "person.crop.circle"
        case .ai: "sparkles"
        case .license: "key.fill"
        case .licenses: "doc.text"
        }
    }
}

/// Preferences window (⌘,).
struct SettingsView: View {
    @AppStorage(SettingsPane.storageKey) private var pane = SettingsPane.general

    var body: some View {
        TabView(selection: $pane) {
            ForEach(SettingsPane.allCases) { item in
                content(item)
                    .tabItem { Label(item.title, systemImage: item.symbol) }
                    .tag(item)
            }
        }
    }

    @ViewBuilder
    private func content(_ pane: SettingsPane) -> some View {
        switch pane {
        case .general: GeneralSettingsView()
        case .appearance: AppearanceSettingsView()
        case .history: HistorySettingsView()
        case .diff: DiffSettingsView()
        case .git: GitSettingsView()
        case .accounts: AccountsSettingsView()
        case .ai: AISettingsView()
        case .license: LicenseSettingsView()
        case .licenses: LicensesSettingsView()
        }
    }
}

#if DEBUG
/// `GRAPH_OPEN_SETTINGS=<pane>` opens Settings on that pane at launch, for checking the panes.
private struct SettingsLaunchModifier: ViewModifier {
    @Environment(\.openSettings) private var openSettings

    func body(content: Content) -> some View {
        content.task {
            guard let raw = ProcessInfo.processInfo.environment["GRAPH_OPEN_SETTINGS"],
                  let pane = SettingsPane(rawValue: raw) else { return }
            UserDefaults.standard.set(pane.rawValue, forKey: SettingsPane.storageKey)
            openSettings()
            // The workspace's own New Tab dialog would otherwise keep the focus, leaving Settings drawn inactive.
            try? await Task.sleep(for: .seconds(2))
            NSApp.activate(ignoringOtherApps: true)
            NSApp.windows.first { $0.identifier?.rawValue == "com_apple_SwiftUI_Settings_window" }?
                .makeKeyAndOrderFront(nil)
        }
    }
}

extension View {
    func opensSettingsOnLaunch() -> some View { modifier(SettingsLaunchModifier()) }
}
#endif
