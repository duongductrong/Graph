import AppKit
import Observation
import SwiftUI

/// The panes of the Settings window.
enum SettingsPane: String, CaseIterable, Identifiable {
    case general, appearance, history, diff, git, accounts, ai, license, licenses

    static let storageKey = "graph.settings.pane"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .general: "General"
        case .appearance: "Appearance"
        case .history: "Commit Graph"
        case .diff: "Diff"
        case .git: "Git"
        case .accounts: "Accounts"
        case .ai: "AI"
        case .license: "License"
        case .licenses: "Open Source"
        }
    }

    /// SF Symbols rendered with pastel top-to-bottom gradients on the sidebar's dark squircle tiles.
    var symbol: String {
        switch self {
        case .general: "gearshape.fill"
        case .appearance: "paintbrush.fill"
        case .history: "point.3.connected.trianglepath.dotted"
        case .diff: "plusminus"
        case .git: "arrow.triangle.branch"
        case .accounts: "person.fill"
        case .ai: "sparkles"
        case .license: "key.fill"
        case .licenses: "doc.text.fill"
        }
    }

    var iconTint: SettingsIconTint {
        switch self {
        case .general: .graphite
        case .appearance: SettingsIconTint(hue: 336, saturation: 0.68)
        case .history: SettingsIconTint(hue: 212, saturation: 0.68)
        case .diff: SettingsIconTint(hue: 164, saturation: 0.64)
        case .git: SettingsIconTint(hue: 28, saturation: 0.78)
        case .accounts: SettingsIconTint(hue: 238, saturation: 0.66)
        case .ai: SettingsIconTint(hue: 282, saturation: 0.66)
        case .license: SettingsIconTint(hue: 44, saturation: 0.78)
        case .licenses: SettingsIconTint(hue: 196, saturation: 0.64)
        }
    }

    /// Unlabelled sidebar groups separated by whitespace (System Settings / Snapzy style).
    static let groups: [[SettingsPane]] = [
        [.general, .appearance],
        [.history, .diff, .git],
        [.accounts, .ai],
        [.license, .licenses],
    ]

    /// Every pane in sidebar reading order.
    static let sidebarOrder: [SettingsPane] = groups.flatMap { $0 }

    /// Extra keywords matched by the sidebar search field.
    var searchKeywords: [String] {
        switch self {
        case .general:
            ["tabs", "reopen", "open in", "terminal", "quick commit", "menu bar", "login", "shortcut", "hotkey", "cli", "updates", "channel", "privacy", "avatar"]
        case .appearance:
            ["theme", "dark", "light", "system", "font", "typography", "code", "ligatures", "tab width", "line height", "scale", "zoom", "size"]
        case .history:
            ["commit", "inspector", "inline", "right panel", "remote branches", "limit", "graph"]
        case .diff:
            ["side by side", "unified", "wrap", "whitespace", "syntax", "highlight", "language"]
        case .git:
            ["pull", "merge", "rebase", "fast-forward", "fetch", "prune", "auto-fetch", "notifications"]
        case .accounts:
            ["github", "gh", "ssh", "key", "token", "https", "credentials"]
        case .ai:
            ["commit message", "assistant", "provider", "model", "opencode", "claude", "codex", "prompt", "instructions"]
        case .license:
            ["pro", "polar", "trial", "activate", "key", "upgrade", "subscription", "portal", "deactivate"]
        case .licenses:
            ["about", "version", "open source", "third party", "credits", "sparkle", "tree-sitter"]
        }
    }

    func matches(_ query: String) -> Bool {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return true }
        if title.localizedCaseInsensitiveContains(trimmed) { return true }
        return searchKeywords.contains { $0.localizedCaseInsensitiveContains(trimmed) }
    }

    static func lastSelected(_ defaults: UserDefaults = .standard) -> SettingsPane {
        defaults.string(forKey: storageKey).flatMap(SettingsPane.init(rawValue:)) ?? .general
    }
}

/// Shared navigation state for the Settings sidebar (selection + back/forward history).
@MainActor
@Observable
final class SettingsNavigationState {
    static let shared = SettingsNavigationState()

    var selectedPane: SettingsPane {
        didSet {
            defaults.set(selectedPane.rawValue, forKey: SettingsPane.storageKey)
        }
    }

    private(set) var backStack: [SettingsPane] = []
    private(set) var forwardStack: [SettingsPane] = []
    @ObservationIgnored private let defaults: UserDefaults

    var canGoBack: Bool { !backStack.isEmpty }
    var canGoForward: Bool { !forwardStack.isEmpty }

    init(defaults: UserDefaults = .standard, initialPane: SettingsPane? = nil) {
        self.defaults = defaults
        self.selectedPane = initialPane ?? SettingsPane.lastSelected(defaults)
    }

