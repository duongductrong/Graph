import Foundation
import AppKit
import Observation

/// App-wide state: recent repositories.
@MainActor
@Observable
final class AppState {
    static let shared = AppState()

    /// Most recent first. Each entry is a repository root at its canonical path (symlinks resolved), so one
    /// repository never shows twice under different spellings.
    private(set) var recentRepositories: [URL] = []
    /// When each recent repository was last opened, keyed by canonical path.
    private(set) var lastOpened: [String: Date] = [:]
    private let key = "recentRepositories"
    private let datesKey = "recentRepositoryDates"
    private let defaults: UserDefaults
    static let maxRecents = 12

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let storedPaths = defaults.stringArray(forKey: key) ?? []
        let rawDates = defaults.dictionary(forKey: datesKey) as? [String: Double] ?? [:]
        let migrated = Self.normalizedRecents(
            paths: storedPaths,
            dates: rawDates.mapValues { Date(timeIntervalSince1970: $0) }
        )
        recentRepositories = migrated.paths.map { URL(fileURLWithPath: $0) }
        lastOpened = migrated.dates
        if migrated.paths != storedPaths || migrated.dates.mapValues(\.timeIntervalSince1970) != rawDates {
            persistRecents()
        }
    }

    /// Cleans a stored Recents list: drops missing folders, maps subfolders to their repository root, resolves
    /// symlinks, and collapses duplicates (keeping the first position and the newest date).
    nonisolated static func normalizedRecents(paths: [String], dates: [String: Date]) -> (paths: [String], dates: [String: Date]) {
        var result: [String] = []
        var resultDates: [String: Date] = [:]
        for path in paths where FileManager.default.fileExists(atPath: path) {
            let canonical = GitRepository.canonicalPath(repositoryRoot(containing: path) ?? path)
            if let date = dates[path] {
                resultDates[canonical] = max(resultDates[canonical] ?? date, date)
            }
            guard !result.contains(canonical) else { continue }
            result.append(canonical)
        }
        result = Array(result.prefix(maxRecents))
        let kept = Set(result)
        return (result, resultDates.filter { kept.contains($0.key) })
    }

    /// The nearest folder at or above `path` holding a `.git` entry (a directory, or the file of a linked worktree or
    /// submodule). Stats only, no `git` process, so it is cheap enough for launch.
    nonisolated static func repositoryRoot(containing path: String) -> String? {
        var current = URL(fileURLWithPath: path).standardizedFileURL
        while true {
            if FileManager.default.fileExists(atPath: current.appendingPathComponent(".git").path) { return current.path }
            let parent = current.deletingLastPathComponent()
            if parent.path == current.path { return nil }
            current = parent
        }
    }

    func noteOpened(_ url: URL) {
        let path = GitRepository.canonicalPath(url.path)
        recentRepositories.removeAll { GitRepository.canonicalPath($0.path) == path }
        recentRepositories.insert(URL(fileURLWithPath: path), at: 0)
        recentRepositories = Array(recentRepositories.prefix(Self.maxRecents))
        lastOpened[path] = Date()
        persistRecents()
    }

    func removeRecent(_ url: URL) {
        let path = GitRepository.canonicalPath(url.path)
        recentRepositories.removeAll { GitRepository.canonicalPath($0.path) == path }
        persistRecents()
    }

    func lastOpenedDate(for url: URL) -> Date? {
        lastOpened[url.path] ?? lastOpened[GitRepository.canonicalPath(url.path)]
    }

    private func persistRecents() {
        let paths = Set(recentRepositories.map(\.path))
        lastOpened = lastOpened.filter { paths.contains($0.key) }
        defaults.set(recentRepositories.map(\.path), forKey: key)
        defaults.set(lastOpened.mapValues(\.timeIntervalSince1970), forKey: datesKey)
    }

    /// Shows an open panel and returns the chosen folder.
    func chooseFolder() -> URL? {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.prompt = "Open Repository"
        panel.message = "Choose a Git repository folder"
        return panel.runModal() == .OK ? panel.url : nil
    }

    /// Shows an open panel for picking a destination parent directory (allowing folder creation).
    func chooseParentFolder(prompt: String = "Choose",
                            message: String = "Choose a destination folder",
                            initialDirectory: URL? = nil) -> URL? {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = prompt
        panel.message = message
        panel.directoryURL = initialDirectory
        return panel.runModal() == .OK ? panel.url : nil
    }
}
