import XCTest
import SwiftUI
import AppKit
@testable import Graph

// Opt in with scripts/perf/run.sh on a Mac with a graphical session.
@MainActor
final class MonorepoPerfTests: XCTestCase {
    override func setUpWithError() throws {
        try super.setUpWithError()
        try XCTSkipIf(ProcessInfo.processInfo.environment["GRAPH_SCALE_DATA"] == nil, "Run scripts/perf/run.sh")
    }

    private let root = URL(fileURLWithPath: ProcessInfo.processInfo.environment["GRAPH_SCALE_DATA"] ?? "/no-fixtures")
    private var labels: [String] {
        ["small","control","large","stress"].filter { FileManager.default.fileExists(atPath: root.appendingPathComponent($0).path) }
    }
    private func stamp() -> Double { Double(DispatchTime.now().uptimeNanoseconds) / 1_000_000 }
    private func emit(_ name: String, _ times: [Double]) {
        let s = times.sorted()
        func q(_ p: Double) -> Double { s[max(0, Int(ceil(Double(s.count) * p)) - 1)] }
        let raw = times.map { String(format: "%.3f", $0) }.joined(separator: ",")
        print("SCALE \(name) n=\(s.count) " + String(format: "p50=%.3f p95=%.3f max=%.3f over8=%d over16=%d",
              q(0.50), q(0.95), s.last!, times.filter { $0 > 8.33 }.count, times.filter { $0 > 16.67 }.count)
              + " samples=" + raw)
    }
    private func footprint() -> Int {
        var info = task_vm_info_data_t()
        var n = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size)
        let ok = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(n)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &n)
            }
        }
        return ok == KERN_SUCCESS ? Int(info.phys_footprint / 1048576) : -1
    }
    private func sample(_ name: String, _ n: Int = 5, _ op: () async throws -> Void) async rethrows {
        var times = [Double]()
        for i in 0...n {
            let t = stamp()
            try await op()
            if i > 0 { times.append(stamp() - t) }
        }
        emit(name, times)
    }

    func testData() async throws {
        XCTAssertTrue(labels.contains("stress"))
        XCTAssertEqual(HistorySettings.limit(), 2000)
        for label in labels {
            let repo = GitRepository(url: root.appendingPathComponent(label))
            let store = RepositoryStore(repo: repo)
            store.showRemoteBranches = true
            let before = footprint()
            let t = stamp()
            await store.reload()
            emit(label + " firstStore", [stamp()-t])
            let count = store.refs.count
            let canonical = try await repo.refs()
            XCTAssertTrue(store.refs == canonical, "Parallel ref queries must match every field and the original order")
            let links = store.worktrees.filter(\.canOpen)
            let dirty = store.status.unstaged.count
            let list = store.commits
            print("CHECK \(label) refs=\(count) trackedUpstream=\(store.refs.filter { $0.upstream != nil }.count) linked=\(links.count) dirty=\(dirty) history=\(list.count) lanes=\(store.history.maxLanes) footprintMiB=\(before)->\(footprint())")
            XCTAssertNil(store.toast)
            XCTAssertEqual(store.worktrees.filter(\.isCurrent).count, 1)
            if label != "control" {
                XCTAssertEqual(count, ["small":120, "large":12000, "stress":60000][label]!)
                XCTAssertEqual(links.count, ["small":2, "large":10, "stress":100][label]!)
                XCTAssertEqual(store.refs.filter(\.isCheckedOutElsewhere).count, links.count)
                XCTAssertEqual(dirty, label == "small" ? 20 : 5000)
                XCTAssertEqual(list.count, 2000)
            }
            XCTAssertFalse(list.isEmpty)
            let version = store.historyVersion
            await sample(label + " unchangedReload") { await store.reload() }
            XCTAssertEqual(store.historyVersion, version)
            let head = try await repo.headSHA()
            let log = try await repo.log(limit: 2000)
            XCTAssertEqual(store.headSHA, head)
            XCTAssertTrue(store.refs == canonical)
            XCTAssertEqual(store.commits.map(\.id), log.map(\.id))
            XCTAssertNil(store.toast)
            try await sample(label + " refs") {
                let refs = try await repo.refs()
                XCTAssertEqual(refs.count, count)
            }
            try await sample(label + " worktrees") {
                let worktrees = try await repo.worktrees()
                XCTAssertEqual(worktrees.count, links.count + 1)
            }
            try await sample(label + " log") {
                let log = try await repo.log(limit: 2000)
                XCTAssertEqual(log.count, list.count)
            }
            await sample(label + " refreshStatus") { await store.refreshStatus() }
            XCTAssertNil(store.toast)
            let refs = store.refs, remotes = store.remotes
            await sample(label + " index") {
                let index = await Task.detached { SidebarRefIndex.build(refs: refs, remotes: remotes) }.value
                XCTAssertEqual(index.locals.count, store.sidebarRefs.locals.count)
            }
            await sample(label + " derive") {
                let result = await Task.detached {
                    RepositoryStore.deriveHistory(list: list, refs: refs, showRemote: true, head: head,
                                                 previous: [], previousHead: nil, paletteSize: 8)
                }.value
                XCTAssertEqual(result?.history.rows.count, list.count)
            }
        }
    }

    func testConcentratedRefs() async {
        for n in [50, 200, 500, 1000] {
            var refs = [GitRef]()
            for i in 0..<n {
                refs.append(GitRef(fullName:"refs/heads/feature/\(i)", name:"feature/\(i)", kind:.localBranch, target:"a"))
                refs.append(GitRef(fullName:"refs/remotes/origin/other/\(i)", name:"origin/other/\(i)", kind:.remoteBranch, target:"a"))
            }
            await sample("hot\(n) badges") {
                let result = RefBadge.make(from:refs, isHead:false)
                XCTAssertEqual(result.count, 2*n)
            }
        }
    }

    private func draw(_ w: NSWindow) {
        w.layoutIfNeeded()
        w.displayIfNeeded()
        CATransaction.flush()
    }
    private func drainRunLoop() { RunLoop.main.run(mode: .default, before: Date()) }
    private func settle(_ w: NSWindow) async {
        for _ in 0..<3 {
            drainRunLoop()
            await Task.yield()
            draw(w)
        }
    }
    private func window<V: View>(_ v: V, _ width: CGFloat, _ height: CGFloat) -> NSWindow {
        let w = NSWindow(contentRect: NSMakeRect(0, 0, width, height), styleMask: [.titled,.resizable], backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false
        w.animationBehavior = .none
        w.contentView = NSHostingView(rootView: v)
        w.orderBack(nil)
        return w
    }
    private func scrolls(_ view: NSView) -> [NSScrollView] {
        let children = view.subviews.flatMap { scrolls($0) }
        return (view as? NSScrollView).map { [$0] + children } ?? children
    }
    private func scroll(_ name: String, _ w: NSWindow, step: CGFloat) async throws {
        let sv = try XCTUnwrap(scrolls(w.contentView!).max { ($0.documentView?.frame.height ?? 0) < ($1.documentView?.frame.height ?? 0) })
        let clip = sv.contentView
        let start = clip.bounds.minY
        var times = [Double]()
        var maxMovement: CGFloat = 0
        var sign: CGFloat = 1
        for _ in 0..<200 {
            let maxY = max(0,(sv.documentView?.frame.height ?? 0) - clip.bounds.height)
            let y = clip.bounds.minY
            if y + step * sign > maxY || y + step * sign < 0 { sign *= -1 }
            let t = stamp()
            clip.scroll(to: NSPoint(x:0, y:max(0, min(maxY, y + sign*step))))
            sv.reflectScrolledClipView(clip)
            await Task.yield()
            draw(w)
            times.append(stamp()-t)
            maxMovement = max(maxMovement, abs(clip.bounds.minY-start))
        }
        XCTAssertGreaterThan(maxMovement, 250)
        print("CHECK \(name) movement=\(Int(maxMovement))")
        emit(name,times)
    }

    func testViews() async throws {
        XCTAssertTrue(labels.contains("stress"))
        for label in labels {
            let repo = GitRepository(url:root.appendingPathComponent(label))
            let store = RepositoryStore(repo:repo)
            store.showRemoteBranches = true
            await store.reload()
            XCTAssertNil(store.toast)
            XCTAssertFalse(store.refs.isEmpty)
            let state = store.sessionState.sidebar
            let before = footprint()
            var t = stamp()
            let sidebar = window(SidebarView(store:store), 284, 760)
            await settle(sidebar)
            emit(label + " sidebarMount", [stamp()-t])
            t = stamp()
            state.expansion.tags = true
            state.expansion.unlimitedLists = [.section(.branches), .section(.tags), .section(.remotes), .section(.stashes)]
            state.expansion.unlimitedLists.formUnion(store.sidebarRefs.remoteGroups.map { .remote($0.name) })
            state.expansion.expandedRemotes = Set(store.sidebarRefs.remoteGroups.map(\.name))
            await settle(sidebar)
            emit(label + " expandAll", [stamp()-t])
            let rows = state.rows(for:store)
            XCTAssertEqual(Set(rows.map(\.id)).count, rows.count)
            XCTAssertGreaterThanOrEqual(rows.count, store.refs.count)
            print("CHECK \(label) expanded=\(rows.count) sidebarMiB=\(before)->\(footprint())")
            try await scroll(label + " sidebar30",sidebar,step:30)
            if label == "stress" { try await frames("sidebar", in: sidebar) }
            try await Task.sleep(for: .milliseconds(100))
            while !store.worktreeChecks.isIdle { try await Task.sleep(for: .milliseconds(5)) }
            var all = [Double](), narrow = [Double](), model = [Double]()
            let broad = label == "control" ? "a" : "feat"
            for i in 0..<20 {
                for q in [broad,"zz-no-result-8080"] {
                    t = stamp()
                    state.filter = q
                    let key = state.key(for: store)
                    while state.needsPreparation(key, for: store), stamp() - t < 3_000 {
                        await Task.yield()
                        draw(sidebar)
                        try await Task.sleep(for: .milliseconds(1))
                    }
                    XCTAssertFalse(state.needsPreparation(key, for: store))
                    await settle(sidebar)
                    let dt = stamp()-t
                    if q == broad { all.append(dt) } else { narrow.append(dt) }
                    t = stamp()
                    let check = SidebarRowsBuilder.build(index:store.sidebarRefs,stashes:store.stashes,
                                   worktrees:store.worktrees,filter:q,expansion:state.expansion)
                    let elapsed = stamp()-t
                    if q == broad { model.append(elapsed) }
                    XCTAssertEqual(check.count, state.rows(for:store).count)
                    if i == 0 { print("CHECK \(label) query=\(q) rows=\(check.count)") }
                }
            }
            emit(label + " filterBroad",all)
            emit(label + " filterMiss",narrow)
            emit(label + " buildBroad",model)
            sidebar.close()
            try await Task.sleep(for: .milliseconds(100))
            while !store.worktreeChecks.isIdle { try await Task.sleep(for: .milliseconds(5)) }
            await sample(label + " branchPopover", 5) {
                let popover = window(BranchSwitcherPopover(store:store), 300, 380)
                await settle(popover)
                XCTAssertFalse(scrolls(popover.contentView!).isEmpty)
                popover.close()
            }
            if let free = store.localBranches.first(where: { !$0.isCurrent && $0.worktreePath == nil }) {
                await sample(label + " worktreePicker", 5) {
                    let picker = window(WorktreeEditorSheet(store: store, mode:.branch(free.name)).environment(AppState.shared), 540, 480)
                    await settle(picker)
                    picker.close()
                }
            }
            let graph = window(CommitGraphView(store:store),1080,760)
            await settle(graph)
            try await scroll(label + " graph30", graph, step:30)
            graph.close()
        }
    }
}

