import XCTest
@testable import Graph

final class DiffEngineTests: XCTestCase {

    // MARK: Parser

    func testParseMultiHunkWithNoNewline() {
        let text = """
        diff --git a/src/mod.rs b/src/mod.rs
        index 1111111..2222222 100644
        --- a/src/mod.rs
        +++ b/src/mod.rs
        @@ -1,3 +1,3 @@ fn main()
         a
        -b
        +B
         c
        @@ -10,2 +10,3 @@
         x
        --- not a header
        +++ also content
        +y
        \\ No newline at end of file

        """
        let files = DiffParser.parse(text)
        XCTAssertEqual(files.count, 1)
        let f = files[0]
        XCTAssertEqual(f.oldPath, "src/mod.rs")
        XCTAssertEqual(f.newPath, "src/mod.rs")
        XCTAssertEqual(f.hunks.count, 2)
        XCTAssertEqual(f.hunks[0].section, "fn main()")
        XCTAssertEqual(f.hunks[0].lines.map(\.kind), [.context, .deleted, .added, .context])
        XCTAssertEqual(f.hunks[0].lines[1].oldNumber, 2)
        XCTAssertEqual(f.hunks[0].lines[2].newNumber, 2)
        let h2 = f.hunks[1]
        XCTAssertEqual(h2.lines.map(\.kind), [.context, .deleted, .added, .added])
        XCTAssertEqual(h2.lines[1].text, "-- not a header")
        XCTAssertEqual(h2.lines[2].text, "++ also content")
        XCTAssertEqual(h2.lines[3].newNumber, 12)
        XCTAssertTrue(h2.lines[3].noNewlineAtEnd)
        XCTAssertEqual(f.additions, 3)
        XCTAssertEqual(f.deletions, 2)
    }

    func testParseNewDeletedBinaryRename() {
        let text = """
        diff --git a/new.txt b/new.txt
        new file mode 100644
        index 0000000..e69de29
        --- /dev/null
        +++ b/new.txt
        @@ -0,0 +1,2 @@
        +one
        +two
        diff --git a/old.txt b/old.txt
        deleted file mode 100644
        --- a/old.txt
        +++ /dev/null
        @@ -1 +0,0 @@
        -gone
        diff --git a/img.png b/img.png
        index 1..2 100644
        Binary files a/img.png and b/img.png differ
        diff --git a/a.swift b/b.swift
        similarity index 100%
        rename from a.swift
        rename to b.swift
        """
        let files = DiffParser.parse(text)
        XCTAssertEqual(files.count, 4)
        XCTAssertTrue(files[0].isNew); XCTAssertNil(files[0].oldPath); XCTAssertEqual(files[0].newPath, "new.txt")
        XCTAssertEqual(files[0].hunks[0].lines.compactMap(\.newNumber), [1, 2])
        XCTAssertTrue(files[1].isDeleted); XCTAssertNil(files[1].newPath)
        XCTAssertEqual(files[1].hunks[0].lines.first?.oldNumber, 1)
        XCTAssertTrue(files[2].isBinary); XCTAssertTrue(files[2].hunks.isEmpty)
        XCTAssertTrue(files[3].isRename)
        XCTAssertEqual(files[3].oldPath, "a.swift"); XCTAssertEqual(files[3].newPath, "b.swift")
    }

    func testEditScriptFromParsedDiff() {
        let text = "@@ -1,3 +1,3 @@\n a\n-b\n+c\n d\n"
        let f = DiffParser.parse(text)[0]
        let s = DiffParser.editScript(from: f)
        XCTAssertEqual(s.old, ["a", "b", "d"])
        XCTAssertEqual(s.new, ["a", "c", "d"])
        XCTAssertEqual(s.ops, [.equal(0, 0), .delete(1), .insert(1), .equal(2, 2)])
    }

    // MARK: Line diff

    private func apply(_ ops: [DiffOp], _ a: [String], _ b: [String]) -> ([String], [String]) {
        var ra: [String] = [], rb: [String] = []
        for op in ops {
            switch op {
            case .equal(let i, let j): XCTAssertEqual(a[i], b[j]); ra.append(a[i]); rb.append(b[j])
            case .delete(let i): ra.append(a[i])
            case .insert(let j): rb.append(b[j])
            }
        }
        return (ra, rb)
    }

    func testMyersMinimalAndReconstructs() {
        let a = "ABCABBA".map(String.init), b = "CBABAC".map(String.init)
        let ops = LineDiff.diff(a, b)
        let (ra, rb) = apply(ops, a, b)
        XCTAssertEqual(ra, a); XCTAssertEqual(rb, b)
        // Classic example: edit distance 5 → LCS length 4.
        XCTAssertEqual(ops.filter { if case .equal = $0 { return true }; return false }.count, 4)
    }

