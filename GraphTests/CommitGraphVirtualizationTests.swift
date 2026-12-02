import XCTest
import SwiftUI
import AppKit
@testable import Graph

@MainActor
final class CommitGraphVirtualizationTests: XCTestCase {
    private func makeCommit(
        _ id: String,
        parents: [String] = [],
        author: String = "Trong Duong",
        email: String = "trong@example.com",
        subject: String = "commit",
        refs: [GitRef] = []
    ) -> Commit {
        Commit(
            id: id,
            parents: parents,
            authorName: author,
            authorEmail: email,
            date: Date(timeIntervalSince1970: 1_700_000_000),
            subject: subject,
            body: "",
            refs: refs
        )
    }

    private func makeLinearHistory(count: Int) -> HistoryModel {
        var commits: [Commit] = []
        commits.reserveCapacity(count)
        for i in 0..<count {
            let sha = String(format: "%040x", count - i)
            let parent = i + 1 < count ? [String(format: "%040x", count - i - 1)] : []
            let author = i % 3 == 0 ? "Trong Duong" : (i % 3 == 1 ? "Matt Van Horn" : "github-actions[bot]")
            commits.append(makeCommit(
                sha,
                parents: parent,
                author: author,
                email: "dev\(i % 3)@example.com",
                subject: i % 10 == 0 ? "feat: implement module \(i)" : "fix: polish item \(i)"
            ))
        }
        return HistoryModel.build(commits: commits, head: commits.first?.id, paletteSize: Palette.lanes.count)
    }

    func testProjectionReusesHistoryAndCachesNoOpUpdates() {
        let history = makeLinearHistory(count: 100)
        var projection = CommitGraphProjection()

        projection.update(history: history, historyVersion: 1, rawSearchText: "")
        XCTAssertFalse(projection.isSearching)
        XCTAssertEqual(projection.commits.count, 100)
        XCTAssertEqual(projection.indexByID[history.rows[42].id], 42)
        let v1 = projection.commitsVersion

        // Same version and normalized query: must be a no-op (version does not bump).
        projection.update(history: history, historyVersion: 1, rawSearchText: "   ")
        XCTAssertEqual(projection.commitsVersion, v1)
    }

    func testProjectionSearchIncrementalNarrowingAndWidening() {
        let history = makeLinearHistory(count: 200)
        var projection = CommitGraphProjection()
        projection.update(history: history, historyVersion: 1, rawSearchText: "")

        // Search by subject prefix
        projection.update(history: history, historyVersion: 1, rawSearchText: "  FEAT: ")
        XCTAssertTrue(projection.isSearching)
        XCTAssertEqual(projection.commits.count, 20)
        XCTAssertEqual(projection.indexByID.count, 20)
        for (idx, row) in projection.commits.enumerated() {
            XCTAssertEqual(projection.indexByID[row.id], idx)
            XCTAssertTrue(row.commit.subject.lowercased().contains("feat:"))
        }

        // Incremental narrowing (same history, new query starts with previous)
        projection.update(history: history, historyVersion: 1, rawSearchText: "feat: implement module 10")
        XCTAssertEqual(projection.commits.map(\.commit.subject), [
            "feat: implement module 10",
            "feat: implement module 100",
        ])

        // Widening back
        projection.update(history: history, historyVersion: 1, rawSearchText: "matt van horn")
        XCTAssertEqual(projection.commits.count, 67)

        // Clearing search restores full history
        projection.update(history: history, historyVersion: 1, rawSearchText: "")
        XCTAssertFalse(projection.isSearching)
        XCTAssertEqual(projection.commits.count, 200)
    }

