import XCTest
import SwiftUI
import AppKit
@testable import Graph

/// A repository with a long HEAD reflog, and optionally a newest commit touching many files.
@MainActor
enum ReflogFixture {
    /// Writes `.git/logs/HEAD` directly, cycling real commits: thousands of `git update-ref` calls would take minutes.
    static func make(entries: Int, bigCommitFiles: Int = 0, commits: Int = 40) async throws -> TempRepo {
        let r = try await TempRepo(initialFiles: ["seed.txt": "0\n"])
        for i in 1..<commits {
            try r.write("seed.txt", "\(i)\n")
            try await r.commitAll("change \(i)")
        }
        let shas = try await r.g("rev-list", "--reverse", "HEAD").split(separator: "\n").map(String.init)
        var tip = shas[shas.count - 1]
        if bigCommitFiles > 0 {
            for i in 0..<bigCommitFiles { try r.write("big/group\(i % 50)/File\(i).swift", "let v\(i) = \(i)\n") }
            try await r.commitAll("vendor import")
            tip = try await r.g("rev-parse", "HEAD").trimmingCharacters(in: .whitespacesAndNewlines)
        }
        var log = ""
        var previous = String(repeating: "0", count: 40)
        let start = 1_700_000_000
        for i in 0..<entries {
            let sha = i == entries - 1 ? tip : shas[i % shas.count]
            log += "\(previous) \(sha) Tester <tester@example.com> \(start + i * 60) +0000\tcommit: entry \(i)\n"
            previous = sha
        }
        try log.write(to: r.dir.appendingPathComponent(".git/logs/HEAD"), atomically: true, encoding: .utf8)
        return r
    }
}

/// Main-thread cost of the Reflog screen. Set `TEST_RUNNER_GRAPH_UI_PERF=1` to run.
@MainActor
final class ReflogPerfTests: XCTestCase {
    private func ms(_ since: CFAbsoluteTime) -> Double { (CFAbsoluteTimeGetCurrent() - since) * 1000 }

    private func requirePerfRun() throws {
        guard ProcessInfo.processInfo.environment["GRAPH_UI_PERF"] != nil else {
            throw XCTSkip("Set TEST_RUNNER_GRAPH_UI_PERF=1 to run the UI performance probes")
        }
    }

