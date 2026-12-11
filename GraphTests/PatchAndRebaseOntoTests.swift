import XCTest
@testable import Graph

final class PatchFormatTests: XCTestCase {
    func testDetectsFormatPatchMailbox() {
        let text = """
        From 1234567890abcdef1234567890abcdef12345678 Mon Sep 17 00:00:00 2001
        From: A <a@example.com>
        Subject: [PATCH] Change

        ---
        diff --git a/a.txt b/a.txt
        """
        XCTAssertEqual(PatchFormat.detect(Data(text.utf8)), .mailbox)
    }

    func testDetectsPlainDiff() {
        let text = "diff --git a/a.txt b/a.txt\n--- a/a.txt\n+++ b/a.txt\n@@ -1 +1 @@\n-one\n+two\n"
        XCTAssertEqual(PatchFormat.detect(Data(text.utf8)), .diff)
    }

    func testRejectsText() {
        XCTAssertEqual(PatchFormat.detect(Data("hello world\n".utf8)), .unknown)
    }
}

final class PatchWorkflowTests: XCTestCase {
    func testFormatPatchRoundTripsThroughAm() async throws {
        let t = try await TempRepo()
        try await t.g("checkout", "-q", "-b", "feature")
        try t.write("a.txt", "one\ntwo\n")
        try await t.g("-c", "user.name=Author", "-c", "user.email=author@example.com",
                      "commit", "-q", "-am", "Add two\n\nBody line")
        let sha = try await t.g("rev-parse", "HEAD").trimmingCharacters(in: .whitespacesAndNewlines)

        let patch = try await t.repo.formatPatch(sha)
        XCTAssertEqual(PatchFormat.detect(patch), .mailbox)

        try await t.g("checkout", "-q", "main")
        let format = try await t.repo.applyPatch(patch)
        XCTAssertEqual(format, .mailbox)
        XCTAssertEqual(try t.read("a.txt"), "one\ntwo\n")
        let log = try await t.g("log", "-1", "--format=%an|%s|%b")
        XCTAssertEqual(log.trimmingCharacters(in: .whitespacesAndNewlines), "Author|Add two|Body line")
        let op = try await t.repo.currentOperation()
        XCTAssertNil(op)
    }

    func testPlainDiffIsStagedWithoutCommitting() async throws {
        let t = try await TempRepo()
        try t.write("a.txt", "one\nchanged\n")
        try await t.commitAll("Change")
        let sha = try await t.g("rev-parse", "HEAD").trimmingCharacters(in: .whitespacesAndNewlines)
        let diff = try await t.repo.diffPatch(sha)
        try await t.g("reset", "-q", "--hard", "HEAD~1")

        let format = try await t.repo.applyPatch(diff)
        XCTAssertEqual(format, .diff)
        XCTAssertEqual(try t.read("a.txt"), "one\nchanged\n")
        let staged = try await t.g("diff", "--cached", "--name-only")
        XCTAssertEqual(staged.trimmingCharacters(in: .whitespacesAndNewlines), "a.txt")
        let count = try await t.g("rev-list", "--count", "HEAD")
        XCTAssertEqual(count.trimmingCharacters(in: .whitespacesAndNewlines), "1")
    }

    func testRootCommitExports() async throws {
        let t = try await TempRepo()
        let sha = try await t.g("rev-parse", "HEAD").trimmingCharacters(in: .whitespacesAndNewlines)
        let diff = GitRepository.decodePatch(try await t.repo.diffPatch(sha))
        XCTAssertTrue(diff.contains("+one"))
        let patch = GitRepository.decodePatch(try await t.repo.formatPatch(sha))
        XCTAssertTrue(patch.contains("Subject: [PATCH] initial"))
    }

    func testMergeCommitIsRefused() async throws {
        let t = try await TempRepo()
        try await t.g("checkout", "-q", "-b", "side")
        try t.write("b.txt", "b\n")
        try await t.commitAll("side")
        try await t.g("checkout", "-q", "main")
        try t.write("c.txt", "c\n")
        try await t.commitAll("main change")
        try await t.g("merge", "-q", "--no-ff", "--no-edit", "side")
        let merge = try await t.g("rev-parse", "HEAD").trimmingCharacters(in: .whitespacesAndNewlines)
        do {
            _ = try await t.repo.formatPatch(merge)
            XCTFail("expected a merge to be refused")
        } catch {}
    }

