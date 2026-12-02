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
        let (w, hv) = host(RepositoryContentView(store: store), size: CGSize(width: 1500, height: 900))
        defer { w.close() }
        RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(2.0))
        settle(hv, passes: 6)
        var slices: [Double] = []
        startSampling("sidebar-toggle-\(variant)", seconds: 6)
        for round in 0..<(ProcessInfo.processInfo.environment["GRAPH_UI_SAMPLE"] != nil ? 16 : 6) {
            store.toggleLeftSidebar()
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
            store.columnVisibility = .all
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

    func testDiffMedium() async throws { try await runDiff(label: "medium", lines: 2000, changes: 40) }
    func testDiffLarge() async throws { try await runDiff(label: "large", lines: 15000, changes: 150) }
}
