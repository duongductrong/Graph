import XCTest
@testable import Graph

/// Drives the real resolver model against a big synthetic conflict repo (path in GRAPH_CONFLICT_REPO).
@MainActor
final class LargeConflictScenarioTests: XCTestCase {
    func testLargeConflictWorkflow() async throws {
        guard let src = ProcessInfo.processInfo.environment["GRAPH_CONFLICT_REPO"] ?? UserDefaults.standard.string(forKey: "GRAPH_CONFLICT_REPO") else {
            throw XCTSkip("GRAPH_CONFLICT_REPO not set")
        }
        let work = FileManager.default.temporaryDirectory.appendingPathComponent("graph-large-\(UUID().uuidString)")
        try FileManager.default.copyItem(atPath: src, toPath: work.path)
        defer { try? FileManager.default.removeItem(at: work) }
        let repo = GitRepository(url: work)
        let store = RepositoryStore(repo: repo)
        func t0() -> Date { Date() }
        func ms(_ d: Date) -> Int { Int(Date().timeIntervalSince(d) * 1000) }

        var s = t0()
        await store.refreshStatus()
        print("SCN refreshStatus \(ms(s))ms conflicted=\(store.status.conflicted.count) op=\(String(describing: store.status.operation))")

        let model = MergeResolverModel(store: store)
        s = t0()
        model.sync()
        while model.sessions.count + model.loadErrors.count < model.conflictPaths.count {
            try await Task.sleep(nanoseconds: 20_000_000)
            if ms(s) > 120_000 { break }
        }
        print("SCN loadAll \(ms(s))ms sessions=\(model.sessions.count) errors=\(model.loadErrors)")
        var totalHunks = 0
        for (p, sess) in model.sessions.sorted(by: { $0.key < $1.key }) {
            totalHunks += sess.hunks.count
            print("SCN  \(p): hunks=\(sess.hunks.count) fileLevel=\(sess.fileLevel?.title ?? "-") crlf=\(sess.parsed.usesCRLF) trailingNL=\(sess.parsed.trailingNewline)")
        }
        print("SCN totalHunks=\(totalHunks) totalUnresolved=\(model.totalUnresolved)")

        // Layout cost for the 199-hunk file.
        model.select("src/big.txt")
        s = t0()
        model.relayout(resetCurrent: true)
        print("SCN big layout rows=\(model.layout.rows.count) \(ms(s))ms")
        s = t0()
        for h in model.session?.hunks ?? [] { model.resolve(h.id, as: .oursThenTheirs) }
        print("SCN resolve 199 hunks one-by-one \(ms(s))ms unresolved=\(model.session?.unresolvedCount ?? -1)")

        // Resolve everything.
        s = t0()
        for p in model.conflictPaths {
            model.select(p)
            guard let sess = model.session else { continue }
            if sess.fileLevel != nil { model.resolve(0, as: sess.fileLevel!.oursMissing ? .theirs : .ours) }
            else { for h in sess.hunks where sess.resolution(h.id) == .unresolved { model.resolve(h.id, as: .theirs) } }
            await model.markResolved()
        }
        print("SCN markResolved all \(ms(s))ms remaining=\(store.status.conflicted.map(\.path))")
        await store.refreshStatus()
        XCTAssertTrue(store.status.conflicted.isEmpty, "still conflicted: \(store.status.conflicted.map(\.path))")

        let big = try String(contentsOf: work.appendingPathComponent("src/big.txt"), encoding: .utf8)
        XCTAssertFalse(big.contains("<<<<<<<"))
        XCTAssertTrue(big.contains("FEATURE big 50") && big.contains("MAIN big 50"), "oursThenTheirs lost a side")
        let crlf = try Data(contentsOf: work.appendingPathComponent("src/crlf.txt"))
        let lone = String(decoding: crlf, as: UTF8.self).split(separator: "\n", omittingEmptySubsequences: false).dropLast().filter { !$0.hasSuffix("\r") }.count
        print("SCN crlf lines without CR: \(lone)")
        let nonl = try String(contentsOf: work.appendingPathComponent("src/nonl.txt"), encoding: .utf8)
        print("SCN nonl endsWithNewline=\(nonl.hasSuffix("\n"))")

        s = t0()
        await store.advanceOperation(.continue)
        await store.refreshStatus()
        print("SCN continue \(ms(s))ms op=\(String(describing: store.status.operation)) toast=\(String(describing: store.toast?.message))")
        let head = try await repo.raw(["log", "-1", "--format=%P"])
        print("SCN HEAD parents: \(head.split(separator: " ").count)")
        XCTAssertNil(store.status.operation)
    }
}
