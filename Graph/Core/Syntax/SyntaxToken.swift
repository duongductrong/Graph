import Foundation

/// Semantic category of a highlighted run of source text.
///
/// Tree-sitter capture names (`@keyword.control`, `@string.escape`, ...) are folded into this
/// small set so the palette only has to colour a handful of meanings.
enum SyntaxToken: UInt8, CaseIterable, Sendable {
    case keyword
    case string
    case comment
    case number
    case type
    case function
    case property
    case constant
    case attribute
    case tag
    case `operator`
    case punctuation

    /// Maps a capture name such as `keyword.function` or `string.special` to a token.
    /// Returns `nil` for captures that carry no colour (`spell`, `none`, `local.*`, ...).
    static func from(captureName name: String) -> SyntaxToken? {
        let head = name.split(separator: ".", maxSplits: 1).first.map(String.init) ?? name
        switch head {
        case "keyword", "conditional", "repeat", "include", "exception", "storageclass", "define":
            return .keyword
        case "string", "character": return .string
        case "comment": return .comment
        case "number", "float": return .number
        case "boolean": return .constant
        case "type", "constructor", "module", "namespace": return .type
        case "function", "method": return .function
        case "property", "field", "variable" where name.contains("member"): return .property
        case "constant": return .constant
        case "attribute", "annotation", "label": return .attribute
        case "tag": return .tag
        case "operator": return .operator
        case "punctuation": return .punctuation
        case "escape": return .string
        default: return nil
        }
    }
}

/// A highlighted run inside one display line (UTF-16 offsets into the line's text).
struct SyntaxSpan: Hashable, Sendable {
    var start: Int
    var length: Int
    var token: SyntaxToken
    var end: Int { start + length }
}
