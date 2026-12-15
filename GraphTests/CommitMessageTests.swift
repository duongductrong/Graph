import XCTest
@testable import Graph

final class AIOutputCleanerTests: XCTestCase {
    func testStripsANSIAndHeaderLine() {
        let raw = "\u{1B}[0m\n> build · deepseek-v4.1-flash\n\u{1B}[0m\n\u{1B}[1;32mfeat: add calc module\u{1B}[0m\n"
        XCTAssertEqual(AIOutputCleaner.clean(raw), "feat: add calc module")
    }

    func testStripANSIHandlesOSCAndCarriageReturns() {
        XCTAssertEqual(AIOutputCleaner.stripANSI("\u{1B}]0;title\u{07}hello"), "hello")
        XCTAssertEqual(AIOutputCleaner.stripANSI("loading...\rdone"), "done")
        XCTAssertEqual(AIOutputCleaner.stripANSI("a\r\nb"), "a\nb")
    }

    func testUnwrapsCodeFenceWithPreamble() {
        let raw = "Here is the commit message:\n\n```text\nfix(parser): handle empty input\n\nReturn early when the buffer is empty.\n```\n"
        XCTAssertEqual(AIOutputCleaner.clean(raw), "fix(parser): handle empty input\n\nReturn early when the buffer is empty.")
    }

    func testStripsStrayFenceAndQuotes() {
        XCTAssertEqual(AIOutputCleaner.clean("```\nchore: bump deps"), "chore: bump deps")
        XCTAssertEqual(AIOutputCleaner.clean("\"feat: quoted subject\""), "feat: quoted subject")
        XCTAssertEqual(AIOutputCleaner.clean("`fix: tick quoted`"), "fix: tick quoted")
        XCTAssertEqual(AIOutputCleaner.clean("Commit message: docs: update readme"), "docs: update readme")
    }

    func testKeepsInnerQuotesAndColonSubjects() {
        XCTAssertEqual(AIOutputCleaner.clean("fix: handle \"null\" values"), "fix: handle \"null\" values")
        XCTAssertEqual(AIOutputCleaner.clean("feat(ui): add sparkle button"), "feat(ui): add sparkle button")
    }

    func testDropsTrailingCommentary() {
        let raw = "feat: add calc module\n\nSkipped: no style checks. Risk: none."
        XCTAssertEqual(AIOutputCleaner.clean(raw), "feat: add calc module")
    }

    func testOpenCodeJSONUsesLastStepText() {
        let lines = [
            #"{"type":"step_start","part":{"type":"step-start"}}"#,
            #"{"type":"text","part":{"type":"text","text":"Let me look."}}"#,
            #"{"type":"step_start","part":{"type":"step-start"}}"#,
            #"{"type":"text","part":{"type":"text","text":"feat: add "}}"#,
            #"{"type":"text","part":{"type":"text","text":"calc\n\nBody line."}}"#,
            #"{"type":"step_finish","part":{"type":"step-finish"}}"#,
        ].joined(separator: "\n")
        XCTAssertEqual(AIOutputCleaner.openCodeJSONText(lines), "feat: add calc\n\nBody line.")
        XCTAssertEqual(AIProvider.opencode.extractText(from: lines), "feat: add calc\n\nBody line.")
        XCTAssertNil(AIOutputCleaner.openCodeJSONText("> build · model\nplain text"))
    }

    func testOpenCodePlainOutputFallsBackToCleaning() {
        let raw = "\u{1B}[0m\n> build · deepseek-v4.1-flash\n\nfeat: plain output\n"
        XCTAssertEqual(AIOutputCleaner.clean(AIProvider.opencode.extractText(from: raw)), "feat: plain output")
    }

    func testFinalizeSubjectOnly() {
        XCTAssertEqual(AIOutputCleaner.finalize("feat: a\n\nbody text", includeBody: false), "feat: a")
        XCTAssertEqual(AIOutputCleaner.finalize("feat: a\n\nbody text", includeBody: true), "feat: a\n\nbody text")
    }

