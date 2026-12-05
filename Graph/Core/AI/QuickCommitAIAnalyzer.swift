import Foundation

/// A logical subset of changed files proposed by AI for an atomic split commit.
struct AICommitGroup: Identifiable, Equatable, Hashable, Sendable {
    let id: String
    let title: String
    let paths: [String]
    let commitMessage: String

    var pathSet: Set<String> { Set(paths) }
}

/// Combined single-shot AI output for Quick Commit: a 1–2 sentence summary of what changed,
/// an overall commit message, and optional atomic split groups when multiple tasks are detected.
struct QuickCommitAIReview: Equatable, Sendable {
    let summary: String?
    let commitMessage: String
    let groups: [AICommitGroup]
    let source: CommitContext.Source
    let truncated: Bool
    let note: String
}

// MARK: - Parser

enum QuickCommitAIReviewParser {
    private struct WireReview: Decodable {
        var summary: String?
        var commitMessage: String?
        var commit_message: String?
        var groups: [WireGroup]?
    }

    private struct WireGroup: Decodable {
        var title: String?
        var paths: [String]?
        var files: [String]?
        var commitMessage: String?
        var commit_message: String?
    }

    /// Parses structured JSON output from an AI provider into a validated `QuickCommitAIReview`,
    /// falling back gracefully to plain commit-message cleaning if the model didn't return valid JSON.
    static func parse(
        rawStdout: String,
        provider: AIProvider,
        validPaths: [String],
        includeBody: Bool,
        source: CommitContext.Source,
        truncated: Bool,
        note: String
    ) -> QuickCommitAIReview? {
        let extracted = AIOutputCleaner.stripANSI(provider.extractText(from: rawStdout))
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !extracted.isEmpty else { return nil }

        let validSet = Set(validPaths)

        if let jsonString = extractJSONObject(from: extracted),
           let data = jsonString.data(using: .utf8),
           let wire = try? JSONDecoder().decode(WireReview.self, from: data) {
            let rawMsg = wire.commitMessage ?? wire.commit_message ?? ""
            let cleanedMsg = AIOutputCleaner.finalize(AIOutputCleaner.clean(rawMsg), includeBody: includeBody)
            let cleanedSummary = cleanSummary(wire.summary)
            let groups = sanitizeGroups(wire.groups ?? [], validPaths: validPaths, validSet: validSet, includeBody: includeBody)

            let finalMessage: String
            if !cleanedMsg.isEmpty {
                finalMessage = cleanedMsg
            } else if let firstGroupMsg = groups.first?.commitMessage, !firstGroupMsg.isEmpty {
                finalMessage = firstGroupMsg
            } else {
                finalMessage = ""
            }

            if !finalMessage.isEmpty || cleanedSummary != nil || !groups.isEmpty {
                return QuickCommitAIReview(
                    summary: cleanedSummary,
                    commitMessage: finalMessage,
                    groups: groups,
                    source: source,
                    truncated: truncated,
                    note: note
                )
            }
        }

        // Graceful fallback: model replied with plain commit message text instead of JSON.
        let fallbackMessage = AIOutputCleaner.finalize(AIOutputCleaner.clean(extracted), includeBody: includeBody)
        guard !fallbackMessage.isEmpty else { return nil }
        return QuickCommitAIReview(
            summary: nil,
            commitMessage: fallbackMessage,
            groups: [],
            source: source,
            truncated: truncated,
            note: note
        )
    }

    /// Extracts a JSON object from either a fenced ```json block or the outermost `{ ... }` span.
    static func extractJSONObject(from text: String) -> String? {
        if let re = try? NSRegularExpression(pattern: "```(?:json)?[ \\t]*\\n(.*?)\\n?```", options: [.dotMatchesLineSeparators, .caseInsensitive]),
           let match = re.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
           let range = Range(match.range(at: 1), in: text) {
            let inside = String(text[range]).trimmingCharacters(in: .whitespacesAndNewlines)
            if inside.hasPrefix("{"), inside.hasSuffix("}") {
                return inside
            }
        }

        guard let open = text.firstIndex(of: "{"),
              let close = text.lastIndex(of: "}"),
              open < close else {
            return nil
        }
        return String(text[open...close])
    }

    private static func cleanSummary(_ raw: String?) -> String? {
        guard var s = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !s.isEmpty else { return nil }
        s = s.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
        if s.count > 260 {
            s = String(s.prefix(257)).trimmingCharacters(in: .whitespaces) + "…"
        }
        return s
    }

