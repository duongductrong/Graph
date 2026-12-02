import XCTest
import SwiftUI
@testable import Graph

@MainActor
final class InlineHunkActionTests: XCTestCase {
    private func hunk(_ id: Int, base: Bool = true) -> ConflictHunk {
        ConflictHunk(id: id, ours: ["ours \(id)a", "ours \(id)b"], base: base ? ["base \(id)"] : nil,
                     theirs: ["theirs \(id)"], oursLabel: "main", baseLabel: base ? "base" : nil, theirsLabel: "feature")
    }

    private func makeModel(fileLevel: FileLevelConflict? = nil, hunks: Int = 3) -> MergeResolverModel {
        let store = RepositoryStore(repo: GitRepository(url: FileManager.default.temporaryDirectory))
        let model = MergeResolverModel(store: store)
        var segs: [MergeSegment] = [.common(["head 1", "head 2"])]
        for i in 0..<hunks { segs.append(.conflict(hunk(i, base: fileLevel == nil))); segs.append(.common(["mid \(i)"])) }
        let parsed = ParsedConflictFile(segments: segs)
        var s = MergeFileSession(path: "src/x.txt", original: parsed, parsed: parsed)
        s.fileLevel = fileLevel
        model.sessions["src/x.txt"] = s
        model.selectedPath = "src/x.txt"
        model.relayout(resetCurrent: true)
        return model
    }

    func testInlineResolveTargetsExplicitHunkOnly() {
        let m = makeModel()
        m.setCurrent(2)
        m.resolve(1, as: .theirs)
        XCTAssertEqual(m.session?.resolution(1), .theirs)
        XCTAssertEqual(m.session?.resolution(0), .unresolved)
        XCTAssertEqual(m.session?.resolution(2), .unresolved)
        XCTAssertEqual(m.currentHunk, 2, "inline resolve must not jump the cursor")
        m.resolve(1, as: .unresolved)
        XCTAssertEqual(m.session?.unresolvedCount, 3)
    }

    func testComposedResultFollowsInlineChoices() {
        let m = makeModel(hunks: 2)
        m.resolve(0, as: .ours)
        m.resolve(1, as: .theirsThenOurs)
        XCTAssertEqual(m.session?.composedText,
                       "head 1\nhead 2\nours 0a\nours 0b\nmid 0\ntheirs 1\nours 1a\nours 1b\nmid 1\n")
        XCTAssertTrue(m.canMarkResolved)
    }

    func testBaseNoOpWhenUnavailable() {
        let m = makeModel(fileLevel: FileLevelConflict(oursMissing: false, theirsMissing: true, binary: false), hunks: 1)
        XCTAssertFalse(m.canTakeBase(0))
        m.resolve(0, as: .base)
        XCTAssertEqual(m.session?.resolution(0), .unresolved)
    }

    /// Renders hunk rows to PNGs in $GRAPH_SNAPSHOT_DIR for a visual check (glass/popover chrome may not render offscreen).
    func testRenderSnapshots() throws {
        guard let dir = ProcessInfo.processInfo.environment["GRAPH_SNAPSHOT_DIR"] else { throw XCTSkip("GRAPH_SNAPSHOT_DIR not set") }
        try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        for (name, scheme) in [("light", ColorScheme.light), ("dark", .dark)] {
            let m = makeModel()
            m.resolve(0, as: .ours)
            m.resolve(2, as: .oursThenTheirs)
            m.setCurrent(1)
            let colW: CGFloat = 260, conn = MergeMetrics.connector
            let view = VStack(spacing: 0) {
                ForEach(m.layout.rows) { r in
                    MergeRowView(model: m, row: r, colW: colW, conn: conn,
                                 isCurrent: r.hunk == m.currentHunk,
                                 resolved: r.hunk.map { m.session?.resolution($0) != .unresolved } ?? false)
                }
            }
            .frame(width: colW * 3 + conn * 2)
            .background(Color(nsColor: scheme == .dark ? .black : .white))
            .environment(\.colorScheme, scheme)
            let r = ImageRenderer(content: view)
            r.scale = 2
            guard let img = r.nsImage, let tiff = img.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff),
                  let png = rep.representation(using: .png, properties: [:]) else { return XCTFail("render failed") }
            try png.write(to: URL(fileURLWithPath: dir).appendingPathComponent("hunks-\(name).png"))
        }
    }
}

