import XCTest
@testable import Graph

/// Opening folders from outside (Finder, the Dock, `open -a`, `graph open`) and the Recents list behind the Dock menu.
@MainActor
final class OpenFolderTests: XCTestCase {
    private var suiteName: String!
    private var defaults: UserDefaults!
    private var scratch: URL!

    override func setUp() {
        super.setUp()
        suiteName = "com.trongduong.graph.tests.openfolder.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)!
        scratch = FileManager.default.temporaryDirectory.appendingPathComponent("graph-openfolder-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suiteName)
        try? FileManager.default.removeItem(at: scratch)
        super.tearDown()
    }

    private func canonical(_ url: URL) -> URL {
        URL(fileURLWithPath: GitRepository.canonicalPath(url.path))
    }

    // MARK: Resolver

    func testRepositoryRootSubfolderAndFileAllResolveToCanonicalRoot() async throws {
        let t = try await TempRepo(initialFiles: ["src/deep/main.swift": "print(1)\n"])
        let root = canonical(t.dir)

        for input in [t.dir, t.dir.appendingPathComponent("src/deep"), t.dir.appendingPathComponent("src/deep/main.swift")] {
            let result = await WorkspaceStore.resolveFolder(input)
            XCTAssertEqual(result, .repository(root), input.path)
        }
    }

    func testSymlinkToRepositoryResolvesToRealPath() async throws {
        let t = try await TempRepo()
        let link = scratch.appendingPathComponent("link")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: t.dir)

        let result = await WorkspaceStore.resolveFolder(link)
        XCTAssertEqual(result, .repository(canonical(t.dir)))
    }

    func testLinkedWorktreeResolvesToItself() async throws {
        let t = try await TempRepo()
        let wt = t.root.appendingPathComponent("wt")
        try await t.git.run(["worktree", "add", "-q", "-b", "topic", wt.path])

        let result = await WorkspaceStore.resolveFolder(wt)
        XCTAssertEqual(result, .repository(canonical(wt)))
    }

    func testPlainFolderIsNotARepository() async throws {
        let folder = scratch.appendingPathComponent("plain")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)

