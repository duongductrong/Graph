import SwiftUI

private extension GitRepository.PullMode {
    var explanation: String {
        switch self {
        case .merge: "Merge combines both sides and adds a merge commit when needed. The familiar choice."
        case .rebase: "Rebase replays your commits on top of the new ones, keeping history in a straight line."
        case .fastForwardOnly: "Fast-forward only updates when you have no commits of your own to combine; otherwise it stops and tells you."
        }
    }

    var symbol: String {
        switch self {
        case .merge: "arrow.triangle.merge"
        case .rebase: "arrow.up.forward"
        case .fastForwardOnly: "forward"
        }
    }
}

struct GitSettingsView: View {
    @State private var editingIdentity = false
    @AppStorage(GitSettings.pullModeKey) private var pullMode = GitRepository.PullMode.merge
    @AppStorage(GitSettings.pruneOnFetchKey) private var pruneOnFetch = GitSettings.pruneOnFetchDefault
    @AppStorage(AutoFetchSettings.intervalKey) private var autoFetchRaw = AutoFetchSettings.defaultInterval.rawValue
    @AppStorage(NotificationSettings.enabledKey) private var notificationsEnabled = NotificationSettings.enabledDefault
    @AppStorage(NotificationSettings.newCommitsKey) private var notifyNewCommits = NotificationSettings.newCommitsDefault
    @AppStorage(NotificationSettings.longOpsKey) private var notifyLongOps = NotificationSettings.longOpsDefault

    private var scheduler: AutoFetchScheduler { AutoFetchScheduler.shared }
    private var notifications: NotificationService { NotificationService.shared }

    private var autoFetchInterval: Binding<AutoFetchInterval> {
        Binding(
            get: { AutoFetchInterval(rawValue: autoFetchRaw) ?? AutoFetchSettings.defaultInterval },
            set: { newValue in
                autoFetchRaw = newValue.rawValue
                scheduler.reschedule()
            }
        )
    }

    private var isDefault: Bool {
        pullMode == .merge
            && pruneOnFetch == GitSettings.pruneOnFetchDefault
            && autoFetchRaw == AutoFetchSettings.defaultInterval.rawValue
            && notificationsEnabled == NotificationSettings.enabledDefault
            && notifyNewCommits == NotificationSettings.newCommitsDefault
            && notifyLongOps == NotificationSettings.longOpsDefault
    }

    var body: some View {
        Form {
            Section {
                Button("Edit Global Identity…") { editingIdentity = true }
            } header: {
                Text("Commit Identity")
            } footer: {
                Text("Default name and email for commits on this Mac.")
            }

            Section {
                ChoiceTiles(title: "Pull button",
                            choices: GitRepository.PullMode.allCases.map { Choice(value: $0, title: $0.title, symbol: $0.symbol) },
                            selection: $pullMode)
            } header: {
                Text("When You Pull")
            } footer: {
                Text(pullMode.explanation)
            }

            Section("When You Fetch") {
                Toggle(isOn: $pruneOnFetch) {
                    SettingLabel("Tidy up deleted remote branches",
                                 detail: "Removes your copy of branches that were deleted on the server. Your own local branches are never touched. When off, your git configuration decides.")
                }

                Picker(selection: autoFetchInterval) {
                    ForEach(AutoFetchInterval.allCases) { option in
                        Text(option.title).tag(option)
                    }
                } label: {
                    SettingLabel("Background auto-fetch",
                                 detail: "Quietly checks open repositories for remote updates without prompting for credentials.")
                }

                HStack {
                    if let last = scheduler.lastRunAt {
                        Text("Last background check: \(last.graphDateTime)")
                            .appFont(.caption)
                            .foregroundStyle(.secondary)
                    } else {
                        Text("Fetches open tabs sequentially in the background.")
                            .appFont(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button(scheduler.isFetching ? "Fetching…" : "Fetch Open Tabs Now") {
                        Task { await scheduler.fetchOpenRepositories() }
                    }
                    .glassButtonStyle()
                    .controlSize(.small)
                    .disabled(scheduler.isFetching)
                    .pointingHandCursor(!scheduler.isFetching)
                }
            }

            Section("Notifications") {
                Toggle(isOn: $notificationsEnabled) {
                    SettingLabel("Enable macOS notifications",
                                 detail: "Deliver system banners when remotes update or long operations finish while Graph is in the background.")
                }
                .onChange(of: notificationsEnabled) { _, enabled in
                    if enabled {
                        Task { await notifications.requestAuthorizationIfNeeded() }
                    }
                }

                if notificationsEnabled {
                    Toggle(isOn: $notifyNewCommits) {
                        SettingLabel("New commits on upstream",
                                     detail: "Notify when background auto-fetch discovers new commits on your current branch's upstream.")
                    }
                    Toggle(isOn: $notifyLongOps) {
                        SettingLabel("Long remote operations",
                                     detail: "Notify when a fetch, pull, or push takes 5 seconds or longer while Graph is in the background.")
                    }
                    if notifications.permissionState == .denied {
                        HStack {
                            Label("Notifications are turned off for Graph in macOS System Settings.", systemImage: "exclamationmark.triangle.fill")
                                .appFont(.caption)
                                .foregroundStyle(Palette.warning)
                            Spacer()
                            Button("Open System Settings") {
                                notifications.openSystemNotificationSettings()
                            }
                            .glassButtonStyle()
                            .controlSize(.small)
                            .pointingHandCursor()
                        }
                    }
                }
            }

            RestoreDefaultsSection(isDefault: isDefault) {
                pullMode = .merge
                pruneOnFetch = GitSettings.pruneOnFetchDefault
                autoFetchRaw = AutoFetchSettings.defaultInterval.rawValue
                notificationsEnabled = NotificationSettings.enabledDefault
                notifyNewCommits = NotificationSettings.newCommitsDefault
                notifyLongOps = NotificationSettings.longOpsDefault
                scheduler.reschedule()
            }
        }
        .settingsPane()
        .sheet(isPresented: $editingIdentity) { CommitIdentitySheet(repository: nil) }
        .task { await notifications.refreshAuthorizationStatus() }
    }
}