    func testMyersRandomized() {
        var rng = SystemRandomNumberGenerator()
        for _ in 0..<200 {
            let a = (0..<Int.random(in: 0...40, using: &rng)).map { _ in String(Int.random(in: 0...5, using: &rng)) }
            var b = a
            for _ in 0..<Int.random(in: 0...10, using: &rng) {
                if !b.isEmpty, Bool.random(using: &rng) { b.remove(at: Int.random(in: 0..<b.count, using: &rng)) }
                else { b.insert(String(Int.random(in: 0...5, using: &rng)), at: Int.random(in: 0...b.count, using: &rng)) }
            }
            let ops = LineDiff.diff(a, b)
            let (ra, rb) = apply(ops, a, b)
            XCTAssertEqual(ra, a); XCTAssertEqual(rb, b)
            XCTAssertEqual(ops.filter { if case .equal = $0 { return true }; return false }.count, lcs(a, b))
        }
    }

    private func lcs(_ a: [String], _ b: [String]) -> Int {
        guard !a.isEmpty, !b.isEmpty else { return 0 }
        var dp = Array(repeating: Array(repeating: 0, count: b.count + 1), count: a.count + 1)
        for i in 1...a.count { for j in 1...b.count {
            dp[i][j] = a[i - 1] == b[j - 1] ? dp[i - 1][j - 1] + 1 : max(dp[i - 1][j], dp[i][j - 1])
        } }
        return dp[a.count][b.count]
    }

    func testIgnoreWhitespace() {
        let ops = LineDiff.diffLines(["a  b", "c"], ["a b", "c"], ignoreWhitespace: true)
        XCTAssertEqual(ops, [.equal(0, 0), .equal(1, 1)])
    }

    func testLargeDiffPerformanceIsReasonable() {
        let a = (0..<20_000).map { "line \($0)" }
        var b = a
        for i in stride(from: 0, to: b.count, by: 50) { b[i] = "changed \(i)" }
        let ops = LineDiff.diff(a, b)
        let (ra, rb) = apply(ops, a, b)
        XCTAssertEqual(ra.count, a.count); XCTAssertEqual(rb.count, b.count)
    }

    // MARK: Alignment

    func testAlignmentBlocks() {
        let old = ["a", "b", "c", "d", "e"]
        let new = ["a", "B", "c", "x", "y", "e"]
        // b→B (modified), d→x,y (modified 1 + added 1)
        let doc = DiffDocument.build(old: old, new: new, ops: LineDiff.diff(old, new))
        XCTAssertEqual(doc.blocks.count, 2)
        XCTAssertEqual(doc.blocks[0].kind, .modified)
        XCTAssertEqual(doc.blocks[1].kind, .modified)
        XCTAssertEqual(doc.blocks[1].leftCount, 1); XCTAssertEqual(doc.blocks[1].rightCount, 2)
        let rows = doc.sideBySide.rows
        XCTAssertEqual(rows.count, 6)
        XCTAssertEqual(rows.map(\.kind), [.unchanged, .modified, .unchanged, .modified, .added, .unchanged])
        XCTAssertNil(rows[4].left)                 // filler
        XCTAssertEqual(rows[4].right?.number, 5)
        XCTAssertEqual(rows[4].indexInBlock, 1)
        XCTAssertEqual(doc.changes, 2); XCTAssertEqual(doc.additions, 1); XCTAssertEqual(doc.deletions, 0)
        // Unified: deletions then additions for each block.
        XCTAssertEqual(doc.unified.rows.map(\.kind), [.unchanged, .deleted, .added, .unchanged, .deleted, .added, .added, .unchanged])
        XCTAssertEqual(doc.blocks[1].unifiedRows, 4..<7)
    }

    func testPureAddAndDelete() {
        let doc = DiffDocument.build(old: ["a", "b"], new: ["a", "n", "b"], ops: LineDiff.diff(["a", "b"], ["a", "n", "b"]))
        XCTAssertEqual(doc.blocks.map(\.kind), [.added])
        XCTAssertEqual(doc.additions, 1)
        let del = DiffDocument.build(old: ["a", "b"], new: [], ops: LineDiff.diff(["a", "b"], []))
        XCTAssertEqual(del.blocks.map(\.kind), [.deleted])
        XCTAssertEqual(del.sideBySide.rows.map(\.kind), [.deleted, .deleted])
    }

