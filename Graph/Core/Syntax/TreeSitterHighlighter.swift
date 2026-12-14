import Foundation
import SwiftTreeSitter
import TreeSitterSwift
import TreeSitterPython
import TreeSitterTypeScript
import TreeSitterTSX
import TreeSitterJavaScript

/// Tree-sitter backed highlighter. Parsers are created per call; compiled queries are cached.
final class TreeSitterHighlighter: SyntaxHighlighter, @unchecked Sendable {
    static let shared = TreeSitterHighlighter()

    private struct Grammar {
        let language: Language
        let query: Query
        /// Pre-resolved `SyntaxToken` indexed by Tree-sitter capture ID, avoiding per-capture string joins.
        let tokensByCaptureIndex: [SyntaxToken?]
    }

    private let lock = NSLock()
    private var grammars: [SyntaxLanguage: Grammar] = [:]
    private var failed: Set<SyntaxLanguage> = []

    // MARK: SyntaxHighlighter

    func highlight(lines: [String], language: SyntaxLanguage) -> [[SyntaxSpan]]? {
        guard !lines.isEmpty, lines.count <= SyntaxLimits.maxLines else { return nil }
        var total = 0
        for l in lines {
            let n = l.utf16.count
            if n > SyntaxLimits.maxLineLength { return nil }
            total += n + 1
        }
        guard total <= SyntaxLimits.maxUTF16, let grammar = grammar(for: language) else { return nil }

        let text = lines.joined(separator: "\n")
        let parser = Parser()
        parser.timeout = SyntaxLimits.parseTimeout
        do { try parser.setLanguage(grammar.language) } catch { return nil }
        guard let tree = parser.parse(text) else { return nil }

        // Paint one token per UTF-16 unit; later patterns (and later captures in the same pattern) override earlier ones.
        // Tracking the winning pattern index per unit in-place avoids collecting and sorting hundreds of thousands of captures.
        var paint = [UInt8](repeating: 0xFF, count: total)
        var bestPattern = [UInt16](repeating: 0, count: total)
        let cursor = grammar.query.execute(in: tree)
        let tokensByCaptureIndex = grammar.tokensByCaptureIndex
        paint.withUnsafeMutableBufferPointer { paintBuf in
            bestPattern.withUnsafeMutableBufferPointer { patBuf in
                for match in cursor.resolve(with: Predicate.Context(string: text)) {
                    let patRank = UInt16(min(Int(UInt16.max), match.patternIndex + 1))
                    for capture in match.captures {
                        let idx = capture.index
                        guard idx >= 0, idx < tokensByCaptureIndex.count, let token = tokensByCaptureIndex[idx] else { continue }
                        let lo = max(0, capture.range.location)
                        let hi = min(total, capture.range.location + capture.range.length)
                        guard lo < hi else { continue }
                        let raw = token.rawValue
                        for i in lo..<hi where patRank >= patBuf[i] {
                            patBuf[i] = patRank
                            paintBuf[i] = raw
                        }
                    }
                }
            }
        }

        // Cut the painted buffer into per-line runs.
        var result: [[SyntaxSpan]] = []
        result.reserveCapacity(lines.count)
        var offset = 0
        for l in lines {
            let n = l.utf16.count
            var spans: [SyntaxSpan] = []
            var i = 0
            while i < n {
                let v = paint[offset + i]
                var j = i + 1
                while j < n, paint[offset + j] == v { j += 1 }
                if v != 0xFF, let token = SyntaxToken(rawValue: v) {
                    spans.append(SyntaxSpan(start: i, length: j - i, token: token))
                }
                i = j
            }
            result.append(spans)
            offset += n + 1
        }
        return result
    }

    // MARK: Grammars

    private func grammar(for lang: SyntaxLanguage) -> Grammar? {
        lock.lock(); defer { lock.unlock() }
        if let g = grammars[lang] { return g }
        if failed.contains(lang) { return nil }
        guard let g = Self.load(lang) else { failed.insert(lang); return nil }
        grammars[lang] = g
        return g
    }

    private static func load(_ lang: SyntaxLanguage) -> Grammar? {
        let language: Language
        var bundles: [String]
        switch lang {
        case .swift:
            language = Language(tree_sitter_swift()); bundles = ["TreeSitterSwift"]
        case .python:
            language = Language(tree_sitter_python()); bundles = ["TreeSitterPython"]
        case .typescript:
            language = Language(tree_sitter_typescript()); bundles = ["TreeSitterJavaScript", "TreeSitterTypeScript"]
        case .tsx:
            language = Language(tree_sitter_tsx()); bundles = ["TreeSitterJavaScript", "TreeSitterTypeScript"]
        case .javascript:
            language = Language(tree_sitter_javascript()); bundles = ["TreeSitterJavaScript"]
        }
        // TypeScript's highlights only add to JavaScript's, so concatenate base + own.
        var data = Data()
        for b in bundles {
            guard let url = highlightsURL(bundle: "\(b)_\(b)") else { continue }
            if let d = try? Data(contentsOf: url) { data.append(d); data.append(Data("\n".utf8)) }
        }
        guard !data.isEmpty, let query = try? Query(language: language, data: data) else { return nil }
        let tokensByCaptureIndex: [SyntaxToken?] = (0..<query.captureCount).map { idx in
            query.captureName(for: idx).flatMap(SyntaxToken.from(captureName:))
        }
        return Grammar(language: language, query: query, tokensByCaptureIndex: tokensByCaptureIndex)
    }

    private static func highlightsURL(bundle name: String) -> URL? {
        let candidates = [Bundle.main.resourceURL, Bundle(for: TreeSitterHighlighter.self).resourceURL]
        for base in candidates.compactMap({ $0 }) {
            let url = base.appendingPathComponent("\(name).bundle/queries/highlights.scm")
            if FileManager.default.isReadableFile(atPath: url.path) { return url }
            let flat = base.appendingPathComponent("\(name).bundle/Contents/Resources/queries/highlights.scm")
            if FileManager.default.isReadableFile(atPath: flat.path) { return flat }
        }
        return nil
    }
}
