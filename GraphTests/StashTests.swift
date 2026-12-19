import XCTest
import SwiftUI
import AppKit
@testable import Graph

final class StashTests: XCTestCase {
    @MainActor
    func testStashFileListStaysVisibleBesideDiff() async throws {
        let path = "Sources/Features/Preferences/Views/PreferencesDetailView.swift"
        let r = try await TempRepo(initialFiles: [path: "let added = false\n"])
        try r.write(path, "let added = true\n")
        try await r.repo.stashPush(.init(message: "stash layout"))
        let stashes = try await r.repo.stashes()
        let stash = try XCTUnwrap(stashes.first)
        let store = RepositoryStore(repo: r.repo)
        await store.reload()

        let defaults = try XCTUnwrap(UserDefaults(suiteName: "graph.test.stash.\(UUID())"))
        let workspace = WorkspaceStore(defaults: defaults)
        let tab = RepositoryTab(content: .repository(url: r.dir, store: store, error: nil))
        workspace.adoptTabsForTesting([tab], active: tab.id)

        let host = NSHostingView(rootView: RepositoryContentView(store: store, workspace: workspace)
            .defaultAppStorage(defaults))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1380, height: 820),
                              styleMask: [.titled, .resizable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.animationBehavior = .none
        window.contentView = host
        window.orderBack(nil)
        defer { window.close() }

        func tables(in view: NSView) -> [NSTableView] {
            let table = (view as? NSTableView).map { [$0] } ?? []
            return table + view.subviews.flatMap { tables(in: $0) }
        }

        store.sidebarSelection = .stash(stash)
        let deadline = Date().addingTimeInterval(5)
        var loadedDiff: DiffNSTableView?
        repeat {
            try await Task.sleep(for: .milliseconds(10))
            host.layoutSubtreeIfNeeded()
            host.displayIfNeeded()
            loadedDiff = tables(in: host).compactMap { $0 as? DiffNSTableView }.first
        } while (loadedDiff?.numberOfRows ?? 0) == 0 && Date() < deadline

        let diff = try XCTUnwrap(loadedDiff)
        XCTAssertGreaterThan(diff.numberOfRows, 0)
        let fileList = try XCTUnwrap(tables(in: host).first {
            $0 !== diff && !($0 is GraphTableView) && $0.numberOfRows == 1
        })
        let diffPane = try XCTUnwrap(diff.enclosingScrollView)
        let splitView = try XCTUnwrap(sequence(first: diffPane as NSView, next: \.superview)
            .lazy.compactMap { $0 as? NSSplitView }.first)
        let detailColumn = try XCTUnwrap(splitView.arrangedSubviews.first {
            fileList.isDescendant(of: $0) && diffPane.isDescendant(of: $0)
        })

        for width in [CGFloat(1380), 1040] {
            window.setContentSize(NSSize(width: width, height: 820))
            try await Task.sleep(for: .milliseconds(10))
            host.layoutSubtreeIfNeeded()
            host.displayIfNeeded()
            XCTAssertEqual(host.bounds.width, width, accuracy: 1)
            let listFrame = fileList.convert(fileList.bounds, to: host)
            let diffFrame = diffPane.convert(diffPane.bounds, to: host)
            let detailFrame = detailColumn.convert(detailColumn.bounds, to: host)
            XCTAssertEqual(fileList.visibleRect.width, listFrame.width, accuracy: 1,
                           "The sidebar must not cover the file list at width \(width)")
            XCTAssertLessThanOrEqual(listFrame.maxX, diffFrame.minX)
            XCTAssertEqual(diffFrame.maxX, detailFrame.maxX, accuracy: 1,
                           "The diff pane must fill the detail column at width \(width)")
        }
    }

    func testStashOptionsArguments() {
        let basic = GitRepository.StashOptions(message: "  WIP auth  ", includeUntracked: true)
        XCTAssertEqual(basic.arguments, ["stash", "push", "-u", "-m", "WIP auth"])

        let keep = GitRepository.StashOptions(message: "wip", includeUntracked: false, keepIndex: true)
        XCTAssertEqual(keep.arguments, ["stash", "push", "--keep-index", "-m", "wip"])

        // `--staged` is mutually exclusive with `-u` and `--keep-index`.
        let staged = GitRepository.StashOptions(message: "idx", includeUntracked: true, keepIndex: true, stagedOnly: true)
        XCTAssertEqual(staged.arguments, ["stash", "push", "--staged", "-m", "idx"])

        let scoped = GitRepository.StashOptions(message: "", includeUntracked: true, paths: ["a.txt", "b.txt", "a.txt", ""])
        XCTAssertEqual(scoped.arguments, ["stash", "push", "-u", "--", "a.txt", "b.txt"])
    }

    func testStashKeepIndexPreservesStagedChanges() async throws {
        let t = try await TempRepo(initialFiles: ["a.txt": "one\n", "b.txt": "two\n"])
        try t.write("a.txt", "one-staged\n")
        try await t.repo.stage(["a.txt"])
        try t.write("b.txt", "two-unstaged\n")

        try await t.repo.stashPush(GitRepository.StashOptions(
            message: "keep staged",
            includeUntracked: true,
            keepIndex: true
        ))

        let st = try await t.repo.status()
        XCTAssertEqual(st.staged.map(\.path), ["a.txt"])
        XCTAssertTrue(st.unstaged.isEmpty)
        let stashes = try await t.repo.stashes()
        XCTAssertEqual(stashes.count, 1)
        XCTAssertTrue(stashes[0].message.contains("keep staged"))
    }

    func testStashStagedOnlyLeavesUnstagedIntact() async throws {
        let t = try await TempRepo(initialFiles: ["a.txt": "one\n", "b.txt": "two\n"])
        try t.write("a.txt", "one-staged\n")
        try await t.repo.stage(["a.txt"])
        try t.write("b.txt", "two-unstaged\n")

        try await t.repo.stashPush(GitRepository.StashOptions(
            message: "only staged",
            stagedOnly: true
        ))

        let st = try await t.repo.status()
        XCTAssertTrue(st.staged.isEmpty)
        XCTAssertEqual(st.unstaged.map(\.path), ["b.txt"])
        XCTAssertEqual(try t.read("a.txt"), "one\n")
        XCTAssertEqual(try t.read("b.txt"), "two-unstaged\n")
    }

    func testStashSelectedPathsOnlyStashesChosenFiles() async throws {
        let t = try await TempRepo(initialFiles: ["a.txt": "one\n", "b.txt": "two\n"])
        try t.write("a.txt", "one-edited\n")
        try t.write("b.txt", "two-edited\n")
        try t.write("c.txt", "untracked\n")

        try await t.repo.stashPush(GitRepository.StashOptions(
            message: "partial",
            includeUntracked: true,
            paths: ["a.txt", "c.txt"]
        ))

        let st = try await t.repo.status()
        XCTAssertEqual(st.unstaged.map(\.path), ["b.txt"])
        XCTAssertEqual(try t.read("a.txt"), "one\n")
        XCTAssertFalse(FileManager.default.fileExists(atPath: t.dir.appendingPathComponent("c.txt").path))
        XCTAssertEqual(try t.read("b.txt"), "two-edited\n")
    }
}
