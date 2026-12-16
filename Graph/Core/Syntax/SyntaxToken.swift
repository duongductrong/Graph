import Foundation

/// Shared theme roles. Query scopes are resolved from the most specific name to its parents.
/// Control captures such as `local.*` and `injection.*` never become visible text roles.
enum SyntaxToken: UInt8, CaseIterable, Sendable {
    case keyword, string, comment, number, type, function, property, constant, attribute, tag
    case `operator`, punctuation
    case variable, parameter, builtin, escape, regexp, heading, link, emphasis, plain

    private static let scopes: [String: SyntaxToken] = [
        "keyword": .keyword, "conditional": .keyword, "repeat": .keyword,
        "include": .keyword, "exception": .keyword, "storageclass": .keyword,
        "storage": .keyword, "define": .keyword, "preproc": .keyword,
        "string": .string, "character": .string, "string.escape": .escape, "escape": .escape,
        "string.regex": .regexp, "string.regexp": .regexp, "regex": .regexp,
        "string.special.key": .property, "comment": .comment,
        "number": .number, "float": .number, "boolean": .constant,
        "type": .type, "constructor": .type, "module": .type, "namespace": .type,
        "function": .function, "method": .function,
        "property": .property, "field": .property, "variable.member": .property,
        "variable": .variable, "variable.parameter": .parameter, "parameter": .parameter,
        "variable.builtin": .builtin, "function.builtin": .builtin,
        "constant": .constant, "attribute": .attribute, "annotation": .attribute, "label": .attribute,
        "tag": .tag, "tag.attribute": .attribute, "operator": .operator, "punctuation": .punctuation,
        "text.title": .heading, "markup.heading": .heading,
        "text.uri": .link, "text.reference": .link, "markup.link": .link,
        "text.literal": .string, "markup.raw": .string,
        "text.emphasis": .emphasis, "text.strong": .emphasis,
        "markup.italic": .emphasis, "markup.bold": .emphasis, "markup.strikethrough": .emphasis,
        "none": .plain, "embedded": .plain,
    ]

    static func from(captureName name: String) -> SyntaxToken? {
        var scope = name
        while !scope.isEmpty {
            if let token = scopes[scope] { return token }
            guard let dot = scope.lastIndex(of: ".") else { return nil }
            scope = String(scope[..<dot])
        }
        return nil
    }
}

/// A highlighted run inside one line (UTF-16 offsets).
struct SyntaxSpan: Hashable, Sendable {
    var start: Int
    var length: Int
    var token: SyntaxToken
    var end: Int { start + length }
}
