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
    @AppStorage(GitSettings.pullModeKey) private var pullMode = GitRepository.PullMode.merge
    @AppStorage(GitSettings.pruneOnFetchKey) private var pruneOnFetch = GitSettings.pruneOnFetchDefault

    var body: some View {
        Form {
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
            }

            RestoreDefaultsSection(isDefault: pullMode == .merge && pruneOnFetch == GitSettings.pruneOnFetchDefault) {
                pullMode = .merge
                pruneOnFetch = GitSettings.pruneOnFetchDefault
            }
        }
        .settingsPane()
    }
}