extension MonorepoPerfTests {
    func testSelectionAndLayout() async throws {
        for label in ["large","stress"] {
            let repo = GitRepository(url:root.appendingPathComponent(label))
            let store = RepositoryStore(repo:repo)
            store.refs = try await repo.refs()
            let keys = store.remoteBranches.suffix(500).map { SidebarBatchKey(kind:.remoteBranch,value:$0.fullName) }
            XCTAssertEqual(keys.count,500)
            var selected = SidebarMultiSelection()
            selected.selectAll(keys)
            await sample(label + " prune500",3) {
                var copy = selected
                copy.retain { store.batchKeyExists($0) }
                XCTAssertEqual(copy.count,500)
            }
            // A diagnostic lower-cost equivalent for these branch-only inputs. Includes Set construction.
            await sample(label + " rebuildSet500",3) {
                let existing = Set(store.refs.map(\.fullName))
                var copy = selected
                copy.retain { existing.contains($0.value) }
                XCTAssertEqual(copy.keys,selected.keys)
            }
            let state = store.sessionState.sidebar
            state.expansion.expandedRemotes = ["origin"]
            state.expansion.tags = true
            state.expansion.unlimitedLists = [.section(.branches), .section(.tags), .section(.remotes), .section(.stashes)]
            state.expansion.unlimitedLists.formUnion(store.sidebarRefs.remoteGroups.map { .remote($0.name) })
            let rows = state.rows(for:store)
            var target = SidebarItem.branch(try XCTUnwrap(store.remoteBranches.last))
            await sample(label + " arrowMove", 10) {
                let next = state.adjacent(to: target, delta: -1, rows: rows, conflicts: false)
                XCTAssertNotEqual(target, next.item)
                target = next.item
            }
        }
        // Valid child-before-parent order. Independent chains interleaved by depth.
        for width in [2, 32, 128, 512] {
            let list = (0..<2048).map { i in
                Commit(id:"c\(i)", parents:i+width < 2048 ? ["c\(i+width)"] : [],authorName:"Dev",
                       authorEmail:"a@example.invalid",date:.distantPast,subject:"item",body:"")
            }
            var segments = 0
            await sample("width\(width) layout",5) {
                let result = GraphLayout.compute(list)
                XCTAssertEqual(result.maxLanes,width)
                segments = result.rows.reduce(0) { $0 + $1.segments.count }
            }
            print("CHECK width=\(width) rows=2048 segments=\(segments) stride=\(MemoryLayout<GraphSegment>.stride)")
        }
    }
}

