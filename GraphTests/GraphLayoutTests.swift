import XCTest
@testable import Graph

final class GraphLayoutTests: XCTestCase {
    private func c(_ id: String, _ parents: [String] = []) -> Commit {
        Commit(id: id, parents: parents, authorName: "T", authorEmail: "t@t", date: Date(), subject: id, body: "")
    }

    func testLinearHistoryStaysInOneLane() {
        let layout = GraphLayout.compute([c("C", ["B"]), c("B", ["A"]), c("A")])
        XCTAssertEqual(layout.rows.map(\.nodeLane), [0, 0, 0])
        XCTAssertEqual(layout.maxLanes, 1)
        XCTAssertEqual(Set(layout.rows.map(\.colorIndex)).count, 1)
        // Tip: only a lower line. Middle: upper + lower. Root: only upper.
        XCTAssertEqual(layout.rows[0].segments.map(\.part), [.lower])
        XCTAssertEqual(layout.rows[1].segments.map(\.part), [.upper, .lower])
        XCTAssertEqual(layout.rows[2].segments.map(\.part), [.upper])
    }

    func testBranchAndMerge() {
        // M merges B2 (first parent) and F1 (feature) which both descend from B1.
        let commits = [c("M", ["B2", "F1"]), c("F1", ["B1"]), c("B2", ["B1"]), c("B1", ["R"]), c("R")]
        let layout = GraphLayout.compute(commits)
        XCTAssertEqual(layout.rows.map(\.nodeLane), [0, 1, 0, 0, 0])
        XCTAssertEqual(layout.maxLanes, 2)

        // Merge row: straight lower line on lane 0 and a curve to lane 1 with a different color.
        let m = layout.rows[0]
        XCTAssertTrue(m.isMerge)
        let lowers = m.segments.filter { $0.part == .lower }
        XCTAssertEqual(lowers.count, 2)
        XCTAssertEqual(lowers.first { $0.toLane == 1 }?.fromLane, 0)
        XCTAssertNotEqual(lowers[0].colorIndex, lowers[1].colorIndex)

        // F1 row: lane 0 passes through, lane 1 holds the node.
        let f = layout.rows[1]
        XCTAssertTrue(f.segments.contains { $0.part == .full && $0.fromLane == 0 })
        XCTAssertEqual(f.nodeLane, 1)

        // B1 joins both lanes: two upper segments ending at lane 0.
        let b1 = layout.rows[3]
        let uppers = b1.segments.filter { $0.part == .upper }
        XCTAssertEqual(Set(uppers.map(\.fromLane)), [0, 1])
        XCTAssertTrue(uppers.allSatisfy { $0.toLane == 0 })

        // Lane 1 is free again afterwards.
        XCTAssertEqual(layout.rows[4].segments.count, 1)
        // Lane color of first-parent chain is stable.
        XCTAssertEqual(layout.rows[0].colorIndex, layout.rows[2].colorIndex)
        XCTAssertEqual(layout.rows[2].colorIndex, layout.rows[4].colorIndex)
    }

    func testTwoRootsReuseLane() {
        let layout = GraphLayout.compute([c("A1", ["A0"]), c("A0"), c("B1", ["B0"]), c("B0")])
        XCTAssertEqual(layout.rows.map(\.nodeLane), [0, 0, 0, 0])
        XCTAssertEqual(layout.maxLanes, 1)
        XCTAssertEqual(layout.rows[1].segments.map(\.part), [.upper])   // root ends the line
        XCTAssertEqual(layout.rows[2].segments.map(\.part), [.lower])   // new tip starts a line
    }

    func testParallelBranchesGetDistinctLanesAndColors() {
        let layout = GraphLayout.compute([c("X", ["R"]), c("Y", ["R"]), c("R")])
        XCTAssertEqual(layout.rows[0].nodeLane, 0)
        XCTAssertEqual(layout.rows[1].nodeLane, 1)
        XCTAssertNotEqual(layout.rows[0].colorIndex, layout.rows[1].colorIndex)
        XCTAssertEqual(layout.rows[2].nodeLane, 0)
    }

    func testMissingParentFades() {
        let layout = GraphLayout.compute([c("B", ["A"]), c("A"), c("X", ["gone"])])
        XCTAssertTrue(layout.rows[2].segments.contains { $0.fades })
        XCTAssertFalse(layout.rows[0].segments.contains { $0.fades })
    }

    func testOctopusMerge() {
        let commits = [c("M", ["P1", "P2", "P3"]), c("P1", ["R"]), c("P2", ["R"]), c("P3", ["R"]), c("R")]
        let layout = GraphLayout.compute(commits)
        let lowers = layout.rows[0].segments.filter { $0.part == .lower }
        XCTAssertEqual(Set(lowers.map(\.toLane)), [0, 1, 2])
        XCTAssertEqual(layout.rows.map(\.nodeLane), [0, 0, 1, 2, 0])
    }

    func testPerformance2000Commits() {
        var commits: [Commit] = []
        for i in stride(from: 1999, through: 0, by: -1) {
            let parents = i == 0 ? [] : (i % 7 == 0 && i > 10 ? ["c\(i - 1)", "c\(i - 5)"] : ["c\(i - 1)"])
            commits.append(c("c\(i)", parents))
        }
        measure { _ = GraphLayout.compute(commits) }
    }
}

extension GraphLayoutTests {
    func testWideMergePreservesEveryLaneAndSegmentOrder() {
        let ids = (0..<512).map { "tip-\($0)" }
        let layout = GraphLayout.compute([c("merge", ids)] + ids.map { c($0) })
        XCTAssertEqual(layout.maxLanes, ids.count)
        XCTAssertEqual(layout.rows[0].segments.map(\.toLane), Array(ids.indices))
        for (i, row) in layout.rows.dropFirst().enumerated() {
            XCTAssertEqual(row.nodeLane, i)
            XCTAssertEqual(row.segments.last?.part, .upper)
            XCTAssertEqual(row.segments.dropLast().map(\.fromLane), Array((i+1)..<ids.count))
        }
    }
}