    func testSplitLines() {
        XCTAssertEqual(DiffDocument.splitLines("a\r\nb\n"), ["a", "b"])
        XCTAssertEqual(DiffDocument.splitLines("a\n\nb"), ["a", "", "b"])
        XCTAssertEqual(DiffDocument.splitLines("\tx"), ["    x"])
        XCTAssertEqual(DiffDocument.splitLines(""), [])
    }

    // MARK: Collapse

    func testCollapseRegions() {
        let old = (1...30).map { "l\($0)" }
        var new = old
        new[14] = "changed"
        let doc = DiffDocument.build(old: old, new: new, ops: LineDiff.diff(old, new), context: 3, minimumCollapse: 4)
        // Rows 0..<14 unchanged (start of file: no leading context), change at 14, 15..<30 unchanged.
        XCTAssertEqual(doc.sideBySide.collapsible, [0..<11, 18..<30])
        let items = doc.sideBySide.displayItems(expanded: [])
        XCTAssertEqual(items.first, .collapsed(0))
        XCTAssertEqual(items.last, .collapsed(1))
        XCTAssertEqual(items.count, 1 + 7 + 1)
        let expanded = doc.sideBySide.displayItems(expanded: [0, 1])
        XCTAssertEqual(expanded.count, 30)
    }

    func testNoCollapseWhenIdentical() {
        let lines = (1...50).map { "l\($0)" }
        let doc = DiffDocument.build(old: lines, new: lines, ops: LineDiff.diff(lines, lines))
        XCTAssertTrue(doc.isIdentical)
        XCTAssertTrue(doc.sideBySide.collapsible.isEmpty)
    }

    func testShortUnchangedRunsStayVisible() {
        let old = ["a", "x", "b", "c", "d", "e", "y", "f"]
        let new = ["a", "X", "b", "c", "d", "e", "Y", "f"]
        let doc = DiffDocument.build(old: old, new: new, ops: LineDiff.diff(old, new), context: 3, minimumCollapse: 4)
        XCTAssertTrue(doc.sideBySide.collapsible.isEmpty)
    }

    // MARK: Word diff

    func testTokenize() {
        XCTAssertEqual(WordDiff.tokenize("let foo_1 = bar(x);"), ["let", " ", "foo_1", " ", "=", " ", "bar", "(", "x", ")", ";"])
    }

    func testWordDiffEmphasis() {
        let r = WordDiff.compare("let value = compute(a, b)", "let value = compute(a, c)")
        XCTAssertNotNil(r)
        XCTAssertEqual(r!.old.filter(\.emphasized).map(\.text), ["b"])
        XCTAssertEqual(r!.new.filter(\.emphasized).map(\.text), ["c"])
        XCTAssertEqual(r!.old.map(\.text).joined(), "let value = compute(a, b)")
        XCTAssertEqual(r!.new.map(\.text).joined(), "let value = compute(a, c)")
    }

    func testWordDiffUnrelatedLines() {
        XCTAssertNil(WordDiff.compare("completely different", "nothing alike here!!"))
    }

    // MARK: Loader (integration, temporary repo)

    private func sh(_ cmd: String, in dir: URL) throws {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/sh")
        p.arguments = ["-c", cmd]
        p.currentDirectoryURL = dir
        p.environment = ["GIT_AUTHOR_NAME": "T", "GIT_AUTHOR_EMAIL": "t@t", "GIT_COMMITTER_NAME": "T",
                         "GIT_COMMITTER_EMAIL": "t@t", "PATH": "/usr/bin:/bin:/opt/homebrew/bin"]
        try p.run(); p.waitUntilExit()
        XCTAssertEqual(p.terminationStatus, 0, cmd)
    }

