import Foundation

// MARK: - Providers

/// A local agent CLI that can turn a diff into a commit message.
enum AIProvider: String, CaseIterable, Identifiable, Sendable {
    case opencode, claude, codex, gemini, custom

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .opencode: return "OpenCode"
        case .claude: return "Claude Code"
        case .codex: return "Codex"
        case .gemini: return "Gemini CLI"
        case .custom: return "Custom command"
        }
    }

    /// Binary looked up on the user's PATH (nil for the custom command).
    var executableName: String? {
        switch self {
        case .opencode: return "opencode"
        case .claude: return "claude"
        case .codex: return "codex"
        case .gemini: return "gemini"
        case .custom: return nil
        }
    }

    var defaultModel: String {
        switch self {
        case .opencode: return "opencode-go/deepseek-v4.1-flash"
        case .claude: return "haiku"
        case .codex, .gemini, .custom: return ""
        }
    }

    var modelPlaceholder: String {
        switch self {
        case .opencode: return "provider/model, e.g. opencode-go/deepseek-v4.1-flash"
        case .claude: return "haiku, sonnet, opus or a full model id"
        case .codex: return "CLI default (e.g. gpt-5)"
        case .gemini: return "CLI default (e.g. gemini-2.5-flash)"
        case .custom: return "Substituted for {model} in the command"
        }
    }

    /// Arguments for a non-interactive one-shot run. The diff arrives on stdin; `prompt` is the instruction.
    /// `compat` drops newer optional flags for older CLI versions that reject them.
    func arguments(prompt: String, model: String, compat: Bool = false) -> [String] {
        let m = model.trimmingCharacters(in: .whitespacesAndNewlines)
        switch self {
        case .opencode:
            // `--format json` yields clean text events; `--archived` keeps these runs out of the session list.
            var a = ["run"]
            if !m.isEmpty { a += ["-m", m] }
            a += ["--format", "json"]
            if !compat { a.append("--archived") }
            return a + [prompt]
        case .claude:
            // Prompt must precede the variadic --tools; no tools and no session file for a pure text task.
            var a = ["-p", prompt]
            if !m.isEmpty { a += ["--model", m] }
            return a + ["--no-session-persistence", "--tools", ""]
        case .codex:
            var a = ["exec", "--skip-git-repo-check", "--ephemeral", "-s", "read-only"]
            if !m.isEmpty { a += ["-m", m] }
            return a + [prompt]
        case .gemini:
            var a = ["-p", prompt]
            if !m.isEmpty { a += ["-m", m] }
            return a
        case .custom:
            return []
        }
    }

    /// Provider-specific extraction of the answer text from raw stdout (before generic cleaning).
    func extractText(from stdout: String) -> String {
        if self == .opencode, let text = AIOutputCleaner.openCodeJSONText(stdout) { return text }
        return stdout
    }
}

// MARK: - Settings

/// User preferences for AI commit messages, persisted in UserDefaults (shared with @AppStorage in Settings).
struct AISettings: Sendable, Equatable {
    var provider: AIProvider = .opencode
    var model: String = AIProvider.opencode.defaultModel
    var customCommand: String = ""
    var extraInstructions: String = ""
    var includeBody: Bool = true

    enum Keys {
        static let provider = "ai.provider"
        static let customCommand = "ai.customCommand"
        static let extraInstructions = "ai.extraInstructions"
        static let includeBody = "ai.includeBody"
        static func model(_ p: AIProvider) -> String { "ai.model.\(p.rawValue)" }
    }

    /// The saved model for a provider; falls back to the provider default until the user edits it.
    static func storedModel(for p: AIProvider, defaults: UserDefaults = .standard) -> String {
        defaults.string(forKey: Keys.model(p)) ?? p.defaultModel
    }

    static func load(_ defaults: UserDefaults = .standard) -> AISettings {
        let provider = defaults.string(forKey: Keys.provider).flatMap(AIProvider.init(rawValue:)) ?? .opencode
        return AISettings(provider: provider,
                          model: storedModel(for: provider, defaults: defaults),
                          customCommand: defaults.string(forKey: Keys.customCommand) ?? "",
                          extraInstructions: defaults.string(forKey: Keys.extraInstructions) ?? "",
                          includeBody: defaults.object(forKey: Keys.includeBody) as? Bool ?? true)
    }
}

// MARK: - Output cleaning

enum AIOutputCleaner {
    /// Removes CSI/OSC/other escape sequences and resolves carriage-return overwrites.
    static func stripANSI(_ s: String) -> String {
        let pattern = "\u{1B}\\[[0-?]*[ -/]*[@-~]|\u{1B}\\][^\u{07}\u{1B}]*(?:\u{07}|\u{1B}\\\\)|\u{1B}[@-Z\\\\-_]"
        let plain = s.replacingOccurrences(of: pattern, with: "", options: .regularExpression)
        return plain.replacingOccurrences(of: "\r\n", with: "\n")
            .components(separatedBy: "\n")
            .map { $0.components(separatedBy: "\r").last(where: { !$0.isEmpty }) ?? "" }
            .joined(separator: "\n")
    }

