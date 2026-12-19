import Foundation

// MARK: - Errors

enum CommitMessageError: LocalizedError, Sendable {
    case nothingToDescribe
    case notInstalled(AIProvider)
    case customCommandMissing
    case failed(provider: AIProvider, status: Int32, detail: String)
    case emptyOutput(provider: AIProvider, detail: String)

    var errorDescription: String? {
        switch self {
        case .nothingToDescribe:
            return "There are no changes to describe."
        case .notInstalled(let p):
            return "\(p.displayName) wasn't found (\(p.executableName ?? "")). Install it, or pick another provider in Settings → AI (⌘,)."
        case .customCommandMissing:
            return "No custom command is configured. Set one in Settings → AI (⌘,)."
        case .failed(let p, let status, let detail):
            let d = detail.isEmpty ? "no output" : detail
            return "\(p.displayName) failed (exit \(status)): \(d)"
        case .emptyOutput(let p, let detail):
            let tail = detail.isEmpty ? "" : " \(detail)"
            return "\(p.displayName) returned an empty message.\(tail)"
        }
    }
}

// MARK: - Diff truncation

enum DiffTruncator {
    struct Result: Equatable {
        let text: String
        let truncated: Bool
    }

    private static let lowPriorityCap = 800
    private static let minPerFile = 300
    private static let noticeReserve = 70

    /// Shrinks `diff` to roughly `limit` characters. Every file keeps its header and the start of its hunks,
    /// small files stay whole, big files share what's left evenly, and lock files / generated output are
    /// cut hard. Files that don't fit at all are replaced by a count.
    static func truncate(_ diff: String, limit: Int) -> Result {
        guard diff.count > limit else { return Result(text: diff, truncated: false) }

        let chunks = splitFiles(diff)
        let n = chunks.count
        guard n > 0 else { return Result(text: String(diff.prefix(limit)) + "\n[… diff truncated]", truncated: true) }

        let natural = chunks.map { $0.reduce(0) { $0 + $1.count + 1 } }
        let effective = zip(chunks, natural).map { isLowPriority($0.0) ? min($0.1, lowPriorityCap) : $0.1 }

        // Water-filling: small files keep everything, the rest split the remaining budget evenly.
        var remaining = limit
        var alloc = [Int](repeating: 0, count: n)
        let order = effective.indices.sorted { effective[$0] < effective[$1] }
        for (k, i) in order.enumerated() {
            let share = remaining / (n - k)
            if effective[i] <= share {
                alloc[i] = effective[i]
                remaining -= effective[i]
            } else {
                for j in order[k...] { alloc[j] = max(share, minPerFile) }
                break
            }
        }

        var out: [String] = []
        var used = 0
        var omitted = 0
        for (i, lines) in chunks.enumerated() {
            let piece = shrink(lines, to: alloc[i], natural: natural[i])
            let size = piece.count + 1
            if used + size > limit - noticeReserve, !out.isEmpty {
                omitted = n - i
                break
            }
            out.append(piece)
            used += size
        }
        var text = out.joined(separator: "\n")
        if omitted > 0 { text += "\n[… \(omitted) more changed file\(omitted == 1 ? "" : "s") omitted; see the change summary]" }
        if text.count > limit + noticeReserve {
            text = String(text.prefix(limit)) + "\n[… diff truncated]"
        }
        return Result(text: text, truncated: true)
    }

    private static func splitFiles(_ diff: String) -> [[Substring]] {
        var chunks: [[Substring]] = []
        for line in diff.split(separator: "\n", omittingEmptySubsequences: false) {
            if line.hasPrefix("diff --git ") || chunks.isEmpty { chunks.append([line]) }
            else { chunks[chunks.count - 1].append(line) }
        }
        // A trailing newline produces one empty final line; drop it so joins don't grow.
        if var last = chunks.last, last.last?.isEmpty == true {
            last.removeLast()
            chunks[chunks.count - 1] = last
        }
        return chunks
    }

    private static func isLowPriority(_ chunk: [Substring]) -> Bool {
        guard let header = chunk.first, header.hasPrefix("diff --git ") else { return false }
        let path = header.components(separatedBy: " b/").last ?? String(header)
        let name = (path as NSString).lastPathComponent.lowercased()
        let exact: Set<String> = ["package-lock.json", "yarn.lock", "pnpm-lock.yaml", "package.resolved",
                                  "cargo.lock", "podfile.lock", "composer.lock", "go.sum", "gemfile.lock", "poetry.lock"]
        if exact.contains(name) { return true }
        return [".lock", ".min.js", ".min.css", ".map", ".pbxproj", ".svg"].contains { name.hasSuffix($0) }
    }