extension MonorepoPerfTests {
    private func visit(_ links: [GitWorktree], store: RepositoryStore, rows: Bool = false) async {
        await withTaskGroup(of: Void.self) { group in
            for link in links {
                group.addTask { await store.checkWorktreeChanges(link, reuseRecent: rows) }
            }
        }
        for link in links {
            let expected = FileManager.default.fileExists(atPath: link.path + "/untracked.txt")
            XCTAssertEqual(store.worktreeDirty[link.path], expected)
        }
    }

    func testFocusFallback() async throws {
        for backend in ["files", "reftable"] {
            let t = try await TempRepo()
            if backend == "reftable" {
                try await t.g("refs", "migrate", "--ref-format=reftable")
            }
            let input = (0..<600).map { "create refs/heads/topic-\($0) HEAD\n" }.joined()
            try await t.git.run(["update-ref", "--stdin"], stdin: input)
            try await t.g("tag", "-a", "main", "-m", "annotated")
            let store = RepositoryStore(repo: t.repo)
            await store.reload()
            await sample("focus " + backend) {
                let action = await store.revalidateOnWindowFocus()
                XCTAssertEqual(action, .fullReload)
            }
            let remote = try await TempRepo()
            try await remote.g("branch", "added")
            let start = stamp()
            store.afterRefRead = {
                try await t.g("fetch", "--no-tags", remote.dir.path, "refs/heads/added:refs/remotes/local/added")
            }
            await store.revalidateOnWindowFocus()
            emit("focusFetch " + backend, [stamp() - start])
            XCTAssertNil(store.afterRefRead)
            let expected = try await t.repo.refs()
            XCTAssertEqual(store.refs, expected)
            XCTAssertEqual(expected.count, 603)
            let suite = "GraphFocus-" + UUID().uuidString
            let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
            defer { defaults.removePersistentDomain(forName: suite) }
            let workspace = WorkspaceStore(defaults: defaults)
            let other = RepositoryStore(repo: remote.repo)
            await other.reload()
            let tabs = [store, other].map {
                RepositoryTab(content: .repository(url: $0.repo.url, store: $0, error: nil))
            }
            workspace.adoptTabsForTesting(tabs, active: tabs[0].id)
            var switches = [Double]()
            for i in 0..<5 {
                workspace.selectTab(tabs[1].id)
                try await t.g("branch", "away-\(i)", "HEAD")
                store.needsRefresh = true
                let began = stamp()
                workspace.selectTab(tabs[0].id)
                while (store.needsRefresh || store.isLoading) && stamp() - began < 5000 {
                    try await Task.sleep(for: .milliseconds(1))
                }
                switches.append(stamp() - began)
                let refs = try await t.repo.refs()
                XCTAssertEqual(store.refs, refs)
                XCTAssertEqual(other.refs.count, 2)
            }
            emit("tabRefresh " + backend, switches)
            XCTAssertNil(store.toast)
        }
    }

