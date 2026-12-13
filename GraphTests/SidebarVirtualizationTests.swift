import XCTest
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
            makeRef(.remoteBranch, "origin/HEAD"),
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
        XCTAssertEqual(index.remoteGroups[1].entries.map(\.shortName), ["a-branch", "z-branch"])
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
        // 6 section headers + 1 worktree hint + 300 locals + 3 remote groups + 1500 remote branches + 600 tags + 50 stashes = 2460
        XCTAssertEqual(rows.count, 2460)
        XCTAssertEqual(Set(rows.map(\.id)).count, rows.count)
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
}
