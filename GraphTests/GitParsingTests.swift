import XCTest
@testable import Graph

final class GitParsingTests: XCTestCase {
    func testRenamePath() {
        XCTAssertEqual(GitRepository.resolveRenamePath("src/{a => b}/f.swift"), "src/b/f.swift")
        XCTAssertEqual(GitRepository.resolveRenamePath("old.txt => new.txt"), "new.txt")
    }

    func testParseStatus() {
        let out = "# branch.head main\0# branch.ab +2 -1\01 .M N... 100644 100644 100644 abc abc a.txt\0? new.txt\0"
        let st = GitRepository.parseStatus(out)
        XCTAssertEqual(st.branch, "main")
        XCTAssertEqual(st.ahead, 2); XCTAssertEqual(st.behind, 1)
        XCTAssertEqual(st.unstaged.map(\.path), ["a.txt", "new.txt"])
        XCTAssertTrue(st.staged.isEmpty)
    }
}