    func testVisibleWorktrees() async throws {
        let repo = GitRepository(url: root.appendingPathComponent("stress"))
        let links = try await repo.worktrees().filter(\.canOpen)
        XCTAssertEqual(links.count, 100)
        let visible = Array(links.prefix(10))
        var latency = [Int: [Double]](), status = latency, sweep = latency
        for round in 0...3 {
            for workers in round.isMultiple(of: 2) ? [1, 2] : [2, 1] {
                let store = RepositoryStore(repo: repo, worktreeWorkers: workers)
                let t = stamp()
                let concurrent = Task {
                    let current = try await repo.status()
                    let duration = stamp() - t
                    XCTAssertEqual(current.unstaged.count, 5000)
                    return duration
                }
                await visit(visible, store: store, rows: true)
                let elapsed = stamp() - t
                let statusElapsed = try await concurrent.value
                XCTAssertEqual(store.worktreeChecks.launches, 10)
                if round > 0 {
                    latency[workers, default: []].append(elapsed)
                    status[workers, default: []].append(statusElapsed)
                }
            }
        }
        // Measure every visible batch before a full sweep warms or displaces checkout metadata.
        for round in 0...3 {
            for workers in round.isMultiple(of: 2) ? [1, 2] : [2, 1] {
                let store = RepositoryStore(repo: repo, worktreeWorkers: workers)
                let start = stamp()
                await visit(links, store: store)
                let total = stamp() - start
                XCTAssertEqual(store.worktreeChecks.launches, 100)
                XCTAssertEqual(store.worktreeDirty.values.filter { $0 }.count, 50)
                if round > 0 { sweep[workers, default: []].append(total) }
            }
        }
        for workers in [1, 2] {
            emit("workers\(workers) visible10", latency[workers]!)
            emit("workers\(workers) mainStatus", status[workers]!)
            emit("workers\(workers) all100", sweep[workers]!)

            let store = RepositoryStore(repo: repo, worktreeWorkers: workers)
            await sample("workers\(workers) stationary") {
                let fresh = RepositoryStore(repo: repo, worktreeWorkers: workers)
                await fresh.checkWorktreeChanges(links[1], reuseRecent: true)
                XCTAssertEqual(fresh.worktreeChecks.launches, 1)
            }
            store.worktrees = try await repo.worktrees()
            store.sessionState.sidebar.expansion.branches = false
            print("CHECK flingStart workers=\(workers)")
            let sidebar = window(SidebarView(store: store), 284, 480)
            await settle(sidebar)
            try await scroll("workers\(workers) worktreeFling", sidebar, step: 145)
            let stop = stamp()
            await settle(sidebar)
            try await Task.sleep(for: .milliseconds(100))
            while !store.worktreeChecks.isIdle && stamp() - stop < 30_000 {
                try await Task.sleep(for: .milliseconds(5))
            }
            await settle(sidebar)
            let launches = store.worktreeChecks.launches
            print("CHECK workers=\(workers) launches=\(launches) published=\(store.worktreeDirty.count) drainMs=\(Int(stamp()-stop))")
            XCTAssertTrue(store.worktreeChecks.isIdle)
            XCTAssertGreaterThan(launches, 0)
            XCTAssertFalse(store.worktreeDirty.isEmpty)
            sidebar.close()
        }
        // Keep the historical serial comparison after the visible-row measurements as well.
        for label in labels {
            let repo = GitRepository(url: root.appendingPathComponent(label))
            let links = try await repo.worktrees().filter(\.canOpen)
            if links.isEmpty { continue }
            let store = RepositoryStore(repo: repo)
            await sample(label + " dirtySweep", 3) {
                for link in links { await store.checkWorktreeChanges(link) }
                XCTAssertEqual(store.worktreeDirty.count, links.count)
                XCTAssertEqual(store.worktreeDirty.values.filter { $0 }.count, links.count / 2)
            }
        }
    }

