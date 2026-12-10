import XCTest
@testable import Graph

final class DropActionResolverTests: XCTestCase {
    private let ctx = GraphDropContext(repositoryPath: "/r", currentBranch: "main", headSHA: "h")
    private let feature = GraphDragItem.branch(name: "feature", sha: "f")
    private let mainTarget = GraphDropTarget.branch(name: "main", sha: "h")

    private func kinds(_ item: GraphDragItem, _ target: GraphDropTarget, context: GraphDropContext? = nil,
                       facts: GraphDropFacts = .unknown) -> [GraphDropAction.Kind] {
        DropActionResolver.actions(for: item, on: target, context: context ?? ctx, facts: facts).map(\.kind)
    }

    private func titles(_ item: GraphDragItem, _ target: GraphDropTarget, facts: GraphDropFacts = .unknown) -> [String] {
        DropActionResolver.actions(for: item, on: target, context: ctx, facts: facts).map(\.title)
    }

    // MARK: Branch onto branch

    func testBranchOntoCurrentMergesByDefault() {
        XCTAssertEqual(kinds(feature, mainTarget), [
            .merge(source: "feature", into: "main", checkoutFirst: false, noFastForward: false),
            .rebase(branch: "main", onto: "feature", checkoutFirst: false),
        ])
        XCTAssertEqual(titles(feature, mainTarget).first, "Merge feature into main")
    }

    func testBranchOntoCurrentFastForwardsWhenPossible() {
        let facts = GraphDropFacts(targetContainsSource: false, sourceContainsTarget: true)
        XCTAssertEqual(kinds(feature, mainTarget, facts: facts), [
            .fastForwardCurrent(to: "feature"),
            .merge(source: "feature", into: "main", checkoutFirst: false, noFastForward: true),
        ])
    }

    func testAlreadyMergedOffersNothingButANote() {
        let actions = DropActionResolver.actions(for: feature, on: mainTarget, context: ctx,
                                                 facts: GraphDropFacts(targetContainsSource: true, sourceContainsTarget: false))
        XCTAssertEqual(actions.map(\.kind), [.note])
        XCTAssertFalse(actions[0].isEnabled)
    }

    func testCurrentOntoOtherBranchRebasesByDefault() {
        let main = GraphDragItem.branch(name: "main", sha: "h")
        let target = GraphDropTarget.branch(name: "feature", sha: "f")
        XCTAssertEqual(kinds(main, target), [
            .rebase(branch: "main", onto: "feature", checkoutFirst: false),
            .merge(source: "feature", into: "main", checkoutFirst: false, noFastForward: false),
        ])
        // Already on top of it: the other branch can catch up without a checkout.
        XCTAssertEqual(kinds(main, target, facts: GraphDropFacts(targetContainsSource: false, sourceContainsTarget: true)).first,
                       .fastForwardBranch(name: "feature", toSHA: "h", fromSHA: "f", sourceLabel: "main"))
    }

    func testNeitherCheckedOutSaysSoInTheTitle() {
        let target = GraphDropTarget.branch(name: "release", sha: "r")
        XCTAssertEqual(titles(feature, target), ["Check Out release, Then Merge feature",
                                                 "Check Out feature, Then Rebase onto release"])
        XCTAssertEqual(kinds(feature, target, facts: GraphDropFacts(targetContainsSource: false, sourceContainsTarget: true)).first,
                       .fastForwardBranch(name: "release", toSHA: "f", fromSHA: "r", sourceLabel: "feature"))
    }

    func testRemoteBranchAndTagCanBeMergedButNotRebased() {
        let remote = GraphDragItem.remoteBranch(name: "origin/feature", sha: "f")
        XCTAssertEqual(kinds(remote, mainTarget).first,
                       .merge(source: "origin/feature", into: "main", checkoutFirst: false, noFastForward: false))
        let release = GraphDropTarget.branch(name: "release", sha: "r")
        XCTAssertEqual(kinds(remote, release), [.merge(source: "origin/feature", into: "release", checkoutFirst: true, noFastForward: false)])
        XCTAssertEqual(kinds(.tag(name: "v1", sha: "t"), .commit(sha: "c")), [])
    }

    func testDropOnItselfDoesNothing() {
        XCTAssertEqual(kinds(feature, .branch(name: "feature", sha: "f")), [])
        XCTAssertEqual(kinds(feature, .commit(sha: "f")), [])
        XCTAssertEqual(kinds(.commit(sha: "c", subject: "s"), .commit(sha: "c")), [])
    }

    // MARK: Push

    func testLocalBranchOntoItsRemotePushes() {
        XCTAssertEqual(kinds(feature, .remoteBranch(name: "origin/feature", sha: "o")), [.push(branch: "feature", remote: "origin")])
        XCTAssertEqual(kinds(feature, .remoteBranch(name: "origin/other", sha: "o")), [])
        XCTAssertEqual(kinds(.remoteBranch(name: "origin/x", sha: "x"), .remoteBranch(name: "upstream/x", sha: "y")), [])
    }

    // MARK: Branch onto commit

    func testCurrentBranchOntoCommitResets() {
        let main = GraphDragItem.branch(name: "main", sha: "h")
        let actions = DropActionResolver.actions(for: main, on: .commit(sha: "c"), context: ctx, facts: .unknown)
        XCTAssertEqual(actions.map(\.kind), [.resetCurrent(toSHA: "c", mode: "--mixed"), .resetCurrent(toSHA: "c", mode: "--soft"),
                                             .resetCurrent(toSHA: "c", mode: "--hard")])
        XCTAssertTrue(actions[2].confirms)
    }

