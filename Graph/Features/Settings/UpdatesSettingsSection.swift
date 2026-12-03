import SwiftUI

/// General pane: the version in use and how Graph looks for a newer one.
struct UpdatesSettingsSection: View {
    @AppStorage(UpdateChannel.storageKey) private var channel = UpdateChannel.stable
    private var updater: AppUpdater { AppUpdater.shared }

    var body: some View {
        Section("Updates") {
            Toggle(isOn: Binding(get: { updater.automaticallyChecksForUpdates },
                                 set: { updater.setAutomaticallyChecksForUpdates($0) })) {
                SettingLabel("Check for updates automatically", detail: "Looks for a new version once a day.")
            }
            .disabled(!updater.isAvailable)

            Picker(selection: $channel) {
                ForEach(UpdateChannel.allCases) { item in
                    Text(item.title).tag(item)
                }
            } label: {
                SettingLabel("Update channel",
                             detail: "Beta offers early versions as well as stable ones. Switching back never installs an older version.")
            }
            .disabled(!updater.isAvailable)

            HStack {
                SettingLabel("Graph \(version)", detail: status)
                Spacer(minLength: Spacing.m)
                Button("Check Now") { updater.checkForUpdates() }
                    .glassButtonStyle()
                    .disabled(!updater.canCheckForUpdates)
            }
        }
    }

    private var version: String {
        let info = Bundle.main.infoDictionary
        let short = info?["CFBundleShortVersionString"] as? String ?? "?"
        let build = info?["CFBundleVersion"] as? String ?? "?"
        return "\(short) (\(build))"
    }

    private var status: String {
        guard updater.isAvailable else { return "This build cannot update itself." }
        guard let date = updater.lastUpdateCheckDate else { return "Not checked yet." }
        return "Last checked \(date.formatted(date: .abbreviated, time: .shortened))."
    }
}
