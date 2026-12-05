import XCTest
import AppKit
import SwiftUI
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

    @MainActor
    func testDiffTableCursorStatesAcrossRegions() throws {
        let doc = sampleDocument()
        let repo = GitRepository(url: URL(fileURLWithPath: "/tmp"))
        let model = DiffViewModel(repo: repo, source: .workingTree(path: "Sample.swift"), hunkEditing: false)
        let snapshot = DiffTableSnapshot(
            document: doc,
            version: 1,
            mode: .sideBySide,
            expanded: [],
            wrap: false,
            horizontalOffset: 0,
            currentChange: 0,
            scrollRequest: 0,
            hunkEntries: [:]
        )

        let view = DiffTableView(snapshot: snapshot, model: model)
        let hv = NSHostingView(rootView: view)
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 900, height: 400),
            styleMask: [.titled, .resizable],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        window.animationBehavior = .none
        window.contentView = hv
        window.orderBack(nil)
        defer { window.close() }

        hv.layoutSubtreeIfNeeded()
        hv.displayIfNeeded()

        func findTable(in root: NSView) -> DiffNSTableView? {
            if let t = root as? DiffNSTableView { return t }
            for sub in root.subviews {
                if let t = findTable(in: sub) { return t }
            }
            return nil
        }

        let table = try XCTUnwrap(findTable(in: hv))
        let coordinator = try XCTUnwrap(table.coordinator)
        XCTAssertGreaterThanOrEqual(table.numberOfRows, 5)

        let row0Rect = table.rect(ofRow: 0)
        let geom = DiffRowGeometry(style: snapshot.style, width: row0Rect.width)

        func cursorAt(tableX: CGFloat, tableY: CGFloat) -> NSCursor {
            let windowPoint = table.convert(NSPoint(x: tableX, y: tableY), to: nil)
            return coordinator.cursor(atWindowPoint: windowPoint)
        }

        // Code area on left & right panes shows I-beam cursor.
        XCTAssertTrue(cursorAt(tableX: geom.sideBySideCodeMinX(for: .a) + 20, tableY: row0Rect.midY) === NSCursor.iBeam)
        XCTAssertTrue(cursorAt(tableX: geom.sideBySideCodeMinX(for: .b) + 20, tableY: row0Rect.midY) === NSCursor.iBeam)

        // Center connector ribbon shows default arrow cursor.
        let connectorMidX = (geom.sideBySideLeftPane.maxX + geom.sideBySideRightPane.minX) / 2
        XCTAssertTrue(cursorAt(tableX: connectorMidX, tableY: row0Rect.midY) === NSCursor.arrow)

        // Read-only gutter shows default arrow cursor.
        XCTAssertTrue(cursorAt(tableX: 8, tableY: row0Rect.midY) === NSCursor.arrow)

        // Row 3 is an added line on right (`greetingCount`) with an empty placeholder on the left.
        let row3Rect = table.rect(ofRow: 3)
        XCTAssertTrue(cursorAt(tableX: geom.sideBySideCodeMinX(for: .a) + 20, tableY: row3Rect.midY) === NSCursor.arrow)
        XCTAssertTrue(cursorAt(tableX: geom.sideBySideCodeMinX(for: .b) + 20, tableY: row3Rect.midY) === NSCursor.iBeam)

        // Empty area below the last row shows default arrow cursor.
        let lastRowRect = table.rect(ofRow: table.numberOfRows - 1)
        XCTAssertTrue(cursorAt(tableX: geom.sideBySideCodeMinX(for: .a) + 20, tableY: lastRowRect.maxY + 12) === NSCursor.arrow)
    }
}
