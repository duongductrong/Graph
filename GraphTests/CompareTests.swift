import XCTest
@testable import Graph

final class CompareTests: XCTestCase {
    func testCompareTwoDotAndThreeDotBetweenDivergentBranches() async throws {
        let t = try await TempRepo(initialFiles: ["base.txt": "base\n", "rename.txt": "keep content\n"])
        try await t.repo.createBranch("feature", checkout: true)
        try t.write("feature.txt", "hello from feature\n")
        try await t.g("mv", "rename.txt", "renamed.txt")
        try await t.commitAll("feature changes")

        try await t.repo.checkout("main")
        try t.write("main_only.txt", "main edit\n")
        try await t.commitAll("main changes")

        // Two-dot (`main..feature`) includes differences on BOTH sides (deletes main_only.txt, adds feature.txt, renames rename.txt).
        let direct = try await t.repo.compareFiles(from: "main", to: "feature", mode: .twoDot)
        let directPaths = Set(direct.map(\.path))
        XCTAssertTrue(directPaths.contains("feature.txt"))
        XCTAssertTrue(directPaths.contains("main_only.txt"))
        let renamedDirect = direct.first { $0.path == "renamed.txt" }
        XCTAssertEqual(renamedDirect?.status, .renamed)
        XCTAssertEqual(renamedDirect?.oldPath, "rename.txt")

        // Three-dot (`main...feature`) only shows changes introduced on `feature` since merge-base (excludes main_only.txt).
        let prDiff = try await t.repo.compareFiles(from: "main", to: "feature", mode: .threeDot)
        let prPaths = Set(prDiff.map(\.path))
        XCTAssertTrue(prPaths.contains("feature.txt"))
        XCTAssertTrue(prPaths.contains("renamed.txt"))
        XCTAssertFalse(prPaths.contains("main_only.txt"))

        let mb = try await t.repo.mergeBase("main", "feature")
        XCTAssertNotNil(mb)

        let commits = try await t.repo.commitsBetween(from: "main", to: "feature")
        XCTAssertEqual(commits.map(\.subject), ["feature changes"])
    }

    func testCompareCommitWithWorkingCopy() async throws {
        let t = try await TempRepo(initialFiles: ["a.txt": "v1\n"])
        let rawHead = try await t.repo.headSHA()
        let head = try XCTUnwrap(rawHead)
        try t.write("a.txt", "v2\n")

        let files = try await t.repo.compareFiles(from: head, to: "", mode: .twoDot)
        XCTAssertEqual(files.map(\.path), ["a.txt"])
        XCTAssertEqual(files.first?.additions, 1)
        XCTAssertEqual(files.first?.deletions, 1)
    }

    func testCompareFileTreeCompressesSingleChildFolders() {
        let files = [
            CommitFile(path: "Sources/App/Main.swift", oldPath: nil, status: .modified, additions: 3, deletions: 1),
            CommitFile(path: "README.md", oldPath: nil, status: .added, additions: 10, deletions: 0),
        ]
        let treeRows = CompareFileRow.build(from: files, tree: true)
        XCTAssertEqual(treeRows.count, 3)
        if case .folder(let name, _, let depth) = treeRows[0] {
            XCTAssertEqual(name, "Sources / App")
            XCTAssertEqual(depth, 0)
        } else {
            XCTFail("Expected compressed folder row first")
        }
    }
}