    /// Validates, deduplicates, and normalizes AI-proposed split groups against the actual working tree paths.
    /// Only surfaces split groups when at least 2 distinct non-empty groups exist.
    private static func sanitizeGroups(
        _ rawGroups: [WireGroup],
        validPaths: [String],
        validSet: Set<String>,
        includeBody: Bool
    ) -> [AICommitGroup] {
        guard validSet.count >= 2, !rawGroups.isEmpty else { return [] }

        var assigned = Set<String>()
        var sanitized: [AICommitGroup] = []

        for (index, raw) in rawGroups.enumerated() {
            let rawList = raw.paths ?? raw.files ?? []
            var matched: [String] = []
            for candidate in rawList {
                guard let resolved = matchValidPath(candidate, validSet: validSet),
                      assigned.insert(resolved).inserted else { continue }
                matched.append(resolved)
            }
            guard !matched.isEmpty else { continue }

            let rawMsg = raw.commitMessage ?? raw.commit_message ?? ""
            let msg = AIOutputCleaner.finalize(AIOutputCleaner.clean(rawMsg), includeBody: includeBody)
            let rawTitle = (raw.title ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let fallbackTitle = msg.components(separatedBy: "\n").first ?? "Group \(index + 1)"
            let title = rawTitle.isEmpty ? fallbackTitle : rawTitle

            sanitized.append(AICommitGroup(
                id: "group-\(sanitized.count)-\(matched.joined(separator: "|").hashValue)",
                title: title,
                paths: matched,
                commitMessage: msg.isEmpty ? title : msg
            ))
        }

        // Only present split groups when the AI genuinely split changes into 2+ groups.
        guard sanitized.count >= 2 else { return [] }

        // If the AI omitted any changed files, collect them into a trailing group so nothing is lost.
        let leftover = validPaths.filter { !assigned.contains($0) }
        if !leftover.isEmpty {
            sanitized.append(AICommitGroup(
                id: "group-other-\(leftover.joined(separator: "|").hashValue)",
                title: "Other changes",
                paths: leftover,
                commitMessage: "chore: update remaining files"
            ))
        }

        return sanitized
    }

    private static func matchValidPath(_ raw: String, validSet: Set<String>) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if validSet.contains(trimmed) { return trimmed }

        for prefix in ["./", "a/", "b/"] where trimmed.hasPrefix(prefix) {
            let stripped = String(trimmed.dropFirst(prefix.count))
            if validSet.contains(stripped) { return stripped }
        }
        return nil
    }
}

// MARK: - Analyzer

/// Runs a single-shot AI call returning change summary, commit message, and optional atomic split groups.
struct QuickCommitAIAnalyzer: Sendable {
    var settings: AISettings
    var timeout: TimeInterval = 90

    init(settings: AISettings = .load(), timeout: TimeInterval = 90) {
        self.settings = settings
        self.timeout = timeout
    }

    func analyze(
        repo: GitRepository,
        validPaths: [String],
        onlyPaths: Set<String>? = nil,
        forceSplit: Bool = false
    ) async throws -> QuickCommitAIReview {
        let context = try await CommitContext.gather(repo: repo, onlyPaths: onlyPaths)
        try Task.checkCancellation()

        let effectivePaths: [String]
        if let onlyPaths {
            effectivePaths = validPaths.filter { onlyPaths.contains($0) }
        } else {
            effectivePaths = validPaths
        }

        let prompt = Self.prompt(
            includeBody: settings.includeBody,
            extraInstructions: settings.extraInstructions,
            allowSplit: effectivePaths.count >= 2,
            forceSplit: forceSplit && effectivePaths.count >= 2
        )

        var stdin = ""
        if !effectivePaths.isEmpty {
            stdin += "## Changed file paths (use these exact strings in `groups[].paths`)\n"
                + effectivePaths.joined(separator: "\n") + "\n\n"
        }
        stdin += context.stdinPayload()

        let generator = CommitMessageGenerator(settings: settings, timeout: timeout)
        let out = try await generator.runRaw(prompt: prompt, stdin: stdin, directory: repo.url)

        guard let review = QuickCommitAIReviewParser.parse(
            rawStdout: out.stdout,
            provider: settings.provider,
            validPaths: effectivePaths,
            includeBody: settings.includeBody,
            source: context.source,
            truncated: context.truncated,
            note: context.sourceNote
        ) else {
            throw CommitMessageError.emptyOutput(provider: settings.provider, detail: CommitMessageGenerator.failureDetail(out))
        }
        return review
    }

    static func prompt(
        includeBody: Bool,
        extraInstructions: String,
        allowSplit: Bool,
        forceSplit: Bool
    ) -> String {
        var p = """
        You are reviewing pending git changes for a quick commit workflow. Standard input contains the exact \
        changed file paths, recent commit subjects, change summary, and diff.

        Respond with ONLY a single valid JSON object (no markdown fences, no commentary) with this exact shape:
        """

        if allowSplit {
            p += """

            {
              "summary": "1-2 concise sentences summarizing what changed and why for quick human review.",
              "commitMessage": "ONE git commit message covering all changes.",
              "groups": [
                {
                  "title": "Short 2-5 word group label",
                  "paths": ["exact/path/from/list"],
                  "commitMessage": "Commit message for just this group."
                }
              ]
            }
            """
        } else {
            p += """

            {
              "summary": "1-2 concise sentences summarizing what changed and why for quick human review.",
              "commitMessage": "ONE git commit message covering the change.",
              "groups": []
            }
            """
        }

        p += """

        Rules:
        - `summary`: 1-2 short, factual sentences describing what changed and why so a developer can scan before reading the diff.
        - `commitMessage` (and each `groups[].commitMessage`): Use Conventional Commits (type(scope): description) \
        unless recent commit subjects clearly follow another style; imperative mood, no trailing period, subject <= 72 chars.
        """

        if includeBody {
            p += "\n- Include a blank line and short wrapped body (72 cols) for non-trivial changes; omit body for trivial changes."
        } else {
            p += "\n- Subject line only for commit messages. No body."
        }

        if allowSplit {
            if forceSplit {
                p += "\n- `groups`: Partition the changed files into 2 or more clean, atomic commits (e.g. feature vs refactor vs tests vs config) whenever logically separable. Every path must be copied verbatim from the changed file paths list, and each file may appear in at most one group."
            } else {
                p += "\n- `groups`: Only return 2 or more groups if the changes clearly belong to separate logical tasks (e.g. an unrelated fix, config change, or second feature). If all files belong to one cohesive task, return `[]`. Every path must match the changed file paths list verbatim."
            }
        }

        p += "\n- Do not use tools, read other files, or run commands. Everything you need is on stdin."

        let extra = extraInstructions.trimmingCharacters(in: .whitespacesAndNewlines)
        if !extra.isEmpty {
            p += "\n\nAdditional instructions from the user:\n" + extra
        }
        return p
    }
}