    func testFinalizeWrapsBodyAt72() {
        let long = String(repeating: "word ", count: 30).trimmingCharacters(in: .whitespaces)
        let out = AIOutputCleaner.finalize("feat: a\n\n" + long + "\n- " + long, includeBody: true)
        for line in out.components(separatedBy: "\n").dropFirst(2) { XCTAssertLessThanOrEqual(line.count, 72, line) }
        XCTAssertTrue(out.contains("\n  word"), "bullet continuation lines are indented")
    }
}

final class DiffTruncatorTests: XCTestCase {
    private func fileDiff(_ name: String, lines: Int) -> String {
        var s = "diff --git a/\(name) b/\(name)\nindex 111..222 100644\n--- a/\(name)\n+++ b/\(name)\n@@ -1,\(lines) +1,\(lines) @@\n"
        for i in 0..<lines { s += "+line \(i) of \(name) with some padding text\n" }
        return s
    }

    func testSmallDiffUntouched() {
        let d = fileDiff("a.swift", lines: 5)
        XCTAssertEqual(DiffTruncator.truncate(d, limit: 10_000), .init(text: d, truncated: false))
    }

    func testLargeDiffKeepsEveryFileHeaderAndFitsBudget() {
        let diff = fileDiff("big1.swift", lines: 2000) + fileDiff("small.swift", lines: 4) + fileDiff("big2.swift", lines: 2000)
        let r = DiffTruncator.truncate(diff, limit: 6_000)
        XCTAssertTrue(r.truncated)
        XCTAssertLessThanOrEqual(r.text.count, 6_000 + 100)
        for name in ["big1.swift", "small.swift", "big2.swift"] {
            XCTAssertTrue(r.text.contains("diff --git a/\(name)"), name)
        }
        XCTAssertTrue(r.text.contains("line 3 of small.swift"), "small files stay whole")
        XCTAssertFalse(r.text.contains("line 1999 of big1.swift"))
        XCTAssertTrue(r.text.contains("more lines of this file truncated"))
    }

    func testLockFilesAreCutHardSoSourceFilesKeepRoom() {
        let diff = fileDiff("package-lock.json", lines: 3000) + fileDiff("main.swift", lines: 300)
        let r = DiffTruncator.truncate(diff, limit: 20_000)
        XCTAssertTrue(r.truncated)
        XCTAssertTrue(r.text.contains("line 299 of main.swift"), "source file fits entirely")
        XCTAssertFalse(r.text.contains("line 100 of package-lock.json"))
    }

    func testManyFilesAreOmittedWithCount() {
        let diff = (0..<200).map { fileDiff("f\($0).swift", lines: 30) }.joined()
        let r = DiffTruncator.truncate(diff, limit: 8_000)
        XCTAssertTrue(r.truncated)
        XCTAssertLessThanOrEqual(r.text.count, 8_000 + 100)
        XCTAssertTrue(r.text.contains("more changed file"))
    }
}

final class CommitMessagePromptTests: XCTestCase {
    func testArgumentsPerProvider() {
        XCTAssertEqual(AIProvider.opencode.arguments(prompt: "P", model: "a/b"),
                       ["run", "-m", "a/b", "--format", "json", "--archived", "P"])
        XCTAssertEqual(AIProvider.opencode.arguments(prompt: "P", model: "", compat: true), ["run", "--format", "json", "P"])
        XCTAssertEqual(AIProvider.claude.arguments(prompt: "P", model: "haiku"),
                       ["-p", "P", "--model", "haiku", "--no-session-persistence", "--tools", ""])
        XCTAssertEqual(AIProvider.codex.arguments(prompt: "P", model: ""),
                       ["exec", "--skip-git-repo-check", "--ephemeral", "-s", "read-only", "P"])
        XCTAssertEqual(AIProvider.gemini.arguments(prompt: "P", model: "m"), ["-p", "P", "-m", "m"])
    }

