import XCTest
import SwiftUI
import AppKit
@testable import Graph

@MainActor
final class SidebarVirtualizationTests: XCTestCase {
    private func makeRef(_ kind: RefKind, _ name: String, current: Bool = false, sha: String = "a") -> GitRef {
        let prefix: String
        switch kind {
        case .localBranch: prefix = "refs/heads/"
        case .remoteBranch: prefix = "refs/remotes/"
        case .tag: prefix = "refs/tags/"
        case .head, .stash: prefix = ""
        }
        return GitRef(fullName: prefix + name, name: name, kind: kind, target: sha, isCurrent: current)
    }

    private func makeStash(_ i: Int, message: String) -> Stash {
        Stash(ref: "stash@{\(i)}", sha: "s\(i)", message: message, date: Date(timeIntervalSince1970: Double(1000 - i)))
    }

    func testRefIndexSortsLocalsGroupsRemotesAndSortsTags() {
        let refs = [
            makeRef(.localBranch, "zeta"),
            makeRef(.localBranch, "Alpha"),
            makeRef(.localBranch, "main", current: true),
            makeRef(.remoteBranch, "origin/topic/HEAD"),
            makeRef(.remoteBranch, "origin/z-branch"),
            makeRef(.remoteBranch, "origin/a-branch"),
            makeRef(.remoteBranch, "fork/feat/ui"),
            makeRef(.tag, "v1.2.0"),
            makeRef(.tag, "v1.10.0"),
            makeRef(.tag, "v1.1.0"),
        ]

        let index = SidebarRefIndex.build(refs: refs)

        XCTAssertEqual(index.locals.map(\.ref.name), ["main", "Alpha", "zeta"])
        XCTAssertEqual(index.remoteGroups.map(\.name), ["fork", "origin"])
        XCTAssertEqual(index.remoteGroups[0].entries.map(\.shortName), ["feat/ui"])
        XCTAssertEqual(index.remoteGroups[1].entries.map(\.shortName), ["a-branch", "topic/HEAD", "z-branch"])
        XCTAssertEqual(index.tags.map(\.ref.name), ["v1.10.0", "v1.2.0", "v1.1.0"])
    }

    func testCollapsedSectionsAndRemotesEmitNoChildRows() {
        let refs = [
            makeRef(.localBranch, "main", current: true),
            makeRef(.localBranch, "dev"),
            makeRef(.remoteBranch, "origin/main"),
            makeRef(.remoteBranch, "origin/dev"),
            makeRef(.tag, "v1.0.0"),
        ]
        let stashes = [makeStash(0, message: "WIP on main")]
        let index = SidebarRefIndex.build(refs: refs)

        var expansion = SidebarExpansionState()
        expansion.branches = false
        expansion.worktrees = false
        expansion.remotes = false
        expansion.tags = false
        expansion.stashes = false

        let collapsed = SidebarRowsBuilder.build(index: index, stashes: stashes, filter: "", expansion: expansion)
        XCTAssertEqual(collapsed.count, 6)
        XCTAssertEqual(collapsed.map(\.id), ["section:branches", "section:worktrees", "section:submodules", "section:remotes", "section:tags", "section:stashes"])

        // Expand remotes section, but keep `origin` collapsed: only remote header row should appear.
        expansion.remotes = true
        let remoteCollapsed = SidebarRowsBuilder.build(index: index, stashes: stashes, filter: "", expansion: expansion)
        XCTAssertEqual(remoteCollapsed.map(\.id), [
            "section:branches",
            "section:worktrees",
            "section:submodules",
            "section:remotes",
            "remote-group:origin",
            "section:tags",
            "section:stashes",
        ])

        // Expand `origin`: its remote branch rows appear directly beneath it.
        expansion.toggleRemote("origin")
        let remoteExpanded = SidebarRowsBuilder.build(index: index, stashes: stashes, filter: "", expansion: expansion)
        XCTAssertEqual(remoteExpanded.map(\.id), [
            "section:branches",
            "section:worktrees",
            "section:submodules",
            "section:remotes",
            "remote-group:origin",
            "remote:refs/remotes/origin/dev",
            "remote:refs/remotes/origin/main",
            "section:tags",
            "section:stashes",
        ])
    }

