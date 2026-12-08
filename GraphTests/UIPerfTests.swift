import XCTest
import SwiftUI
import AppKit
@testable import Graph

/// Main-thread cost of SwiftUI updates for the conflict resolver and the diff view.
/// Hosts the real views in an offscreen window and forces layout + display after each action.
@MainActor
final class UIPerfTests: XCTestCase {
    private func ms(_ since: CFAbsoluteTime) -> Double { (CFAbsoluteTimeGetCurrent() - since) * 1000 }

    /// With GRAPH_UI_SAMPLE=<dir> set, runs /usr/bin/sample on this process for `seconds` (profile of the next block).
    private func startSampling(_ name: String, seconds: Int) {
        guard let dir = ProcessInfo.processInfo.environment["GRAPH_UI_SAMPLE"] else { return }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/sample")
        p.arguments = ["\(ProcessInfo.processInfo.processIdentifier)", "\(seconds)", "-file", "\(dir)/\(name).sample.txt"]
        try? p.run()
    }

    private func host<V: View>(_ view: V, size: CGSize = CGSize(width: 1500, height: 900)) -> (NSWindow, NSHostingView<V>) {
        let hv = NSHostingView(rootView: view)
        let w = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.titled, .resizable], backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false   // ARC owns it; the default over-releases on close()
        w.animationBehavior = .none
        w.contentView = hv
        w.orderBack(nil)
        return (w, hv)
    }

    private func settle(_ hv: NSView, passes: Int = 3) {
        for _ in 0..<passes {
            RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.004))
            hv.layoutSubtreeIfNeeded()
            hv.displayIfNeeded()
        }
    }

    /// Like `settle`, but lets main-actor continuations (`.task` bodies, `Task.yield`) run between passes. A plain
    /// `RunLoop.run` inside this `@MainActor` test never gives the actor up, so those would starve forever.
    private func settleAsync(_ hv: NSView, passes: Int = 3) async {
        for _ in 0..<passes {
            RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.004))
            await Task.yield()
            hv.layoutSubtreeIfNeeded()
            hv.displayIfNeeded()
        }
    }

    private func waitFor(_ cond: () -> Bool, timeout: TimeInterval = 20) async {
        let end = Date().addingTimeInterval(timeout)
        while !cond(), Date() < end { try? await Task.sleep(nanoseconds: 20_000_000) }
    }

    private func conflictRepo(lines: Int, hunks: Int) async throws -> TempRepo {
        var base: [String] = []
        for i in 0..<lines { base.append("    const value\(i) = compute(\(i)) + helper(\(i % 7)) // line \(i)") }
        let r = try await TempRepo(initialFiles: ["src/render.ts": base.joined(separator: "\n") + "\n"])
        try await r.g("checkout", "-q", "-b", "feature")
        let step = max(1, lines / hunks)
        func variant(_ tag: String) -> String {
            var l = base
            var i = 5
            while i < lines { l[i] = "    const value\(i) = \(tag)(\(i)) // \(tag)"; i += step }
            return l.joined(separator: "\n") + "\n"
        }
        try r.write("src/render.ts", variant("feature")); try await r.commitAll("feature")
        try await r.g("checkout", "-q", "main")
        try r.write("src/render.ts", variant("main")); try await r.commitAll("main")
        _ = try? await r.g("merge", "feature")
        return r
    }

    private func requirePerfRun() throws {
        guard ProcessInfo.processInfo.environment["GRAPH_UI_PERF"] != nil else {
            throw XCTSkip("Set TEST_RUNNER_GRAPH_UI_PERF=1 to run the UI performance probes")
        }
    }

    private func runResolver(label: String, lines: Int, hunks: Int) async throws {
        try requirePerfRun()
        let r = try await conflictRepo(lines: lines, hunks: hunks)
        let store = RepositoryStore(repo: r.repo)
        await store.reload()
        store.sidebarSelection = .conflicts
        let model = MergeResolverModel(store: store)
        let (w, hv) = host(MergeConflictView(store: store, model: model))
        defer { w.close() }
        settle(hv)
        await waitFor { model.session != nil && model.header != nil }
        settle(hv, passes: 6)
        guard let s = model.session else { return XCTFail("no session") }
        let ids = s.hunks.map(\.id)

        var t = CFAbsoluteTimeGetCurrent()
        model.relayout(resetCurrent: true)
        let layoutMS = ms(t)

        var times: [Double] = []
        let iterations = 24
        for i in 0..<iterations {
            let id = ids[i % ids.count]
            let take = (i / ids.count) % 2 == 0
            t = CFAbsoluteTimeGetCurrent()
            model.setCurrent(id)
            model.resolve(id, as: take ? .ours : .unresolved)
            settle(hv, passes: 2)
            times.append(ms(t))
        }
        var nav: [Double] = []
        for _ in 0..<20 {
            t = CFAbsoluteTimeGetCurrent()
            model.goto(delta: 1)
            settle(hv, passes: 2)
            nav.append(ms(t))
        }
        func stat(_ a: [Double]) -> String {
            let sorted = a.sorted()
            return String(format: "avg %.1f median %.1f max %.1f", a.reduce(0, +) / Double(a.count), sorted[sorted.count / 2], sorted.last ?? 0)
        }
        print("PERF resolver[\(label)] rows=\(model.layout.rows.count) hunks=\(ids.count) relayout \(String(format: "%.1f", layoutMS))ms")
        print("PERF resolver[\(label)] resolve+render \(stat(times))")
        print("PERF resolver[\(label)] goto+render \(stat(nav))")
    }

    /// With GRAPH_UI_SNAPSHOT=<dir>: renders the resolver at a wide and a narrow width to PNGs for a visual check.
    func testResolverSnapshots() async throws {
        guard let dir = ProcessInfo.processInfo.environment["GRAPH_UI_SNAPSHOT"] else { throw XCTSkip("GRAPH_UI_SNAPSHOT not set") }
        let r = try await conflictRepo(lines: 7, hunks: 1)
        let store = RepositoryStore(repo: r.repo)
        await store.reload()
        store.sidebarSelection = .conflicts
        for (name, width) in [("wide", 1500.0), ("narrow", 980.0)] {
            let model = MergeResolverModel(store: store)
            let (w, hv) = host(MergeConflictView(store: store, model: model), size: CGSize(width: width, height: 560))
            settle(hv)
            await waitFor { model.session != nil && model.header != nil }
            settle(hv, passes: 8)
            for resolved in [false, true] {
                if resolved, let id = model.session?.hunks.first?.id { model.resolve(id, as: .ours); settle(hv, passes: 6) }
                if let rep = hv.bitmapImageRepForCachingDisplay(in: hv.bounds) {
                    hv.cacheDisplay(in: hv.bounds, to: rep)
                    try rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: "\(dir)/resolver-\(name)-\(resolved ? "resolved" : "open").png"))
                }
            }
            w.close()
        }
    }

    func testResolverSmall() async throws { try await runResolver(label: "small", lines: 7, hunks: 1) }
    func testResolverMedium() async throws { try await runResolver(label: "medium", lines: 1500, hunks: 40) }
    func testResolverLarge() async throws { try await runResolver(label: "large", lines: 20000, hunks: 200) }

    private func runDiff(label: String, lines: Int, changes: Int) async throws {
        try requirePerfRun()
        var base: [String] = []
        for i in 0..<lines { base.append("export function fn\(i)(a: number, b: string): number { return a + b.length + \(i) } // note \(i)") }
        let r = try await TempRepo(initialFiles: ["big.ts": base.joined(separator: "\n") + "\n"])
        var mod = base
        let step = max(1, lines / changes)
        var i = 3
        while i < lines { mod[i] = "export function fn\(i)(a: number, b: string): number { return a * b.length - \(i) } // changed"; i += step }
        try r.write("big.ts", mod.joined(separator: "\n") + "\n")

        let model = DiffViewModel(repo: r.repo, source: .workingTree(path: "big.ts"))
        model.hunkEditing = true
        let (w, hv) = host(DiffBody(model: model, embedded: true))
        defer { w.close() }
        settle(hv)
        var t = CFAbsoluteTimeGetCurrent()
        await waitFor { model.document != nil }
        let loadMS = ms(t)
        settle(hv, passes: 6)

        var reloadT: [Double] = []
        startSampling("diff-\(label)-reload", seconds: 4)
        for _ in 0..<6 {
            t = CFAbsoluteTimeGetCurrent()
            let before = model.document?.blocks.count
            model.reload(keepPosition: true)
            await waitFor { !model.isLoading }
            settle(hv, passes: 3)
            reloadT.append(ms(t))
            _ = before
        }
        var hscroll: [Double] = []
        startSampling("diff-\(label)-hscroll", seconds: 3)
        for k in 0..<(ProcessInfo.processInfo.environment["GRAPH_UI_SAMPLE"] != nil ? 80 : 40) {
            t = CFAbsoluteTimeGetCurrent()
            model.horizontalOffset = CGFloat(k * 12)
            settle(hv, passes: 1)
            hscroll.append(ms(t))
        }
        var nav: [Double] = []
        startSampling("diff-\(label)-next", seconds: 2)
        for k in 0..<(ProcessInfo.processInfo.environment["GRAPH_UI_SAMPLE"] != nil ? 100 : 20) {
            t = CFAbsoluteTimeGetCurrent()
            if k % model.changeCount == model.changeCount - 1 { model.go(to: 0) }
            model.nextChange()
            settle(hv, passes: 2)
            nav.append(ms(t))
        }
        func stat(_ a: [Double]) -> String {
            let sorted = a.sorted()
            return String(format: "avg %.1f median %.1f max %.1f", a.reduce(0, +) / Double(a.count), sorted[sorted.count / 2], sorted.last ?? 0)
        }
        // Sidebar open/close animation: the detail column changes width on every frame.
        var resize: [Double] = []
        // Let the scroll animation from the navigation above finish so it isn't billed to the first resize step.
        RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.6))
        settle(hv, passes: 3)
        startSampling("diff-\(label)-resize", seconds: 3)
        for k in 0..<60 {
            let width = 1500 - 260 * (0.5 - 0.5 * cos(Double(k % 30) / 29 * .pi)) * (k < 30 ? 1 : -1) - (k < 30 ? 0 : 260)
            t = CFAbsoluteTimeGetCurrent()
            w.setContentSize(CGSize(width: width, height: 900))
            settle(hv, passes: 1)
            resize.append(ms(t))
        }
        print("PERF diff[\(label)] resize+render \(stat(resize))")
        print("PERF diff[\(label)] blocks=\(model.changeCount) firstLoad \(String(format: "%.0f", loadMS))ms")
        print("PERF diff[\(label)] reload+render \(stat(reloadT))")
        print("PERF diff[\(label)] hscroll+render \(stat(hscroll))")
        print("PERF diff[\(label)] nextChange+render \(stat(nav))")
    }

    /// Resize cost of a trivial view: the harness floor (window resize + run-loop spin) to compare real views against.
    func testResizeFloor() throws {
        try requirePerfRun()
        let (w, hv) = host(VStack { Text("hello"); Color.gray.frame(height: 100) })
        defer { w.close() }
        settle(hv)
        var times: [Double] = []
        for k in 0..<60 {
            let width = 1500 - Double(k % 30) * 8
            let t = CFAbsoluteTimeGetCurrent()
            w.setContentSize(CGSize(width: width, height: 900))
            settle(hv, passes: 1)
            times.append(ms(t))
        }
        let sorted = times.sorted()
        print("PERF floor resize median \(String(format: "%.1f", sorted[30])) max \(String(format: "%.1f", sorted.last!))")
    }

    /// The real path of the "open / close the sidebar" hitch: the whole repository window (split view, file list,
    /// diff) with a big diff showing, toggling the sidebar and timing every run-loop slice while it animates.
    func testChangesSidebarToggle() async throws {
        try requirePerfRun()
        var base: [String] = []
        for i in 0..<2000 { base.append("export function fn\(i)(a: number, b: string): number { return a + b.length + \(i) } // note \(i)") }
        let r = try await TempRepo(initialFiles: ["big.ts": base.joined(separator: "\n") + "\n"])
        var mod = base
        var i = 3
        while i < 2000 { mod[i] = "export function fn\(i)(a: number, b: string): number { return a * b.length - \(i) } // changed"; i += 50 }
        try r.write("big.ts", mod.joined(separator: "\n") + "\n")
        let store = RepositoryStore(repo: r.repo)
        await store.reload()
        let variant = ProcessInfo.processInfo.environment["GRAPH_UI_VARIANT"] ?? "changes"
        store.sidebarSelection = variant == "history" ? .history : .changes
        let (w, hv) = host(RepositoryContentView(store: store, workspace: .shared), size: CGSize(width: 1500, height: 900))
        defer { w.close() }
        RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(2.0))
        settle(hv, passes: 6)
        var slices: [Double] = []
        startSampling("sidebar-toggle-\(variant)", seconds: 6)
        for round in 0..<(ProcessInfo.processInfo.environment["GRAPH_UI_SAMPLE"] != nil ? 16 : 6) {
            WorkspaceStore.shared.toggleLeftSidebar()
            let end = Date().addingTimeInterval(0.5)
            while Date() < end {
                let t = CFAbsoluteTimeGetCurrent()
                RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.004))
                hv.layoutSubtreeIfNeeded(); hv.displayIfNeeded()
                if round > 0 { slices.append(max(0, ms(t) - 4)) }
            }
        }
        // The animation itself can't run offscreen, so emulate its per-frame width changes on the whole window.
        var frames: [Double] = []
        startSampling("window-resize", seconds: 2)
        for k in 0..<60 {
            let p = Double(k % 30) / 29
            let eased = 0.5 - 0.5 * cos(p * .pi)
            let width = k < 30 ? 1500 - 260 * eased : 1240 + 260 * eased
            let t = CFAbsoluteTimeGetCurrent()
            w.setContentSize(CGSize(width: width, height: 900))
            RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.002))
            hv.layoutSubtreeIfNeeded(); hv.displayIfNeeded()
            frames.append(ms(t) - 2)
        }
        let fs = frames.sorted()
        print("PERF window-resize frames median \(String(format: "%.1f", fs[30])) p90 \(String(format: "%.1f", fs[54])) max \(String(format: "%.1f", fs.last!)) over>8ms=\(frames.filter { $0 > 8 }.count)/60")
        if let dir = ProcessInfo.processInfo.environment["GRAPH_UI_SNAPSHOT"] {
            w.appearance = NSAppearance(named: .darkAqua)
            w.setContentSize(CGSize(width: 1500, height: 900))
            WorkspaceStore.shared.columnVisibility = .all
            RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.8))
            settle(hv, passes: 4)
            if let rep = hv.bitmapImageRepForCachingDisplay(in: hv.bounds) {
                hv.cacheDisplay(in: hv.bounds, to: rep)
                try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: "\(dir)/changes.png"))
            }
        }
        let sorted = slices.sorted()
        let busy = slices.filter { $0 > 1 }
        print("PERF sidebar-toggle[\(variant)] slices=\(slices.count) busy=\(busy.count) median-busy \(String(format: "%.1f", busy.sorted()[busy.count / 2])) p90 \(String(format: "%.1f", sorted[Int(Double(sorted.count) * 0.9)])) max \(String(format: "%.1f", sorted.last!)) total-busy \(String(format: "%.0f", busy.reduce(0, +)))ms over>8ms=\(slices.filter { $0 > 8 }.count) over>16ms=\(slices.filter { $0 > 16 }.count)")
    }

    /// Switching between two loaded repository tabs: one persistent `RepositoryContentView` (split view, toolbar,
    /// tab strip) whose store is swapped, as `WorkspaceWindow` does. Times the swap plus the layout passes that follow.
    func testTabSwitch() async throws {
        try requirePerfRun()
        var base: [String] = []
        for i in 0..<400 { base.append("line \(i)") }
        let a = try await TempRepo(initialFiles: ["a.txt": base.joined(separator: "\n") + "\n"])
        let b = try await TempRepo(initialFiles: ["b.txt": base.joined(separator: "\n") + "\n"])
        let storeA = RepositoryStore(repo: a.repo)
        let storeB = RepositoryStore(repo: b.repo)
        await storeA.reload()
        await storeB.reload()

        let defaults = UserDefaults(suiteName: "graph.perf.tabswitch.\(UUID().uuidString)")!
        let workspace = WorkspaceStore(defaults: defaults)
        let tabA = RepositoryTab(content: .repository(url: a.dir, store: storeA, error: nil))
        let tabB = RepositoryTab(content: .repository(url: b.dir, store: storeB, error: nil))
        workspace.adoptTabsForTesting([tabA, tabB], active: tabA.id)
        let box = ActiveStoreBox(storeA)
        let (w, hv) = host(TabSwitchHarness(box: box, workspace: workspace), size: CGSize(width: 1500, height: 900))
        defer { w.close() }
        await settleAsync(hv, passes: 200)
        await settleAsync(hv, passes: 6)

        var swaps: [Double] = []
        startSampling("tab-switch", seconds: 5)
        for round in 0..<24 {
            let t = CFAbsoluteTimeGetCurrent()
            box.store = round % 2 == 0 ? storeB : storeA
            await settleAsync(hv, passes: 2)
            if round > 1 { swaps.append(ms(t)) }
        }
        let sorted = swaps.sorted()
        print("PERF tab-switch median \(String(format: "%.1f", sorted[sorted.count / 2])) max \(String(format: "%.1f", sorted.last!)) over>16ms=\(swaps.filter { $0 > 16 }.count)/\(swaps.count)")
    }

    /// A history of `commits` commits with a side branch merged back every 15 commits, written with one
    /// `git fast-import` (a loop of `git commit` would take minutes).
    private func manyCommitRepo(commits: Int) async throws -> TempRepo {
        let r = try await TempRepo(initialFiles: [:])
        var s = ""
        var mark = 0
        var ts = 1_700_000_000
        func emit(_ ref: String, from: Int?, merge: Int? = nil, _ msg: String) -> Int {
            mark += 1; ts += 60
            s += "commit \(ref)\nmark :\(mark)\ncommitter Tester <tester@example.com> \(ts) +0000\ndata \(msg.utf8.count)\n\(msg)\n"
            if let from { s += "from :\(from)\n" }
            if let merge { s += "merge :\(merge)\n" }
            let body = "content \(mark)\n"
            s += "M 644 inline f.txt\ndata \(body.utf8.count)\n\(body)\n"
            return mark
        }
        var head = emit("refs/heads/main", from: nil, "root")
        var made = 1
        var branch = 0
        while made < commits {
            if made % 15 == 0 {
                branch += 1
                var tip = head
                for k in 0..<3 { tip = emit("refs/heads/feature-\(branch)", from: tip, "feature \(branch).\(k): change something useful") }
                made += 3
                head = emit("refs/heads/main", from: head, merge: tip, "Merge feature-\(branch)")
            } else {
                head = emit("refs/heads/main", from: head, "commit \(made): update the renderer and fix the thing")
            }
            made += 1
        }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/git")
        p.arguments = ["-C", r.dir.path, "fast-import", "--quiet"]
        let pipe = Pipe()
        p.standardInput = pipe
        try p.run()
        pipe.fileHandleForWriting.write(s.data(using: .utf8)!)
        try pipe.fileHandleForWriting.close()
        p.waitUntilExit()
        try await r.g("reset", "-q", "--hard", "main")
        return r
    }

    /// Tab switch on realistic histories (2000-commit cap, merges, branches) with both tabs already loaded.
    /// Reports the first frame after the swap and every main-thread slice while the new content settles.
    func testTabSwitchLargeHistory() async throws {
        try requirePerfRun()
        // GRAPH_PROBE_TABS=n cycles through n repositories in order. With more tabs than retained layers every visit
        // is an eviction miss; with 2 it alternates between two retained tabs.
        let tabCount = max(2, Int(ProcessInfo.processInfo.environment["GRAPH_PROBE_TABS"] ?? "") ?? 2)
        var repos: [TempRepo] = []
        var stores: [RepositoryStore] = []
        for _ in 0..<tabCount {
            let r = try await manyCommitRepo(commits: 2400)
            let st = RepositoryStore(repo: r.repo)
            await st.reload()
            repos.append(r); stores.append(st)
        }
        let storeA = stores[0]
        print("PERF large-history tabs=\(tabCount) commits=\(storeA.commits.count) refs=\(storeA.refs.count)")

        let defaults = UserDefaults(suiteName: "graph.perf.tabswitch.\(UUID().uuidString)")!
        let workspace = WorkspaceStore(defaults: defaults)
        let tabs = zip(repos, stores).map { RepositoryTab(content: .repository(url: $0.dir, store: $1, error: nil)) }
        workspace.adoptTabsForTesting(tabs, active: tabs[0].id)
        let box = ActiveStoreBox(storeA)
        let (w, hv) = host(TabSwitchHarness(box: box, workspace: workspace), size: CGSize(width: 1500, height: 900))
        defer { w.close() }
        await settleAsync(hv, passes: 6)
        // The visible tab mounts one run-loop turn after the first frame; neighbouring tabs mount in the background
        // after ~0.5 s, one every 0.25 s (skipped with GRAPH_PROBE_COLD, so the first visit to a tab is measured).
        let warmUntil = Date().addingTimeInterval(ProcessInfo.processInfo.environment["GRAPH_PROBE_COLD"] == nil ? 3.5 : 0.8)
        while Date() < warmUntil { await settleAsync(hv, passes: 1) }

        var firstFrames: [Double] = [], settleTotals: [Double] = [], slices: [Double] = []
        startSampling("tab-switch-large", seconds: 8)
        for round in 0..<(tabCount > 2 ? 3 * tabCount + 2 : 14) {
            let target = stores[(round + 1) % tabCount]
            let t0 = CFAbsoluteTimeGetCurrent()
            box.store = target
            RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.001))
            hv.layoutSubtreeIfNeeded(); hv.displayIfNeeded()
            let first = ms(t0)
            await Task.yield()
            var cpu = first
            var roundSlices: [Double] = [first]
            let end = Date().addingTimeInterval(0.6)
            while Date() < end {
                let t = CFAbsoluteTimeGetCurrent()
                RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.004))
                await Task.yield()
                hv.layoutSubtreeIfNeeded(); hv.displayIfNeeded()
                let busy = max(0, ms(t) - 4)
                roundSlices.append(busy)
                if busy > 1 { cpu += busy }
            }
            if ProcessInfo.processInfo.environment["GRAPH_PROBE_VERBOSE"] != nil { print("PERF round \(round) busy-slices \(roundSlices.enumerated().filter { $0.element > 2 }.map { String(format: "#%d:%.0f", $0.offset, $0.element) })") }
            if round > 1 { firstFrames.append(first); settleTotals.append(cpu); slices += roundSlices }
        }
        func q(_ a: [Double], _ p: Double) -> String {
            let s = a.sorted(); return String(format: "%.1f", s[min(s.count - 1, Int(Double(s.count) * p))])
        }
        if let dir = ProcessInfo.processInfo.environment["GRAPH_UI_SNAPSHOT"] {
            // Visual check of a retained layer after switching away and back (sidebar edges, header, tab strip).
            for (name, store) in [("tab-retained-a", stores[0]), ("tab-retained-b", stores[1 % tabCount])] {
                box.store = store
                for _ in 0..<80 { await settleAsync(hv, passes: 1) }
                if let rep = hv.bitmapImageRepForCachingDisplay(in: hv.bounds) {
                    hv.cacheDisplay(in: hv.bounds, to: rep)
                    try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: "\(dir)/\(name).png"))
                }
            }
        }
        // Window resize with every retained layer mounted: the price of keeping tabs alive.
        var resize: [Double] = []
        for k in 0..<60 {
            let p = Double(k % 30) / 29
            let eased = 0.5 - 0.5 * cos(p * .pi)
            let width = k < 30 ? 1500 - 260 * eased : 1240 + 260 * eased
            let t = CFAbsoluteTimeGetCurrent()
            w.setContentSize(CGSize(width: width, height: 900))
            RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.002))
            await Task.yield()
            hv.layoutSubtreeIfNeeded(); hv.displayIfNeeded()
            resize.append(ms(t) - 2)
        }
        print("PERF tab-switch-large resize-frame p50 \(q(resize, 0.5)) p90 \(q(resize, 0.9)) max \(q(resize, 1))")
        print("PERF tab-switch-large first-frame p50 \(q(firstFrames, 0.5)) p90 \(q(firstFrames, 0.9)) max \(q(firstFrames, 1))")
        print("PERF tab-switch-large cpu-per-switch p50 \(q(settleTotals, 0.5)) p90 \(q(settleTotals, 0.9)) max \(q(settleTotals, 1))")
        print("PERF tab-switch-large slices max \(q(slices, 1)) over>8ms=\(slices.filter { $0 > 8 }.count) over>16ms=\(slices.filter { $0 > 16 }.count) total-busy \(String(format: "%.0f", slices.filter { $0 > 1 }.reduce(0, +)))ms")
    }

    /// Sidebar pane switching (History ↔ Changes ↔ Reflog) on a repository with 800 commits and a 2000-line dirty file.
    func testSidebarPaneSwitch() async throws {
        try requirePerfRun()
        let repo = try await manyCommitRepo(commits: 800)
        var base: [String] = []
        for i in 0..<2000 { base.append("export function fn\(i)(a: number): number { return a + \(i) } // line \(i)") }
        try repo.write("big.ts", base.joined(separator: "\n") + "\n")
        try await repo.commitAll("add big.ts")
        var mod = base
        var i = 5
        while i < 2000 { mod[i] = "export function fn\(i)(a: number): number { return a * \(i) } // modified"; i += 40 }
        try repo.write("big.ts", mod.joined(separator: "\n") + "\n")

        let store = RepositoryStore(repo: repo.repo)
        await store.reload()
        store.sidebarSelection = .history

        let defaults = UserDefaults(suiteName: "graph.perf.sidebarpane.\(UUID().uuidString)")!
        let workspace = WorkspaceStore(defaults: defaults)
        let tab = RepositoryTab(content: .repository(url: repo.dir, store: store, error: nil))
        workspace.adoptTabsForTesting([tab], active: tab.id)

        let (w, hv) = host(RepositoryContentView(store: store, workspace: workspace), size: CGSize(width: 1500, height: 900))
        defer { w.close() }
        await settleAsync(hv, passes: 8)

        let sequence: [SidebarItem] = [.changes, .reflog, .history, .changes, .history, .reflog, .changes, .history]
        var coldChanges: Double = 0
        var warmFirst: [Double] = []
        var warmBusy: [Double] = []

        for (step, item) in sequence.enumerated() {
            let t0 = CFAbsoluteTimeGetCurrent()
            store.sidebarSelection = item
            RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.001))
            hv.layoutSubtreeIfNeeded(); hv.displayIfNeeded()
            let first = ms(t0)
            await Task.yield()

            var busyTotal = first
            let end = Date().addingTimeInterval(0.2)
            while Date() < end {
                let t = CFAbsoluteTimeGetCurrent()
                RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.004))
                await Task.yield()
                hv.layoutSubtreeIfNeeded(); hv.displayIfNeeded()
                let slice = max(0, ms(t) - 4)
                if slice > 1 { busyTotal += slice }
            }
            if step == 0 { coldChanges = first }
            else if step >= 2 { warmFirst.append(first); warmBusy.append(busyTotal) }
        }
        func q(_ a: [Double], _ p: Double) -> String {
            guard !a.isEmpty else { return "n/a" }
            let s = a.sorted(); return String(format: "%.1f", s[min(s.count - 1, Int(Double(s.count) * p))])
        }
        print("PERF sidebar-pane-switch cold-changes=\(String(format: "%.1f", coldChanges))ms warm-first p50=\(q(warmFirst, 0.5))ms p90=\(q(warmFirst, 0.9))ms max=\(q(warmFirst, 1.0))ms warm-busy p50=\(q(warmBusy, 0.5))ms")
    }

    /// Measures window focus revalidation cost when returning to Graph with an unchanged repository.
    func testWindowFocusRevalidate() async throws {
        try requirePerfRun()
        let repo = try await manyCommitRepo(commits: 1200)
        let store = RepositoryStore(repo: repo.repo)
        await store.reload()
        store.startWatching()
        defer { store.stopWatching() }
        try await Task.sleep(for: .milliseconds(250))

        var times: [Double] = []
        for _ in 0..<10 {
            store.noteWindowResignedKey()
            let t0 = CFAbsoluteTimeGetCurrent()
            let action = await store.revalidateOnWindowFocus()
            times.append(ms(t0))
            XCTAssertEqual(action, .none)
        }
        let s = times.sorted()
        print("PERF focus-revalidate unchanged p50=\(String(format: "%.2f", s[s.count / 2]))ms max=\(String(format: "%.2f", s.last ?? 0))ms")
    }

    func testDiffMedium() async throws { try await runDiff(label: "medium", lines: 2000, changes: 40) }
    func testDiffLarge() async throws { try await runDiff(label: "large", lines: 15000, changes: 150) }

    /// Large sidebar: 500 local branches, 3,000 remote branches across 3 remotes, 2,000 tags, 200 stashes.
    /// Measures initial mount, selection changes, status updates, and ref reloads.
    func testSidebarLargeRefs() async throws {
        try requirePerfRun()
        let store = RepositoryStore(repo: GitRepository(url: URL(fileURLWithPath: "/tmp/perf-sidebar")))
        var refs: [GitRef] = []
        refs.reserveCapacity(5500)
        for i in 0..<500 {
            let name = i == 0 ? "main" : "feature/branch-\(String(format: "%04d", i))"
            refs.append(GitRef(
                fullName: "refs/heads/\(name)",
                name: name,
                kind: .localBranch,
                target: String(format: "%040x", i + 1),
                isCurrent: i == 0,
                ahead: i % 5 == 0 ? 2 : 0,
                behind: i % 7 == 0 ? 1 : 0
            ))
        }
        for remote in ["fork", "origin", "pr"] {
            for i in 0..<1000 {
                let name = "\(remote)/branch-\(String(format: "%04d", i))"
                refs.append(GitRef(
                    fullName: "refs/remotes/\(name)",
                    name: name,
                    kind: .remoteBranch,
                    target: String(format: "%040x", i + 1000)
                ))
            }
        }
        for i in 0..<2000 {
            let name = "v\(i / 100).\((i / 10) % 10).\(i % 10)"
            refs.append(GitRef(
                fullName: "refs/tags/\(name)",
                name: name,
                kind: .tag,
                target: String(format: "%040x", i + 5000)
            ))
        }
        var stashes: [Stash] = []
        stashes.reserveCapacity(200)
        for i in 0..<200 {
            stashes.append(Stash(
                ref: "stash@{\(i)}",
                sha: String(format: "%040x", i + 9000),
                message: "WIP on feat/work-\(i): checkpoint \(i)",
                date: Date(timeIntervalSince1970: 1_700_000_000 - Double(i * 60))
            ))
        }
        store.refs = refs
        store.stashes = stashes
        store.sidebarSelection = .history

        let tMount = CFAbsoluteTimeGetCurrent()
        let view = NavigationSplitView {
            SidebarView(store: store)
                .navigationSplitViewColumnWidth(min: 220, ideal: 250, max: 340)
        } detail: {
            Color.clear
        }
        let (w, hv) = host(view, size: CGSize(width: 900, height: 720))
        defer { w.close() }
        w.appearance = NSAppearance(named: .darkAqua)
        settle(hv, passes: 4)
        let mountMS = ms(tMount)

        if let dir = ProcessInfo.processInfo.environment["GRAPH_UI_SNAPSHOT"] {
            let snapStore = RepositoryStore(repo: GitRepository(url: URL(fileURLWithPath: "/tmp/perf-sidebar")))
            snapStore.refs = [
                GitRef(fullName: "refs/heads/main", name: "main", kind: .localBranch, target: "1", isCurrent: true, ahead: 2, behind: 0),
                GitRef(fullName: "refs/heads/feat/sidebar-virt", name: "feat/sidebar-virt", kind: .localBranch, target: "2"),
                GitRef(fullName: "refs/remotes/fork/main", name: "fork/main", kind: .remoteBranch, target: "1"),
                GitRef(fullName: "refs/remotes/origin/main", name: "origin/main", kind: .remoteBranch, target: "1"),
                GitRef(fullName: "refs/remotes/pr/101", name: "pr/101", kind: .remoteBranch, target: "2"),
                GitRef(fullName: "refs/tags/v1.0.0", name: "v1.0.0", kind: .tag, target: "1"),
            ]
            snapStore.stashes = [
                Stash(ref: "stash@{0}", sha: "3", message: "WIP on feat/apply-liquid-glass", date: .now),
            ]
            snapStore.status.unstaged = [FileChange(path: "a.swift", oldPath: nil, status: .modified, staged: false)]
            snapStore.sidebarSelection = .history
            let snapView = SidebarView(store: snapStore)
                .frame(width: 250, height: 640)
                .background(Color(red: 0.08, green: 0.10, blue: 0.16))
            let (sw, shv) = host(snapView, size: CGSize(width: 250, height: 640))
            sw.appearance = NSAppearance(named: .darkAqua)
            settle(shv, passes: 5)
            if let rep = shv.bitmapImageRepForCachingDisplay(in: shv.bounds) {
                shv.cacheDisplay(in: shv.bounds, to: rep)
                try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: "\(dir)/sidebar-snapshot.png"))
            }
            sw.close()
        }

        var selTimes: [Double] = []
        let targets: [SidebarItem] = [.changes, .history, .branch(refs[0]), .branch(refs[10]), .stash(stashes[0])]
        for i in 0..<20 {
            let t = CFAbsoluteTimeGetCurrent()
            store.sidebarSelection = targets[i % targets.count]
            settle(hv, passes: 2)
            selTimes.append(ms(t))
        }

        var statusTimes: [Double] = []
        for i in 0..<10 {
            let t = CFAbsoluteTimeGetCurrent()
            var st = store.status
            st.unstaged = (0..<(i % 3 + 1)).map {
                FileChange(path: "file\($0).swift", oldPath: nil, status: .modified, staged: false)
            }
            store.status = st
            settle(hv, passes: 2)
            statusTimes.append(ms(t))
        }

        func stat(_ a: [Double]) -> String {
            let s = a.sorted()
            return String(format: "avg %.1f median %.1f max %.1f", a.reduce(0, +) / Double(a.count), s[s.count / 2], s.last ?? 0)
        }
        print("PERF sidebar[large] refs=\(refs.count) stashes=\(stashes.count) mount \(String(format: "%.1f", mountMS))ms")
        print("PERF sidebar[large] select+render \(stat(selTimes))")
        print("PERF sidebar[large] status+render \(stat(statusTimes))")
    }

    private func findScrollView(in view: NSView) -> NSScrollView? {
        if let sv = view as? NSScrollView { return sv }
        for sub in view.subviews {
            if let found = findScrollView(in: sub) { return found }
        }
        return nil
    }

    private func countDescendants(in view: NSView) -> Int {
        var count = 1
        for sub in view.subviews { count += countDescendants(in: sub) }
        return count
    }

    /// Large commit graph: 2,000 commits with branches, merges, tags, remote refs, and uncommitted changes.
    /// Measures mount, scroll, selection, search, status update, resize, and live view count.
    func testCommitGraphLargeHistory() async throws {
        try requirePerfRun()
        let r = try await manyCommitRepo(commits: 2400)
        // Add a few tags, remote-like refs, and an uncommitted file for realistic badges & uncommitted row.
        try await r.g("tag", "v2.3.0-beta.15", "HEAD~1")
        try await r.g("tag", "v2.3.0-beta.14", "HEAD~4")
        try await r.g("update-ref", "refs/remotes/origin/main", "HEAD")
        try await r.g("update-ref", "refs/remotes/origin/release/v2.3.0", "HEAD~2")
        try r.write("dirty.txt", "uncommitted change\n")

        let store = RepositoryStore(repo: r.repo)
        await store.reload()
        store.selectedCommitID = store.history.rows.dropFirst(5).first?.id

        let tMount = CFAbsoluteTimeGetCurrent()
        let view = CommitGraphView(store: store)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color(nsColor: .windowBackgroundColor))
        let (w, hv) = host(view, size: CGSize(width: 1080, height: 760))
        defer { w.close() }
        w.appearance = NSAppearance(named: .darkAqua)
        await settleAsync(hv, passes: 6)
        let mountMS = ms(tMount)

        if let dir = ProcessInfo.processInfo.environment["GRAPH_UI_SNAPSHOT"] {
            let prefix = ProcessInfo.processInfo.environment["GRAPH_SNAPSHOT_PREFIX"] ?? "graph"
            // Dark wide
            w.appearance = NSAppearance(named: .darkAqua)
            w.setContentSize(CGSize(width: 1080, height: 760))
            await settleAsync(hv, passes: 6)
            if let rep = hv.bitmapImageRepForCachingDisplay(in: hv.bounds) {
                hv.cacheDisplay(in: hv.bounds, to: rep)
                try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: "\(dir)/\(prefix)-dark-wide.png"))
            }
            // Light wide
            w.appearance = NSAppearance(named: .aqua)
            await settleAsync(hv, passes: 6)
            if let rep = hv.bitmapImageRepForCachingDisplay(in: hv.bounds) {
                hv.cacheDisplay(in: hv.bounds, to: rep)
                try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: "\(dir)/\(prefix)-light-wide.png"))
            }
            // Dark narrow
            w.appearance = NSAppearance(named: .darkAqua)
            w.setContentSize(CGSize(width: 480, height: 760))
            await settleAsync(hv, passes: 6)
            if let rep = hv.bitmapImageRepForCachingDisplay(in: hv.bounds) {
                hv.cacheDisplay(in: hv.bounds, to: rep)
                try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: "\(dir)/\(prefix)-dark-narrow.png"))
            }
            w.setContentSize(CGSize(width: 1080, height: 760))
            await settleAsync(hv, passes: 6)
        }

        // Scroll benchmark: 60 steps down through the 2,000 commits.
        var scrollTimes: [Double] = []
        let sv = findScrollView(in: hv)
        let viewsBeforeScroll = sv.map(countDescendants(in:)) ?? 0
        if let sv {
            let docH = sv.documentView?.frame.height ?? 0
            let maxY = max(0, docH - sv.contentView.bounds.height)
            for step in 1...60 {
                let y = maxY * CGFloat(step) / 60.0
                let t = CFAbsoluteTimeGetCurrent()
                sv.contentView.scroll(to: NSPoint(x: 0, y: y))
                sv.reflectScrolledClipView(sv.contentView)
                hv.layoutSubtreeIfNeeded()
                hv.displayIfNeeded()
                scrollTimes.append(ms(t))
            }
            sv.contentView.scroll(to: .zero)
            sv.reflectScrolledClipView(sv.contentView)
            await settleAsync(hv, passes: 3)
        }
        let viewsAfterScroll = sv.map(countDescendants(in:)) ?? 0

        // Selection benchmark
        var selTimes: [Double] = []
        let rows = store.history.rows
        for i in 0..<25 {
            let t = CFAbsoluteTimeGetCurrent()
            store.selectedCommitID = rows[(i * 7) % min(rows.count, 50)].id
            settle(hv, passes: 2)
            selTimes.append(ms(t))
        }

        // Search benchmark
        var searchTimes: [Double] = []
        let queries = ["feature", "feature 10", "Merge", "update", ""]
        for q in queries {
            let t = CFAbsoluteTimeGetCurrent()
            store.searchText = q
            settle(hv, passes: 2)
            searchTimes.append(ms(t))
        }

        // Status update benchmark
        var statusTimes: [Double] = []
        for i in 0..<10 {
            let t = CFAbsoluteTimeGetCurrent()
            var st = store.status
            st.unstaged = (0..<(i % 3 + 1)).map {
                FileChange(path: "file\($0).swift", oldPath: nil, status: .modified, staged: false)
            }
            store.status = st
            settle(hv, passes: 2)
            statusTimes.append(ms(t))
        }

        // Resize benchmark
        var resizeTimes: [Double] = []
        for k in 0..<40 {
            let p = Double(k % 20) / 19
            let eased = 0.5 - 0.5 * cos(p * .pi)
            let width = k < 20 ? 1080 - 520 * eased : 560 + 520 * eased
            let t = CFAbsoluteTimeGetCurrent()
            w.setContentSize(CGSize(width: width, height: 760))
            settle(hv, passes: 1)
            resizeTimes.append(ms(t))
        }

        func stat(_ a: [Double]) -> String {
            guard !a.isEmpty else { return "n/a" }
            let s = a.sorted()
            return String(format: "avg %.1f median %.1f p95 %.1f max %.1f",
                          a.reduce(0, +) / Double(a.count),
                          s[s.count / 2],
                          s[min(s.count - 1, Int(Double(s.count) * 0.95))],
                          s.last ?? 0)
        }
        print("PERF graph[large] commits=\(rows.count) mount \(String(format: "%.1f", mountMS))ms views(before=\(viewsBeforeScroll), afterScroll=\(viewsAfterScroll))")
        print("PERF graph[large] scroll60 \(stat(scrollTimes))")
        print("PERF graph[large] select+render \(stat(selTimes))")
        print("PERF graph[large] search+render \(stat(searchTimes))")
        print("PERF graph[large] status+render \(stat(statusTimes))")
        print("PERF graph[large] resize+render \(stat(resizeTimes))")
    }

    /// Settings window tab switching: hosts `SettingsView` in an offscreen window matching
    /// `SettingsWindowController` and measures both cold (first visit) and warm (repeat) switches across all panes.
    func testSettingsTabSwitch() async throws {
        try requirePerfRun()
        let nav = SettingsNavigationState.shared
        let originalPane = nav.selectedPane
        let previousStored = UserDefaults.standard.string(forKey: SettingsPane.storageKey)
        defer {
            nav.selectedPane = originalPane
            nav.flushPersistence()
            if let previousStored {
                CFPreferencesSetAppValue(SettingsPane.storageKey as CFString, previousStored as CFString, kCFPreferencesCurrentApplication)
            } else {
                CFPreferencesSetAppValue(SettingsPane.storageKey as CFString, nil, kCFPreferencesCurrentApplication)
            }
        }

        // Microbenchmark cached/fast helper paths.
        func micro(_ label: String, _ block: () -> Void) {
            let t = CFAbsoluteTimeGetCurrent()
            block()
            print(String(format: "PERF settings-micro %-36s %.2fms", (label as NSString).utf8String!, ms(t)))
        }
        CodeFontCatalog.clearCache()
        micro("installedMonospaceFamilies(cold)") { _ = CodeFontCatalog.installedMonospaceFamilies() }
        micro("installedMonospaceFamilies(cached)") { _ = CodeFontCatalog.installedMonospaceFamilies() }
        micro("QuickLaunchStore.refreshInstalled") { QuickLaunchStore.shared.refreshInstalledApps() }
        micro("CLIInstaller.status()") { _ = CLIInstaller().status() }
        micro("availableStyles(Menlo)") { _ = CodeFontCatalog.availableStyles(forFamily: "Menlo") }

        nav.selectedPane = .general
        let rootView = SettingsView()
            .environment(LicenseStore.shared)
            .environment(\.appearance, AppearanceStore.shared.snapshot)

        let tWindow = CFAbsoluteTimeGetCurrent()
        let (w, hv) = host(rootView, size: Sizing.settingsSize)
        defer { w.close() }
        w.title = ""
        w.titleVisibility = .hidden
        w.toolbarStyle = .unified
        w.titlebarAppearsTransparent = true
        await settleAsync(hv, passes: 8)
        print(String(format: "PERF settings-open %.1fms", ms(tWindow)))

        let panes = SettingsPane.sidebarOrder

        func measureSwitch(to pane: SettingsPane, settleWindow: TimeInterval = 0.25) async -> (first: Double, totalBusy: Double, maxSlice: Double) {
            let t0 = CFAbsoluteTimeGetCurrent()
            nav.select(pane)
            RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.001))
            hv.layoutSubtreeIfNeeded()
            hv.displayIfNeeded()
            let first = ms(t0)
            await Task.yield()

            var totalBusy = first
            var maxSlice = first
            let end = Date().addingTimeInterval(settleWindow)
            while Date() < end {
                let t = CFAbsoluteTimeGetCurrent()
                RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.004))
                await Task.yield()
                hv.layoutSubtreeIfNeeded()
                hv.displayIfNeeded()
                let busy = max(0, ms(t) - 4)
                if busy > 1 { totalBusy += busy }
                if busy > maxSlice { maxSlice = busy }
            }
            return (first, totalBusy, maxSlice)
        }

        // Round 0: first visit to each pane.
        var coldFirst: [SettingsPane: Double] = [:]
        for pane in panes.dropFirst() + [.general] {
            let r = await measureSwitch(to: pane, settleWindow: 0.3)
            coldFirst[pane] = r.first
            print(String(format: "PERF settings-cold %-12s first=%.1fms busy=%.1fms maxSlice=%.1fms",
                         (pane.rawValue as NSString).utf8String!, r.first, r.totalBusy, r.maxSlice))
        }

        // Rounds 1..3: warm repeat switches across every pane, with optional CPU sampling.
        startSampling("settings-tab-switch", seconds: 6)
        var warmByPane: [SettingsPane: [Double]] = [:]
        var warmBusyByPane: [SettingsPane: [Double]] = [:]
        var allWarmFirst: [Double] = []
        var allWarmBusy: [Double] = []

        for _ in 0..<3 {
            for pane in panes where pane != nav.selectedPane {
                let r = await measureSwitch(to: pane, settleWindow: 0.18)
                warmByPane[pane, default: []].append(r.first)
                warmBusyByPane[pane, default: []].append(r.totalBusy)
                allWarmFirst.append(r.first)
                allWarmBusy.append(r.totalBusy)
            }
        }

        func q(_ a: [Double], _ p: Double) -> Double {
            guard !a.isEmpty else { return 0 }
            let s = a.sorted()
            return s[min(s.count - 1, Int(Double(s.count) * p))]
        }

        for pane in panes {
            let f = warmByPane[pane] ?? []
            let b = warmBusyByPane[pane] ?? []
            print(String(format: "PERF settings-warm %-12s first-p50=%.1fms first-max=%.1fms busy-p50=%.1fms",
                         (pane.rawValue as NSString).utf8String!, q(f, 0.5), q(f, 1.0), q(b, 0.5)))
        }
        print(String(format: "PERF settings-summary cold-max=%.1fms warm-first p50=%.1fms p90=%.1fms max=%.1fms over>16ms=%d/%d warm-busy p50=%.1fms max=%.1fms",
                     coldFirst.values.max() ?? 0,
                     q(allWarmFirst, 0.5), q(allWarmFirst, 0.9), q(allWarmFirst, 1.0),
                     allWarmFirst.filter { $0 > 16 }.count, allWarmFirst.count,
                     q(allWarmBusy, 0.5), q(allWarmBusy, 1.0)))

        // Measure window resize with all panes retained.
        var resizeTimes: [Double] = []
        for k in 0..<30 {
            let width = Sizing.settingsSize.width + CGFloat(k % 15) * 12
            let t = CFAbsoluteTimeGetCurrent()
            w.setContentSize(CGSize(width: width, height: Sizing.settingsSize.height))
            settle(hv, passes: 1)
            resizeTimes.append(ms(t))
        }
        print(String(format: "PERF settings-resize p50=%.1fms max=%.1fms", q(resizeTimes, 0.5), q(resizeTimes, 1.0)))

        if let dir = ProcessInfo.processInfo.environment["GRAPH_UI_SNAPSHOT"] {
            w.setContentSize(Sizing.settingsSize)
            w.appearance = NSAppearance(named: .darkAqua)
            for pane in [SettingsPane.general, .quickCommit, .about, .license] {
                nav.select(pane)
                await settleAsync(hv, passes: 6)
                if let frameView = w.contentView?.superview,
                   let rep = frameView.bitmapImageRepForCachingDisplay(in: frameView.bounds) {
                    frameView.cacheDisplay(in: frameView.bounds, to: rep)
                    try? rep.representation(using: .png, properties: [:])?.write(
                        to: URL(fileURLWithPath: "\(dir)/settings-\(pane.rawValue).png")
                    )
                }
            }
            w.appearance = NSAppearance(named: .aqua)
            nav.select(.about)
            await settleAsync(hv, passes: 6)
            if let frameView = w.contentView?.superview,
               let rep = frameView.bitmapImageRepForCachingDisplay(in: frameView.bounds) {
                frameView.cacheDisplay(in: frameView.bounds, to: rep)
                try? rep.representation(using: .png, properties: [:])?.write(
                    to: URL(fileURLWithPath: "\(dir)/settings-about-light.png")
                )
            }
        }
    }
}


@MainActor @Observable
private final class ActiveStoreBox {
    var store: RepositoryStore
    init(_ store: RepositoryStore) { self.store = store }
}

private struct TabSwitchHarness: View {
    let box: ActiveStoreBox
    let workspace: WorkspaceStore

    var body: some View {
        if ProcessInfo.processInfo.environment["GRAPH_TAB_SWITCH_REBUILD"] != nil {
            // The pre-change behaviour: the whole window body is torn down per switch.
            RepositoryContentView(store: box.store, workspace: workspace).id(ObjectIdentifier(box.store))
        } else {
            RepositoryContentView(store: box.store, workspace: workspace)
        }
    }
}