    func select(_ pane: SettingsPane) {
        guard pane != selectedPane else { return }
        backStack.append(selectedPane)
        forwardStack.removeAll()
        selectedPane = pane
    }

    func goBack() {
        guard let previous = backStack.popLast() else { return }
        forwardStack.append(selectedPane)
        selectedPane = previous
    }

    func goForward() {
        guard let next = forwardStack.popLast() else { return }
        backStack.append(selectedPane)
        selectedPane = next
    }
}

/// Preferences window (⌘,): NavigationSplitView with a Snapzy-style sidebar and grouped-form detail.
struct SettingsView: View {
    @State private var navigation = SettingsNavigationState.shared

    var body: some View {
        NavigationSplitView(columnVisibility: columnVisibilityBinding) {
            SettingsSidebarView(navigation: navigation)
                .toolbar(removing: .sidebarToggle)
                .navigationSplitViewColumnWidth(
                    min: Sizing.settingsSidebarWidth,
                    ideal: Sizing.settingsSidebarWidth,
                    max: Sizing.settingsSidebarWidth
                )
                .accessibilityElement(children: .contain)
                .accessibilityLabel("Settings categories")
        } detail: {
            content(navigation.selectedPane)
                .id(navigation.selectedPane)
                .transition(.opacity)
                .animation(.easeOut(duration: 0.12), value: navigation.selectedPane)
                .navigationTitle(navigation.selectedPane.title)
                .navigationSplitViewColumnWidth(min: 480, ideal: 580)
                .toolbar {
                    ToolbarItemGroup(placement: .navigation) {
                        Button {
                            navigation.goBack()
                        } label: {
                            Image(systemName: "chevron.left")
                        }
                        .disabled(!navigation.canGoBack)
                        .help("Back")
                        .keyboardShortcut("[", modifiers: .command)

                        Button {
                            navigation.goForward()
                        } label: {
                            Image(systemName: "chevron.right")
                        }
                        .disabled(!navigation.canGoForward)
                        .help("Forward")
                        .keyboardShortcut("]", modifiers: .command)
                    }
                }
        }
        .navigationSplitViewStyle(.balanced)
        .frame(
            minWidth: Sizing.settingsMinSize.width,
            idealWidth: Sizing.settingsSize.width,
            minHeight: Sizing.settingsMinSize.height,
            idealHeight: Sizing.settingsSize.height
        )
        .background(NonCollapsibleSplitViewModifier())
    }

    /// Lock column visibility to `.all` so the sidebar cannot be collapsed.
    private var columnVisibilityBinding: Binding<NavigationSplitViewVisibility> {
        Binding(get: { .all }, set: { _ in })
    }

    @ViewBuilder
    private func content(_ pane: SettingsPane) -> some View {
        switch pane {
        case .general: GeneralSettingsView()
        case .appearance: AppearanceSettingsView()
        case .history: HistorySettingsView()
        case .diff: DiffSettingsView()
        case .git: GitSettingsView()
        case .accounts: AccountsSettingsView()
        case .ai: AISettingsView()
        case .license: LicenseSettingsView()
        case .licenses: LicensesSettingsView()
        }
    }
}

// MARK: - Non-Collapsible Split View Modifier

/// Enforces non-collapsible behavior on the underlying AppKit `NSSplitViewItem`
/// for the sidebar column, preventing collapsing via shortcuts (⌘⌥S), dragging, or double-clicking.
private struct NonCollapsibleSplitViewModifier: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        DispatchQueue.main.async {
            if let window = view.window {
                SettingsWindowController.lockSidebarNonCollapsible(in: window)
            }
        }
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        DispatchQueue.main.async {
            if let window = nsView.window {
                SettingsWindowController.lockSidebarNonCollapsible(in: window)
            }
        }
    }
}

#if DEBUG
/// `GRAPH_OPEN_SETTINGS=<pane>` opens Settings on that pane at launch, for checking the panes.
private struct SettingsLaunchModifier: ViewModifier {
    func body(content: Content) -> some View {
        content.task {
            guard let raw = ProcessInfo.processInfo.environment["GRAPH_OPEN_SETTINGS"],
                  let pane = SettingsPane(rawValue: raw) else { return }
            SettingsWindowController.shared.show(pane: pane)
            // The workspace's own New Tab dialog would otherwise keep the focus, leaving Settings drawn inactive.
            try? await Task.sleep(for: .seconds(1.5))
            SettingsWindowController.shared.show(pane: pane)
        }
    }
}

extension View {
    func opensSettingsOnLaunch() -> some View { modifier(SettingsLaunchModifier()) }
}
#endif