    func testLoaderAgainstRepo() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("difftest-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        try sh("git init -q && printf 'a\\nb\\nc\\n' > f.txt && git add . && git commit -qm one", in: dir)
        try sh("printf 'a\\nB\\nc\\nd\\n' > f.txt && git commit -qam two", in: dir)
        try sh("git mv f.txt g.txt && git commit -qm rename && printf 'x\\0y' > bin.dat && echo z >> g.txt", in: dir)
        let repo = GitRepository(url: dir)
        let root = try await repo.raw(["rev-list", "--max-parents=0", "HEAD"]).trimmingCharacters(in: .whitespacesAndNewlines)

        // Root commit: A is empty.
        var (a, b) = await DiffLoader.sides(for: .commit(sha: root, path: "f.txt"), repo: repo)
        XCTAssertEqual(a.revision, .empty)
        guard case .document(let d1, let ia, _) = await DiffLoader.load(repo: repo, a: a, b: b, ignoreWhitespace: false) else { return XCTFail() }
        XCTAssertFalse(ia.exists)
        XCTAssertEqual(d1.blocks.map(\.kind), [.added])

        // Second commit vs parent.
        let second = try await repo.raw(["rev-parse", "HEAD~1"]).trimmingCharacters(in: .whitespacesAndNewlines)
        (a, b) = await DiffLoader.sides(for: .commit(sha: second, path: "f.txt"), repo: repo)
        guard case .document(let d2, _, _) = await DiffLoader.load(repo: repo, a: a, b: b, ignoreWhitespace: false) else { return XCTFail() }
        XCTAssertEqual(d2.changes, 1); XCTAssertEqual(d2.additions, 1)

        // Rename commit: A follows the old path.
        let head = try await repo.raw(["rev-parse", "HEAD"]).trimmingCharacters(in: .whitespacesAndNewlines)
        (a, b) = await DiffLoader.sides(for: .commit(sha: head, path: "g.txt"), repo: repo)
        XCTAssertEqual(a.path, "f.txt")
        guard case .document(let d3, _, _) = await DiffLoader.load(repo: repo, a: a, b: b, ignoreWhitespace: false) else { return XCTFail() }
        XCTAssertTrue(d3.isIdentical)

        // Working tree change.
        (a, b) = await DiffLoader.sides(for: .workingTree(path: "g.txt"), repo: repo)
        guard case .document(let d4, _, _) = await DiffLoader.load(repo: repo, a: a, b: b, ignoreWhitespace: false) else { return XCTFail() }
        XCTAssertEqual(d4.additions, 1)

        // Binary untracked file.
        (a, b) = await DiffLoader.sides(for: .workingTree(path: "bin.dat"), repo: repo)
        guard case .binary = await DiffLoader.load(repo: repo, a: a, b: b, ignoreWhitespace: false) else { return XCTFail("expected binary") }
    }

    func testAttachingSyntaxMatchesFullBuild() {
        let old = ["let alpha = 1", "let beta = compute(a, b)", "let removed = true", "return alpha"]
        let new = ["let alpha = 1", "let beta = compute(a, c)", "let added = false", "return alpha"]
        let ops = LineDiff.diff(old, new)
        let oldSyntax = TreeSitterHighlighter.shared.highlight(lines: old, language: .swift)
        let newSyntax = TreeSitterHighlighter.shared.highlight(lines: new, language: .swift)
        XCTAssertNotNil(oldSyntax)
        XCTAssertNotNil(newSyntax)

        let direct = DiffDocument.build(old: old, new: new, ops: ops, wordDiff: true, oldSyntax: oldSyntax, newSyntax: newSyntax)
        let attached = DiffDocument.build(old: old, new: new, ops: ops, wordDiff: true)
            .attachingSyntax(old: oldSyntax, new: newSyntax)

        XCTAssertEqual(attached.sideBySide.rows, direct.sideBySide.rows)
        XCTAssertEqual(attached.unified.rows, direct.unified.rows)
        XCTAssertEqual(attached.sideBySide.collapsible, direct.sideBySide.collapsible)
        XCTAssertEqual(attached.unified.collapsible, direct.unified.collapsible)
        XCTAssertEqual(attached.blocks, direct.blocks)
        XCTAssertEqual(attached.additions, direct.additions)
        XCTAssertEqual(attached.deletions, direct.deletions)
        XCTAssertEqual(attached.changes, direct.changes)
    }

    func testHunkPatchEditScriptMatchesLineDiff() throws {
        let old = (1...30).map { "line \($0)" }
        var new = old
        new[4] = "line 5 edited"
        new.insert("inserted after 12", at: 12)
        new.remove(at: 25)

        let patchText = """
        diff --git a/f.txt b/f.txt
        --- a/f.txt
        +++ b/f.txt
        @@ -2,7 +2,7 @@
         line 2
         line 3
         line 4
        -line 5
        +line 5 edited
         line 6
         line 7
         line 8
        @@ -10,6 +10,7 @@
         line 10
         line 11
         line 12
        +inserted after 12
         line 13
         line 14
         line 15
        @@ -22,7 +23,6 @@
         line 22
         line 23
         line 24
        -line 25
         line 26
         line 27
         line 28
        """
        let patch = HunkPatch.split(patchText)
        let fastOps = HunkPatch.editScript(from: patch, oldCount: old.count, newCount: new.count)
        XCTAssertNotNil(fastOps)
        XCTAssertEqual(fastOps, LineDiff.diffLines(old, new))
        // Mismatched line counts safely return nil so callers fall back to LineDiff.
        XCTAssertNil(HunkPatch.editScript(from: patch, oldCount: old.count + 5, newCount: new.count))
    }
}
