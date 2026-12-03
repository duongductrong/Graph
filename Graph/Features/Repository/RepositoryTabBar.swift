import AppKit
import SwiftUI

/// The tab strip with its visibility rule (shown when enabled in View, or whenever more than one tab is open).
/// Every window state (repository, New Tab, loading, error) uses this one view so the strip never disappears.
struct WorkspaceTabBar: View {
    @Bindable var workspace: WorkspaceStore
    @Environment(\.dismissWindow) private var dismissWindow
    @AppStorage(WorkspaceSettings.showTabBarKey) private var showTabBar = WorkspaceSettings.showTabBarDefault

    var body: some View {
        if showTabBar || workspace.tabs.count > 1 {
            RepositoryTabBar(workspace: workspace) {
                dismissWindow(id: "workspace")
            }
        }
    }
}

/// Floating Liquid Glass capsule tab strip for switching between open repositories.
///
/// Built so that selecting a tab changes nothing but which capsule carries the glass: every tab has the same
/// width, and the leading glyph and close button always occupy their slots. Animation is scoped to the strip
/// (never `withAnimation` around the state change) so the repository content swaps in a single frame.
struct RepositoryTabBar: View {
    @Bindable var workspace: WorkspaceStore
    var onCloseLastTab: () -> Void

    @Namespace private var tabGlassNamespace
    @State private var hoveredTabID: UUID?
    @State private var isNewTabHovered = false