    func testOtherBranchOntoCommitMovesItAndConfirmsWhenCommitsWouldBeLost() {
        let forward = DropActionResolver.actions(for: feature, on: .commit(sha: "c"), context: ctx,
                                                 facts: GraphDropFacts(targetContainsSource: true, sourceContainsTarget: false))
        XCTAssertEqual(forward.map(\.kind), [.moveBranch(name: "feature", toSHA: "c", fromSHA: "f", losesCommits: false)])
        XCTAssertFalse(forward[0].confirms)
        let backward = DropActionResolver.actions(for: feature, on: .commit(sha: "c"), context: ctx,
                                                  facts: GraphDropFacts(targetContainsSource: false, sourceContainsTarget: true))
        XCTAssertEqual(backward.first?.kind, .moveBranch(name: "feature", toSHA: "c", fromSHA: "f", losesCommits: true))
        XCTAssertTrue(backward[0].confirms)
    }

    // MARK: Commit

    func testCommitOntoHeadCherryPicksOrReverts() {
        let commit = GraphDragItem.commit(sha: "c0ffee1234", subject: "Fix")
        XCTAssertEqual(kinds(commit, mainTarget), [.cherryPick(sha: "c0ffee1234", onto: nil, checkoutFirst: false)])
        XCTAssertEqual(kinds(commit, .commit(sha: "h")).first, .cherryPick(sha: "c0ffee1234", onto: nil, checkoutFirst: false))
        XCTAssertEqual(kinds(commit, .commit(sha: "h")).last, .compare("c0ffee1234", "h"))
        XCTAssertEqual(kinds(commit, mainTarget, facts: GraphDropFacts(targetContainsSource: true, sourceContainsTarget: false)),
                       [.revert(sha: "c0ffee1234"), .note])
        XCTAssertEqual(kinds(commit, .detachedHead(sha: "h")), [.cherryPick(sha: "c0ffee1234", onto: nil, checkoutFirst: false)])
    }

    func testCommitOntoOtherBranchOrCommit() {
        let commit = GraphDragItem.commit(sha: "c0ffee1234", subject: "Fix")
        XCTAssertEqual(kinds(commit, .branch(name: "release", sha: "r")), [.cherryPick(sha: "c0ffee1234", onto: "release", checkoutFirst: true)])
        XCTAssertEqual(kinds(commit, .commit(sha: "d")), [.compare("c0ffee1234", "d")])
        XCTAssertEqual(kinds(commit, .remoteBranch(name: "origin/main", sha: "o")), [])
    }

    // MARK: Repository state

    func testBusyOrStoppedOperationOnlyAllowsReadOnlyDrops() {
        var busy = ctx
        busy.operationInProgress = true
        let actions = DropActionResolver.actions(for: feature, on: mainTarget, context: busy, facts: .unknown)
        XCTAssertEqual(actions.map(\.kind), [.note])
        XCTAssertFalse(DropActionResolver.accepts(feature, on: mainTarget, context: busy))
        // Compare still works.
        let commit = GraphDragItem.commit(sha: "c", subject: "s")
        XCTAssertEqual(kinds(commit, .commit(sha: "d"), context: busy), [.compare("c", "d")])
        busy.operationInProgress = false
        busy.isBusy = true
        XCTAssertEqual(kinds(commit, .commit(sha: "h"), context: busy), [.compare("c", "h")])
    }

    func testDetachedHeadHasNoCurrentBranch() {
        let detached = GraphDropContext(repositoryPath: "/r", currentBranch: nil, headSHA: "h")
        XCTAssertEqual(kinds(feature, .branch(name: "release", sha: "r"), context: detached).first,
                       .merge(source: "feature", into: "release", checkoutFirst: true, noFastForward: false))
        XCTAssertEqual(kinds(feature, .detachedHead(sha: "h"), context: detached), [])
    }

    func testBranchHeldByAnotherWorktreeIsNeitherMovedNorCheckedOut() {
        var held = ctx
        held.branchesInOtherWorktrees = ["release"]
        let release = GraphDropTarget.branch(name: "release", sha: "r")
        let ff = GraphDropFacts(targetContainsSource: false, sourceContainsTarget: true)
        let actions = DropActionResolver.actions(for: feature, on: release, context: held, facts: ff)
        // Only the rebase of `feature` (which checks out `feature`, not `release`) is left.
        XCTAssertEqual(actions.map(\.kind), [.rebase(branch: "feature", onto: "release", checkoutFirst: true), .note])
        XCTAssertEqual(actions.last?.title, "“release” is checked out in another worktree")
        XCTAssertEqual(kinds(.branch(name: "release", sha: "r"), .commit(sha: "c"), context: held), [.note])
        XCTAssertEqual(kinds(.commit(sha: "c", subject: "s"), release, context: held), [.note])
        // Merging into the current branch doesn't touch it.
        XCTAssertEqual(kinds(.branch(name: "release", sha: "r"), mainTarget, context: held).first,
                       .merge(source: "release", into: "main", checkoutFirst: false, noFastForward: false))
    }

    func testPayloadRoundTrips() throws {
        let payload = GraphDragPayload(repositoryPath: "/r", item: .remoteBranch(name: "origin/x", sha: "abc"))
        let data = try JSONEncoder().encode(payload)
        XCTAssertEqual(try JSONDecoder().decode(GraphDragPayload.self, from: data), payload)
        XCTAssertEqual(GraphDragItem.commit(sha: "abcdef0123", subject: "s").plainText, "abcdef0123")
        XCTAssertEqual(feature.plainText, "feature")
    }
}
