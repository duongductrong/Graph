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

/// How often Graph quietly fetches remotes in the background for open repositories.
enum AutoFetchInterval: Int, CaseIterable, Identifiable, Sendable {
    case off = 0
    case fiveMinutes = 300
    case fifteenMinutes = 900
    case thirtyMinutes = 1800

    var id: Int { rawValue }

    var title: String {
        switch self {
        case .off: "Off"
        case .fiveMinutes: "Every 5 minutes"
        case .fifteenMinutes: "Every 15 minutes"
        case .thirtyMinutes: "Every 30 minutes"
        }
    }

    var seconds: TimeInterval? {
        rawValue > 0 ? TimeInterval(rawValue) : nil
    }
}

enum AutoFetchSettings {
    static let intervalKey = "graph.fetch.autoInterval"
    static let defaultInterval = AutoFetchInterval.fifteenMinutes

    static func interval(_ defaults: UserDefaults = .standard) -> AutoFetchInterval {
        guard defaults.object(forKey: intervalKey) != nil else { return defaultInterval }
        return AutoFetchInterval(rawValue: defaults.integer(forKey: intervalKey)) ?? defaultInterval
    }
}

enum NotificationSettings {
    static let enabledKey = "graph.notifications.enabled"
    static let enabledDefault = true
    static let newCommitsKey = "graph.notifications.newCommits"
    static let newCommitsDefault = true
    static let longOpsKey = "graph.notifications.longOps"
    static let longOpsDefault = true
    /// Minimum duration (seconds) before a remote operation notifies on completion in the background.
    static let longOpThreshold: TimeInterval = 5

    static func isEnabled(_ defaults: UserDefaults = .standard) -> Bool {
        defaults.object(forKey: enabledKey) as? Bool ?? enabledDefault
    }

    static func notifiesNewCommits(_ defaults: UserDefaults = .standard) -> Bool {
        isEnabled(defaults) && (defaults.object(forKey: newCommitsKey) as? Bool ?? newCommitsDefault)
    }

    static func notifiesLongOps(_ defaults: UserDefaults = .standard) -> Bool {
        isEnabled(defaults) && (defaults.object(forKey: longOpsKey) as? Bool ?? longOpsDefault)
    }
}

enum QuickCommitSettings {
    static let showMenuBarKey = "graph.quickCommit.showMenuBar"
    static let showMenuBarDefault = true
    static let hotKeyEnabledKey = "graph.quickCommit.hotKeyEnabled"
    static let hotKeyEnabledDefault = true
    static let hotKeyDataKey = "graph.quickCommit.hotKeyData"
    static let autoGenerateAIKey = "graph.quickCommit.autoGenerateAI"
    static let autoGenerateAIDefault = false
    static let showAISummaryKey = "graph.quickCommit.showAISummary"
    static let showAISummaryDefault = true
    static let closeAfterCommitKey = "graph.quickCommit.closeAfterCommit"
    static let closeAfterCommitDefault = true

    static func showsMenuBar(_ defaults: UserDefaults = .standard) -> Bool {
        defaults.object(forKey: showMenuBarKey) as? Bool ?? showMenuBarDefault
    }

    static func isHotKeyEnabled(_ defaults: UserDefaults = .standard) -> Bool {
        defaults.object(forKey: hotKeyEnabledKey) as? Bool ?? hotKeyEnabledDefault
    }

    static func autoGeneratesAI(_ defaults: UserDefaults = .standard) -> Bool {
        defaults.object(forKey: autoGenerateAIKey) as? Bool ?? autoGenerateAIDefault
    }

    static func showsAISummary(_ defaults: UserDefaults = .standard) -> Bool {
        defaults.object(forKey: showAISummaryKey) as? Bool ?? showAISummaryDefault
    }

    static func closesAfterCommit(_ defaults: UserDefaults = .standard) -> Bool {
        defaults.object(forKey: closeAfterCommitKey) as? Bool ?? closeAfterCommitDefault
    }

    static func shortcut(_ defaults: UserDefaults = .standard) -> GlobalShortcut {
        guard let data = defaults.data(forKey: hotKeyDataKey),
              let decoded = try? JSONDecoder().decode(GlobalShortcut.self, from: data),
              decoded.isValidGlobalShortcut else {
            return .defaultQuickCommit
        }
        return decoded
    }

    static func saveShortcut(_ shortcut: GlobalShortcut, defaults: UserDefaults = .standard) {
        if let data = try? JSONEncoder().encode(shortcut) {
            defaults.set(data, forKey: hotKeyDataKey)
        }
    }

    static func resetDefaults(_ defaults: UserDefaults = .standard) {
        defaults.set(showMenuBarDefault, forKey: showMenuBarKey)
        defaults.set(hotKeyEnabledDefault, forKey: hotKeyEnabledKey)
        defaults.removeObject(forKey: hotKeyDataKey)
        defaults.set(autoGenerateAIDefault, forKey: autoGenerateAIKey)
        defaults.set(showAISummaryDefault, forKey: showAISummaryKey)
        defaults.set(closeAfterCommitDefault, forKey: closeAfterCommitKey)
    }
}