    private static let tabSpacing = Spacing.xs
    private static let stripAnimation = Animation.snappy(duration: 0.2)

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: Spacing.m) {
                ScrollViewReader { proxy in
                    ScrollView(.horizontal) {
                        GlassGroup(spacing: Spacing.s) {
                            HStack(spacing: Self.tabSpacing) {
                                ForEach(workspace.tabs) { tab in
                                    tabPill(tab)
                                        .id(tab.id)
                                        .transition(.opacity)
                                }
                            }
                        }
                        .animation(Self.stripAnimation, value: workspace.activeTabID)
                        .animation(Self.stripAnimation, value: workspace.tabs.map(\.id))
                    }
                    .scrollIndicators(.never)
                    .scrollClipDisabled()
                    .onChange(of: workspace.activeTabID) { _, newID in
                        guard let newID else { return }
                        // Minimal scroll: a tab that is already fully visible doesn't move.
                        withAnimation(Self.stripAnimation) {
                            proxy.scrollTo(newID)
                        }
                    }
                }

                newTabButton
            }
            .padding(.horizontal, Spacing.l)
            .frame(height: Sizing.tabBarHeight)

            Rectangle()
                .fill(Color.primary.opacity(0.08))
                .frame(height: 1)
        }
    }

    // MARK: New tab

    private var newTabButton: some View {
        Button {
            workspace.presentOpenRepository()
        } label: {
            Image(systemName: "plus")
                .appFont(.control, .semibold)
                .foregroundStyle(isNewTabHovered ? .primary : .secondary)
                .frame(width: Sizing.tabHeight - Spacing.xs, height: Sizing.tabHeight - Spacing.xs)
                .background {
                    Circle()
                        .fill(Color.primary.opacity(isNewTabHovered ? 0.08 : 0))
                }
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .onHover { isNewTabHovered = $0 }
        .pointingHandCursor()
        .help("New Tab (⌘T)")
        .accessibilityLabel("New Tab")
    }

    // MARK: Tab

    private func tabWidth(in container: CGFloat) -> CGFloat {
        let count = CGFloat(max(workspace.tabs.count, 1))
        let share = (container - (count - 1) * Self.tabSpacing) / count
        return min(max(share, Sizing.tabMinWidth), Sizing.tabMaxWidth)
    }

    private func tabPill(_ tab: RepositoryTab) -> some View {
        let isActive = workspace.activeTab?.id == tab.id
        let isHovered = hoveredTabID == tab.id
        let showsClose = !tab.isPinned && (isHovered || isActive)

        return HStack(spacing: Spacing.m) {
            leadingGlyph(tab, isActive: isActive)

            Text(workspace.disambiguatedTitle(for: tab))
                .appFont(.body, .medium)
                .foregroundStyle(isActive ? .primary : .secondary)
                .lineLimit(1)
                .truncationMode(.middle)
                .frame(maxWidth: .infinity, alignment: .leading)

            TabCloseButton(visible: showsClose) { close(tab.id) }
        }
        .padding(.horizontal, Spacing.xl)
        .frame(height: Sizing.tabHeight)
        .containerRelativeFrame(.horizontal) { length, _ in tabWidth(in: length) }
        .background {
            if isHovered && !isActive {
                Capsule().fill(Color.primary.opacity(0.06))
            }
        }
        .tabGlass(isActive: isActive, id: tab.id, in: tabGlassNamespace)
        .contentShape(Capsule())
        .onTapGesture { workspace.selectTab(tab.id) }
        .onHover { inside in
            hoveredTabID = inside ? tab.id : (hoveredTabID == tab.id ? nil : hoveredTabID)
        }
        .pointingHandCursor()
        .help(tab.url?.path ?? "New Tab")
        .accessibilityElement(children: .contain)
        .accessibilityLabel(workspace.disambiguatedTitle(for: tab))
        .accessibilityAddTraits(isActive ? [.isButton, .isSelected] : .isButton)
        .draggable(tab.id.uuidString) {
            Text(workspace.disambiguatedTitle(for: tab))
                .appFont(.body, .medium)
                .padding(.horizontal, Spacing.xl)
                .frame(height: Sizing.tabHeight)
                .glassCapsule()
        }
        .dropDestination(for: String.self) { items, _ in
            guard let idString = items.first,
                  let fromID = UUID(uuidString: idString) else { return false }
            workspace.moveTab(fromID: fromID, toID: tab.id)
            return true
        }
        .contextMenu {
            tabContextMenu(for: tab)
        }
    }

    /// One fixed-size slot: spinner while an operation runs, otherwise the pin, a repository or a New Tab glyph.
    /// The dirty marker is a badge on the glyph, so no state changes the pill's layout.
    private func leadingGlyph(_ tab: RepositoryTab, isActive: Bool) -> some View {
        ZStack {
            if tab.isBusy {
                ProgressView()
                    .controlSize(.mini)
            } else {
                Image(systemName: glyphName(for: tab))
                    .appFont(.control, .medium)
                    .foregroundStyle(tab.isPinned && isActive ? AnyShapeStyle(Palette.accent) : AnyShapeStyle(.tertiary))
            }
        }
        .frame(width: Sizing.tabSlot, height: Sizing.tabSlot)
        .overlay(alignment: .topTrailing) {
            if tab.isDirty && !tab.isBusy {
                Circle()
                    .fill(Palette.warning)
                    .frame(width: 7, height: 7)
                    .offset(x: Spacing.xs, y: -Spacing.xs)
                    .help("Uncommitted changes")
            }
        }
    }

    private func glyphName(for tab: RepositoryTab) -> String {
        if tab.isNewTab { return "plus.square.dashed" }
        return tab.isPinned ? "pin.fill" : "folder"
    }

    // MARK: Context menu

    @ViewBuilder
    private func tabContextMenu(for tab: RepositoryTab) -> some View {
        Button(tab.isPinned ? "Unpin Tab" : "Pin Tab") {
            workspace.togglePin(tab.id)
        }
        .disabled(tab.isNewTab)

        Divider()

        Button("Close Tab") {
            close(tab.id)
        }

        if workspace.tabs.count > 1 {
            Button("Close Other Tabs") {
                workspace.closeOtherTabs(keeping: tab.id)
            }
        }

        if let idx = workspace.tabs.firstIndex(where: { $0.id == tab.id }),
           idx < workspace.tabs.count - 1 {
            Button("Close Tabs to the Right") {
                workspace.closeTabsToTheRight(of: tab.id)
            }
        }

        if workspace.canReopenClosedTab {
            Button("Reopen Closed Tab") {
                workspace.reopenClosedTab()
            }
        }

        if let url = tab.url {
            Divider()

            Button("Show in Finder") {
                NSWorkspace.shared.activateFileViewerSelecting([url])
            }

            Button("Copy Repository Path") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(url.path, forType: .string)
            }
        }
    }

    private func close(_ id: UUID) {
        if !workspace.closeTab(id) {
            onCloseLastTab()
        }
    }
}

/// Close control that always keeps its slot, fading in on hover or for the active tab.
private struct TabCloseButton: View {
    var visible: Bool
    var action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            Image(systemName: "xmark")
                .appFont(.micro, .bold)
                .foregroundStyle(isHovered ? .primary : .secondary)
                .frame(width: Sizing.tabSlot, height: Sizing.tabSlot)
                .background {
                    Circle()
                        .fill(Color.primary.opacity(isHovered ? 0.1 : 0))
                }
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .pointingHandCursor(visible)
        .opacity(visible ? 1 : 0)
        .allowsHitTesting(visible)
        .accessibilityHidden(!visible)
        .animation(.easeOut(duration: 0.12), value: visible)
        .help("Close Tab (⌘W)")
    }
}