@MainActor
final class BulkResolveTests: XCTestCase {
    private func model(files: [String: Int]) -> MergeResolverModel {
        let store = RepositoryStore(repo: GitRepository(url: FileManager.default.temporaryDirectory))
        let m = MergeResolverModel(store: store)
        for (path, n) in files {
            var segs: [MergeSegment] = []
            for i in 0..<n {
                segs.append(.conflict(ConflictHunk(id: i, ours: ["o\(i)"], base: ["b\(i)"], theirs: ["t\(i)"],
                                                   oursLabel: "main", baseLabel: "base", theirsLabel: "feature")))
                segs.append(.common(["c"]))
            }
            let parsed = ParsedConflictFile(segments: segs)
            m.sessions[path] = MergeFileSession(path: path, original: parsed, parsed: parsed)
        }
        m.selectedPath = files.keys.sorted().first
        m.relayout(resetCurrent: true)
        return m
    }

    func testResolveRemainingKeepsExistingChoices() {
        let m = model(files: ["a.txt": 3])
        m.resolve(1, as: .theirs)
        m.resolveRemaining(as: .ours)
        XCTAssertEqual(m.session?.resolution(0), .ours)
        XCTAssertEqual(m.session?.resolution(1), .theirs, "already-resolved hunk must be kept")
        XCTAssertEqual(m.session?.resolution(2), .ours)
        XCTAssertTrue(m.canMarkResolved)
    }

    func testResolveRemainingInAllFilesTouchesEveryLoadedFile() {
        let m = model(files: ["a.txt": 2, "b.txt": 3])
        m.resolveRemainingInAllFiles(as: .theirs)
        XCTAssertEqual(m.sessions["a.txt"]?.unresolvedCount, 0)
        XCTAssertEqual(m.sessions["b.txt"]?.unresolvedCount, 0)
        XCTAssertEqual(m.readyFileCount, 2)
    }

    func testFileLevelRejectsMergedChoices() {
        let m = model(files: ["a.txt": 1])
        var s = m.sessions["a.txt"]!
        s.fileLevel = FileLevelConflict(oursMissing: true, theirsMissing: false, binary: false)
        m.sessions["a.txt"] = s
        m.resolveRemaining(as: .oursThenTheirs)
        XCTAssertEqual(m.session?.unresolvedCount, 1)
        m.resolveRemaining(as: .theirs)
        XCTAssertEqual(m.session?.unresolvedCount, 0)
    }
}

@MainActor
final class AutoAdvanceTests: XCTestCase {
    func testMarkResolvedJumpsToNextUnresolvedFile() async throws {
        let t = try await TempRepo(initialFiles: ["a.txt": "1\n", "b.txt": "1\n", "c.txt": "1\n"])
        try await t.g("checkout", "-q", "-b", "topic")
        for f in ["a.txt", "b.txt", "c.txt"] { try t.write(f, "topic\n") }
        try await t.commitAll("topic")
        try await t.g("checkout", "-q", "main")
        for f in ["a.txt", "b.txt", "c.txt"] { try t.write(f, "main\n") }
        try await t.commitAll("main")
        let store = RepositoryStore(repo: t.repo)
        await store.perform("Merging…") { try await $0.merge("topic") }
        await store.refreshStatus()
        let m = MergeResolverModel(store: store)
        m.sync()
        while m.sessions.count < 3 { try await Task.sleep(nanoseconds: 20_000_000) }

        m.select("b.txt")
        m.resolve(0, as: .ours)
        await m.markResolved()
        XCTAssertEqual(m.selectedPath, "c.txt", "after b, go to the next unresolved file, not back to a")

        m.resolve(0, as: .theirs)
        await m.markResolved()
        XCTAssertEqual(m.selectedPath, "a.txt", "wraps around to the remaining file")

        m.resolve(0, as: .ours)
        await m.markResolved()
        XCTAssertNil(m.selectedPath)
        XCTAssertTrue(store.status.conflicted.isEmpty)
    }

    func testMarkAllReadyResolvedStagesInOneGo() async throws {
        let t = try await TempRepo(initialFiles: ["a.txt": "1\n", "b.txt": "1\n", "c.txt": "1\n"])
        try await t.g("checkout", "-q", "-b", "topic")
        for f in ["a.txt", "b.txt", "c.txt"] { try t.write(f, "topic\n") }
        try await t.commitAll("topic")
        try await t.g("checkout", "-q", "main")
        for f in ["a.txt", "b.txt", "c.txt"] { try t.write(f, "main\n") }
        try await t.commitAll("main")
        let store = RepositoryStore(repo: t.repo)
        await store.perform("Merging…") { try await $0.merge("topic") }
        await store.refreshStatus()
        let m = MergeResolverModel(store: store)
        m.sync()
        while m.sessions.count < 3 { try await Task.sleep(nanoseconds: 20_000_000) }
        m.resolveRemainingInAllFiles(as: .theirs)
        await m.markAllReadyResolved()
        XCTAssertTrue(store.status.conflicted.isEmpty)
        XCTAssertEqual(try t.read("a.txt"), "topic\n")
        XCTAssertEqual(try t.read("c.txt"), "topic\n")
    }
}