    /// Phase relative to the screen clock. A flush before the deadline does not prove presentation.
    @MainActor private final class FrameProbe: NSObject {
        var step: (() -> Void)?
        var durations = [Double]()
        var intervals = [Double]()
        var late = 0
        var last: Double?
        @objc func tick(_ link: CADisplayLink) {
            let start = CACurrentMediaTime()
            if let last { intervals.append(1000 * (start - last)) }
            last = start
            step?()
            let end = CACurrentMediaTime()
            durations.append(1000 * (end - start))
            if end > link.targetTimestamp { late += 1 }
            if durations.count >= 120 { link.isPaused = true }
        }
    }

    private func frames(_ name: String, in w: NSWindow) async throws {
        let probe = FrameProbe()
        let screen = try XCTUnwrap(w.screen)
        let link = screen.displayLink(target: probe, selector: #selector(FrameProbe.tick(_:)))
        defer { link.invalidate() }
        let sv = try XCTUnwrap(scrolls(w.contentView!).first)
        let clip = sv.contentView
        let y = clip.bounds.minY
        probe.step = {
            clip.scroll(to: NSPoint(x: 0, y: clip.bounds.minY + 30))
            sv.reflectScrolledClipView(clip)
            self.draw(w)
        }
        link.add(to: .main, forMode: .common)
        let t = stamp()
        while probe.durations.count < 120, stamp() - t < 8_000 {
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertEqual(probe.durations.count, 120)
        XCTAssertGreaterThan(clip.bounds.minY - y, 250)
        if !probe.intervals.isEmpty {
            emit(name + " displayInterval", probe.intervals)
            emit(name + " displayWork", probe.durations)
            print("CHECK \(name) lateFlush=\(probe.late)/\(probe.durations.count) maxHz=\(screen.maximumFramesPerSecond)")
        }
    }

    private func wideTable(_ width: Int) -> CommitGraphTableView {
        let list = (0..<2048).map { i in
            Commit(id: "c\(i)", parents: i+width < 2048 ? ["c\(i+width)"] : [], authorName: "Dev",
                   authorEmail: "a@example.invalid", date: .distantPast, subject: "item", body: "")
        }
        let h = HistoryModel.build(commits: list, head: list[0].id, paletteSize: Palette.lanes.count)
        XCTAssertEqual(h.maxLanes, width)
        let snapshot = CommitGraphTableSnapshot(
            commits: h.rows, commitsVersion: 1, indexByID: h.indexByID, uncommitted: nil,
            columns: ColumnLayout(showGraph: true, graphWidth: GraphMetrics.graphWidth(lanes: width),
                                  showDate: true, showAuthor: true),
            selectedCommitID: nil, headSHA: h.head, scrollRequest: nil, focusListToken: 0)
        let actions = CommitGraphTableActions(
            onSelectUncommitted: {}, onClickCommit: { _ in }, onMoveSelection: { _ in },
            onToggleInspectorOrSelectFirst: {}, onEscape: { false }, onCheckoutDetached: { _ in },
            onCheckoutBadge: { _, _ in }, onCreateBranch: { _ in }, onCreateTag: { _ in }, onCherryPick: { _ in },
            onRevert: { _ in }, onReset: { _, _ in }, onHardReset: { _ in }, onUndoLastCommit: {}, onCopy: { _ in })
        return CommitGraphTableView(snapshot: snapshot, actions: actions)
    }

    func testWideRendering() async throws {
        let reverse = ProcessInfo.processInfo.environment["GRAPH_SCALE_REVERSE"] == "1"
        for width in (reverse ? [512, 128, 32, 2] : [2, 32, 128, 512]) {
            let before = footprint()
            let w = window(wideTable(width), 1080, 760)
            await settle(w)
            let table = try XCTUnwrap(scrolls(w.contentView!).first?.documentView as? NSTableView)
            XCTAssertEqual(table.numberOfRows, 2048)
            try await scroll("width\(width) graph30", w, step: 30)
            try await frames("width\(width)", in: w)
            print("CHECK width=\(width) memoryMiB=\(before)->\(footprint()) cells=\(table.subviews.count)")
            w.close()
            w.contentView = nil
        }
    }

    func testOpenAndRelease() async throws {
        let repo = GitRepository(url: root.appendingPathComponent("stress"))
        var times = [Double]()
        // The optional longer run samples live malloc allocations, then asks the allocator to
        // release unused pages once, outside the measured interaction.
        let pressureProbe = ProcessInfo.processInfo.environment["GRAPH_SCALE_MEMORY"] == "1"
        let reuse = ProcessInfo.processInfo.environment["GRAPH_SCALE_REUSE_WINDOW"] == "1"
        var shared: NSWindow?
        defer { shared?.close() }
        for i in 0..<(pressureProbe ? 12 : 5) {
            let before = footprint()
            weak var released: RepositoryStore?
            do {
                let start = stamp()
                let store = RepositoryStore(repo: repo)
                released = store
                store.showRemoteBranches = true
                let content = HStack { SidebarView(store: store).frame(width: 284)
                    CommitGraphView(store: store) }
                let w: NSWindow
                if let shared {
                    w = shared
                    w.contentView = NSHostingView(rootView: content)
                } else {
                    w = window(content, 1364, 760)
                    if reuse { shared = w }
                }
                await store.reload()
                await settle(w)
                let table = try XCTUnwrap(scrolls(w.contentView!).compactMap { $0.documentView as? NSTableView }.first)
                XCTAssertGreaterThan(table.numberOfRows, 1)
                let down = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
                    timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.windowNumber, context: nil,
                    characters: "\u{f701}", charactersIgnoringModifiers: "\u{f701}", isARepeat: false, keyCode: 125))
                let old = store.selectedCommitID
                let up = try XCTUnwrap(NSEvent.keyEvent(with: .keyUp, location: .zero, modifierFlags: [],
                    timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.windowNumber, context: nil,
                    characters: "\u{f701}", charactersIgnoringModifiers: "\u{f701}", isARepeat: false, keyCode: 125))
                table.keyDown(with: down)
                table.keyUp(with: up)
                await settle(w)
                XCTAssertNotEqual(store.selectedCommitID, old)
                times.append(stamp() - start)
                print("CHECK open=\(i) dispatch=table memoryMiB=\(before)->\(footprint())")
                if !reuse { w.close() }
                w.contentView = nil
            }
            try await Task.sleep(for: .milliseconds(250))
            print("CHECK closed=\(i) memoryMiB=\(footprint()) released=\(released == nil)")
            XCTAssertNil(released)
            if pressureProbe {
                var stats = malloc_statistics_t()
                malloc_zone_statistics(nil, &stats)
                print("CHECK closed=\(i) heapMiB=\(stats.size_in_use / 1048576) allocatedMiB=\(stats.size_allocated / 1048576)")
            }
        }
        if pressureProbe {
            let before = footprint()
            let bytes = malloc_zone_pressure_relief(nil, 0)
            try await Task.sleep(for: .milliseconds(250))
            print("CHECK pressure releasedMiB=\(bytes / 1048576) footprintMiB=\(before)->\(footprint())")
        }
        emit(reuse ? "stress reuseToArrow" : "stress openToArrow", times)
    }
}