    private func host<V: View>(_ view: V, size: CGSize = CGSize(width: 1400, height: 900)) -> (NSWindow, NSHostingView<V>) {
        let hv = NSHostingView(rootView: view)
        let w = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.titled, .resizable], backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false
        w.animationBehavior = .none
        w.contentView = hv
        w.orderBack(nil)
        return (w, hv)
    }

    private func settle(_ hv: NSView, passes: Int = 3) async {
        for _ in 0..<passes {
            RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.002))
            await Task.yield()
            hv.layoutSubtreeIfNeeded()
            hv.displayIfNeeded()
        }
    }

    private func descendants<T: NSView>(_ type: T.Type, in view: NSView) -> [T] {
        var out: [T] = []
        if let v = view as? T { out.append(v) }
        for sub in view.subviews { out += descendants(type, in: sub) }
        return out
    }

    private func footprintMB() -> Double {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        return result == KERN_SUCCESS ? Double(info.phys_footprint) / 1_048_576 : 0
    }

    private func frameStat(_ a: [Double]) -> String {
        let s = a.sorted()
        return String(format: "median %.2f p95 %.2f max %.1f  >8.3ms %d of %d", s[s.count / 2],
                      s[Int(Double(s.count) * 0.95)], s.last ?? 0, a.filter { $0 > 8.3 }.count, a.count)
    }

    private func smoothScroll(_ sv: NSScrollView, in hv: NSView, step: CGFloat, frames: Int) -> [Double] {
        var times: [Double] = []
        let clip = sv.contentView
        clip.scroll(to: .zero)
        var y: CGFloat = 0
        var direction: CGFloat = 1
        for _ in 0..<frames {
            let maxY = max(0, (sv.documentView?.frame.height ?? 0) - clip.bounds.height)
            if y + step * direction > maxY || y + step * direction < 0 { direction = -direction }
            y += step * direction
            let t = CFAbsoluteTimeGetCurrent()
            clip.scroll(to: NSPoint(x: 0, y: y))
            sv.reflectScrolledClipView(clip)
            RunLoop.main.run(mode: .default, before: Date())
            hv.window?.layoutIfNeeded()
            hv.window?.displayIfNeeded()
            CATransaction.flush()
            times.append(ms(t))
        }
        return times
    }

    /// Scroll views of the screen, leading pane first.
    private func scrollViews(_ hv: NSView) -> [NSScrollView] {
        descendants(NSScrollView.self, in: hv)
            .filter { ($0.documentView?.frame.height ?? 0) > 0 && $0.frame.height > 300 }
            .sorted { $0.convert($0.bounds, to: nil).minX < $1.convert($1.bounds, to: nil).minX }
    }

    /// Waits until `done`, returning the total time and the longest single main-thread pass.
    private func waitUntil(_ hv: NSView, timeout: TimeInterval = 60, _ done: () -> Bool) async -> (total: Double, worst: Double, ok: Bool) {
        let start = CFAbsoluteTimeGetCurrent()
        var worst = 0.0
        while !done() {
            if CFAbsoluteTimeGetCurrent() - start > timeout { return (ms(start), worst, false) }
            let t = CFAbsoluteTimeGetCurrent()
            await settle(hv, passes: 1)
            worst = max(worst, ms(t))
            try? await Task.sleep(nanoseconds: 2_000_000)
        }
        return (ms(start), worst, true)
    }

    /// Selects the entry `row` rows below the top of the leading pane.
    private func selectEntry(_ row: Int, hv: NSView, window: NSWindow) async {
        let leading = scrollViews(hv)[0]
        if let table = leading.documentView as? NSTableView {
            table.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
            return
        }
        // SwiftUI rows: click. A row is about 45 pt tall.
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        await settle(hv, passes: 2)
        let inWindow = leading.convert(leading.bounds, to: nil)
        let point = NSPoint(x: inWindow.midX, y: inWindow.maxY - 30 - CGFloat(row) * 45)
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            let event = NSEvent.mouseEvent(with: type, location: point, modifierFlags: [],
                                           timestamp: ProcessInfo.processInfo.systemUptime,
                                           windowNumber: window.windowNumber, context: nil, eventNumber: 0,
                                           clickCount: 1, pressure: 1)!
            NSApp.sendEvent(event)
            await settle(hv, passes: 1)
        }
    }

    private func run(label: String, entries: Int, bigCommitFiles: Int) async throws {
        try requirePerfRun()
        let r = try await ReflogFixture.make(entries: entries, bigCommitFiles: bigCommitFiles)
        let store = RepositoryStore(repo: r.repo)
        await store.reload()
        store.sidebarSelection = .reflog

        let before = footprintMB()
        var t = CFAbsoluteTimeGetCurrent()
        let (w, hv) = host(ReflogView(store: store))
        defer { w.close() }
        w.appearance = NSAppearance(named: .darkAqua)
        let list = await waitUntil(hv) { (self.scrollViews(hv).first?.documentView?.frame.height ?? 0) > 5_000 }
        XCTAssertTrue(list.ok, "entry list never appeared")
        print(String(format: "PERF reflog[%@] mount entry list %.0fms (worst pass %.0fms)", label, ms(t), list.worst))
        if bigCommitFiles > 0 {
            let detail = await waitUntil(hv) {
                let all = self.scrollViews(hv)
                return all.count > 1 && (all.last?.documentView?.frame.height ?? 0) > CGFloat(bigCommitFiles) * 15
            }
            XCTAssertTrue(detail.ok, "file list never appeared")
            print(String(format: "PERF reflog[%@] mount with %d files %.0fms (worst pass %.0fms)", label, bigCommitFiles, ms(t), detail.worst))
        }
        await settle(hv, passes: 10)
        print(String(format: "PERF reflog[%@] footprint after mount +%.0fMB", label, footprintMB() - before))
        snapshot(hv, "reflog-\(label)")

        let panes = scrollViews(hv)
        for step: CGFloat in [8, 30, 90] {
            print("PERF reflog[\(label)] entries smooth\(Int(step))pt \(frameStat(smoothScroll(panes[0], in: hv, step: step, frames: 300)))")
        }
        panes[0].contentView.scroll(to: .zero)
        panes[0].reflectScrolledClipView(panes[0].contentView)
        if bigCommitFiles > 0 {
            for step: CGFloat in [30, 90] {
                print("PERF reflog[\(label)] files smooth\(Int(step))pt \(frameStat(smoothScroll(panes[panes.count - 1], in: hv, step: step, frames: 300)))")
            }
        }
        print(String(format: "PERF reflog[%@] footprint after scrolling +%.0fMB", label, footprintMB() - before))
        await settle(hv, passes: 10)

        // Select another entry (one changed file), then come back to the newest one.
        let trailingHeight = { self.scrollViews(hv).last?.documentView?.frame.height ?? 0 }
        var away: [Double] = [], back: [Double] = []
        for _ in 0..<5 {
            t = CFAbsoluteTimeGetCurrent()
            await selectEntry(3, hv: hv, window: w)
            if bigCommitFiles > 0 {
                let result = await waitUntil(hv, timeout: 10) { trailingHeight() < 5_000 }
                XCTAssertTrue(result.ok, "selecting did not take effect")
            }
            await settle(hv, passes: 2)
            away.append(ms(t))
            t = CFAbsoluteTimeGetCurrent()
            await selectEntry(0, hv: hv, window: w)
            if bigCommitFiles > 0 {
                _ = await waitUntil(hv, timeout: 30) { trailingHeight() > CGFloat(bigCommitFiles) * 15 }
            }
            await settle(hv, passes: 2)
            back.append(ms(t))
        }
        print(String(format: "PERF reflog[%@] select small commit median %.1fms, back to newest median %.1fms",
                     label, away.sorted()[2], back.sorted()[2]))

        if let field = descendants(NSTextField.self, in: hv).first(where: { $0.isEditable }) {
            w.makeFirstResponder(field)
            var keys: [Double] = []
            for ch in "entry 1" {
                t = CFAbsoluteTimeGetCurrent()
                (w.firstResponder as? NSTextView)?.insertText(String(ch), replacementRange: NSRange(location: NSNotFound, length: 0))
                await settle(hv, passes: 2)
                keys.append(ms(t))
            }
            print(String(format: "PERF reflog[%@] search keystroke median %.1fms max %.1fms", label,
                         keys.sorted()[keys.count / 2], keys.max() ?? 0))
        }
    }

    private func snapshot(_ hv: NSView, _ name: String) {
        guard let dir = ProcessInfo.processInfo.environment["GRAPH_UI_SNAPSHOT"],
              let rep = hv.bitmapImageRepForCachingDisplay(in: hv.bounds) else { return }
        hv.cacheDisplay(in: hv.bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: "\(dir)/\(name).png"))
    }

    func testLongReflog() async throws { try await run(label: "long", entries: 4000, bigCommitFiles: 0) }
    func testHugeCommit() async throws { try await run(label: "huge-commit", entries: 400, bigCommitFiles: 5000) }
}
