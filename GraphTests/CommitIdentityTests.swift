import SwiftUI
import XCTest
@testable import Graph

final class CommitIdentityTests: XCTestCase {
    func testRepositoryEmailOverridesConditionalIncludeAndCanInheritAgain() async throws {
        let temp = try await TempRepo(initialFiles: [:])
        let config = temp.root.appendingPathComponent("global.gitconfig").path
        let env = ["GIT_CONFIG_GLOBAL": config, "GIT_CONFIG_NOSYSTEM": "1"]
        let global = CommitIdentitySettings(repository: nil, environment: env)
        let local = CommitIdentitySettings(repository: temp.dir, environment: env)
        try await local.set(.name, to: nil)
        try await local.set(.email, to: nil)
        try await global.set(.name, to: "Linh Nguyễn")
        try await global.set(.email, to: "personal@example.com")
        let included = temp.root.appendingPathComponent("work.gitconfig").path
        try await temp.git.run(["config", "--file", included, "user.email", "included@example.com"])
        try await temp.git.run(["config", "--file", config, "includeIf.onbranch:main.path", included])

        let inherited = try await local.configuration()
        XCTAssertTrue(inherited.direct.isEmpty)
        XCTAssertEqual(inherited.effective["user.email"]?.value, "included@example.com")
        XCTAssertEqual(inherited.effective["user.email"]?.origin, "file:" + included)

        try await local.set(.email, to: "override@example.com")
        try await global.set(.name, to: "Updated Name")
        let override = try await local.configuration()
        XCTAssertEqual(override.direct, [.email: "override@example.com"])
        let resolved = try await local.resolved()
        XCTAssertEqual(resolved.author, "Updated Name <override@example.com>")
        XCTAssertEqual(resolved.author, resolved.committer)
        try await temp.git.run(["commit", "--allow-empty", "-m", "Test identity"], environment: env)
        let recorded = try await temp.g("show", "-s", "--format=format:%an <%ae>", "HEAD")
        XCTAssertEqual(recorded, resolved.author)

        try await local.set(.email, to: nil)
        let restored = try await local.resolved()
        XCTAssertEqual(restored.author, "Updated Name <included@example.com>")
        let globalConfig = try await global.configuration()
        XCTAssertEqual(globalConfig.direct[.email], "personal@example.com")
    }

    func testWorktreeAndEnvironmentOverridesAndAmendAuthor() async throws {
        let temp = try await TempRepo()
        try await temp.g("config", "extensions.worktreeConfig", "true")
        try await temp.g("config", "--worktree", "user.email", "worktree@example.com")
        let settings = CommitIdentitySettings(repository: temp.dir,
            environment: ["GIT_CONFIG_GLOBAL": "/dev/null", "GIT_CONFIG_NOSYSTEM": "1", "GIT_COMMITTER_NAME": "Maintainer"])
        let config = try await settings.configuration()
        XCTAssertEqual(config.direct[.email], "tester@example.com")
        XCTAssertEqual(config.effective["user.email"]?.scope, "worktree")
        XCTAssertTrue(config.environmentKeys.contains("GIT_COMMITTER_NAME"))
        let next = try await settings.resolved()
        XCTAssertEqual(next.author, "Tester <worktree@example.com>")
        XCTAssertEqual(next.committer, "Maintainer <worktree@example.com>")

        let amend = try await settings.resolved(authorFrom: "HEAD")
        try await temp.git.run(["commit", "--amend", "-m", "Amended"], environment: settings.environment)
        let recorded = try await temp.g("show", "-s", "--format=format:%an <%ae> | %cn <%ce>", "HEAD")
        XCTAssertEqual(amend.author, "Tester <tester@example.com>")
        XCTAssertEqual(recorded, "\(amend.author) | \(amend.committer)")
    }
}

@MainActor
final class CommitIdentityComposerTests: XCTestCase {
    func testChangesAndQuickCommitShowUpdatedRepositoryIdentity() async throws {
        let temp = try await TempRepo()
        try temp.write("a.txt", "edited")
        let store = RepositoryStore(repo: temp.repo)
        await store.reload()
        let model = QuickCommitModel()
        model.autoGenerateEnabled = { false }
        model.load(explicitRepoURL: temp.dir, candidateURLs: [temp.dir])
        defer { model.cancelPendingWork() }

        // SwiftUI publishes its accessibility tree when a client requests it. Enable it on the test host only.
        let attribute = NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface")
        let previous = NSApp.accessibilityAttributeValue(attribute) as? Bool ?? false
        NSApp.accessibilitySetValue(true, forAttribute: attribute)
        defer { NSApp.accessibilitySetValue(previous, forAttribute: attribute) }
        let changes = host(ChangesView(store: store))
        let quick = host(QuickCommitView(controller: .shared, model: model))
        defer { changes.close(); quick.close() }
        try await waitForIdentity("tester@example.com", in: [changes, quick])

        try await CommitIdentitySettings(repository: temp.dir).set(.email, to: "work@example.com")
        NotificationCenter.default.post(name: .commitIdentityChanged, object: nil)
        try await waitForIdentity("work@example.com", in: [changes, quick])

        let other = try await TempRepo()
        try other.write("a.txt", "also edited")
        model.switchRepository(to: other.dir)
        try await waitForIdentity("tester@example.com", in: [quick])
        try await waitForIdentity("work@example.com", in: [changes])
    }

    private func host<V: View>(_ view: V) -> NSWindow {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 880, height: 560),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: view)
        window.orderBack(nil)
        return window
    }

    private func waitForIdentity(_ expected: String, in windows: [NSWindow],
                                 file: StaticString = #filePath, line: UInt = #line) async throws {
        let deadline = Date().addingTimeInterval(5)
        repeat {
            if windows.allSatisfy({ window in
                window.contentView?.layoutSubtreeIfNeeded()
                return identityLabel(in: window.contentView)?.contains(expected) == true
            }) { return }
            try await Task.sleep(for: .milliseconds(25))
        } while Date() < deadline
        XCTFail("Expected \(expected) in the composer. Found \(windows.map { identityLabel(in: $0.contentView) ?? "no identity button" })",
                file: file, line: line)
    }

    private func identityLabel(in element: AnyObject?) -> String? {
        guard let element else { return nil }
        if element.accessibilityIdentifier?() == "commitIdentity" { return element.accessibilityLabel?() ?? nil }
        // SwiftUI nodes implement the individual Objective-C selectors without adopting the full AppKit protocol.
        guard let children = element.accessibilityChildren?() ?? nil else { return nil }
        for child in children {
            if let label = identityLabel(in: child as AnyObject) { return label }
        }
        return nil
    }
}