extension MonorepoPerfTests {
    func testRefKeyboard() async throws {
        let repo = GitRepository(url: root.appendingPathComponent("stress"))
        let names = SidebarRefIndex.build(refs: try await repo.refs()).freeBranches
        let last = try XCTUnwrap(names.last)
        XCTAssertGreaterThan(names.count, RefNameList.menuLimit)
        let host = window(Text("Branches"), 360, 100)
        defer { host.close() }
        let anchor = try XCTUnwrap(host.contentView)
        func field(_ view: NSView) -> NSTextField? {
            if let input = view as? NSTextField, input.isEditable { return input }
            for child in view.subviews {
                if let input = field(child) { return input }
            }
            return nil
        }
        // SwiftUI exposes a separate accessibility tree. The backing AppKit field is ignored.
        func hasField(_ element: NSAccessibilityProtocol, depth: Int = 0) -> Bool {
            if element.accessibilityRole() == .textField { return true }
            guard depth < 12 else { return false }
            for case let child as NSAccessibilityProtocol in element.accessibilityChildren() ?? [] {
                if hasField(child, depth: depth + 1) { return true }
            }
            return false
        }
        var opens = [Double](), typing = [Double](), submits = [Double](), escapes = [Double]()
        for i in 0..<10 {
            let popover = NSPopover()
            popover.animates = false
            popover.behavior = .transient
            defer { popover.close() }
            let cancel = i.isMultiple(of: 2)
            var choice: String?
            let t = stamp()
            let controller = NSHostingController(rootView: RefNameList(names: names, selected: nil) { [weak popover] value in
                choice = value
                popover?.close()
            })
            popover.contentViewController = controller
            popover.show(relativeTo: anchor.bounds, of: anchor, preferredEdge: .maxY)
            let w = try XCTUnwrap(controller.view.window)
            await settle(w)
            let input = try XCTUnwrap(field(controller.view))
            if i == 0 {
                let accessible = hasField(w) || hasField(controller.view)
                print("CHECK picker AXTextField=\(accessible)")
            }
            w.makeFirstResponder(input)
            let editor = try XCTUnwrap(w.firstResponder as? NSTextView)
            opens.append(stamp() - t)
            let typeStart = stamp()
            for ch in last {
                editor.insertText(String(ch), replacementRange: NSRange(location: NSNotFound, length: 0))
                await settle(w)
            }
            XCTAssertEqual(editor.string, last)
            while stamp() - typeStart < 3000 {
                await settle(w)
                if let document = scrolls(controller.view).first?.documentView, document.frame.height < 500 { break }
                try await Task.sleep(for: .milliseconds(2))
            }
            typing.append(stamp() - typeStart)
            let key = cancel ? "\u{1b}" : "\r"
            let event = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.windowNumber, context: nil,
                characters: key, charactersIgnoringModifiers: key, isARepeat: false, keyCode: cancel ? 53 : 36))
            let start = stamp()
            w.sendEvent(event)
            while popover.isShown && stamp() - start < 500 {
                await settle(w)
                try await Task.sleep(for: .milliseconds(2))
            }
            XCTAssertFalse(popover.isShown)
            XCTAssertEqual(choice, cancel ? nil : last)
            if cancel { escapes.append(stamp() - start) } else { submits.append(stamp() - start) }
        }
        print("CHECK picker names=\(names.count) characters=\(last.count)")
        emit("picker open", opens)
        emit("picker typeLast", typing)
        emit("picker submit", submits)
        emit("picker escape", escapes)
    }
}

