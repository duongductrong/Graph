import XCTest
@testable import Graph

final class DiffSearchAndSelectionTests: XCTestCase {
    private func sampleDocument() -> DiffDocument {
        let old = [
            "func greet(name: String) {",
            "    let greeting = \"Hello\"",
            "    print(greeting)",
            "    return",
            "}",
        ]
        let new = [
            "func greet(name: String) {",
            "    let greeting = \"Hello, \\(name)\"",
            "    print(greeting)",
            "    let greetingCount = 1",
            "    return",
            "}",
        ]
        let ops = LineDiff.diff(old, new)
        return DiffDocument.build(old: old, new: new, ops: ops, context: 1, minimumCollapse: 100)
    }

    func testSearchCaseInsensitiveAndWholeWordSideBySide() {
        let doc = sampleDocument()
        let all = DiffSearch.search(query: "greeting", in: doc.sideBySide, sideBySide: true, caseSensitive: false, wholeWord: false)
        // Row 1 left & right, Row 2 left & right, Row 3 right (`greetingCount`)
        XCTAssertEqual(all.count, 5)
        XCTAssertEqual(all.matches(forRow: 1).count, 2)
        XCTAssertEqual(all.matches(forRow: 3).count, 1)

        let whole = DiffSearch.search(query: "greeting", in: doc.sideBySide, sideBySide: true, caseSensitive: false, wholeWord: true)
        // Excludes `greetingCount`
        XCTAssertEqual(whole.count, 4)
        XCTAssertEqual(whole.matches(forRow: 3).count, 0)

        let caseSensitive = DiffSearch.search(query: "Greeting", in: doc.sideBySide, sideBySide: true, caseSensitive: true, wholeWord: false)
        XCTAssertTrue(caseSensitive.isEmpty)
    }

    func testSearchUnifiedDoesNotDuplicateUnchangedLines() {
        let doc = sampleDocument()
        let res = DiffSearch.search(query: "print(greeting)", in: doc.unified, sideBySide: false)
        XCTAssertEqual(res.count, 1)
    }

    func testExtractTextSideBySideIsolatesChosenPane() {
        let doc = sampleDocument()
        let sel = DiffTextSelection(
            scope: .sideBySide(.right),
            anchor: DiffTextPosition(rowIndex: 1, column: 8),
            head: DiffTextPosition(rowIndex: 3, column: 21)
        )
        let extracted = sel.extractText(from: doc.sideBySide)
        XCTAssertEqual(extracted, "greeting = \"Hello, \\(name)\"\n    print(greeting)\n    let greetingCount")
        XCTAssertNil(sel.range(forRow: 1, side: .left, textLength: 26))
        XCTAssertEqual(sel.range(forRow: 1, side: .right, textLength: 36), 8..<36)
    }

    func testExtractTextHandlesReversedSelectionAndWordSelection() {
        let doc = sampleDocument()
        let sel = DiffTextSelection(
            scope: .unified,
            anchor: DiffTextPosition(rowIndex: 0, column: 10),
            head: DiffTextPosition(rowIndex: 0, column: 5)
        )
        XCTAssertEqual(sel.extractText(from: doc.unified), "greet")

        let word = DiffTextSelection.wordRange(at: 7, in: "func greet(name: String)")
        XCTAssertEqual(word, 5..<10)
    }

    @MainActor
    func testViewModelSearchRevealsCollapsedFold() {
        let old = (1...25).map { "line \($0)" }
        var new = old
        new[0] = "changed 1"
        new[24] = "changed 25"
        let doc = DiffDocument.build(old: old, new: new, ops: LineDiff.diff(old, new), context: 2, minimumCollapse: 4)
        XCTAssertFalse(doc.sideBySide.collapsible.isEmpty)

        let res = DiffSearch.search(query: "line 12", in: doc.sideBySide, sideBySide: true)
        XCTAssertEqual(res.count, 2) // left and right on row 11
        let targetRow = res.matches[0].rowIndex
        let foldIdx = doc.sideBySide.collapsible.firstIndex(where: { $0.contains(targetRow) })
        XCTAssertNotNil(foldIdx)
    }
}