        let result = await WorkspaceStore.resolveFolder(folder)
        XCTAssertEqual(result, .notARepository(folder.standardizedFileURL))
    }

    func testMissingFolderFails() async {
        let missing = scratch.appendingPathComponent("gone")
        guard case .failed = await WorkspaceStore.resolveFolder(missing) else {
            return XCTFail("a missing folder should fail")
        }
    }

    // MARK: Workspace

    func testOpenFolderOpensRepositoryRootInATab() async throws {
        let t = try await TempRepo(initialFiles: ["src/a.txt": "a\n"])
        let workspace = WorkspaceStore(defaults: defaults)

        await workspace.openFolder(t.dir.appendingPathComponent("src"))
        await workspace.openFolder(t.dir)

        XCTAssertEqual(workspace.tabs.compactMap(\.url), [canonical(t.dir)], "subfolder and root share one tab")
        XCTAssertNil(workspace.folderPrompt)
    }

    func testOpenFolderOffersToInitializePlainFolder() async throws {
        let folder = scratch.appendingPathComponent("plain")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let workspace = WorkspaceStore(defaults: defaults)

        await workspace.openFolder(folder)
        XCTAssertEqual(workspace.folderPrompt, .initialize(folder.standardizedFileURL))
        XCTAssertTrue(workspace.tabs.allSatisfy { $0.url == nil })

        await workspace.initializeRepository(at: folder)
        XCTAssertTrue(FileManager.default.fileExists(atPath: folder.appendingPathComponent(".git").path))
        XCTAssertEqual(workspace.tabs.compactMap { $0.url.map(canonical) }, [canonical(folder)])
    }

    func testOpenFolderClosesTheOpenRepositoryDialog() async throws {
        let t = try await TempRepo()
        let workspace = WorkspaceStore(defaults: defaults)
        workspace.presentOpenRepository()

        await workspace.openFolder(t.dir)
        XCTAssertNil(workspace.activeSheet)
    }

    // MARK: Recents

    func testNoteOpenedDeduplicatesSymlinkedSpellings() throws {
        let repo = scratch.appendingPathComponent("repo")
        try FileManager.default.createDirectory(at: repo.appendingPathComponent(".git"), withIntermediateDirectories: true)
        let link = scratch.appendingPathComponent("link")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: repo)
        let state = AppState(defaults: defaults)

        state.noteOpened(repo)
        state.noteOpened(link)
        state.noteOpened(canonical(repo))

        XCTAssertEqual(state.recentRepositories, [canonical(repo)])
        XCTAssertNotNil(state.lastOpenedDate(for: repo))

        state.removeRecent(link)
        XCTAssertTrue(state.recentRepositories.isEmpty)
    }

    func testStoredRecentsAreMigratedOnLoad() throws {
        let fm = FileManager.default
        let repo = scratch.appendingPathComponent("repo")
        try fm.createDirectory(at: repo.appendingPathComponent(".git"), withIntermediateDirectories: true)
        let sub = repo.appendingPathComponent("src")
        try fm.createDirectory(at: sub, withIntermediateDirectories: true)
        let other = scratch.appendingPathComponent("other")
        try fm.createDirectory(at: other.appendingPathComponent(".git"), withIntermediateDirectories: true)
        let link = scratch.appendingPathComponent("link")
        try fm.createSymbolicLink(at: link, withDestinationURL: repo)
        let missing = scratch.appendingPathComponent("missing")

        let old = Date(timeIntervalSince1970: 1_000)
        let new = Date(timeIntervalSince1970: 2_000)
        defaults.set([sub.path, missing.path, other.path, link.path, repo.path], forKey: "recentRepositories")
        defaults.set([sub.path: old.timeIntervalSince1970, link.path: new.timeIntervalSince1970,
                      other.path: old.timeIntervalSince1970], forKey: "recentRepositoryDates")

        let state = AppState(defaults: defaults)

        XCTAssertEqual(state.recentRepositories, [canonical(repo), canonical(other)])
        XCTAssertEqual(state.lastOpenedDate(for: repo), new, "keeps the newest date of the merged entries")
        // The cleaned list is written back, so the next launch starts from it.
        XCTAssertEqual(defaults.stringArray(forKey: "recentRepositories"), [canonical(repo).path, canonical(other).path])
    }

    // MARK: Titles and Dock menu

    func testSameNamedRepositoriesGetParentPrefixedTitles() {
        let urls = [
            URL(fileURLWithPath: "/code/crm-platform-mf"),
            URL(fileURLWithPath: "/code/worktrees/crm-platform-mf"),
            URL(fileURLWithPath: "/code/loyalty-web-ui"),
            URL(fileURLWithPath: "/code/CRM-Platform-MF"),
        ]
        XCTAssertEqual(WorkspaceStore.disambiguatedTitles(for: urls),
                       ["code/crm-platform-mf", "worktrees/crm-platform-mf", "loyalty-web-ui", "code/CRM-Platform-MF"])
    }

    func testDockMenuSkipsMissingFoldersAndCapsTheList() {
        let recents = (0..<14).map { URL(fileURLWithPath: "/code/repo\($0)") }
        let entries = DockMenuModel.entries(from: recents) { $0 != "/code/repo1" }

        XCTAssertEqual(entries.count, DockMenuModel.limit)
        XCTAssertFalse(entries.contains { $0.url.path == "/code/repo1" })
        XCTAssertEqual(entries.first, .init(title: "repo0", url: URL(fileURLWithPath: "/code/repo0")))
        XCTAssertFalse(entries.contains { $0.title.isEmpty || $0.title == "Untitled" })
    }
}