extension MonorepoPerfTests {
    func testVisibleUnderContention() async throws {
        let repo = GitRepository(url: root.appendingPathComponent("stress"))
        let visible = Array(try await repo.worktrees().filter(\.canOpen).prefix(10))
        XCTAssertEqual(visible.count, 10)
        // Two additional readers of the full checkout compete for filesystem and CPU time.
        var rows = [Int: [Double]](), main = rows
        for round in 0...3 {
            for workers in round.isMultiple(of: 2) ? [1, 2] : [2, 1] {
                let store = RepositoryStore(repo: repo, worktreeWorkers: workers)
                let start = stamp()
                async let a = repo.status()
                async let b = repo.status()
                let primary = Task {
                    let value = try await repo.status()
                    XCTAssertEqual(value.unstaged.count, 5000)
                    return stamp() - start
                }
                await visit(visible, store: store, rows: true)
                let elapsed = stamp() - start
                let duration = try await primary.value
                _ = try await (a, b)
                if round > 0 {
                    rows[workers, default: []].append(elapsed)
                    main[workers, default: []].append(duration)
                }
            }
        }
        for workers in [1, 2] {
            emit("workers\(workers) contended10", rows[workers]!)
            emit("workers\(workers) contendedMain", main[workers]!)
        }
    }
}

