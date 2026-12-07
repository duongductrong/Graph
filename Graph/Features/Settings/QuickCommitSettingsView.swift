import AppKit
import SwiftUI

/// Settings › Quick Commit pane: global shortcut and floating panel workflow preferences.
struct QuickCommitSettingsView: View {
    @AppStorage(QuickCommitSettings.hotKeyEnabledKey) private var hotKeyEnabled = QuickCommitSettings.hotKeyEnabledDefault
    @AppStorage(QuickCommitSettings.autoGenerateAIKey) private var autoGenerateAI = QuickCommitSettings.autoGenerateAIDefault
    @AppStorage(QuickCommitSettings.showAISummaryKey) private var showAISummary = QuickCommitSettings.showAISummaryDefault
    @AppStorage(QuickCommitSettings.closeAfterCommitKey) private var closeAfterCommit = QuickCommitSettings.closeAfterCommitDefault
    @State private var shortcut = QuickCommitSettings.shortcut()
    @State private var quickCommit = QuickCommitController.shared

    var body: some View {
        Form {
            Section {
                Toggle(isOn: $hotKeyEnabled) {
                    SettingLabel(
                        "Global Quick Commit shortcut",
                        detail: "Opens the floating Quick Commit panel over any app (such as Antigravity or your editor)."
                    )
                }

                if hotKeyEnabled {
                    HStack {
                        SettingLabel("Shortcut", detail: "Press from anywhere to review dirty changes and commit.")
                        Spacer(minLength: Spacing.m)
                        ShortcutRecorderView(shortcut: $shortcut) { updated in
                            QuickCommitSettings.saveShortcut(updated)
                            quickCommit.reloadHotKey()
                        }
                    }

                    if quickCommit.hotKeyRegistrationFailed {
                        Label(
                            "Couldn’t register \(shortcut.displayString). Another app may already be using it.",
                            systemImage: "exclamationmark.triangle.fill"
                        )
                        .appFont(.micro)
                        .foregroundStyle(Palette.warning)
                    }
                }
            } header: {
                Text("Activation")
            } footer: {
                Text("You can also summon Quick Commit from Terminal with `graph quick` (or `graph commit`), or via graph://quick-commit?path=/path/to/repo.")
            }

            Section("Workflow") {
                Toggle(isOn: $autoGenerateAI) {
                    SettingLabel(
                        "Auto-generate AI commit message on open",
                        detail: "Starts writing a commit message in the background as soon as Quick Commit opens."
                    )
                }

                Toggle(isOn: $showAISummary) {
                    SettingLabel(
                        "Show AI change summary & split suggestions",
                        detail: "Displays a 1–2 line overview of what changed and proposes split commit groups when multiple tasks are detected."
                    )
                }

                Toggle(isOn: $closeAfterCommit) {
                    SettingLabel(
                        "Close panel after committing",
                        detail: "Returns focus directly to the app you were using."
                    )
                }
            }

            RestoreDefaultsSection(isDefault: isDefault) {
                hotKeyEnabled = QuickCommitSettings.hotKeyEnabledDefault
                autoGenerateAI = QuickCommitSettings.autoGenerateAIDefault
                showAISummary = QuickCommitSettings.showAISummaryDefault
                closeAfterCommit = QuickCommitSettings.closeAfterCommitDefault
                shortcut = .defaultQuickCommit
                QuickCommitSettings.saveShortcut(.defaultQuickCommit)
                quickCommit.reloadHotKey()
            }
        }
        .settingsPane()
        .onChange(of: hotKeyEnabled) { quickCommit.reloadHotKey() }
        .task { syncShortcut() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            syncShortcut()
        }
    }

    private func syncShortcut() {
        let updated = QuickCommitSettings.shortcut()
        if shortcut != updated { shortcut = updated }
    }

    private var isDefault: Bool {
        hotKeyEnabled == QuickCommitSettings.hotKeyEnabledDefault
            && autoGenerateAI == QuickCommitSettings.autoGenerateAIDefault
            && showAISummary == QuickCommitSettings.showAISummaryDefault
            && closeAfterCommit == QuickCommitSettings.closeAfterCommitDefault
            && shortcut == .defaultQuickCommit
    }
}
