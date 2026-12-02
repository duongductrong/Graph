import Foundation
import AppKit
import Observation

/// App-wide state: recent repositories.
@MainActor
@Observable
final class AppState {
    static let shared = AppState()

    private(set) var recentRepositories: [URL] = []
    /// When each recent repository was last opened, keyed by path.
    private(set) var lastOpened: [String: Date] = [:]
    private let key = "recentRepositories"
    private let datesKey = "recentRepositoryDates"

    init() {
        recentRepositories = (UserDefaults.standard.stringArray(forKey: key) ?? [])
            .map { URL(fileURLWithPath: $0) }
            .filter { FileManager.default.fileExists(atPath: $0.path) }
        let raw = UserDefaults.standard.dictionary(forKey: datesKey) as? [String: Double] ?? [:]
        lastOpened = raw.mapValues { Date(timeIntervalSince1970: $0) }
    }

    func noteOpened(_ url: URL) {
        recentRepositories.removeAll { $0.standardizedFileURL == url.standardizedFileURL }
        recentRepositories.insert(url, at: 0)
        recentRepositories = Array(recentRepositories.prefix(12))
        lastOpened[url.path] = Date()
        persistRecents()
    }

    func removeRecent(_ url: URL) {
        recentRepositories.removeAll { $0 == url }
        persistRecents()
    }

    func lastOpenedDate(for url: URL) -> Date? {
        lastOpened[url.path]
    }

    private func persistRecents() {
        let paths = Set(recentRepositories.map(\.path))
        lastOpened = lastOpened.filter { paths.contains($0.key) }
        UserDefaults.standard.set(recentRepositories.map(\.path), forKey: key)
        UserDefaults.standard.set(lastOpened.mapValues(\.timeIntervalSince1970), forKey: datesKey)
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