extension MonorepoPerfTests {
    private func cpuTicks() -> (idle: Int64, total: Int64) {
        var info = host_cpu_load_info()
        var size = mach_msg_type_number_t(MemoryLayout.size(ofValue: info) / MemoryLayout<integer_t>.size)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(size)) {
                host_statistics(mach_host_self(), HOST_CPU_LOAD_INFO, $0, &size)
            }
        }
        XCTAssertEqual(result, KERN_SUCCESS)
        let (u, s, idle, nice) = info.cpu_ticks
        return (Int64(idle), Int64(u) + Int64(s) + Int64(idle) + Int64(nice))
    }

    // Bound background reads to a single fixture file, outside Git and the UI thread.
    private nonisolated static func loadIndex(_ path: String) async throws -> Int {
        let file = try FileHandle(forReadingFrom: URL(fileURLWithPath: path))
        defer { try? file.close() }
        guard fcntl(file.fileDescriptor, F_NOCACHE, 1) == 0 else { throw POSIXError(.EIO) }
        var bytes = 0
        while !Task.isCancelled {
            try file.seek(toOffset: 0)
            bytes += try file.readToEnd()?.count ?? 0
            try? await Task.sleep(for: .milliseconds(40))
        }
        return bytes
    }

    func testScrollDelayMatrix() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["GRAPH_SCALE_MATRIX"] == "1")
        let repo = GitRepository(url: root.appendingPathComponent("stress"))
        let links = try await repo.worktrees()
        let visible = Array(links.filter(\.canOpen).prefix(10))
        XCTAssertEqual(visible.count, 10)
        let index = repo.url.appendingPathComponent(".git/index").path
        for pass in 0..<4 {
            // ABBA load order, reversed worker and delay order on the return passes.
            let io = pass == 1 || pass == 2
            if !io {
                // Bound the wait on shared developer machines. Record a timeout as such.
                var quiet = 0
                for _ in 0..<30 {
                    let a = cpuTicks()
                    try await Task.sleep(for: .seconds(1))
                    let b = cpuTicks()
                    let idle = (b.idle - a.idle) * 100 / max(1, b.total - a.total)
                    quiet = idle >= 80 ? quiet + 1 : 0
                    if quiet == 3 { break }
                }
                print("CHECK pass=\(pass) quietStart=\(quiet == 3)")
            }
            let delays = [[0,40,80], [40,80,0], [0,80,40], [80,40,0]][pass]
            for (i, delay) in delays.enumerated() {
                for workers in (pass + i).isMultiple(of: 2) ? [1,2] : [2,1] {
                    let name = "p\(pass)-io\(io ? 1 : 0)-w\(workers)-d\(delay)"
                    let before = cpuTicks()
                    try await Task.sleep(for: .seconds(1))
                    let after = cpuTicks()
                    let idle = (after.idle - before.idle) * 100 / max(1, after.total - before.total)
                    let load = io ? Task.detached { try await Self.loadIndex(index) } : nil
                    defer { load?.cancel() }
                    if io { try await Task.sleep(for: .milliseconds(100)) }
                    let store = RepositoryStore(repo: repo, worktreeWorkers: workers)
                    store.worktreeChecks.scrollDelay = .milliseconds(delay)
                    let t = stamp()
                    let main = Task {
                        let current = try await repo.status()
                        let duration = stamp() - t
                        XCTAssertEqual(current.unstaged.count, 5000)
                        XCTAssertEqual(current.unstaged.filter { $0.additions > 0 }.count, 2500)
                        return duration
                    }
                    let tasks = visible.map { link in
                        Task {
                            await store.checkWorktreeChanges(link, reuseRecent: true)
                            return self.stamp() - t
                        }
                    }
                    var rows = [Int]()
                    for (link, task) in zip(visible, tasks) {
                        rows.append(Int(await task.value))
                        XCTAssertEqual(store.worktreeDirty[link.path],
                                       FileManager.default.fileExists(atPath: link.path + "/untracked.txt"))
                    }
                    let duration = try await main.value
                    XCTAssertEqual(store.worktreeChecks.launches, 10)
                    print("ROWS \(name) idle=\(idle) main=\(Int(duration)) times=\(rows)")
                    let fling = RepositoryStore(repo: repo, worktreeWorkers: workers)
                    fling.worktreeChecks.scrollDelay = .milliseconds(delay)
                    fling.worktrees = links
                    fling.sessionState.sidebar.expansion.branches = false
                    print("BEGIN \(name)")
                    let w = window(SidebarView(store: fling), 284, 480)
                    defer { w.close() }
                    await settle(w)
                    try await scroll(name, w, step: 145)
                    let stop = stamp()
                    await settle(w)
                    try await Task.sleep(for: .milliseconds(100))
                    while !fling.worktreeChecks.isIdle && stamp() - stop < 30_000 {
                        try await Task.sleep(for: .milliseconds(5))
                    }
                    XCTAssertNotNil(fling.sessionState.sidebar.scroll.lastMovement)
                    XCTAssertTrue(fling.worktreeChecks.isIdle)
                    XCTAssertFalse(fling.worktreeDirty.isEmpty)
                    for (path, dirty) in fling.worktreeDirty {
                        XCTAssertEqual(dirty, FileManager.default.fileExists(atPath: path + "/untracked.txt"))
                    }
                    let drain = Int(stamp() - stop)
                    load?.cancel()
                    let bytes = try await load?.value ?? 0
                    print("END \(name) launches=\(fling.worktreeChecks.launches) published=\(fling.worktreeDirty.count) drain=\(drain) bytes=\(bytes)")
                }
            }
        }
    }

    func testLinkedStatusFlags() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["GRAPH_SCALE_MATRIX"] == "1")
        let repo = GitRepository(url: root.appendingPathComponent("stress"))
        let links = try await repo.worktrees().filter(\.canOpen)
        let flags = [[], ["--no-renames"], ["--no-ahead-behind"], ["--no-renames", "--no-ahead-behind"]]
        for i in 0..<2 {
            let linked = GitRepository(url: URL(fileURLWithPath: links[i].path))
            var times = Array(repeating: [Double](), count: 4)
            for round in 0...8 {
                let order = [0,1,3,2].map { ($0 + round) % 4 }
                for k in order {
                    let start = stamp()
                    let data = try await linked.raw(["status", "--porcelain", "--untracked-files=normal"] + flags[k])
                    let elapsed = stamp() - start
                    XCTAssertEqual(!data.isEmpty, FileManager.default.fileExists(atPath: links[i].path + "/untracked.txt"))
                    if round > 0 { times[k].append(elapsed) }
                }
            }
            for k in flags.indices { emit("link\(i) flags\(k)", times[k]) }
        }
    }
}