    /// Keeps the file header plus as many leading lines as fit in `cap` characters.
    private static func shrink(_ lines: [Substring], to cap: Int, natural: Int) -> String {
        if natural <= cap { return lines.joined(separator: "\n") }
        var kept: [Substring] = []
        var size = 0
        var inHunks = false
        for line in lines {
            let cost = line.count + 1
            if line.hasPrefix("@@") { inHunks = true }
            if inHunks && size + cost > cap - noticeReserve { break }
            kept.append(line)
            size += cost
        }
        let dropped = lines.count - kept.count
        if dropped > 0 { kept.append("[… \(dropped) more line\(dropped == 1 ? "" : "s") of this file truncated]") }
        return kept.joined(separator: "\n")
    }
}

// MARK: - Context

/// Everything the model gets to see (via stdin) about the pending commit.
struct CommitContext: Sendable {
    enum Source: Sendable { case staged, unstaged }

    var source: Source
    var stat: String
    var diff: String
    var untracked: [String]
    var untrackedPreview: String
    var recentSubjects: [String]
    var truncated: Bool
    var selectedFileCount: Int? = nil

    static let maxDiffCharacters = 60_000

    /// Human-readable description of which changes were used.
    var sourceNote: String {
        var note: String
        switch source {
        case .staged:
            note = "Generated from staged changes"
        case .unstaged:
            if let count = selectedFileCount {
                note = "Generated from \(count) selected file\(count == 1 ? "" : "s")"
            } else {
                note = "Nothing is staged — generated from unstaged changes"
            }
        }
        if truncated { note += " (large diff shortened)" }
        return note
    }

    func stdinPayload() -> String {
        var s = ""
        if !recentSubjects.isEmpty {
            s += "## Recent commit subjects (match this style)\n" + recentSubjects.joined(separator: "\n") + "\n\n"
        }
        let label = source == .staged ? "staged" : "unstaged"
        if !stat.isEmpty { s += "## Change summary (\(label), git diff --stat)\n" + stat + "\n\n" }
        if !diff.isEmpty { s += "## Diff (\(label))\n" + diff + "\n\n" }
        if !untracked.isEmpty {
            s += "## New untracked files\n" + untracked.joined(separator: "\n") + "\n\n"
            if !untrackedPreview.isEmpty { s += untrackedPreview + "\n" }
        }
        return s
    }

    /// Small canned change used by the Settings "Test" button.
    static let sample = CommitContext(
        source: .staged,
        stat: " Sources/Greeter.swift | 6 ++++--\n 1 file changed, 4 insertions(+), 2 deletions(-)",
        diff: """
        diff --git a/Sources/Greeter.swift b/Sources/Greeter.swift
        index 1111111..2222222 100644
        --- a/Sources/Greeter.swift
        +++ b/Sources/Greeter.swift
        @@ -1,5 +1,7 @@
         struct Greeter {
        -    func greet() -> String { "Hello" }
        +    var name: String
        +    func greet() -> String { "Hello, \\(name)!" }
         }
        """,
        untracked: [], untrackedPreview: "",
        recentSubjects: ["feat: add Greeter type", "chore: set up project"],
        truncated: false)

