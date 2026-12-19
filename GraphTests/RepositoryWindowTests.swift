import AppKit
import SwiftUI
import XCTest
@testable import Graph

@MainActor
final class RepositoryWindowTests: XCTestCase {
    func testInlineDetailsDoNotLeaveAnInspectorAtTheWindowEdge() async throws {
        let repo = try await TempRepo(initialFiles: ["a.txt": "one\n"])
        let store = RepositoryStore(repo: repo.repo)
        await store.reload()
        let selectedCommitID = try XCTUnwrap(store.commits.first?.id)
        store.selectedCommitID = selectedCommitID
        store.showCommitInspector = true

        let suiteName = "graph.test.window.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        defaults.set(CommitInspectorStyle.inline.rawValue, forKey: CommitInspectorStyle.storageKey)
        let workspace = WorkspaceStore(defaults: defaults)
        let tab = RepositoryTab(content: .repository(url: repo.dir, store: store, error: nil))
        workspace.adoptTabsForTesting([tab], active: tab.id)

        let host = NSHostingView(rootView: RepositoryContentView(store: store, workspace: workspace)
            .defaultAppStorage(defaults))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1380, height: 820),
                              styleMask: [.titled, .resizable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.animationBehavior = .none
        window.contentView = host
        window.orderBack(nil)
        defer { window.close() }
        await settle(window)

        XCTAssertFalse(splitControllers(in: host).isEmpty, "Exercise the native split view")
        for selection in [SidebarItem.history, .conflicts, .changes] {
            store.sidebarSelection = selection
            for width: CGFloat in [1040, 1440] {
                window.setContentSize(NSSize(width: width, height: 820))
                await settle(window)
                XCTAssertTrue(inspectorItems(in: host).isEmpty,
                              "Inline details must not register a collapsed inspector that AppKit can drag open")
                let contentItem = try XCTUnwrap(splitControllers(in: host).first?.splitViewItems.last {
                    $0.behavior != .inspector && $0.behavior != .sidebar
                })
                let content = contentItem.viewController.view
                XCTAssertEqual(content.convert(content.bounds, to: host).maxX, host.bounds.maxX, accuracy: 1,
                               "The content must fill the right edge after resizing")
            }
        }
        XCTAssertTrue(store.showCommitInspector, "Resizing must preserve the inline expansion state")

        store.sidebarSelection = .history
        for style in [CommitInspectorStyle.rightPanel, .inline, .rightPanel, .inline] {
            defaults.set(style.rawValue, forKey: CommitInspectorStyle.storageKey)
            await settle(window)
            let items = inspectorItems(in: host)
            XCTAssertEqual(items.count, style == .rightPanel ? 1 : 0,
                           "Switching styles must install or remove the native inspector")
            if style == .rightPanel {
                let inspector = try XCTUnwrap(items.first)
                XCTAssertFalse(inspector.isCollapsed, "Right Panel must still show the selected commit")
                let view = inspector.viewController.view
                XCTAssertGreaterThanOrEqual(view.bounds.width, Sizing.commitInspectorWidth.min)
                XCTAssertLessThanOrEqual(view.bounds.width, Sizing.commitInspectorWidth.max)
            }
            XCTAssertEqual(store.selectedCommitID, selectedCommitID)
            XCTAssertTrue(store.showCommitInspector, "Switching styles must preserve the expanded commit")
        }

        defaults.set(CommitInspectorStyle.rightPanel.rawValue, forKey: CommitInspectorStyle.storageKey)
        await settle(window)
        store.sidebarSelection = .changes
        await settle(window)
        XCTAssertTrue(store.showCommitInspector, "Leaving History must preserve showCommitInspector")
        store.sidebarSelection = .history
        await settle(window)
        let returnedInspector = try XCTUnwrap(inspectorItems(in: host).first)
        XCTAssertFalse(returnedInspector.isCollapsed, "Returning to History must reopen the right panel")
        XCTAssertTrue(store.showCommitInspector, "Returning to History must preserve showCommitInspector")

        store.showCommitInspector = false
        await settle(window)
        let closedInspector = try XCTUnwrap(inspectorItems(in: host).first)
        XCTAssertTrue(closedInspector.isCollapsed, "Closing the commit inspector must collapse the right panel")
    }

    private func splitControllers(in view: NSView) -> [NSSplitViewController] {
        let controller = (view as? NSSplitView)?.delegate as? NSSplitViewController
        return (controller.map { [$0] } ?? []) + view.subviews.flatMap { splitControllers(in: $0) }
    }

    private func inspectorItems(in view: NSView) -> [NSSplitViewItem] {
        splitControllers(in: view).flatMap(\.splitViewItems).filter { $0.behavior == .inspector }
    }

    private func settle(_ window: NSWindow) async {
        for _ in 0..<8 {
            try? await Task.sleep(for: .milliseconds(10))
            window.layoutIfNeeded()
            window.displayIfNeeded()
        }
    }
}
