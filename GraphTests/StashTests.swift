import XCTest
@testable import Graph

final class StashTests: XCTestCase {
    func testStashOptionsArguments() {
        let basic = GitRepository.StashOptions(message: "  WIP auth  ", includeUntracked: true)
        XCTAssertEqual(basic.arguments, ["stash", "push", "-u", "-m", "WIP auth"])

        let keep = GitRepository.StashOptions(message: "wip", includeUntracked: false, keepIndex: true)
        XCTAssertEqual(keep.arguments, ["stash", "push", "--keep-index", "-m", "wip"])

        // `--staged` is mutually exclusive with `-u` and `--keep-index`.
        let staged = GitRepository.StashOptions(message: "idx", includeUntracked: true, keepIndex: true, stagedOnly: true)
        XCTAssertEqual(staged.arguments, ["stash", "push", "--staged", "-m", "idx"])

        let scoped = GitRepository.StashOptions(message: "", includeUntracked: true, paths: ["a.txt", "b.txt", "a.txt", ""])
        XCTAssertEqual(scoped.arguments, ["stash", "push", "-u", "--", "a.txt", "b.txt"])
    }

    func testStashKeepIndexPreservesStagedChanges() async throws {
        let t = try await TempRepo(initialFiles: ["a.txt": "one\n", "b.txt": "two\n"])
        try t.write("a.txt", "one-staged\n")
        try await t.repo.stage(["a.txt"])
        try t.write("b.txt", "two-unstaged\n")

        try await t.repo.stashPush(GitRepository.StashOptions(
            message: "keep staged",
            includeUntracked: true,
            keepIndex: true
        ))

        let st = try await t.repo.status()
        XCTAssertEqual(st.staged.map(\.path), ["a.txt"])
        XCTAssertTrue(st.unstaged.isEmpty)
        let stashes = try await t.repo.stashes()
        XCTAssertEqual(stashes.count, 1)
        XCTAssertTrue(stashes[0].message.contains("keep staged"))
    }

    func testStashStagedOnlyLeavesUnstagedIntact() async throws {
        let t = try await TempRepo(initialFiles: ["a.txt": "one\n", "b.txt": "two\n"])
        try t.write("a.txt", "one-staged\n")
        try await t.repo.stage(["a.txt"])
        try t.write("b.txt", "two-unstaged\n")

        try await t.repo.stashPush(GitRepository.StashOptions(
            message: "only staged",
            stagedOnly: true
        ))

        let st = try await t.repo.status()
        XCTAssertTrue(st.staged.isEmpty)
        XCTAssertEqual(st.unstaged.map(\.path), ["b.txt"])
        XCTAssertEqual(try t.read("a.txt"), "one\n")
        XCTAssertEqual(try t.read("b.txt"), "two-unstaged\n")
    }

    func testStashSelectedPathsOnlyStashesChosenFiles() async throws {
        let t = try await TempRepo(initialFiles: ["a.txt": "one\n", "b.txt": "two\n"])
        try t.write("a.txt", "one-edited\n")
        try t.write("b.txt", "two-edited\n")
        try t.write("c.txt", "untracked\n")

        try await t.repo.stashPush(GitRepository.StashOptions(
            message: "partial",
            includeUntracked: true,
            paths: ["a.txt", "c.txt"]
        ))

        let st = try await t.repo.status()
        XCTAssertEqual(st.unstaged.map(\.path), ["b.txt"])
        XCTAssertEqual(try t.read("a.txt"), "one\n")
        XCTAssertFalse(FileManager.default.fileExists(atPath: t.dir.appendingPathComponent("c.txt").path))
        XCTAssertEqual(try t.read("b.txt"), "two-edited\n")
    }
}