    func testFilteringMatchesBranchesAutoExpandsRemotesAndShowsEmptyHints() {
        let refs = [
            makeRef(.localBranch, "main", current: true),
            makeRef(.localBranch, "feat/sidebar"),
            makeRef(.remoteBranch, "origin/feat/sidebar"),
            makeRef(.remoteBranch, "fork/unrelated"),
            makeRef(.tag, "v2.0-sidebar"),
            makeRef(.tag, "v1.0"),
        ]
        let stashes = [makeStash(0, message: "WIP stash")]
        let index = SidebarRefIndex.build(refs: refs)

        var expansion = SidebarExpansionState()
        expansion.tags = true

        let filtered = SidebarRowsBuilder.build(index: index, stashes: stashes, filter: "  SIDEBAR ", expansion: expansion)
        XCTAssertEqual(filtered.map(\.id), [
            "section:branches",
            "local:refs/heads/feat/sidebar",
            "section:worktrees",
            "empty:worktrees",
            "section:submodules",
            "section:remotes",
            "remote-group:origin",
            "remote:refs/remotes/origin/feat/sidebar",
            "section:tags",
            "tag:refs/tags/v2.0-sidebar",
            "section:stashes",
            "stash:stash@{0}",
        ])

        let noMatches = SidebarRowsBuilder.build(index: index, stashes: [], filter: "does-not-exist", expansion: expansion)
        XCTAssertEqual(noMatches.map(\.id), [
            "section:branches",
            "empty:branches",
            "section:worktrees",
            "empty:worktrees",
            "section:submodules",
            "section:remotes",
            "empty:remotes",
            "section:tags",
            "empty:tags",
            "section:stashes",
            "empty:stashes",
        ])
    }

    func testSidebarButtonsCollapseBranchesAndToggleThePreview() async throws {
        let store = RepositoryStore(repo: GitRepository(url: URL(fileURLWithPath: "/tmp/sidebar-buttons-test")))
        store.refs = (0..<7).map { makeRef(.localBranch, "branch-\($0)") }
        let state = store.sessionState.sidebar
        let attribute = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
        let previous = NSApp.accessibilityAttributeValue(attribute) as? Bool ?? false
        NSApp.accessibilitySetValue(true, forAttribute: attribute)
        defer { NSApp.accessibilitySetValue(previous, forAttribute: attribute) }
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 284, height: 900),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let hosting = NSHostingView(rootView: SidebarView(store: store))
        window.contentView = hosting
        window.orderBack(nil)
        defer { window.close() }

        func find(_ identifier: String, in element: AnyObject?) -> AnyObject? {
            guard let element else { return nil }
            if element.accessibilityIdentifier?() == identifier { return element }
            for child in element.accessibilityChildren?() ?? [] {
                if let found = find(identifier, in: child as AnyObject) { return found }
            }
            return nil
        }
        func press(_ identifier: String, until changed: () -> Bool) async throws {
            let deadline = Date().addingTimeInterval(3)
            var pressed = false
            repeat {
                window.contentView?.layoutSubtreeIfNeeded()
                window.contentView?.displayIfNeeded()
                if !pressed, let button = find(identifier, in: window.contentView) {
                    XCTAssertTrue(button.accessibilityPerformPress?() ?? false)
                    pressed = true
                }
                if pressed && changed() { return }
                try await Task.sleep(for: .milliseconds(20))
            } while Date() < deadline
            XCTFail("Sidebar button did not update state: \(identifier)")
        }
        try await press("sidebar-section:Branches") { !state.expansion.branches }
        XCTAssertFalse(state.rows(for: store).contains { $0.id.hasPrefix("local:") })
        try await press("sidebar-section:Branches") { state.expansion.branches }
        try await press("sidebar-list-toggle:section:branches") { state.expansion.unlimitedLists.contains(.section(.branches)) }
        XCTAssertEqual(state.rows(for: store).compactMap(\.selectionItem).count, 7)
        try await press("sidebar-list-toggle:section:branches") { !state.expansion.unlimitedLists.contains(.section(.branches)) }
        XCTAssertEqual(state.rows(for: store).compactMap(\.selectionItem).count, 5)