    func testCustomTemplateExpansionIsShellSafe() {
        XCTAssertEqual(CommitMessageGenerator.expandTemplate("tool -m {model} {prompt}", model: "it's"),
                       "tool -m 'it'\\''s' \"$GRAPH_PROMPT\"")
    }

    func testPromptReflectsSettings() {
        let withBody = CommitMessageGenerator.prompt(includeBody: true, extraInstructions: "Write in French")
        XCTAssertTrue(withBody.contains("72"))
        XCTAssertTrue(withBody.contains("Write in French"))
        XCTAssertFalse(CommitMessageGenerator.prompt(includeBody: false, extraInstructions: "").contains("short body"))
    }
}

/// Deterministic pipeline checks using the custom-command provider (no network, no real CLI).
final class CommitMessagePipelineTests: XCTestCase {
    private func makeRepo(stage: Bool) async throws -> (URL, GitRepository) {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("graph-ai-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let git = GitRunner(workingDirectory: dir)
        try await git.run(["init", "-q"])
        try await git.run(["config", "user.email", "t@example.com"])
        try await git.run(["config", "user.name", "T"])
        try "one\n".write(to: dir.appendingPathComponent("a.txt"), atomically: true, encoding: .utf8)
        try await git.run(["add", "."])
        try await git.run(["commit", "-qm", "chore: init"])
        try "two\n".write(to: dir.appendingPathComponent("a.txt"), atomically: true, encoding: .utf8)
        try "brand new\n".write(to: dir.appendingPathComponent("b.txt"), atomically: true, encoding: .utf8)
        if stage { try await git.run(["add", "a.txt"]) }
        return (dir, GitRepository(url: dir))
    }

    func testCustomCommandReceivesDiffOnStdinAndOutputIsCleaned() async throws {
        let (dir, repo) = try await makeRepo(stage: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        // Echo stdin back inside a fenced block so we can inspect what the model would see.
        let settings = AISettings(provider: .custom, model: "m", customCommand: "printf '```\\n'; cat; printf '```\\n'", includeBody: true)
        let r = try await CommitMessageGenerator(settings: settings).generate(repo: repo)
        XCTAssertEqual(r.source, .staged)
        XCTAssertTrue(r.text.contains("Recent commit subjects"))
        XCTAssertTrue(r.text.contains("chore: init"))
        XCTAssertTrue(r.text.contains("+two"))
    }

    func testFallsBackToUnstagedAndUntracked() async throws {
        let (dir, repo) = try await makeRepo(stage: false)
        defer { try? FileManager.default.removeItem(at: dir) }
        let ctx = try await CommitContext.gather(repo: repo)
        XCTAssertEqual(ctx.source, .unstaged)
        XCTAssertTrue(ctx.sourceNote.contains("unstaged"))
        XCTAssertEqual(ctx.untracked, ["b.txt"])
        XCTAssertTrue(ctx.untrackedPreview.contains("+brand new"))
        XCTAssertEqual(ctx.recentSubjects, ["chore: init"])
    }

    func testNothingToDescribe() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("graph-ai-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        try await GitRunner(workingDirectory: dir).run(["init", "-q"])
        do { _ = try await CommitContext.gather(repo: GitRepository(url: dir)); XCTFail("expected error") }
        catch CommitMessageError.nothingToDescribe {}
    }

    func testFailureSurfacesStderr() async throws {
        let (dir, repo) = try await makeRepo(stage: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let settings = AISettings(provider: .custom, customCommand: "echo boom-reason >&2; exit 3")
        do { _ = try await CommitMessageGenerator(settings: settings).generate(repo: repo); XCTFail("expected failure") }
        catch {
            XCTAssertTrue(error.localizedDescription.contains("boom-reason"), error.localizedDescription)
            XCTAssertTrue(error.localizedDescription.contains("exit 3"))
        }
    }

    func testTimeoutTerminatesProcess() async throws {
        let (dir, repo) = try await makeRepo(stage: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let settings = AISettings(provider: .custom, customCommand: "sleep 30")
        let started = Date()
        do { _ = try await CommitMessageGenerator(settings: settings, timeout: 1).generate(repo: repo); XCTFail("expected timeout") }
        catch ProcessRunError.timedOut {}
        XCTAssertLessThan(Date().timeIntervalSince(started), 10)
    }

    func testProcessTimeoutStillAppliesWhileDrainingInheritedPipes() async throws {
        let started = ContinuousClock.now
        do {
            _ = try await ProcessRunner.run(executable: "/bin/sh", arguments: ["-c", "/bin/sleep 6 &"],
                                            environment: [:], timeout: 0.5)
            XCTFail("Expected the timeout to apply after the shell exits")
        } catch ProcessRunError.timedOut {}
        XCTAssertLessThan(started.duration(to: .now), .seconds(3))
    }

    func testUntrackedFilesWithQuotesSpacesAndUnicodeAreNotCQuoted() async throws {
        let (dir, repo) = try await makeRepo(stage: false)
        defer { try? FileManager.default.removeItem(at: dir) }
        let trickyName = "quote \"file\" Tiếng Việt.txt"
        try "hello unicode\n".write(to: dir.appendingPathComponent(trickyName), atomically: true, encoding: .utf8)

        let ctx = try await CommitContext.gather(repo: repo)
        XCTAssertTrue(ctx.untracked.contains(trickyName), "Untracked paths: \(ctx.untracked)")
        XCTAssertTrue(ctx.untrackedPreview.contains(trickyName))

        let filtered = try await CommitContext.gather(repo: repo, onlyPaths: [trickyName])
        XCTAssertEqual(filtered.untracked, [trickyName])
    }

    func testUTF8StreamDecoderPreservesSplitMultibyteCharacters() {
        let sample = "Hello 🚀 Tiếng Việt ệ — line 2\n"
        let bytes = Array(sample.utf8)
        var decoder = UTF8StreamDecoder()
        var reconstructed = ""
        // Feed 1 byte at a time so every 2-, 3-, and 4-byte UTF-8 sequence is split across chunk boundaries.
        for b in bytes {
            reconstructed += decoder.decode(Data([b]))
        }
        reconstructed += decoder.finish()
        XCTAssertEqual(reconstructed, sample)
        XCTAssertFalse(reconstructed.contains("\u{FFFD}"))
    }

    func testExecutableLocatorParseProbeOutputIgnoresShellBannerNoise() {
        let noisyStdout = """
        Welcome to my custom zsh banner!
        GRAPH_PATH=/Users/me/.local/bin:/opt/homebrew/bin:/usr/bin
        some post-hook chatter
        GRAPH_BIN:claude=/Users/me/.local/bin/claude
        GRAPH_BIN:codex=
        GRAPH_BIN:opencode=/nonexistent/opencode
        """
        let env = ExecutableLocator.parseProbeOutput(noisyStdout) { path in
            path == "/Users/me/.local/bin/claude"
        }
        XCTAssertEqual(env.pathEntries, ["/Users/me/.local/bin", "/opt/homebrew/bin", "/usr/bin"])
        XCTAssertEqual(env.executables, ["claude": "/Users/me/.local/bin/claude"])
    }

    func testAISettingsLoadAndQuickCommitAIAnalyzerEndToEndWithCustomMock() async throws {
        let suiteName = "com.trongduong.graph.tests.aiset.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        defaults.set(AIProvider.claude.rawValue, forKey: AISettings.Keys.provider)
        defaults.set("sonnet", forKey: AISettings.Keys.model(.claude))
        defaults.set("echo hi", forKey: AISettings.Keys.customCommand)
        defaults.set("no scope", forKey: AISettings.Keys.extraInstructions)
        defaults.set(false, forKey: AISettings.Keys.includeBody)

        let loaded = AISettings.load(defaults)
        XCTAssertEqual(loaded.provider, .claude)
        XCTAssertEqual(loaded.model, "sonnet")
        XCTAssertEqual(loaded.customCommand, "echo hi")
        XCTAssertEqual(loaded.extraInstructions, "no scope")
        XCTAssertFalse(loaded.includeBody)

        let prompt = QuickCommitAIAnalyzer.prompt(
            includeBody: false,
            extraInstructions: "Keep concise",
            allowSplit: true,
            forceSplit: true
        )
        XCTAssertTrue(prompt.contains("Subject line only"))
        XCTAssertTrue(prompt.contains("Partition the changed files into 2 or more"))
        XCTAssertTrue(prompt.contains("Keep concise"))

        let (dir, repo) = try await makeRepo(stage: false)
        defer { try? FileManager.default.removeItem(at: dir) }
        let jsonReply = #"{"summary":"Updated a.txt and added b.txt.","commitMessage":"feat: update greeting and add notes","groups":[{"title":"Update a","paths":["a.txt"],"commitMessage":"fix: update a"},{"title":"Add b","paths":["b.txt"],"commitMessage":"feat: add b"}]}"#
        let mockSettings = AISettings(
            provider: .custom,
            customCommand: "cat >/dev/null; printf '%s\\n' \(CommitMessageGenerator.shellQuote(jsonReply))",
            includeBody: false
        )
        let review = try await QuickCommitAIAnalyzer(settings: mockSettings).analyze(
            repo: repo,
            validPaths: ["a.txt", "b.txt"],
            forceSplit: true
        )
        XCTAssertEqual(review.summary, "Updated a.txt and added b.txt.")
        XCTAssertEqual(review.commitMessage, "feat: update greeting and add notes")
        XCTAssertEqual(review.groups.count, 2)
        XCTAssertEqual(review.groups.map(\.paths), [["a.txt"], ["b.txt"]])
    }
}

/// Real end-to-end run against the local opencode CLI. Opt in with TEST_RUNNER_GRAPH_E2E=1.
final class CommitMessageEndToEndTests: XCTestCase {
    func testOpenCodeGeneratesCleanMessage() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["GRAPH_E2E"] == "1", "set TEST_RUNNER_GRAPH_E2E=1 to run")
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("graph-e2e-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let git = GitRunner(workingDirectory: dir)
        try await git.run(["init", "-q"])
        try await git.run(["config", "user.email", "t@example.com"])
        try await git.run(["config", "user.name", "T"])
        try "hello\n".write(to: dir.appendingPathComponent("a.txt"), atomically: true, encoding: .utf8)
        try await git.run(["add", "."])
        try await git.run(["commit", "-qm", "chore: init"])
        try "def add(a, b):\n    return a + b\n".write(to: dir.appendingPathComponent("calc.py"), atomically: true, encoding: .utf8)
        try await git.run(["add", "calc.py"])

        let repo = GitRepository(url: dir)
        let result = try await CommitMessageGenerator(settings: AISettings(provider: .opencode)).generate(repo: repo)
        print("E2E generated message: \(result.text.debugDescription) | \(result.note)")
        XCTAssertFalse(result.text.isEmpty)
        XCTAssertEqual(result.source, .staged)
        XCTAssertFalse(result.text.contains("\u{1B}"))
        XCTAssertFalse(result.text.contains("build ·"))
        XCTAssertFalse(result.text.contains("```"))
        XCTAssertLessThanOrEqual(result.text.components(separatedBy: "\n").first?.count ?? 0, 90)

        // Cancellation terminates the process promptly.
        let task = Task { try await CommitMessageGenerator(settings: AISettings(provider: .opencode)).generate(repo: repo) }
        try await Task.sleep(nanoseconds: 300_000_000)
        task.cancel()
        let started = Date()
        do {
            _ = try await task.value
            XCTFail("expected cancellation")
        } catch is CancellationError {
            // Expected cancellation path.
        }
        XCTAssertLessThan(Date().timeIntervalSince(started), 10)
    }
}
