import AppKit
import SwiftUI

/// Manages Graph's lightweight menu bar status item (`NSStatusItem`) and transient popover.
/// Uses AppKit directly instead of SwiftUI's `MenuBarExtra(isInserted:)` to avoid SwiftUI scene
/// re-evaluation loops on macOS and keep zero UI overhead while the popover is closed.
@MainActor
final class MenuBarCompanionController: NSObject, NSPopoverDelegate {
    private var statusItem: NSStatusItem?
    private var popover: NSPopover?
    var openSettingsAction: (() -> Void)?

    func syncVisibility() {
        // Avoid cluttering the system menu bar during automated XCTest host launches.
        if ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil {
            tearDown()
            return
        }
        if QuickCommitSettings.showsMenuBar() {
            installIfNeeded()
        } else {
            tearDown()
        }
    }

    func closePopover() {
        popover?.performClose(nil)
    }

    private func installIfNeeded() {
        guard statusItem == nil else { return }
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let button = item.button {
            let image = NSImage(named: "MenuBarIcon")
                ?? NSImage(systemSymbolName: "point.3.connected.trianglepath.dotted", accessibilityDescription: "Graph Quick Commit")
            image?.size = NSSize(width: 18, height: 18)
            image?.isTemplate = true
            image?.accessibilityDescription = "Graph Quick Commit"
            button.image = image
            button.toolTip = "Graph Quick Commit (\(QuickCommitSettings.shortcut().displayString))"
            button.target = self
            button.action = #selector(togglePopover(_:))
        }
        statusItem = item
    }

    func updateTooltip() {
        statusItem?.button?.toolTip = "Graph Quick Commit (\(QuickCommitSettings.shortcut().displayString))"
    }

    private func tearDown() {
        closePopover()
        if let statusItem {
            NSStatusBar.system.removeStatusItem(statusItem)
            self.statusItem = nil
        }
        popover = nil
    }

    @objc private func togglePopover(_ sender: AnyObject?) {
        guard let button = statusItem?.button else { return }
        if let popover, popover.isShown {
            popover.performClose(sender)
            return
        }

        let pop = NSPopover()
        pop.behavior = .transient
        pop.animates = true
        pop.delegate = self
        pop.contentViewController = NSHostingController(
            rootView: MenuBarCompanionView(
                onDismiss: { [weak self] in self?.closePopover() },
                onOpenSettings: { [weak self] in
                    self?.closePopover()
                    self?.openSettings()
                }
            )
        )
        popover = pop
        pop.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        pop.contentViewController?.view.window?.makeKey()
    }

    private func openSettings() {
        NSApp.activate(ignoringOtherApps: true)
        if let openSettingsAction {
            openSettingsAction()
        } else {
            NSApp.sendAction(Selector(("showSettingsWindow:")), to: nil, from: nil)
        }
    }

    func popoverDidClose(_ notification: Notification) {
        popover = nil
    }
}

/// Lightweight menu bar popover for checking dirty repositories and opening Quick Commit without opening the main app.
struct MenuBarCompanionView: View {
    var onDismiss: () -> Void
    var onOpenSettings: () -> Void

    @State private var repos: [DirtyRepoSummary] = []
    @State private var isScanning = false
    @State private var scanTask: Task<Void, Never>?

