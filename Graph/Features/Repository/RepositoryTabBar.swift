import AppKit
import SwiftUI

/// The tab strip with its visibility rule (shown when enabled in View, or whenever more than one tab is open).
/// Every window state (repository, New Tab, loading, error) uses this one view so the strip never disappears.
struct WorkspaceTabBar: View {
    @Bindable var workspace: WorkspaceStore
    @AppStorage(WorkspaceSettings.showTabBarKey) private var showTabBar = WorkspaceSettings.showTabBarDefault

    var body: some View {
        if showTabBar || workspace.tabs.count > 1 {
            RepositoryTabBar(workspace: workspace)
        }
    }
}

/// A tab being dragged along the strip. The workspace order stays put until the drop; meanwhile the pill follows
/// the pointer and the tabs it passes slide one slot over, so the swap is visible before it happens.
/// Every tab has the same width, so `slot` (width plus spacing) is all the geometry this needs.
struct TabDrag: Equatable {
    let id: UUID
    let source: Int
    /// Indices the tab may land on: its own pinned or unpinned group.
    let range: ClosedRange<Int>
    let slot: CGFloat
    var translation: CGFloat = 0

    /// Where the tab lands if dropped now: it takes a neighbour's place once past that neighbour's midpoint.
    var target: Int {
        guard slot > 0 else { return source }
        let index = source + Int((translation / slot).rounded())
        return min(max(index, range.lowerBound), range.upperBound)
    }

    /// The dragged pill's offset, stopped at the ends of its group.
    var draggedOffset: CGFloat {
        let lower = CGFloat(range.lowerBound - source) * slot
        let upper = CGFloat(range.upperBound - source) * slot
        return min(max(translation, lower), upper)
    }

    /// How far the tab at `index` slides to open the gap at `target`.
    func offset(at index: Int) -> CGFloat {
        if index == source { return draggedOffset }
        if index > source && index <= target { return -slot }
        if index < source && index >= target { return slot }
        return 0
    }
}