    func testSnapshotRowMappingWithAndWithoutUncommittedRow() {
        let history = makeLinearHistory(count: 5)
        let cols = ColumnLayout(showGraph: true, graphWidth: 56, showDate: true, showAuthor: true)

        let clean = CommitGraphTableSnapshot(
            commits: history.rows,
            commitsVersion: 1,
            indexByID: history.indexByID,
            uncommitted: nil,
            columns: cols,
            selectedCommitID: nil,
            headSHA: history.head,
            scrollRequest: nil,
            focusListToken: 0
        )
        XCTAssertEqual(clean.totalRowCount, 5)
        XCTAssertEqual(clean.tableRow(forCommitID: history.rows[0].id), 0)
        XCTAssertEqual(clean.tableRow(forCommitID: history.rows[4].id), 4)
        XCTAssertEqual(clean.commit(atTableRow: 0)?.id, history.rows[0].id)
        XCTAssertNil(clean.commit(atTableRow: -1))
        XCTAssertNil(clean.commit(atTableRow: 5))

        let dirty = CommitGraphTableSnapshot(
            commits: history.rows,
            commitsVersion: 1,
            indexByID: history.indexByID,
            uncommitted: UncommittedRowInfo(count: 3, headLane: 0, colorIndex: 0, connectsToHead: true),
            columns: cols,
            selectedCommitID: nil,
            headSHA: history.head,
            scrollRequest: nil,
            focusListToken: 0
        )
        XCTAssertEqual(dirty.totalRowCount, 6)
        XCTAssertEqual(dirty.tableRow(forCommitID: history.rows[0].id), 1)
        XCTAssertEqual(dirty.tableRow(forCommitID: history.rows[4].id), 5)
        XCTAssertNil(dirty.commit(atTableRow: 0))
        XCTAssertEqual(dirty.commit(atTableRow: 1)?.id, history.rows[0].id)
        XCTAssertEqual(dirty.commit(atTableRow: 5)?.id, history.rows[4].id)
        XCTAssertNil(dirty.commit(atTableRow: 6))
    }

    func testHistoryModelPrecomputesAvatarMetadata() {
        let commits = [
            makeCommit("a", author: "Trong Duong"),
            makeCommit("b", author: "Single"),
            makeCommit("c", author: ""),
        ]
        let model = HistoryModel.build(commits: commits, head: "a", paletteSize: Palette.lanes.count)
        XCTAssertEqual(model.rows[0].authorInitials, AvatarView.initials(for: "Trong Duong"))
        XCTAssertEqual(model.rows[0].authorColorIndex, AvatarView.colorIndex(for: "Trong Duong"))
        XCTAssertEqual(model.rows[1].authorInitials, "S")
        XCTAssertEqual(model.rows[2].authorInitials, "?")
    }

    func testLargeHistoryRecyclesBoundedCellPoolAcrossScroll() {
        let history = makeLinearHistory(count: 5000)
        let cols = ColumnLayout(showGraph: true, graphWidth: 70, showDate: true, showAuthor: true)
        var selectedID: String? = history.rows[0].id
        var clickedUncommitted = false
        var checkedOut: [String] = []

        let snapshot = CommitGraphTableSnapshot(
            commits: history.rows,
            commitsVersion: 1,
            indexByID: history.indexByID,
            uncommitted: UncommittedRowInfo(count: 2, headLane: 0, colorIndex: 0, connectsToHead: true),
            columns: cols,
            selectedCommitID: selectedID,
            headSHA: history.head,
            scrollRequest: nil,
            focusListToken: 0
        )
        let actions = CommitGraphTableActions(
            onSelectUncommitted: { clickedUncommitted = true },
            onClickCommit: { selectedID = $0 },
            onMoveSelection: { selectedID = $0 },
            onToggleInspectorOrSelectFirst: {},
            onEscape: { false },
            onCheckoutDetached: { _ in },
            onCheckoutBadge: { badge, _ in checkedOut.append(badge.label) },
            onCreateBranch: { _ in },
            onCreateTag: { _ in },
            onCherryPick: { _ in },
            onRevert: { _ in },
            onReset: { _, _ in },
            onHardReset: { _ in },
            onUndoLastCommit: {},
            onCopy: { _ in }
        )

        let view = CommitGraphTableView(snapshot: snapshot, actions: actions)
        let hv = NSHostingView(rootView: view)
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1000, height: 650),
            styleMask: [.titled, .resizable],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        window.animationBehavior = .none
        window.contentView = hv
        window.orderBack(nil)
        defer { window.close() }

