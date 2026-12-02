import Foundation

/// Languages with a bundled Tree-sitter grammar.
enum SyntaxLanguage: String, CaseIterable, Sendable {
    case swift
    case python
    case typescript
    case tsx
    case javascript

    /// Picks a language from a file path; `nil` when the file isn't supported.
    static func detect(path: String) -> SyntaxLanguage? {
        let ext = (path as NSString).pathExtension.lowercased()
        switch ext {
        case "swift": return .swift
        case "py", "pyi", "pyw": return .python
        case "ts", "mts", "cts": return .typescript
        case "tsx": return .tsx
        case "js", "jsx", "mjs", "cjs": return .javascript
        default: return nil
        }
    }
}