    static func gather(
        repo: GitRepository,
        onlyPaths: Set<String>? = nil,
        maxDiffCharacters: Int = maxDiffCharacters
    ) async throws -> CommitContext {
        let subjects = (try? await repo.raw(["log", "-10", "--format=%s"], allowedExitCodes: [0, 128])) ?? ""
        let recent = subjects.split(separator: "\n").map(String.init)

        var source = Source.staged
        var diff = ""
        var stat = ""
        var untracked: [String] = []
        var selectedCount: Int? = nil

        if let onlyPaths {
            guard !onlyPaths.isEmpty else { throw CommitMessageError.nothingToDescribe }
            source = .unstaged
            selectedCount = onlyPaths.count
            let sorted = onlyPaths.sorted()
            diff = try await repo.raw(["diff", "--no-ext-diff", "--"] + sorted)
            stat = try await repo.raw(["diff", "--no-ext-diff", "--stat=120", "--"] + sorted)
            let others = try await repo.raw(["ls-files", "-z", "--others", "--exclude-standard"])
            untracked = others.split(separator: "\0").map(String.init).filter { onlyPaths.contains($0) }
            if diff.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && untracked.isEmpty {
                throw CommitMessageError.nothingToDescribe
            }
        } else {
            diff = try await repo.raw(["diff", "--cached", "--no-ext-diff"])
            stat = try await repo.raw(["diff", "--cached", "--no-ext-diff", "--stat=120"])
            if diff.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                source = .unstaged
                diff = try await repo.raw(["diff", "--no-ext-diff"])
                stat = try await repo.raw(["diff", "--no-ext-diff", "--stat=120"])
                let others = try await repo.raw(["ls-files", "-z", "--others", "--exclude-standard"])
                untracked = others.split(separator: "\0").map(String.init)
                if diff.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && untracked.isEmpty {
                    throw CommitMessageError.nothingToDescribe
                }
            }
        }

        let statLines = stat.split(separator: "\n", omittingEmptySubsequences: false)
        if statLines.count > 200 {
            stat = (statLines.prefix(199) + ["… \(statLines.count - 199) more lines"]).joined(separator: "\n")
        }
        let shortened = DiffTruncator.truncate(diff, limit: maxDiffCharacters)
        let shownUntracked = Array(untracked.prefix(100))
        var preview = ""
        if source == .unstaged { preview = untrackedPreview(files: shownUntracked, root: repo.url) }
        var list = shownUntracked
        if untracked.count > shownUntracked.count { list.append("… and \(untracked.count - shownUntracked.count) more") }

        return CommitContext(source: source, stat: stat.trimmingCharacters(in: .whitespacesAndNewlines),
                             diff: shortened.text, untracked: list, untrackedPreview: preview,
                             recentSubjects: recent, truncated: shortened.truncated,
                             selectedFileCount: selectedCount)
    }

    /// First lines of a few small text files so brand-new files can be described too.
    private static func untrackedPreview(files: [String], root: URL) -> String {
        var out: [String] = []
        for path in files.prefix(5) {
            let url = root.appendingPathComponent(path)
            guard let size = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize, size > 0, size <= 16_000,
                  let data = try? Data(contentsOf: url), !data.contains(0),
                  let text = String(data: data, encoding: .utf8) else { continue }
            let lines = text.split(separator: "\n", omittingEmptySubsequences: false)
            var block = "--- new file: \(path)\n" + lines.prefix(60).map { "+\($0)" }.joined(separator: "\n")
            if lines.count > 60 { block += "\n[… \(lines.count - 60) more lines]" }
            out.append(block)
        }
        return out.joined(separator: "\n")
    }
}

// MARK: - Generator

struct GeneratedCommitMessage: Sendable {
    let text: String
    let source: CommitContext.Source
    let truncated: Bool
    let note: String
}

/// Generates a commit message by running one of the user's agent CLIs in one-shot mode.
/// The instruction goes in the prompt argument; the diff and context go in on stdin.
struct CommitMessageGenerator: Sendable {
    var settings: AISettings
    var timeout: TimeInterval = 90

    init(settings: AISettings = .load(), timeout: TimeInterval = 90) {
        self.settings = settings
        self.timeout = timeout
    }

    func generate(repo: GitRepository, onlyPaths: Set<String>? = nil) async throws -> GeneratedCommitMessage {
        let context = try await CommitContext.gather(repo: repo, onlyPaths: onlyPaths)
        try Task.checkCancellation()
        return try await generate(context: context, directory: repo.url)
    }

    func generate(context: CommitContext, directory: URL) async throws -> GeneratedCommitMessage {
        let prompt = Self.prompt(includeBody: settings.includeBody, extraInstructions: settings.extraInstructions)
        let out = try await runRaw(prompt: prompt, stdin: context.stdinPayload(), directory: directory)
        let cleaned = AIOutputCleaner.clean(settings.provider.extractText(from: out.stdout))
        let message = AIOutputCleaner.finalize(cleaned, includeBody: settings.includeBody)
        guard !message.isEmpty else {
            throw CommitMessageError.emptyOutput(provider: settings.provider, detail: Self.failureDetail(out))
        }
        return GeneratedCommitMessage(text: message, source: context.source, truncated: context.truncated, note: context.sourceNote)
    }