        func settle() {
            for _ in 0..<3 {
                RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.004))
                hv.layoutSubtreeIfNeeded()
                hv.displayIfNeeded()
            }
        }
        settle()

        guard let scrollView = findView(ofType: NSScrollView.self, in: hv),
              let tableView = scrollView.documentView as? GraphTableView else {
            return XCTFail("Expected virtualized GraphTableView inside NSScrollView")
        }

        XCTAssertEqual(tableView.numberOfRows, 5001)

        func liveCellCount() -> Int {
            countViews(ofType: CommitGraphCellView.self, in: tableView)
        }

        let initialCells = liveCellCount()
        XCTAssertGreaterThan(initialCells, 10)
        XCTAssertLessThan(initialCells, 80, "Only viewport + small overdraw cells should exist for 5,000 rows")

        // Scroll through the entire 5,000-row table and verify cells are recycled, never accumulating.
        let maxY = max(0, tableView.frame.height - scrollView.contentView.bounds.height)
        for fraction in [0.1, 0.25, 0.5, 0.75, 1.0, 0.0] as [CGFloat] {
            scrollView.contentView.scroll(to: NSPoint(x: 0, y: maxY * fraction))
            scrollView.reflectScrolledClipView(scrollView.contentView)
            hv.layoutSubtreeIfNeeded()
            hv.displayIfNeeded()
            XCTAssertLessThan(liveCellCount(), 80, "Cell pool must stay bounded at scroll fraction \(fraction)")
        }

        // Verify uncommitted row click, commit row click, arrow navigation, and context menu.
        let rowWidth = tableView.bounds.width
        let subjectPoint = CGPoint(x: rowWidth * 0.5, y: 13)
        tableView.onRowClick?(0, subjectPoint, rowWidth, 1)
        XCTAssertTrue(clickedUncommitted)

        tableView.onRowClick?(3, subjectPoint, rowWidth, 1)
        XCTAssertEqual(selectedID, history.rows[2].id)

        // Row 1 is HEAD and carries a badge at the start of the description column: clicking it neither selects
        // the commit (which would open the inspector) nor checks out until the second click.
        let badgePoint = CGPoint(x: cols.graphWidth + 4 + 8, y: 13)
        tableView.onRowClick?(1, badgePoint, rowWidth, 1)
        XCTAssertEqual(selectedID, history.rows[2].id)
        XCTAssertTrue(checkedOut.isEmpty)
        tableView.onRowClick?(1, badgePoint, rowWidth, 2)
        XCTAssertEqual(selectedID, history.rows[2].id)
        XCTAssertEqual(checkedOut, ["HEAD"])

        // Context menu exists for commit rows and is nil for the uncommitted row.
        XCTAssertNil(tableView.onBuildContextMenu?(0))
        let headMenu = tableView.onBuildContextMenu?(1)
        XCTAssertNotNil(headMenu)
        XCTAssertTrue(headMenu?.items.contains(where: { $0.title == "Undo Last Commit" }) == true)
        let nonHeadMenu = tableView.onBuildContextMenu?(2)
        XCTAssertNotNil(nonHeadMenu)
        XCTAssertFalse(nonHeadMenu?.items.contains(where: { $0.title == "Undo Last Commit" }) == true)
    }

    private func findView<T: NSView>(ofType type: T.Type, in root: NSView) -> T? {
        if let match = root as? T { return match }
        for sub in root.subviews {
            if let found = findView(ofType: type, in: sub) { return found }
        }
        return nil
    }

    private func countViews<T: NSView>(ofType type: T.Type, in root: NSView) -> Int {
        var total = (root is T) ? 1 : 0
        for sub in root.subviews { total += countViews(ofType: type, in: sub) }
        return total
    }
}