        // Reusing the sidebar for another tab must replace the header's action, even when its title
        // and expansion state are identical. The old action must not keep toggling the previous repo.
        let other = RepositoryStore(repo: GitRepository(url: URL(fileURLWithPath: "/tmp/sidebar-other-buttons-test")))
        other.refs = store.refs
        hosting.rootView = SidebarView(store: other)
        for _ in 0..<3 {
            window.contentView?.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(20))
        }
        try await press("sidebar-section:Branches") { !other.sessionState.sidebar.expansion.branches }
        XCTAssertTrue(state.expansion.branches)
    }

    func testEveryListStartsWithFiveItemsAndAnIndependentShowAllAction() {
        let count = 7
        let refs = (0..<count).flatMap { i in
            [makeRef(.localBranch, "branch-\(i)", current: i == 6), makeRef(.tag, "v\(i)")]
                + (0..<count).map { makeRef(.remoteBranch, "remote-\(i)/branch-\($0)") }
        }
        let worktrees = (0..<count).map { GitWorktree(path: "/repo-\($0)", branch: "branch-\($0)", isMain: $0 == 0) }
        let modules = (0..<count).map {
            GitSubmodule(name: "module-\($0)", path: "module-\($0)", absolutePath: "/repo/module-\($0)",
                         headSHA: "abc", state: .clean)
        }
        var expansion = SidebarExpansionState()
        expansion.tags = true
        expansion.submodules = true
        expansion.expandedRemotes = Set((0..<count).map { "remote-\($0)" })
        let rows = SidebarRowsBuilder.build(index: .build(refs: refs), stashes: (0..<count).map { makeStash($0, message: "WIP") },
                                            worktrees: worktrees, submodules: modules, filter: "", expansion: expansion)
        for section in [SidebarSection.branches, .worktrees, .submodules, .remotes, .tags, .stashes] {
            XCTAssertTrue(rows.contains(.listToggle(.section(section), totalCount: count, isShowingAll: false)))
        }
        XCTAssertEqual(rows.filter { if case .localBranch = $0 { true } else { false } }.count, 5)
        XCTAssertEqual(rows.filter { if case .worktree = $0 { true } else { false } }.count, 5)
        XCTAssertEqual(rows.filter { if case .submodule = $0 { true } else { false } }.count, 5)
        XCTAssertEqual(rows.filter { if case .remoteGroup = $0 { true } else { false } }.count, 5)
        XCTAssertEqual(rows.filter { if case .remoteBranch = $0 { true } else { false } }.count, 25)
        XCTAssertEqual(rows.filter { if case .tag = $0 { true } else { false } }.count, 5)
        XCTAssertEqual(rows.filter { if case .stash = $0 { true } else { false } }.count, 5)
        XCTAssertEqual(rows.compactMap(\.selectionItem).first, .branch(refs.first { $0.isCurrent }!))
        XCTAssertEqual(Set(rows.map(\.id)).count, rows.count)
        for i in 0..<5 {
            XCTAssertTrue(rows.contains(.listToggle(.remote("remote-\(i)"), totalCount: count, isShowingAll: false)))
        }
    }

    func testShowAllShowLessAndCollapseRefreshCachedRowsIndependently() {
        let store = RepositoryStore(repo: GitRepository(url: URL(fileURLWithPath: "/tmp/sidebar-test")))
        store.refs = (0..<8).flatMap { i in
            [makeRef(.localBranch, "branch-\(i)"), makeRef(.remoteBranch, "origin/branch-\(i)")]
        }
        let state = store.sessionState.sidebar
        state.expansion.expandedRemotes = ["origin"]
        let preview = state.rows(for: store)
        let key = state.key(for: store)
        state.expansion.toggleListLimit(.section(.branches))
        XCTAssertNotEqual(state.key(for: store), key)
        let all = state.rows(for: store)
        XCTAssertEqual(all.count, preview.count + 3)
        XCTAssertTrue(all.contains(.listToggle(.section(.branches), totalCount: 8, isShowingAll: true)))
        XCTAssertTrue(all.contains(.listToggle(.remote("origin"), totalCount: 8, isShowingAll: false)))
        state.expansion.toggle(.branches)
        XCTAssertFalse(state.rows(for: store).contains { $0.id.hasPrefix("local:") || $0.id == "list-toggle:section:branches" })
        state.expansion.toggle(.branches)
        XCTAssertEqual(state.rows(for: store), all)
        state.expansion.toggleListLimit(.section(.branches))
        XCTAssertEqual(state.rows(for: store), preview)
        let footer = SidebarRow.listToggle(.section(.branches), totalCount: 8, isShowingAll: false)
        XCTAssertNil(footer.batchKey)
        XCTAssertNil(footer.selectionItem)
    }

    func testFilterFindsItemsBeyondPreviewAndRestoresLimitWhenCleared() {
        let refs = (0..<8).flatMap { i in
            [makeRef(.localBranch, "match-\(i)"), makeRef(.tag, "match-\(i)"),
             makeRef(.remoteBranch, "remote-\(i)/match-\(i)")]
        }
        let index = SidebarRefIndex.build(refs: refs)
        var expansion = SidebarExpansionState()
        expansion.tags = true
        let filtered = SidebarRowsBuilder.build(index: index, stashes: [], filter: "match", expansion: expansion)
        XCTAssertEqual(filtered.compactMap(\.selectionItem).count, 24)
        XCTAssertFalse(filtered.contains { if case .listToggle = $0 { true } else { false } })
        let last = SidebarRowsBuilder.build(index: index, stashes: [], filter: "match-7", expansion: expansion)
        XCTAssertEqual(last.compactMap(\.selectionItem).count, 3)
        let preview = SidebarRowsBuilder.build(index: index, stashes: [], filter: "", expansion: expansion)
        XCTAssertEqual(preview.compactMap(\.selectionItem).count, 10)
        XCTAssertTrue(expansion.unlimitedLists.isEmpty)
    }

    func testPreviewBoundaryDoesNotOfferShowAll() {
        for count in [0, 1, SidebarList.previewCount] {
            let refs = (0..<count).map { makeRef(.localBranch, "branch-\($0)") }
            let rows = SidebarRowsBuilder.build(index: .build(refs: refs), stashes: [], filter: "", expansion: .init())
            XCTAssertFalse(rows.contains { if case .listToggle = $0 { true } else { false } })
            XCTAssertEqual(rows.compactMap(\.selectionItem).count, count)
        }
    }

    func testLargeDatasetFlatteningProducesUniqueIDsAndStoreKeepsIndexInSync() {
        let store = RepositoryStore(repo: GitRepository(url: URL(fileURLWithPath: "/tmp/sidebar-test")))
        XCTAssertEqual(store.sidebarRefsVersion, 0)
        XCTAssertEqual(store.stashesVersion, 0)

        var refs: [GitRef] = []
        for i in 0..<300 { refs.append(makeRef(.localBranch, "branch-\(i)", current: i == 0)) }
        for r in ["fork", "origin", "pr"] {
            for i in 0..<500 { refs.append(makeRef(.remoteBranch, "\(r)/rb-\(i)")) }
        }
        for i in 0..<600 { refs.append(makeRef(.tag, "v\(i)")) }

        store.refs = refs
        store.stashes = (0..<50).map { makeStash($0, message: "WIP \($0)") }

        XCTAssertEqual(store.sidebarRefsVersion, 1)
        XCTAssertEqual(store.stashesVersion, 1)
        XCTAssertEqual(store.sidebarRefs.locals.count, 300)
        XCTAssertEqual(store.sidebarRefs.remoteGroups.count, 3)
        XCTAssertEqual(store.sidebarRefs.tags.count, 600)

        var expansion = SidebarExpansionState()
        expansion.tags = true
        expansion.expandedRemotes = ["fork", "origin", "pr"]

        let rows = SidebarRowsBuilder.build(index: store.sidebarRefs, stashes: store.stashes, filter: "", expansion: expansion)
        XCTAssertEqual(rows.count, 46)
        XCTAssertEqual(Set(rows.map(\.id)).count, rows.count)

        expansion.unlimitedLists = [.section(.branches), .section(.tags), .section(.stashes),
                                    .remote("fork"), .remote("origin"), .remote("pr")]
        let allRows = SidebarRowsBuilder.build(index: store.sidebarRefs, stashes: store.stashes, filter: "", expansion: expansion)
        // 2460 original rows + 6 Show less actions.
        XCTAssertEqual(allRows.count, 2466)
        XCTAssertEqual(Set(allRows.map(\.id)).count, allRows.count)
    }

    func testConfiguredRemotesWithoutBranchesStillRenderAndFilter() {
        let origin = GitRemote(name: "origin", fetchURL: "https://github.com/org/app.git", pushURL: "https://github.com/org/app.git")
        let upstream = GitRemote(name: "upstream", fetchURL: "https://github.com/org/upstream.git", pushURL: "https://github.com/org/upstream.git")
        let refs = [
            makeRef(.localBranch, "main", current: true),
            makeRef(.remoteBranch, "upstream/main"),
        ]

        let index = SidebarRefIndex.build(refs: refs, remotes: [origin, upstream])
        XCTAssertEqual(index.remoteGroups.map(\.name), ["origin", "upstream"])
        XCTAssertEqual(index.remoteGroups[0].remote, origin)
        XCTAssertTrue(index.remoteGroups[0].entries.isEmpty)
        XCTAssertEqual(index.remoteGroups[1].remote, upstream)
        XCTAssertEqual(index.remoteGroups[1].entries.map(\.shortName), ["main"])

        var expansion = SidebarExpansionState()
        expansion.expandedRemotes = ["origin"]
        let rows = SidebarRowsBuilder.build(index: index, stashes: [], filter: "", expansion: expansion)
        XCTAssertTrue(rows.contains(.remoteGroup(remote: origin, isExpanded: true)))
        XCTAssertTrue(rows.contains(.remoteEmptyHint(remoteName: "origin")))
        XCTAssertTrue(rows.contains(.remoteGroup(remote: upstream, isExpanded: false)))
        XCTAssertEqual(Set(rows.map(\.id)).count, rows.count)

        let filtered = SidebarRowsBuilder.build(index: index, stashes: [], filter: "orig", expansion: expansion)
        XCTAssertTrue(filtered.contains(.remoteGroup(remote: origin, isExpanded: false)))
        XCTAssertFalse(filtered.contains(.remoteGroup(remote: upstream, isExpanded: true)))
    }

    func testWorktreeRowsAppearOnlyBesideLinkedOnesAndFilter() {
        let main = GitWorktree(path: "/code/app", branch: "main", isMain: true, isCurrent: true)
        let review = GitWorktree(path: "/code/app-review", branch: "feature/login")
        var expansion = SidebarExpansionState()
        expansion.branches = false
        expansion.remotes = false
        expansion.stashes = false

        func ids(_ worktrees: [GitWorktree], filter: String = "") -> [String] {
            SidebarRowsBuilder.build(index: .empty, stashes: [], worktrees: worktrees, filter: filter, expansion: expansion)
                .map(\.id).filter { $0.hasPrefix("worktree:") || $0 == "empty:worktrees" }
        }

        XCTAssertEqual(ids([main]), ["empty:worktrees"])
        XCTAssertEqual(ids([main, review]), ["worktree:/code/app", "worktree:/code/app-review"])
        XCTAssertEqual(ids([main, review], filter: "login"), ["worktree:/code/app-review"])
    }

    func testSubmoduleRowsRenderAndFilterWhenExpanded() {
        let alpha = GitSubmodule(name: "vendor/alpha", path: "vendor/alpha", absolutePath: "/repo/vendor/alpha", headSHA: "11111111", describe: "v1.0", state: .clean)
        let beta = GitSubmodule(name: "vendor/beta", path: "vendor/beta", absolutePath: "/repo/vendor/beta", headSHA: "22222222", state: .uninitialized)
        var expansion = SidebarExpansionState()
        expansion.branches = false
        expansion.worktrees = false
        expansion.submodules = true
        expansion.remotes = false
        expansion.stashes = false

        func ids(_ submodules: [GitSubmodule], filter: String = "") -> [String] {
            SidebarRowsBuilder.build(index: .empty, stashes: [], submodules: submodules, filter: filter, expansion: expansion)
                .map(\.id).filter { $0.hasPrefix("submodule:") || $0 == "empty:submodules" }
        }

        XCTAssertEqual(ids([]), ["empty:submodules"])
        XCTAssertEqual(ids([alpha, beta]), ["submodule:vendor/alpha", "submodule:vendor/beta"])
        XCTAssertEqual(ids([alpha, beta], filter: "v1.0"), ["submodule:vendor/alpha"])
        XCTAssertEqual(ids([alpha, beta], filter: "uninit"), ["submodule:vendor/beta"])
    }

    func testSidebarExpansionSettersAndKeyboardNavigableParentHierarchy() {
        var expansion = SidebarExpansionState()
        expansion.setExpanded(.tags, true)
        XCTAssertTrue(expansion.isExpanded(.tags))
        expansion.setExpanded(.tags, false)
        XCTAssertFalse(expansion.isExpanded(.tags))

        expansion.setRemoteExpanded("origin", true)
        XCTAssertTrue(expansion.expandedRemotes.contains("origin"))
        expansion.setRemoteExpanded("origin", false)
        XCTAssertFalse(expansion.expandedRemotes.contains("origin"))

        let origin = GitRemote(name: "origin", fetchURL: "https://example.com/a.git", pushURL: "https://example.com/a.git")
        let remoteRef = makeRef(.remoteBranch, "origin/main")
        let worktree = GitWorktree(path: "/code/wt", branch: "feat")
        let sub = GitSubmodule(name: "vendor/lib", path: "vendor/lib", absolutePath: "/code/vendor/lib", headSHA: "1234", state: .clean)

        XCTAssertTrue(SidebarRow.sectionHeader(.branches, title: "Branches", isExpanded: true).isKeyboardNavigable)
        XCTAssertTrue(SidebarRow.remoteGroup(remote: origin, isExpanded: true).isKeyboardNavigable)
        XCTAssertTrue(SidebarRow.worktree(worktree).isKeyboardNavigable)
        XCTAssertTrue(SidebarRow.submodule(sub).isKeyboardNavigable)
        XCTAssertFalse(SidebarRow.emptyHint(.tags, "No tags").isKeyboardNavigable)

        XCTAssertEqual(SidebarRow.remoteBranch(ref: remoteRef, shortName: "main").parentRowID, "remote-group:origin")
        XCTAssertEqual(SidebarRow.remoteGroup(remote: origin, isExpanded: false).parentRowID, "section:remotes")
        XCTAssertEqual(SidebarRow.worktree(worktree).parentRowID, "section:worktrees")
        XCTAssertEqual(SidebarRow.submodule(sub).parentRowID, "section:submodules")
        XCTAssertNil(SidebarRow.sectionHeader(.remotes, title: "Remotes", isExpanded: true).parentRowID)
    }

    func testIndexTracksOwnershipAndPrunesMissingAnchor() async throws {
        let store = RepositoryStore(repo: GitRepository(url: URL(fileURLWithPath: "/tmp/sidebar-test")))
        let current = makeRef(.localBranch, "main", current: true)
        var busy = makeRef(.localBranch, "busy")
        busy.worktreePath = "/elsewhere"
        let first = makeRef(.localBranch, "topic2")
        let last = makeRef(.localBranch, "topic10")
        let remote = makeRef(.remoteBranch, "origin/topic2")
        store.refs = [current, busy, last, first, remote, makeRef(.tag, "topic2")]
        XCTAssertEqual(store.sidebarRefs.freeBranches, ["topic2", "topic10"])
        let found = await store.sidebarRefs.switcher.matching("topic2")
        XCTAssertEqual(found.refs, [first, remote])
        XCTAssertEqual(found.localCount, 1)
        XCTAssertEqual(found.positions[remote.id], 1)
        let removed = SidebarBatchKey(kind: .localBranch, value: first.id)
        let kept = SidebarBatchKey(kind: .localBranch, value: last.id)
        var batch = SidebarMultiSelection()
        batch.selectAll([removed, kept])
        XCTAssertTrue(store.batchKeyExists(removed))
        XCTAssertFalse(store.batchKeyExists(.init(kind: .tag, value: first.id)))
        busy.worktreePath = nil
        store.refs = [current, busy, last, remote, makeRef(.tag, "topic2")]
        batch.retain { store.batchKeyExists($0) }
        XCTAssertEqual(batch.keys, [kept])
        XCTAssertEqual(batch.anchor, kept)
        XCTAssertEqual(store.sidebarRefs.freeBranches, ["busy", "topic10"])
    }

    func testLargeFilterRejectsStaleAndCancelledResults() async {
        let store = RepositoryStore(repo: GitRepository(url: URL(fileURLWithPath: "/tmp/sidebar-test")))
        store.refs = (0...2100).map { makeRef(.remoteBranch, "origin/topic-\($0)") }
        let state = store.sessionState.sidebar
        state.filter = "missing"
        let old = state.key(for: store)
        state.filter = "TOPIC-2100"
        let key = state.key(for: store)
        await state.prepare(old, for: store)
        XCTAssertTrue(state.needsPreparation(key, for: store))
        let task = Task { await state.prepare(key, for: store) }
        task.cancel()
        await task.value
        XCTAssertTrue(state.needsPreparation(key, for: store))
        await state.prepare(key, for: store)
        XCTAssertFalse(state.needsPreparation(key, for: store))
        let rows = state.rows(for: store)
        XCTAssertEqual(rows.compactMap(\.selectionItem), [.branch(store.refs[2100])])
        let first = state.adjacent(to: .reflog, delta: 1, rows: rows, conflicts: true)
        XCTAssertEqual(first.item, .branch(store.refs[2100]))
        XCTAssertEqual(state.adjacent(to: first.item, delta: 1, rows: rows, conflicts: true).item, first.item)
        XCTAssertEqual(state.adjacent(to: first.item, delta: -1, rows: rows, conflicts: true).item, .reflog)
        store.refs.removeLast()
        XCTAssertTrue(state.needsPreparation(state.key(for: store), for: store))
    }

    func testBadgesPairMultipleRemotesWithoutLosingStandaloneRefs() {
        let refs = [makeRef(.remoteBranch, "fork/feature/ui"), makeRef(.localBranch, "dev"),
                    makeRef(.localBranch, "feature/ui", current: true), makeRef(.remoteBranch, "origin/feature/ui"),
                    makeRef(.remoteBranch, "origin/other"), makeRef(.tag, "v1")]
        let badges = RefBadge.make(from: refs, isHead: true)
        XCTAssertEqual(badges.map(\.label), ["feature/ui", "dev", "origin/other", "v1"])
        XCTAssertEqual(badges.first?.remotes, ["fork", "origin"])
        XCTAssertEqual(RefBadge.make(from: [refs[0]], isHead: true).map(\.label), ["HEAD", "fork/feature/ui"])
    }

    func testRefNameSearchPreservesUnicodeAndEmptyQuery() {
        for name in ["feature/login", "re\u{301}sume\u{301}", "đăng-nhập", "🔍🔎", ""] {
            for query in ["", "login", "é", "e", "đăng", "🔎", "longer-than-any-name"] {
                XCTAssertEqual(RefNameQuery(query).matches(name), query.isEmpty || name.contains(query))
            }
        }
    }
}