/// Floating Liquid Glass capsule tab strip for switching between open repositories.
///
/// Built so that selecting a tab changes nothing but which capsule carries the glass: every tab has the same
/// width, and the leading glyph and close button always occupy their slots. Animation is scoped to the strip
/// (never `withAnimation` around the state change) so the repository content swaps in a single frame.
struct RepositoryTabBar: View {
    @Bindable var workspace: WorkspaceStore

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.appearance) private var appearance
    @Namespace private var tabGlassNamespace
    @State private var drag: TabDrag?
    /// Falls back to false even when the gesture is cancelled, which skips `onEnded`.
    @GestureState private var isReordering = false
    @State private var stripWidth: CGFloat = 0
    @State private var hoveredTabID: UUID?
    @State private var isNewTabHovered = false

    private static let tabSpacing = Spacing.xs
    private static let stripAnimation = Animation.snappy(duration: 0.2)
    private static let liftScale: CGFloat = 1.04
    private static let stripSpace = "repositoryTabStrip"

    private var scaledTabHeight: CGFloat {
        max(Sizing.tabHeight, round(Sizing.tabHeight * CGFloat(appearance.uiScale)))
    }

    private var scaledTabBarHeight: CGFloat {
        max(Sizing.tabBarHeight, scaledTabHeight + (Sizing.tabBarHeight - Sizing.tabHeight))
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: Spacing.m) {
                ScrollViewReader { proxy in
                    ScrollView(.horizontal) {
                        GlassGroup(spacing: Spacing.s) {
                            LazyHStack(spacing: Self.tabSpacing) {
                                ForEach(workspace.tabs) { tab in
                                    draggableTabPill(tab)
                                        .id(tab.id)
                                        .transition(.opacity)
                                }
                            }
                            .coordinateSpace(name: Self.stripSpace)
                        }
                        .animation(Self.stripAnimation, value: workspace.activeTabID)
                        .animation(Self.stripAnimation, value: workspace.tabs.map(\.id))
                    }
                    .scrollIndicators(.never)
                    .scrollClipDisabled()
                    .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { stripWidth = $0 }
                    // A tab opened or closed mid-drag (⌘T, ⌘W) invalidates the captured indices.
                    .onChange(of: workspace.tabs.map(\.id)) { drag = nil }
                    // A cancelled drag puts the tab back. A turn later, so a normal release has run `onEnded` first.
                    .onChange(of: isReordering) { _, active in
                        guard !active else { return }
                        DispatchQueue.main.async { settle(commit: false) }
                    }
                    .onChange(of: workspace.activeTabID) { _, newID in
                        guard let newID else { return }
                        // Minimal scroll: a tab that is already fully visible doesn't move.
                        withAnimation(Self.stripAnimation) {
                            proxy.scrollTo(newID)
                        }
                    }
                    .task(id: hoveredTabID) {
                        guard let id = hoveredTabID, id != workspace.activeTab?.id, drag == nil else { return }
                        try? await Task.sleep(for: .milliseconds(150))
                        guard !Task.isCancelled, hoveredTabID == id, drag == nil else { return }
                        workspace.prefetchTab(id)
                    }
                }

                newTabButton
            }
            .padding(.horizontal, Spacing.l)
            .frame(height: scaledTabBarHeight)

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

    // MARK: Reordering

    private func draggableTabPill(_ tab: RepositoryTab) -> some View {
        let isDragged = drag?.id == tab.id
        let index = workspace.tabs.firstIndex { $0.id == tab.id } ?? 0

        return tabPill(tab)
            .scaleEffect(isDragged && !reduceMotion ? Self.liftScale : 1)
            .animation(reduceMotion ? nil : Self.stripAnimation, value: isDragged)
            .offset(x: drag?.offset(at: index) ?? 0)
            // The dragged pill tracks the pointer exactly; only the tabs making room animate.
            .animation(isDragged || reduceMotion ? nil : Self.stripAnimation, value: drag?.target)
            .zIndex(isDragged ? 1 : 0)
            .gesture(reorderGesture(for: tab))
    }

    private func reorderGesture(for tab: RepositoryTab) -> some Gesture {
        DragGesture(minimumDistance: Spacing.xs, coordinateSpace: .named(Self.stripSpace))
            .updating($isReordering) { _, active, _ in active = true }
            .onChanged { value in
                guard var next = drag?.id == tab.id ? drag : startDrag(tab) else { return }
                let previousTarget = next.target
                next.translation = value.translation.width
                drag = next
                if next.target != previousTarget {
                    NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
                }
            }
            .onEnded { _ in settle(commit: true) }
    }

    private func startDrag(_ tab: RepositoryTab) -> TabDrag? {
        let tabs = workspace.tabs
        guard let source = tabs.firstIndex(where: { $0.id == tab.id }),
              let first = tabs.firstIndex(where: { $0.isPinned == tab.isPinned }),
              let last = tabs.lastIndex(where: { $0.isPinned == tab.isPinned }) else { return nil }
        let pillWidth = tabWidth(in: stripWidth)
        return TabDrag(id: tab.id, source: source, range: first...last, slot: pillWidth + Self.tabSpacing)
    }

    /// Releases the pill, committing the new order on a drop, in one transaction so it settles from where the
    /// pointer left it.
    private func settle(commit: Bool) {
        guard let ended = drag else { return }
        var transaction = Transaction(animation: Self.stripAnimation)
        transaction.disablesAnimations = reduceMotion
        withTransaction(transaction) {
            if commit, ended.target != ended.source, workspace.tabs.indices.contains(ended.target) {
                workspace.moveTab(fromID: ended.id, toID: workspace.tabs[ended.target].id)
            }
            drag = nil
        }
    }

    // MARK: Tab

    private func tabWidth(in container: CGFloat) -> CGFloat {
        let count = CGFloat(max(workspace.tabs.count, 1))
        let share = (container - (count - 1) * Self.tabSpacing) / count
        return min(max(share, Sizing.tabMinWidth), Sizing.tabMaxWidth)
    }

    private func tabPill(_ tab: RepositoryTab) -> some View {
        let isActive = workspace.activeTab?.id == tab.id
        let isDragged = drag?.id == tab.id
        // While dragging, tabs sliding under the pointer must not light up.
        let isHovered = drag == nil ? hoveredTabID == tab.id : isDragged
        let showsClose = !tab.isPinned && (isHovered || isActive)

        return HStack(spacing: Spacing.m) {
            leadingGlyph(tab, isActive: isActive)

            Text(workspace.disambiguatedTitle(for: tab))
                .appFont(.body, .medium)
                .foregroundStyle(isActive ? .primary : .secondary)
                .lineLimit(1)
                .truncationMode(.middle)
                .frame(maxWidth: .infinity, alignment: .leading)

            if !tab.isNewTab, (tab.behindCount > 0 || tab.aheadCount > 0) {
                HStack(spacing: Spacing.xxs) {
                    if tab.behindCount > 0 {
                        Text("↓\(tab.behindCount)")
                            .foregroundStyle(Palette.info)
                    }
                    if tab.aheadCount > 0 {
                        Text("↑\(tab.aheadCount)")
                            .foregroundStyle(.secondary)
                    }
                }
                .appFont(.micro, .semibold, design: .monospaced)
                .fixedSize()
                .help(remoteDeltaHelp(ahead: tab.aheadCount, behind: tab.behindCount))
            }

            TabCloseButton(visible: showsClose) { workspace.closeTab(tab.id) }
        }
        .padding(.horizontal, Spacing.xl)
        .frame(height: scaledTabHeight)
        .containerRelativeFrame(.horizontal) { length, _ in tabWidth(in: length) }
        .background {
            if isDragged && !isActive {
                // Lifted: opaque enough that the titles passing underneath don't show through.
                Capsule()
                    .fill(.regularMaterial)
                    .shadow(color: .black.opacity(0.18), radius: Spacing.s, y: Spacing.xxs)
            } else if isHovered && !isActive {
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
        .modifier(TabCloseAccessibilityAction(enabled: !tab.isPinned) {
            workspace.closeTab(tab.id)
        })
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

    private func remoteDeltaHelp(ahead: Int, behind: Int) -> String {
        var parts: [String] = []
        if behind > 0 { parts.append("\(behind) behind upstream") }
        if ahead > 0 { parts.append("\(ahead) ahead of upstream") }
        return parts.joined(separator: ", ")
    }

    // MARK: Context menu

    @ViewBuilder
    private func tabContextMenu(for tab: RepositoryTab) -> some View {
        Button(tab.isPinned ? "Unpin Tab" : "Pin Tab") {
            workspace.togglePin(tab.id)
        }
        .disabled(tab.isNewTab)

        Divider()

        Button(tab.isPinned ? "Unpin and Close Tab" : "Close Tab") {
            if tab.isPinned {
                workspace.unpinAndCloseTab(tab.id)
            } else {
                workspace.closeTab(tab.id)
            }
        }

        if workspace.tabs.count > 1 {
            Button("Close Other Tabs") {
                workspace.closeOtherTabs(keeping: tab.id)
            }
            .disabled(!workspace.tabs.contains { $0.id != tab.id && !$0.isPinned })
        }

        if let idx = workspace.tabs.firstIndex(where: { $0.id == tab.id }),
           idx < workspace.tabs.count - 1 {
            Button("Close Tabs to the Right") {
                workspace.closeTabsToTheRight(of: tab.id)
            }
            .disabled(!workspace.tabs.dropFirst(idx + 1).contains { !$0.isPinned })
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
        .accessibilityLabel("Close Tab")
    }
}

private struct TabCloseAccessibilityAction: ViewModifier {
    let enabled: Bool
    let action: () -> Void

    func body(content: Content) -> some View {
        if enabled {
            content.accessibilityAction(named: "Close Tab", action)
        } else {
            content
        }
    }
}