    /// Text of the final assistant step from `opencode run --format json` (JSON lines). Nil if none parse.
    static func openCodeJSONText(_ stdout: String) -> String? {
        var steps: [String] = []
        var current = ""
        var sawEvent = false
        for line in stdout.components(separatedBy: "\n") {
            guard line.hasPrefix("{"), let data = line.data(using: .utf8),
                  let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let type = obj["type"] as? String else { continue }
            sawEvent = true
            if type == "step_start", !current.isEmpty { steps.append(current); current = "" }
            if type == "text", let part = obj["part"] as? [String: Any], let t = part["text"] as? String { current += t }
        }
        if !current.isEmpty { steps.append(current) }
        guard sawEvent else { return nil }
        return steps.last
    }

    private static func isHeaderOrNoise(_ line: String) -> Bool {
        let t = line.trimmingCharacters(in: .whitespaces)
        if t.isEmpty { return true }
        // opencode: "> build · deepseek-v4.1-flash"
        if t.range(of: #"^>\s+\S+\s+·\s+.+$"#, options: .regularExpression) != nil { return true }
        if t.hasPrefix("Loaded cached credentials") { return true }
        if t.hasPrefix("Saving session") { return true }
        return false
    }

    /// Turns raw CLI output into just the commit message: strips ANSI, header lines, fences, quotes and preamble.
    static func clean(_ raw: String) -> String {
        var lines = stripANSI(raw).components(separatedBy: "\n")
        while let first = lines.first, isHeaderOrNoise(first) { lines.removeFirst() }
        var text = lines.joined(separator: "\n")

        // Prefer the content of a fenced block when the model wrapped its answer in one.
        if let re = try? NSRegularExpression(pattern: "```[A-Za-z0-9_+-]*[ \\t]*\\n(.*?)\\n?```", options: [.dotMatchesLineSeparators]),
           let m = re.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
           let r = Range(m.range(at: 1), in: text) {
            text = String(text[r])
        } else {
            // Unterminated or stray fence lines.
            text = text.components(separatedBy: "\n").filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("```") }.joined(separator: "\n")
        }
        text = text.trimmingCharacters(in: .whitespacesAndNewlines)

        // Conversational preamble ("Here is the commit message:").
        var parts = text.components(separatedBy: "\n")
        let preamble = #"^(?i)(here(?:'s| is| are)|sure|certainly|of course|okay|ok|this is|the commit message|commit message|generated commit message)\b.*:\s*$"#
        while let first = parts.first, first.range(of: preamble, options: .regularExpression) != nil
                || first.trimmingCharacters(in: .whitespaces).isEmpty && parts.count > 1 {
            parts.removeFirst()
        }
        if let first = parts.first {
            parts[0] = first.replacingOccurrences(of: #"^(?i)commit message\s*:\s*"#, with: "", options: .regularExpression)
        }
        text = parts.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)

        text = stripWrappingQuotes(text)

        // Trailing commentary paragraphs ("Note: ...") after the message.
        let paragraphs = text.components(separatedBy: "\n\n")
        if paragraphs.count > 1 {
            let chatter = #"^(?i)(note|notes|skipped|explanation|rationale|reasoning|why|risk)\b[^\n]*:"#
            if let idx = paragraphs.indices.dropFirst().first(where: { paragraphs[$0].range(of: chatter, options: .regularExpression) != nil }) {
                text = paragraphs[..<idx].joined(separator: "\n\n")
            }
        }

        // Tidy whitespace.
        text = text.components(separatedBy: "\n")
            .map { $0.replacingOccurrences(of: #"[ \t]+$"#, with: "", options: .regularExpression) }
            .joined(separator: "\n")
        text = text.replacingOccurrences(of: "\n{3,}", with: "\n\n", options: .regularExpression)
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func stripWrappingQuotes(_ s: String) -> String {
        let pairs: [(Character, Character)] = [("\"", "\""), ("'", "'"), ("`", "`"), ("\u{201C}", "\u{201D}")]
        guard s.count >= 2, let f = s.first, let l = s.last else { return s }
        for (open, close) in pairs where f == open && l == close {
            let inner = String(s.dropFirst().dropLast())
            if !inner.contains(open) && !inner.contains(close) {
                return inner.trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }
        return s
    }

    /// Applies the "include body" preference and wraps long body lines at `width`.
    static func finalize(_ message: String, includeBody: Bool, width: Int = 72) -> String {
        let lines = message.components(separatedBy: "\n")
        guard let subject = lines.first(where: { !$0.trimmingCharacters(in: .whitespaces).isEmpty }) else { return "" }
        guard includeBody else { return subject.trimmingCharacters(in: .whitespaces) }
        let body = lines.drop(while: { $0 != subject }).dropFirst()
        let wrapped = body.flatMap { wrap($0, width: width) }
        let bodyText = wrapped.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        return bodyText.isEmpty ? subject.trimmingCharacters(in: .whitespaces) : subject.trimmingCharacters(in: .whitespaces) + "\n\n" + bodyText
    }

    /// Greedy word wrap that keeps bullet indentation; indented (code-like) lines are left alone.
    static func wrap(_ line: String, width: Int) -> [String] {
        guard line.count > width, !line.hasPrefix(" "), !line.hasPrefix("\t") else { return [line] }
        var indent = ""
        if line.hasPrefix("- ") || line.hasPrefix("* ") { indent = "  " }
        var result: [String] = []
        var current = ""
        for word in line.split(separator: " ", omittingEmptySubsequences: true) {
            if current.isEmpty { current = String(word) }
            else if current.count + 1 + word.count <= width { current += " " + word }
            else { result.append(current); current = indent + word }
        }
        if !current.isEmpty { result.append(current) }
        return result
    }
}
