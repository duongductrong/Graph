import Foundation

/// Produces per-line syntax spans for a whole file.
protocol SyntaxHighlighter: Sendable {
    /// `lines` are display lines (already tab-expanded). Returns one span list per line, or `nil`
    /// when the file can't be highlighted (unsupported, too large, parse timed out).
    func highlight(lines: [String], language: SyntaxLanguage) -> [[SyntaxSpan]]?
}

enum SyntaxLimits {
    static let maxLines = 20_000
    static let maxLineLength = 4_000
    static let maxUTF16 = 2_000_000
    static let parseTimeout: TimeInterval = 1.5
}

/// User preference for syntax highlighting (shared with @AppStorage in Settings).
enum SyntaxSettings {
    static let enabledKey = "syntax.enabled"
    static var isEnabled: Bool { UserDefaults.standard.object(forKey: enabledKey) as? Bool ?? true }
}
