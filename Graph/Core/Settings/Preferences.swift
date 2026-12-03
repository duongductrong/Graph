import Foundation

// User preferences that more than one place reads. Each has one key and one default, shared by the Settings
// window (`@AppStorage`) and the code that acts on it. Keys already on users' Macs must never be renamed.

/// Light, dark, or whatever macOS is set to.
enum AppTheme: String, CaseIterable, Identifiable, Sendable {
    case system, light, dark

    static let storageKey = "graph.theme"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .system: "System"
        case .light: "Light"
        case .dark: "Dark"
        }
    }

    static func current(_ defaults: UserDefaults = .standard) -> AppTheme {
        defaults.string(forKey: storageKey).flatMap(AppTheme.init(rawValue:)) ?? .system
    }
}

enum WorkspaceSettings {
    static let reopenTabsKey = "graph.reopenTabs"
    static let reopenTabsDefault = true
    static let showTabBarKey = "graph.showTabBar"
    static let showTabBarDefault = true

    static func reopensTabs(_ defaults: UserDefaults = .standard) -> Bool {
        defaults.object(forKey: reopenTabsKey) as? Bool ?? reopenTabsDefault
    }
}

enum HistorySettings {
    static let limitKey = "graph.history.limit"
    static let limitDefault = 2000
    static let limitOptions = [500, 2000, 5000, 10_000, 20_000]
    static let showRemoteBranchesKey = "graph.history.showRemoteBranches"
    static let showRemoteBranchesDefault = true

    static func limit(_ defaults: UserDefaults = .standard) -> Int {
        let stored = defaults.integer(forKey: limitKey)
        return stored > 0 ? stored : limitDefault
    }

    static func showsRemoteBranches(_ defaults: UserDefaults = .standard) -> Bool {
        defaults.object(forKey: showRemoteBranchesKey) as? Bool ?? showRemoteBranchesDefault
    }
}

enum GitSettings {
    static let pullModeKey = "graph.pullMode"
    static let pruneOnFetchKey = "graph.fetch.prune"
    static let pruneOnFetchDefault = true

    static func prunesOnFetch(_ defaults: UserDefaults = .standard) -> Bool {
        defaults.object(forKey: pruneOnFetchKey) as? Bool ?? pruneOnFetchDefault
    }
}
