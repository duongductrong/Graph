import XCTest
@testable import Graph

final class LineStagingTests: XCTestCase {
    func testStageSingleAddedLineLeavesDebugLineUnstaged() async throws {
        let t = try await TempRepo(initialFiles: [
            "app.swift": "func run() {\n    let x = 1\n    return\n}\n"
        ])
        try t.write("app.swift", "func run() {\n    let x = 1\n    let y = 2\n    print(\"DEBUG\")\n    return\n}\n")

        let patch = try await t.repo.hunkDiff(path: "app.swift", staged: false)
        XCTAssertEqual(patch.hunks.count, 1)
        let hunk = patch.hunks[0]
        let yIndex = try XCTUnwrap(hunk.lines.firstIndex(of: "+    let y = 2"))

        try await t.repo.applyLines(.stage, path: "app.swift", hunk: hunk, selectedLines: IndexSet(integer: yIndex))

        let stagedText = try await t.repo.fileContents(path: "app.swift", revision: ":")
        XCTAssertEqual(stagedText, "func run() {\n    let x = 1\n    let y = 2\n    return\n}\n")

        // Working tree still has both lines.
        let worktreeText = try t.read("app.swift")
        XCTAssertTrue(worktreeText.contains("print(\"DEBUG\")"))
    }

    func testStageSingleDeletionFromModifiedBlock() async throws {
        let t = try await TempRepo(initialFiles: [
            "f.txt": "a\nb\nc\nd\n"
        ])
        try t.write("f.txt", "a\nB\nC\nd\n")

        let patch = try await t.repo.hunkDiff(path: "f.txt", staged: false)
        let hunk = patch.hunks[0]
        let delB = try XCTUnwrap(hunk.lines.firstIndex(of: "-b"))
        let addB = try XCTUnwrap(hunk.lines.firstIndex(of: "+B"))

        try await t.repo.applyLines(.stage, path: "f.txt", hunk: hunk, selectedLines: IndexSet([delB, addB]))

        let stagedText = try await t.repo.fileContents(path: "f.txt", revision: ":")
        XCTAssertEqual(stagedText, "a\nB\nc\nd\n")
    }

    func testUnstageSingleAddedLine() async throws {
        let t = try await TempRepo(initialFiles: [
            "f.txt": "one\ntwo\n"
        ])
        try t.write("f.txt", "one\nalpha\nbeta\ntwo\n")
        try await t.repo.stage(["f.txt"])

        let patch = try await t.repo.hunkDiff(path: "f.txt", staged: true)
        let hunk = patch.hunks[0]
        let betaIdx = try XCTUnwrap(hunk.lines.firstIndex(of: "+beta"))

        try await t.repo.applyLines(.unstage, path: "f.txt", hunk: hunk, selectedLines: IndexSet(integer: betaIdx))

        let stagedText = try await t.repo.fileContents(path: "f.txt", revision: ":")
        XCTAssertEqual(stagedText, "one\nalpha\ntwo\n")
    }

    func testDiscardSingleAddedLineKeepsOtherEdits() async throws {
        let t = try await TempRepo(initialFiles: [
            "f.txt": "one\ntwo\n"
        ])
        try t.write("f.txt", "one\nkeep\ndebug\ntwo\n")

        let patch = try await t.repo.hunkDiff(path: "f.txt", staged: false)
        let hunk = patch.hunks[0]
        let debugIdx = try XCTUnwrap(hunk.lines.firstIndex(of: "+debug"))

        try await t.repo.applyLines(.discard, path: "f.txt", hunk: hunk, selectedLines: IndexSet(integer: debugIdx))

        XCTAssertEqual(try t.read("f.txt"), "one\nkeep\ntwo\n")
    }

    func testDiscardSecondModifiedLineKeepsFirstModifiedLine() async throws {
        let t = try await TempRepo(initialFiles: ["f.txt": "a\nb\nc\nd\n"])
        try t.write("f.txt", "a\nB\nC\nd\n")

        let patch = try await t.repo.hunkDiff(path: "f.txt", staged: false)
        let hunk = patch.hunks[0]
        let delC = try XCTUnwrap(hunk.lines.firstIndex(of: "-c"))
        let addC = try XCTUnwrap(hunk.lines.firstIndex(of: "+C"))

        try await t.repo.applyLines(.discard, path: "f.txt", hunk: hunk, selectedLines: IndexSet([delC, addC]))

        XCTAssertEqual(try t.read("f.txt"), "a\nB\nc\nd\n")
    }

    func testLineLookupMapsOldAndNewNumbers() {
        let diff = """
        diff --git a/f.txt b/f.txt
        --- a/f.txt
        +++ b/f.txt
        @@ -2,3 +2,4 @@
         two
        -three
        +THREE
        +extra
         four
        """
        let patch = HunkPatch.split(diff)
        let lookup = HunkPatch.lineLookup(hunks: patch.hunks)
        XCTAssertEqual(lookup.byOldLine[3], HunkLineTarget(hunkIndex: 0, lineIndex: 1))
        XCTAssertEqual(lookup.byNewLine[3], HunkLineTarget(hunkIndex: 0, lineIndex: 2))
        XCTAssertEqual(lookup.byNewLine[4], HunkLineTarget(hunkIndex: 0, lineIndex: 3))
        XCTAssertNil(lookup.byOldLine[2])
    }

    func testStagePartialLineWithNoNewlineAtEOF() async throws {
        let t = try await TempRepo(initialFiles: ["eof.txt": "line1\nline2"])
        try t.write("eof.txt", "line1\nline2\nline3")

        let patch = try await t.repo.hunkDiff(path: "eof.txt", staged: false)
        let hunk = patch.hunks[0]
        let delIdx = try XCTUnwrap(hunk.lines.firstIndex(of: "-line2"))
        let add2Idx = try XCTUnwrap(hunk.lines.firstIndex(of: "+line2"))

        // Stage only the newline addition on line2, leaving line3 unstaged.
        try await t.repo.applyLines(.stage, path: "eof.txt", hunk: hunk, selectedLines: IndexSet([delIdx, add2Idx]))

        let stagedText = try await t.repo.fileContents(path: "eof.txt", revision: ":")
        XCTAssertEqual(stagedText, "line1\nline2\n")
    }
}