    /// Runs the configured provider CLI with an arbitrary prompt and stdin payload, returning raw output.
    func runRaw(prompt: String, stdin: String, directory: URL) async throws -> ProcessOutput {
        let provider = settings.provider
        let childPATH = await ExecutableLocator.shared.childPATH()
        var env = ProcessInfo.processInfo.environment
        env["PATH"] = childPATH
        env["NO_COLOR"] = "1"
        env["TERM"] = "dumb"

        var out = try await launch(provider: provider, prompt: prompt, compat: false, env: env,
                                   directory: directory, stdin: stdin)
        // Older opencode builds reject --archived; retry without it.
        if out.status != 0, provider == .opencode, (out.stderr + out.stdout).lowercased().contains("archived") {
            out = try await launch(provider: provider, prompt: prompt, compat: true, env: env,
                                   directory: directory, stdin: stdin)
        }

        guard out.status == 0 else {
            throw CommitMessageError.failed(provider: provider, status: out.status, detail: Self.failureDetail(out))
        }
        return out
    }

    // MARK: Launching

    private func launch(provider: AIProvider, prompt: String, compat: Bool, env baseEnv: [String: String],
                        directory: URL, stdin: String) async throws -> ProcessOutput {
        if provider == .custom {
            var env = baseEnv
            let template = settings.customCommand.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !template.isEmpty else { throw CommitMessageError.customCommandMissing }
            env["GRAPH_PROMPT"] = prompt
            env["GRAPH_MODEL"] = settings.model
            let script = Self.expandTemplate(template, model: settings.model)
            let shell = ProcessInfo.processInfo.environment["SHELL"].flatMap {
                FileManager.default.isExecutableFile(atPath: $0) ? $0 : nil
            } ?? "/bin/zsh"
            return try await ProcessRunner.run(executable: shell, arguments: ["-lc", script], environment: env,
                                               directory: directory, stdin: stdin, timeout: timeout)
        }
        guard let name = provider.executableName, let exe = await ExecutableLocator.shared.resolve(name) else {
            throw CommitMessageError.notInstalled(provider)
        }
        return try await ProcessRunner.run(executable: exe,
                                           arguments: provider.arguments(prompt: prompt, model: settings.model, compat: compat),
                                           environment: baseEnv, directory: directory, stdin: stdin, timeout: timeout)
    }

    /// `{prompt}` becomes `"$GRAPH_PROMPT"` and `{model}` a quoted model name, so nothing needs escaping by the user.
    static func expandTemplate(_ template: String, model: String) -> String {
        template.replacingOccurrences(of: "{prompt}", with: "\"$GRAPH_PROMPT\"")
            .replacingOccurrences(of: "{model}", with: shellQuote(model))
    }

    static func shellQuote(_ s: String) -> String {
        "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    static func failureDetail(_ out: ProcessOutput) -> String {
        let parts = [out.stderr, out.stdout].map { AIOutputCleaner.stripANSI($0).trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        let joined = parts.joined(separator: "\n")
        return joined.count > 600 ? "…" + joined.suffix(600) : joined
    }

    // MARK: Prompt

    static func prompt(includeBody: Bool, extraInstructions: String) -> String {
        var p = """
        You are writing a git commit message. Standard input contains the repository's recent commit subjects, \
        a change summary and the diff for the changes about to be committed. Write ONE commit message for them.

        Rules:
        - Use Conventional Commits (type(scope): description, with types like feat, fix, refactor, docs, test, chore, perf, build, ci, style) \
        unless the recent commit subjects clearly follow a different convention; then match that style.
        - Subject line: imperative mood, no trailing period, at most 72 characters.
        """
        if includeBody {
            p += "\n- For anything non-trivial add a blank line and a short body that explains what changed and why, wrapped at 72 columns "
                + "(hyphen bullets are fine). Trivial changes need no body."
        } else {
            p += "\n- Output only the subject line. No body."
        }
        p += """

        - Describe the change itself. Do not mention these instructions, and do not invent details that are not in the diff.
        - Do not use tools, read other files or run commands. Everything you need is on stdin.
        - Output ONLY the commit message text: no preamble, no explanation, no markdown, no code fences, no surrounding quotes.
        """
        let extra = extraInstructions.trimmingCharacters(in: .whitespacesAndNewlines)
        if !extra.isEmpty { p += "\n\nAdditional instructions from the user:\n" + extra }
        return p
    }
}
