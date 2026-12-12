import XCTest
@testable import Graph

@MainActor
final class PreferencesTests: XCTestCase {
    private var suiteName: String!
    private var defaults: UserDefaults!

    override func setUp() {
        super.setUp()
        suiteName = "com.trongduong.graph.tests.preferences.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)!
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suiteName)
        super.tearDown()
    }

    private func temporaryFolder() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("prefs-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }

    func testDefaultsMatchEarlierBehaviour() {
        XCTAssertTrue(WorkspaceSettings.reopensTabs(defaults))
        XCTAssertEqual(HistorySettings.limit(defaults), 2000)
        XCTAssertTrue(HistorySettings.showsRemoteBranches(defaults))
        XCTAssertTrue(GitSettings.prunesOnFetch(defaults))
        XCTAssertEqual(AppTheme.current(defaults), .system)
        XCTAssertEqual(DiffPreferences.load(defaults),
                       DiffPreferences(mode: .sideBySide, wrapLines: false, ignoreWhitespace: false))
    }

    func testDiffStartsFromPreferences() {
        defaults.set(DiffViewMode.unified.rawValue, forKey: DiffPreferences.modeKey)
        defaults.set(true, forKey: DiffPreferences.wrapLinesKey)
        defaults.set(true, forKey: DiffPreferences.ignoreWhitespaceKey)
        let preferences = DiffPreferences.load(defaults)
        let repo = GitRepository(url: FileManager.default.temporaryDirectory)
        let source = DiffSource.workingTree(path: "a.txt")

        let viewer = DiffViewModel(repo: repo, source: source, preferences: preferences)
        XCTAssertEqual(viewer.mode, .unified)
        XCTAssertTrue(viewer.wrapLines)
        XCTAssertTrue(viewer.ignoreWhitespace)

        // Ignoring whitespace would take away the per-hunk buttons.
        let staging = DiffViewModel(repo: repo, source: source, hunkEditing: true, preferences: preferences)
        XCTAssertTrue(staging.hunkEditing)
        XCTAssertFalse(staging.ignoreWhitespace)
    }

    func testTurningOffReopenKeepsOnlyPinnedTabs() throws {
        let root = try temporaryFolder()
        let urls = ["pinned", "other"].map { root.appendingPathComponent($0) }
        for url in urls { try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true) }
        let paths = urls.map { $0.standardizedFileURL.path }
        defaults.set(paths, forKey: "workspace.openTabs")
        defaults.set([paths[0]], forKey: "workspace.pinnedTabs")

        XCTAssertEqual(WorkspaceStore(defaults: defaults).tabs.count, 2)

        defaults.set(false, forKey: WorkspaceSettings.reopenTabsKey)
        let store = WorkspaceStore(defaults: defaults)
        XCTAssertEqual(store.tabs.compactMap { $0.url?.standardizedFileURL.path }, [paths[0]])
    }

    func testFetchPrunesOnlyWhenAsked() async throws {
        let root = try temporaryFolder()
        let server = root.appendingPathComponent("server")
        let client = root.appendingPathComponent("client")
        func git(_ args: [String], in dir: URL) throws {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/git")
            process.arguments = ["-c", "user.name=T", "-c", "user.email=t@example.com", "-c", "commit.gpgsign=false"] + args
            process.currentDirectoryURL = dir
            process.standardOutput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice
            try process.run()
            process.waitUntilExit()
            XCTAssertEqual(process.terminationStatus, 0, args.joined(separator: " "))
        }
        try git(["init", "-q", "-b", "main", "server"], in: root)
        try git(["commit", "-q", "--allow-empty", "-m", "one"], in: server)
        try git(["branch", "gone"], in: server)
        try git(["clone", "-q", "server", "client"], in: root)
        try git(["config", "fetch.prune", "false"], in: client)
        try git(["branch", "-q", "-D", "gone"], in: server)
        let repo = GitRepository(url: client)

        try await repo.fetch(prune: false)
        let kept = try await repo.raw(["branch", "-r"])
        XCTAssertTrue(kept.contains("origin/gone"))

        try await repo.fetch(prune: true)
        let pruned = try await repo.raw(["branch", "-r"])
        XCTAssertFalse(pruned.contains("origin/gone"))
    }

    func testSettingsSidebarNavigationHistoryAndPersistence() {
        let nav = SettingsNavigationState(defaults: defaults)
        XCTAssertEqual(nav.selectedPane, .general)
        XCTAssertFalse(nav.canGoBack)
        XCTAssertFalse(nav.canGoForward)

        nav.select(.appearance)
        nav.select(.git)
        XCTAssertEqual(nav.selectedPane, .git)
        XCTAssertEqual(defaults.string(forKey: SettingsPane.storageKey), SettingsPane.git.rawValue)
        XCTAssertTrue(nav.canGoBack)
        XCTAssertFalse(nav.canGoForward)

        nav.goBack()
        XCTAssertEqual(nav.selectedPane, .appearance)
        XCTAssertTrue(nav.canGoForward)

        nav.goForward()
        XCTAssertEqual(nav.selectedPane, .git)
        XCTAssertFalse(nav.canGoForward)

        // New selection clears forward history and ignores duplicate selection.
        nav.goBack()
        nav.select(.appearance)
        XCTAssertTrue(nav.canGoForward)
        nav.select(.ai)
        XCTAssertFalse(nav.canGoForward)
        XCTAssertEqual(SettingsPane.lastSelected(defaults), .ai)
    }

    func testSettingsSidebarCoversEveryPaneAndMatchesKeywords() {
        XCTAssertEqual(Set(SettingsPane.sidebarOrder), Set(SettingsPane.allCases))
        XCTAssertEqual(SettingsPane.sidebarOrder.count, SettingsPane.allCases.count)
        XCTAssertTrue(SettingsPane.appearance.matches("font"))
        XCTAssertTrue(SettingsPane.git.matches("rebase"))
        XCTAssertTrue(SettingsPane.quickCommit.matches("hotkey"))
        XCTAssertTrue(SettingsPane.about.matches("sparkle"))
        XCTAssertTrue(SettingsPane.about.matches("open source"))
        XCTAssertTrue(SettingsPane.about.matches("updates"))
        XCTAssertFalse(SettingsPane.diff.matches("sparkle"))

        // Removed license pane and legacy "licenses" pane both map cleanly onto About.
        defaults.set("license", forKey: SettingsPane.storageKey)
        XCTAssertEqual(SettingsPane.lastSelected(defaults), .about)
        defaults.set("licenses", forKey: SettingsPane.storageKey)
        XCTAssertEqual(SettingsPane.lastSelected(defaults), .about)
    }

    func testSettingsNavigationPersistsWithoutGlobalUserDefaultsBroadcast() {
        let nav = SettingsNavigationState.shared
        let original = nav.selectedPane
        let previousStored = UserDefaults.standard.string(forKey: SettingsPane.storageKey)
        defer {
            nav.selectedPane = original
            nav.flushPersistence()
            if let previousStored {
                CFPreferencesSetAppValue(
                    SettingsPane.storageKey as CFString,
                    previousStored as CFString,
                    kCFPreferencesCurrentApplication
                )
            } else {
                CFPreferencesSetAppValue(
                    SettingsPane.storageKey as CFString,
                    nil,
                    kCFPreferencesCurrentApplication
                )
            }
        }

        var broadcastCount = 0
        let token = NotificationCenter.default.addObserver(
            forName: UserDefaults.didChangeNotification,
            object: nil,
            queue: nil
        ) { _ in
            broadcastCount += 1
        }
        defer { NotificationCenter.default.removeObserver(token) }

        let target: SettingsPane = original == .appearance ? .git : .appearance
        nav.select(target)
        nav.flushPersistence()

        XCTAssertEqual(broadcastCount, 0, "Switching Settings panes must not trigger global UserDefaults.didChangeNotification storms.")
        XCTAssertEqual(SettingsPane.lastSelected(.standard), target)
    }

    func testCodeFontCatalogCachesMonospaceDiscoveryAndStyles() {
        CodeFontCatalog.clearCache()
        XCTAssertNil(CodeFontCatalog.cachedInstalledMonospaceFamilies())

        let first = CodeFontCatalog.installedMonospaceFamilies()
        XCTAssertFalse(first.isEmpty)
        XCTAssertEqual(CodeFontCatalog.cachedInstalledMonospaceFamilies(), first)

        let t0 = CFAbsoluteTimeGetCurrent()
        let second = CodeFontCatalog.installedMonospaceFamilies()
        let elapsedMS = (CFAbsoluteTimeGetCurrent() - t0) * 1000
        XCTAssertEqual(second, first)
        XCTAssertLessThan(elapsedMS, 5.0, "Cached monospace font discovery should return immediately.")

        let menloStyles = CodeFontCatalog.availableStyles(forFamily: "Menlo")
        XCTAssertFalse(menloStyles.isEmpty)
        XCTAssertNotNil(CodeFontCatalog.resolveFont(family: "Menlo", styleName: "Regular", cssWeight: 400, size: 12.5))
    }
}