    func testConflictingAmPausesAsAmAndAborts() async throws {
        let t = try await TempRepo()
        try await t.g("checkout", "-q", "-b", "feature")
        try t.write("a.txt", "feature\n")
        try await t.commitAll("Feature edit")
        let sha = try await t.g("rev-parse", "HEAD").trimmingCharacters(in: .whitespacesAndNewlines)
        let patch = try await t.repo.formatPatch(sha)

        try await t.g("checkout", "-q", "main")
        try t.write("a.txt", "main\n")
        try await t.commitAll("Main edit")
        let before = try await t.g("rev-parse", "HEAD")

        do {
            try await t.repo.applyPatch(patch)
            XCTFail("expected the patch to conflict")
        } catch {}
        let paused = try await t.repo.currentOperation()
        XCTAssertEqual(paused, .am)
        let fastPaused = try await t.repo.currentOperation(knownGitDir: t.dir.appendingPathComponent(".git"))
        XCTAssertEqual(fastPaused, .am)

        // A second apply is refused while the first is paused.
        do {
            try await t.repo.applyPatch(patch)
            XCTFail("expected a second am to be refused")
        } catch {}

        try await t.repo.abortOperation(.am)
        let cleared = try await t.repo.currentOperation()
        XCTAssertNil(cleared)
        let after = try await t.g("rev-parse", "HEAD")
        XCTAssertEqual(before, after)
    }

    func testExportSeriesWritesOneFilePerCommit() async throws {
        let t = try await TempRepo()
        let base = try await t.g("rev-parse", "HEAD").trimmingCharacters(in: .whitespacesAndNewlines)
        try t.write("a.txt", "two\n"); try await t.commitAll("Two")
        try t.write("a.txt", "three\n"); try await t.commitAll("Three")
        let out = t.root.appendingPathComponent("patches")
        let files = try await t.repo.formatPatches(["\(base)..HEAD"], to: out)
        XCTAssertEqual(files.count, 2)
        try await t.g("reset", "-q", "--hard", base)
        let format = try await t.repo.applyPatchFiles(files)
        XCTAssertEqual(format, .mailbox)
        XCTAssertEqual(try t.read("a.txt"), "three\n")
    }
}

final class RebaseOntoTests: XCTestCase {
    /// main ─ A ─ B (topic-base) ─ C ─ D (feature)  →  feature = main + C' + D'
    func testOntoMovesOnlyCommitsAfterUpstream() async throws {
        let t = try await TempRepo()
        try await t.g("checkout", "-q", "-b", "topic-base")
        try t.write("base.txt", "base\n"); try await t.commitAll("B")
        try await t.g("checkout", "-q", "-b", "feature")
        try t.write("c.txt", "c\n"); try await t.commitAll("C")
        try t.write("d.txt", "d\n"); try await t.commitAll("D")

        try await t.repo.rebase(onto: "main", upstream: "topic-base")

        let subjects = try await t.g("log", "--format=%s", "main..HEAD")
        XCTAssertEqual(subjects.split(separator: "\n"), ["D", "C"])
        XCTAssertFalse(FileManager.default.fileExists(atPath: t.dir.appendingPathComponent("base.txt").path))
        let parent = try await t.g("rev-parse", "HEAD~2")
        let main = try await t.g("rev-parse", "main")
        XCTAssertEqual(parent, main)
        let branch = try await t.repo.currentBranch()
        XCTAssertEqual(branch, "feature")
    }

    func testMergeBaseHelper() async throws {
        let t = try await TempRepo()
        let root = try await t.g("rev-parse", "HEAD").trimmingCharacters(in: .whitespacesAndNewlines)
        try await t.g("checkout", "-q", "-b", "other")
        try t.write("x.txt", "x\n"); try await t.commitAll("X")
        let base = try await t.repo.mergeBase("HEAD", "main")
        XCTAssertEqual(base, root)
    }

    func testDetachedHeadIsRefused() async throws {
        let t = try await TempRepo()
        try await t.g("checkout", "-q", "--detach")
        do {
            try await t.repo.rebase(onto: "main", upstream: "main")
            XCTFail("expected detached HEAD to be refused")
        } catch {}
    }
}
