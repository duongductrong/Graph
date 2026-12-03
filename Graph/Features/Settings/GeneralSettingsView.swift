import AppKit
import SwiftUI

extension AppTheme {
    var symbol: String {
        switch self {
        case .system: "circle.lefthalf.filled"
        case .light: "sun.max"
        case .dark: "moon"
        }
    }

    /// Applies to every window of the app; `system` hands the choice back to macOS.
    @MainActor
    func apply() {
        let appearance: NSAppearance? = switch self {
        case .system: nil
        case .light: NSAppearance(named: .aqua)
        case .dark: NSAppearance(named: .darkAqua)
        }
        NSApplication.shared.appearance = appearance
    }
}

struct GeneralSettingsView: View {
    @AppStorage(AppTheme.storageKey) private var theme = AppTheme.system
    @AppStorage(WorkspaceSettings.showTabBarKey) private var showTabBar = WorkspaceSettings.showTabBarDefault
    @AppStorage(WorkspaceSettings.reopenTabsKey) private var reopenTabs = WorkspaceSettings.reopenTabsDefault
    @AppStorage(AvatarSettings.enabledKey) private var loadAvatars = true
    @State private var launcher = QuickLaunchStore.shared

    var body: some View {
        Form {
            Section("Appearance") {
                ChoiceTiles(title: "Theme",
                            choices: AppTheme.allCases.map { Choice(value: $0, title: $0.title, symbol: $0.symbol) },
                            selection: $theme)
            }

            Section("Tabs") {
                Toggle(isOn: $reopenTabs) {
                    SettingLabel("Reopen tabs when Graph starts",
                                 detail: "Brings back the repositories you had open. Pinned tabs always come back.")
                }
                Toggle(isOn: $showTabBar) {
                    SettingLabel("Always show the tab bar",
                                 detail: "When off, the bar appears only once two or more tabs are open.")
                }
            }

            openIn

            UpdatesSettingsSection()

            Section("Privacy") {
                Toggle(isOn: $loadAvatars) {
                    SettingLabel("Show author profile pictures",
                                 detail: "Asks GitHub (using the gh tool if installed) and Gravatar, sending the repository name, commit IDs and a scrambled form (hash) of author emails. When off, you see initials and nothing is sent.")
                }
            }

            RestoreDefaultsSection(isDefault: isDefault) {
                theme = .system
                reopenTabs = WorkspaceSettings.reopenTabsDefault
                showTabBar = WorkspaceSettings.showTabBarDefault
                loadAvatars = true
            }
        }
        .settingsPane()
        .onChange(of: theme) { _, value in value.apply() }
        .onChange(of: loadAvatars) { AvatarStore.shared.settingsChanged() }
        .onAppear { launcher.refreshInstalledApps() }
    }

    private var isDefault: Bool {
        theme == .system && reopenTabs == WorkspaceSettings.reopenTabsDefault
            && showTabBar == WorkspaceSettings.showTabBarDefault && loadAvatars
    }

    private var openIn: some View {
        Section("Open In") {
            if let preferred = launcher.preferredTerminal {
                Picker(selection: Binding(get: { preferred.id }, set: { id in
                    if let app = launcher.terminals.first(where: { $0.id == id }) { launcher.noteLaunched(app) }
                })) {
                    ForEach(launcher.terminals) { app in
                        Text(app.name).tag(app.id)
                    }
                } label: {
                    SettingLabel("Terminal", detail: "Listed under Repository › Open In. Follows the last terminal you used.")
                }
            }
            ForEach(launcher.customApps) { app in
                HStack(spacing: Spacing.m) {
                    Image(nsImage: app.menuIcon())
                    Text(app.name)
                    Spacer(minLength: Spacing.m)
                    Button("Remove") { launcher.removeCustomApp(app) }
                        .glassButtonStyle()
                        .controlSize(.small)
                }
            }
            HStack {
                SettingLabel("Your own apps", detail: "Common terminals and editors are found for you. Add any other app here.")
                Spacer(minLength: Spacing.m)
                Button("Add App…") {
                    if let url = launcher.chooseCustomApp(for: "repositories") { launcher.addCustomApp(url: url) }
                }
                .glassButtonStyle()
            }
        }
    }
}
