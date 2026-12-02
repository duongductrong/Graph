import XCTest
@testable import Graph

final class SyntaxHighlighterTests: XCTestCase {
    private let hl = TreeSitterHighlighter.shared

    private func tokens(_ lines: [String], _ lang: SyntaxLanguage) throws -> [[(String, SyntaxToken)]] {
        let spans = try XCTUnwrap(hl.highlight(lines: lines, language: lang))
        XCTAssertEqual(spans.count, lines.count)
        return zip(lines, spans).map { line, ss in
            let u = Array(line.utf16)
            return ss.map { (String(decoding: u[$0.start..<$0.end], as: UTF16.self), $0.token) }
        }
    }

    func testDetectsLanguageFromPath() {
        XCTAssertEqual(SyntaxLanguage.detect(path: "a/B.swift"), .swift)
        XCTAssertEqual(SyntaxLanguage.detect(path: "x.TSX"), .tsx)
        XCTAssertEqual(SyntaxLanguage.detect(path: "x.py"), .python)
        XCTAssertNil(SyntaxLanguage.detect(path: "README"))
    }

    func testSwiftKeywordsStringsAndComments() throws {
        let t = try tokens(["import Foundation", "func greet() -> String { \"hi\" } // note"], .swift)
        XCTAssertTrue(t[0].contains { $0.0 == "import" && $0.1 == .keyword })
        XCTAssertTrue(t[1].contains { $0.0 == "func" && $0.1 == .keyword })
        XCTAssertTrue(t[1].contains { $0.0.contains("hi") && $0.1 == .string })
        XCTAssertTrue(t[1].contains { $0.0.hasPrefix("// note") && $0.1 == .comment })
    }

    func testMultilineCommentIsSplitPerLine() throws {
        let t = try tokens(["/* one", "two", "three */ let x = 1"], .swift)
        XCTAssertTrue(t[0].contains { $0.1 == .comment })
        XCTAssertTrue(t[1].contains { $0.0 == "two" && $0.1 == .comment })
        XCTAssertTrue(t[2].contains { $0.0.hasPrefix("three") && $0.1 == .comment })
        XCTAssertTrue(t[2].contains { $0.0 == "let" && $0.1 == .keyword })
    }

    func testOffsetsStayAlignedAfterEmoji() throws {
        let t = try tokens(["let s = \"😀 é\"; let n = 42"], .swift)
        XCTAssertTrue(t[0].contains { $0.0.contains("😀") && $0.1 == .string })
        XCTAssertTrue(t[0].contains { $0.0 == "42" && $0.1 == .number })
    }

    func testPythonTypeScriptJavaScript() throws {
        let py = try tokens(["def f(x):", "    return \"a\"  # c"], .python)
        XCTAssertTrue(py[0].contains { $0.0 == "def" && $0.1 == .keyword })
        XCTAssertTrue(py[1].contains { $0.0.hasPrefix("# c") && $0.1 == .comment })
        let ts = try tokens(["interface A { x: number }", "const y: string = `t`"], .typescript)
        XCTAssertTrue(ts[0].contains { $0.0 == "interface" && $0.1 == .keyword })
        XCTAssertTrue(ts[1].contains { $0.0 == "const" && $0.1 == .keyword })
        let js = try tokens(["export default function f() { return 1 }"], .javascript)
        XCTAssertTrue(js[0].contains { $0.0 == "function" && $0.1 == .keyword })
        let tsx = try tokens(["const a = <div className=\"x\">hi</div>"], .tsx)
        XCTAssertFalse(tsx[0].isEmpty)
    }

    func testLimitsReturnNil() {
        XCTAssertNil(hl.highlight(lines: [String(repeating: "a", count: SyntaxLimits.maxLineLength + 1)], language: .swift))
        XCTAssertNil(hl.highlight(lines: [], language: .swift))
    }

    func testLargeFileTiming() throws {
        let block = ["import Foundation", "", "struct Item: Hashable {", "    let id: Int", "    var name: String = \"x\"",
                     "    func run(_ n: Int) -> Int { n * 2 } // c", "}", ""]
        let lines = (0..<625).flatMap { _ in block }   // 5,000 lines
        _ = hl.highlight(lines: ["let a = 1"], language: .swift)   // warm-up: loads grammar + query
        let t0 = Date()
        let r = try XCTUnwrap(hl.highlight(lines: lines, language: .swift))
        let ms = Date().timeIntervalSince(t0) * 1000
        print("SPIKE swift 5000 lines: \(Int(ms)) ms, spans=\(r.reduce(0) { $0 + $1.count })")
        XCTAssertLessThan(ms, 1500)
    }
}

final class SyntaxDiffIntegrationTests: XCTestCase {
    func testDocumentCarriesSyntaxPerCell() {
        let old = ["let a = 1", "let b = 2"], new = ["let a = 1", "let b = 3"]
        let hl = TreeSitterHighlighter.shared
        let os = hl.highlight(lines: old, language: .swift), ns = hl.highlight(lines: new, language: .swift)
        let ops = LineDiff.diffLines(old, new, ignoreWhitespace: false)
        let doc = DiffDocument.build(old: old, new: new, ops: ops, oldSyntax: os, newSyntax: ns)
        let rows = doc.sideBySide.rows
        XCTAssertEqual(rows.count, 2)
        XCTAssertEqual(rows[0].left?.syntax, os?[0])           // unchanged row
        XCTAssertEqual(rows[1].left?.syntax, os?[1])           // modified: old side
        XCTAssertEqual(rows[1].right?.syntax, ns?[1])          // modified: new side
        XCTAssertTrue(rows[1].right?.syntax?.contains { $0.token == .keyword } == true)
    }

    func testNoSyntaxByDefault() {
        let ops = LineDiff.diffLines(["a"], ["b"], ignoreWhitespace: false)
        let doc = DiffDocument.build(old: ["a"], new: ["b"], ops: ops)
        XCTAssertNil(doc.sideBySide.rows[0].left?.syntax)
    }
}