    private var dirtyRepos: [DirtyRepoSummary] { repos.filter(\.isDirty) }
    private var actionableRepos: [DirtyRepoSummary] { repos.filter { $0.isDirty || $0.behind > 0 } }
    private var shortcutLabel: String { QuickCommitSettings.shortcut().displayString }

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.m) {
            header
            Divider()
            repoSection
            Divider()
            footerActions
        }
        .padding(Spacing.xl)
        .frame(width: 310)
        .onAppear {
            scanTask?.cancel()
            scanTask = Task { await scanRepos() }
        }
        .onDisappear {
            scanTask?.cancel()
            scanTask = nil
        }
    }

    private var header: some View {
        HStack(spacing: Spacing.m) {
            HStack(spacing: Spacing.s) {
                Image("MenuBarIcon")
                    .renderingMode(.template)
                    .resizable()
                    .scaledToFit()
                    .frame(width: 16, height: 16)
                    .foregroundStyle(.primary)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Graph")
                        .appFont(.body, .semibold)
                    Text(subtitle)
                        .appFont(.micro)
                        .foregroundStyle(.secondary)
                }
            }
            Spacer()
            if isScanning {
                ProgressView()
                    .controlSize(.small)
                    .scaleEffect(0.75)
            }
            Button {
                openQuickCommit(url: nil)
            } label: {
                HStack(spacing: Spacing.xs) {
                    Image(systemName: LicenseStore.shared.isEntitled(to: .quickCommit) ? "bolt.fill" : "lock.fill")
                        .appFont(.micro)
                    Text("Quick Commit")
                        .appFont(.caption, .medium)
                }
            }
            .glassButtonStyle(prominent: true)
            .controlSize(.small)
            .pointingHandCursor()
        }
    }

    private var subtitle: String {
        if isScanning && repos.isEmpty { return "Checking repositories…" }
        let dirtyCount = dirtyRepos.count
        let behindCount = repos.filter { $0.behind > 0 }.count
        if dirtyCount == 0 && behindCount == 0 { return "All tracked repositories clean" }
        var parts: [String] = []
        if dirtyCount > 0 { parts.append("\(dirtyCount) with changes") }
        if behindCount > 0 { parts.append("\(behindCount) behind") }
        return parts.joined(separator: " · ")
    }

    @ViewBuilder
    private var repoSection: some View {
        if actionableRepos.isEmpty && !isScanning {
            HStack(spacing: Spacing.m) {
                Image(systemName: "checkmark.circle.fill")
                    .foregroundStyle(Palette.positive)
                Text("Nothing waiting to be committed or pulled.")
                    .appFont(.caption)
                    .foregroundStyle(.secondary)
            }
            .padding(.vertical, Spacing.s)
        } else {
            VStack(alignment: .leading, spacing: Spacing.xs) {
                ForEach(actionableRepos.prefix(6)) { item in
                    Button {
                        if item.isDirty {
                            openQuickCommit(url: item.url)
                        } else {
                            onDismiss()
                            WorkspaceStore.shared.openRepositoryReplacingNewTab(item.url)
                            QuickCommitController.shared.activateWorkspaceWindow()
                        }
                    } label: {
                        HStack(spacing: Spacing.m) {
                            VStack(alignment: .leading, spacing: 1) {
                                Text(item.name)
                                    .appFont(.control, .medium)
                                    .lineLimit(1)
                                if let branch = item.branch {
                                    Text(branch)
                                        .appFont(.micro, design: .monospaced)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                }
                            }
                            Spacer()
                            HStack(spacing: Spacing.xs) {
                                if item.hasConflicts {
                                    Image(systemName: "exclamationmark.triangle.fill")
                                        .appFont(.micro)
                                        .foregroundStyle(Palette.conflict)
                                }
                                if item.behind > 0 {
                                    Text("↓\(item.behind)")
                                        .appFont(.micro, .semibold, design: .monospaced)
                                        .foregroundStyle(Palette.info)
                                        .padding(.horizontal, 5)
                                        .padding(.vertical, 2)
                                        .background(Palette.info.opacity(0.14), in: Capsule())
                                }
                                if item.ahead > 0 {
                                    Text("↑\(item.ahead)")
                                        .appFont(.micro, .semibold, design: .monospaced)
                                        .foregroundStyle(.secondary)
                                        .padding(.horizontal, 5)
                                        .padding(.vertical, 2)
                                        .background(Color.secondary.opacity(0.12), in: Capsule())
                                }
                                if item.changedFileCount > 0 {
                                    Text("\(item.changedFileCount)")
                                        .appFont(.micro, .semibold, design: .monospaced)
                                        .foregroundStyle(Palette.accent)
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 2)
                                        .background(Palette.accent.opacity(0.14), in: Capsule())
                                }
                            }
                        }
                        .padding(.horizontal, Spacing.m)
                        .padding(.vertical, Spacing.s)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(MenuBarRowButtonStyle())
                    .pointingHandCursor()
                }
            }
        }
    }

    private var footerActions: some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            if QuickCommitSettings.isHotKeyEnabled() {
                HStack {
                    Text("Shortcut")
                        .appFont(.micro)
                        .foregroundStyle(.tertiary)
                    Spacer()
                    Text(shortcutLabel)
                        .appFont(.micro, .medium, design: .monospaced)
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal, Spacing.s)
                .padding(.bottom, Spacing.xs)
            }

            HStack(spacing: Spacing.s) {
                Button("Open Graph") {
                    onDismiss()
                    QuickCommitController.shared.activateWorkspaceWindow()
                }
                .glassButtonStyle()
                .controlSize(.small)
                .pointingHandCursor()

                Button("Settings…") {
                    onOpenSettings()
                }
                .glassButtonStyle()
                .controlSize(.small)
                .pointingHandCursor()

                Spacer()

                Button("Quit") {
                    NSApp.terminate(nil)
                }
                .buttonStyle(.borderless)
                .appFont(.caption)
                .foregroundStyle(.secondary)
                .pointingHandCursor()
            }
        }
    }

    private func openQuickCommit(url: URL?) {
        onDismiss()
        QuickCommitController.shared.present(repoURL: url)
    }

    private func scanRepos() async {
        isScanning = true
        defer { isScanning = false }
        let urls = QuickCommitController.shared.candidateRepositoryURLs()
        repos = await DirtyRepoScanner.scan(candidates: urls)
    }
}

private struct MenuBarRowButtonStyle: ButtonStyle {
    @State private var hovering = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(
                RoundedRectangle(cornerRadius: Radius.control, style: .continuous)
                    .fill(configuration.isPressed ? Color.primary.opacity(0.12) : (hovering ? Color.primary.opacity(0.06) : Color.clear))
            )
            .onHover { hovering = $0 }
    }
}
