import SwiftUI
import AppKit

// MARK: - Metrics / models

enum GraphMetrics {
    static let rowHeight: CGFloat = 26
    static let laneWidth: CGFloat = 14
    static let padding: CGFloat = 10
    static let maxVisibleLanes = 14
    static let dateWidth: CGFloat = 132
    static let authorWidth: CGFloat = 150
    static let commitWidth: CGFloat = 78

    static func graphWidth(lanes: Int) -> CGFloat {
        max(56, padding * 2 + CGFloat(min(max(lanes, 1), maxVisibleLanes)) * laneWidth)
    }
    static func x(_ lane: Int) -> CGFloat { padding + (CGFloat(lane) + 0.5) * laneWidth }
}

/// Everything a row needs, computed once per history reload (no per-row formatting or filtering at scroll time).
struct CommitRowModel: Identifiable, Equatable, Sendable {
    var id: String { commit.id }
    let commit: Commit
    let layout: GraphRow
    let dateText: String
    let badges: [RefBadge]
    let isHead: Bool
    let searchKey: String

    var laneColor: Color { Palette.lane(layout.colorIndex) }

    /// `searchKey` is derived from `commit`, so it is left out of the comparison.
    static func == (a: CommitRowModel, b: CommitRowModel) -> Bool {
        a.commit == b.commit && a.layout == b.layout && a.isHead == b.isHead
            && a.dateText == b.dateText && a.badges == b.badges
    }
}

/// Coarse list width, so column visibility changes at thresholds instead of every resize frame.
private enum ListTier {
    case narrow, medium, wide
    init(width: CGFloat) { self = width > 700 ? .wide : width > 520 ? .medium : .narrow }
}

private struct WidthTiers: Equatable {
    let list: ListTier
    let header: Int
}

private struct ColumnLayout: Equatable {
    var showGraph: Bool
    var graphWidth: CGFloat
    var showDate: Bool
    var showAuthor: Bool
}

private struct ScrollRequest: Equatable {
    let id: String
    var centered = true
    let token = UUID()
}

private struct NamePrompt {
    enum Kind { case branch, tag }
    let kind: Kind
    let sha: String
    var title: String { kind == .branch ? "Create Branch" : "Create Tag" }
    var message: String { "At commit \(sha.prefix(8))" }
}

/// Display-ready history of one repository (row models, lane layout, id index). Built off the main thread and
/// cached on `RepositoryStore`, so a tab that is switched back to shows its rows in the first frame.
struct HistoryModel: Sendable {
    var rows: [CommitRowModel] = []
    var maxLanes = 1
    var indexByID: [String: Int] = [:]
    /// HEAD the rows were built for (it decides which row carries the HEAD badge).
    var head: String?

    static let empty = HistoryModel()

    static func build(commits: [Commit], head: String?, paletteSize: Int) -> HistoryModel {
        let layout = GraphLayout.compute(commits, paletteSize: paletteSize)
        // A local formatter: `DateFormatter` is not thread-safe to share, and this runs off the main thread.
        let formatter = DateFormatter()
        formatter.dateFormat = "d MMM yyyy HH:mm"
        var models: [CommitRowModel] = []
        models.reserveCapacity(commits.count)
        var index: [String: Int] = [:]
        index.reserveCapacity(commits.count)
        for (i, c) in commits.enumerated() {
            let isHead = c.id == head
            models.append(CommitRowModel(
                commit: c,
                layout: layout.rows[i],
                dateText: formatter.string(from: c.date),
                badges: RefBadge.make(from: c.refs, isHead: isHead),
                isHead: isHead,
                searchKey: "\(c.subject) \(c.authorName) \(c.authorEmail) \(c.id)".lowercased()))
            index[c.id] = i
        }
        return HistoryModel(rows: models, maxLanes: layout.maxLanes, indexByID: index, head: head)
    }
}

// MARK: - Main view

struct CommitGraphView: View {
    @Bindable var store: RepositoryStore

    @State private var scrollRequest: ScrollRequest?
    @State private var internalSelection: String?
    @State private var pendingTarget: String?

    @State private var namePrompt: NamePrompt?
    @State private var nameInput = ""
    @State private var showNamePrompt = false
    @State private var hardResetTarget: Commit?
    @State private var showHardReset = false
    @State private var detachTarget: Commit?
    @State private var showDetachConfirm = false

    /// Width tiers, updated only when a threshold is crossed (never per resize frame).
    @State private var listTier = ListTier.wide
    @State private var headerTier = 0

    @FocusState private var listFocused: Bool
    @FocusState private var searchFocused: Bool

    private var rows: [CommitRowModel] { store.history.rows }
    private var maxLanes: Int { store.history.maxLanes }
    private var indexByID: [String: Int] { store.history.indexByID }

    private var query: String { store.searchText.trimmingCharacters(in: .whitespaces).lowercased() }
    private var isSearching: Bool { !query.isEmpty }

    private var displayed: [CommitRowModel] {
        guard isSearching else { return rows }
        let q = query
        return rows.filter { $0.searchKey.contains(q) }
    }

    private var uncommittedCount: Int {
        Set((store.status.staged + store.status.unstaged + store.status.conflicted).map(\.path)).count
    }
    private var showUncommitted: Bool {
        guard !isSearching, !store.status.isClean else { return false }
        return store.branchFilter == nil || store.branchFilter == store.status.branch
    }

    var body: some View {
        VStack(spacing: 0) {
            headerBar
            Divider()
            let cols = columns()
            VStack(spacing: 0) {
                columnHeader(cols)
                Divider()
                content(cols)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(minWidth: 0, maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .onGeometryChange(for: WidthTiers.self) {
            WidthTiers(list: ListTier(width: $0.size.width), header: Self.headerTier(for: $0.size.width))
        } action: { tiers in
            // Hop out of the layout pass before touching observable state.
            Task { @MainActor in
                listTier = tiers.list
                headerTier = tiers.header
            }
        }
        .background(Palette.surface)
        .task {
            historyDidChange()
            handleSidebar(store.sidebarSelection)
        }
        .onChange(of: store.historyVersion) { _, _ in historyDidChange() }
        .onChange(of: store.selectedCommitID) { _, _ in syncInspectorAccent() }
        .onChange(of: store.sidebarSelection) { _, sel in handleSidebar(sel) }
        .onChange(of: store.selectedCommitID) { _, id in
            guard let id else { return }
            if id == internalSelection { return }
            scrollRequest = ScrollRequest(id: id)
        }
        .onChange(of: store.branchFilter) { _, _ in Task { await store.reloadCommits() } }
        .onChange(of: store.showRemoteBranches) { _, _ in Task { await store.reloadCommits() } }
        .onChange(of: store.focusSearchToken) { _, _ in searchFocused = true }
        .onChange(of: store.jumpToHeadToken) { _, _ in if let head = store.headSHA { reveal(head) } }
        .onChange(of: store.refs) { _, refs in
            if let f = store.branchFilter, !refs.contains(where: { $0.kind == .localBranch && $0.name == f }) {
                store.branchFilter = nil
            }
        }
        .alert(namePrompt?.title ?? "", isPresented: $showNamePrompt) {
            TextField("Name", text: $nameInput)
            Button("Create") { commitNamePrompt() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(namePrompt?.message ?? "")
        }
        .alert("Check Out Commit?", isPresented: $showDetachConfirm) {
            Button("Check Out") {
                if let c = detachTarget { Task { await store.checkout(.detached(c.id)) } }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This detaches HEAD at \(detachTarget?.shortID ?? ""). Commits you make there belong to no branch until you create one.")
        }
        .alert("Hard Reset?", isPresented: $showHardReset) {
            Button("Reset Hard", role: .destructive) {
                if let c = hardResetTarget {
                    let sha = c.id
                    run("Resetting…", success: "Reset to \(c.shortID)") { try await $0.reset(to: sha, mode: "--hard") }
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This moves the current branch to \(hardResetTarget?.shortID ?? "") and discards all uncommitted changes. This cannot be undone.")
        }
    }

    // MARK: Header bar

    private var headerBar: some View {
        headerRow(showLabel: headerTier == 0, showCount: headerTier <= 1,
                  searchWidth: [250, 200, 160, nil][min(headerTier, 3)], compactToggle: headerTier >= 3)
            .padding(.leading, Spacing.xl)
            .padding(.trailing, Spacing.xxl)
            .padding(.vertical, Spacing.s)
            .background(Palette.surface)
            .fixedSize(horizontal: false, vertical: true)
            .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
            .clipped()
    }

    private static func headerTier(for width: CGFloat) -> Int {
        width >= 860 ? 0 : width >= 680 ? 1 : width >= 560 ? 2 : 3
    }

    private func headerRow(showLabel: Bool, showCount: Bool, searchWidth: CGFloat?, compactToggle: Bool) -> some View {
        HStack(spacing: Spacing.m) {
            branchFilterMenu

            RemoteBranchesButton(
                isOn: $store.showRemoteBranches,
                disabled: store.branchFilter != nil,
                showLabel: showLabel,
                compact: compactToggle
            )

            Spacer(minLength: Spacing.m)

            if (store.isLoading || !store.hasLoadedOnce) && rows.isEmpty {
                ProgressView().controlSize(.small)
            } else if showCount {
                Text(countLabel)
                    .appFont(.caption)
                    .monospacedDigit()
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
                    .fixedSize()
            }

            searchField(width: searchWidth)
        }
    }

    private var branchFilterMenu: some View {
        let isFiltered = store.branchFilter != nil
        return Menu {
            Button {
                store.branchFilter = nil
            } label: {
                if store.branchFilter == nil { Label("All Branches", systemImage: "checkmark") }
                else { Text("All Branches") }
            }
            if !store.localBranches.isEmpty {
                Divider()
                ForEach(store.localBranches) { b in
                    Button {
                        store.branchFilter = b.name
                    } label: {
                        if store.branchFilter == b.name { Label(b.name, systemImage: "checkmark") }
                        else { Text(b.name) }
                    }
                }
            }
        } label: {
            HStack(spacing: Spacing.s) {
                Image(systemName: "arrow.triangle.branch")
                    .appFont(.caption)
                    .foregroundStyle(isFiltered ? Palette.accent : .secondary)
                Text(store.branchFilter ?? "All Branches")
                    .appFont(.control, isFiltered ? .semibold : .medium)
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .fixedSize()
                Image(systemName: "chevron.up.chevron.down")
                    .appFont(.nano, .semibold)
                    .foregroundStyle(.tertiary)
            }
            .padding(.horizontal, Spacing.m)
            .padding(.vertical, Spacing.xs + 1)
            .background(isFiltered ? Palette.accent.opacity(0.14) : Color.primary.opacity(0.06), in: Capsule())
            .overlay(Capsule().strokeBorder(isFiltered ? Palette.accent.opacity(0.32) : Color.primary.opacity(0.10), lineWidth: 0.5))
            .contentShape(Capsule())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("Filter by branch")
    }

    private var countLabel: String {
        isSearching ? "\(displayed.count) of \(rows.count)" : "\(rows.count) commits"
    }

    private func searchField(width: CGFloat?) -> some View {
        HStack(spacing: Spacing.s) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary).appFont(.caption)
            TextField("Search message, author, SHA", text: $store.searchText)
                .textFieldStyle(.plain)
                .appFont(.control)
                .focused($searchFocused)
                .onKeyPress(.escape) {
                    if !store.searchText.isEmpty {
                        store.searchText = ""
                    } else {
                        searchFocused = false
                        listFocused = true
                    }
                    return .handled
                }
            if !store.searchText.isEmpty {
                Button { store.searchText = "" } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, Spacing.l).padding(.vertical, 5)
        .frame(width: width)
        .frame(minWidth: width == nil ? 120 : nil)
        .glassCapsule()
        .help("Search commits (⌘F)")
    }

    // MARK: Columns

    private func columns() -> ColumnLayout {
        ColumnLayout(showGraph: !isSearching,
                     graphWidth: GraphMetrics.graphWidth(lanes: maxLanes),
                     showDate: listTier != .narrow,
                     showAuthor: listTier == .wide)
    }

    private func columnHeader(_ cols: ColumnLayout) -> some View {
        HStack(spacing: 0) {
            if cols.showGraph { headerCell("Graph").frame(width: cols.graphWidth, alignment: .leading).padding(.leading, 0) }
            headerCell("Description").padding(.leading, cols.showGraph ? 4 : 14).frame(maxWidth: .infinity, alignment: .leading)
            if cols.showDate { headerCell("Date").frame(width: GraphMetrics.dateWidth, alignment: .leading) }
            if cols.showAuthor { headerCell("Author").frame(width: GraphMetrics.authorWidth, alignment: .leading) }
            headerCell("Commit").frame(width: GraphMetrics.commitWidth, alignment: .leading)
        }
        .padding(.trailing, 14)
        .frame(height: 24)
        .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
        .clipped()
        .background(Palette.surface)
    }

    private func headerCell(_ title: String) -> some View {
        Text(title)
            .appFont(.caption, .semibold)
            .foregroundStyle(.secondary)
            .padding(.leading, title == "Graph" ? 12 : 0)
    }

    // MARK: List

    @ViewBuilder
    private func content(_ cols: ColumnLayout) -> some View {
        let list = displayed
        if rows.isEmpty {
            if store.isLoading || !store.hasLoadedOnce {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ContentUnavailableView("No Commits", systemImage: "point.topleft.down.to.point.bottomright.curvepath",
                                       description: Text("This repository has no commits yet."))
            }
        } else if list.isEmpty {
            ContentUnavailableView.search(text: store.searchText)
        } else {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 0) {
                        if showUncommitted {
                            UncommittedRowView(count: uncommittedCount, cols: cols,
                                               headLane: rows.first?.isHead == true ? rows[0].layout.nodeLane : 0,
                                               colorIndex: rows.first?.layout.colorIndex ?? 0,
                                               connectsToHead: rows.first?.isHead == true)
                                .onTapGesture { store.sidebarSelection = .changes }
                        }
                        ForEach(list) { row in
                            CommitRowView(row: row, isSelected: store.selectedCommitID == row.id, cols: cols)
                                .equatable()
                                .contentShape(Rectangle())
                                .gesture(TapGesture(count: 2).onEnded { select(row.id) })
                                .simultaneousGesture(TapGesture().onEnded { select(row.id) })
                                .contextMenu { contextMenu(for: row.commit) }
                        }
                    }
                    .padding(.bottom, 12)
                }
                .scrollContentBackground(.hidden)
                .focusable()
                .focused($listFocused)
                .focusEffectDisabled()
                .onKeyPress(.downArrow) { move(1, in: list, proxy); return .handled }
                .onKeyPress(.upArrow) { move(-1, in: list, proxy); return .handled }
                .onKeyPress(.return) {
                    if store.selectedCommitID == nil, let first = list.first { select(first.id) }
                    else { store.showCommitInspector.toggle() }
                    return .handled
                }
                .onKeyPress(.space) {
                    if store.selectedCommitID == nil, let first = list.first { select(first.id) }
                    else { store.showCommitInspector.toggle() }
                    return .handled
                }
                .onKeyPress(.escape) {
                    if store.showCommitInspector {
                        store.showCommitInspector = false
                        return .handled
                    }
                    guard store.selectedCommitID != nil else { return .ignored }
                    store.selectedCommitID = nil
                    return .handled
                }
                .onChange(of: scrollRequest) { _, req in
                    guard let req else { return }
                    Task { @MainActor in
                        try? await Task.sleep(for: .milliseconds(30))
                        withAnimation(.easeInOut(duration: 0.25)) {
                            proxy.scrollTo(req.id, anchor: req.centered ? .center : nil)
                        }
                    }
                }
            }
        }
    }

    // MARK: Selection / navigation

    private func select(_ id: String) {
        internalSelection = id
        listFocused = true
        store.selectedCommitID = id
        store.showCommitInspector = true
    }

    private func move(_ delta: Int, in list: [CommitRowModel], _ proxy: ScrollViewProxy) {
        guard !list.isEmpty else { return }
        let current = store.selectedCommitID.flatMap { id in list.firstIndex { $0.id == id } }
        let next = current.map { min(max($0 + delta, 0), list.count - 1) } ?? 0
        let id = list[next].id
        internalSelection = id
        store.selectedCommitID = id
        proxy.scrollTo(id, anchor: nil)
    }

    /// The inspector lives in `RepositoryContentView` (so it spans the full height up to the toolbar, beside the tab
    /// strip); the lane colour only this view knows is handed over through the store.
    private func syncInspectorAccent() {
        store.selectedCommitAccent = store.selectedCommitID
            .flatMap { indexByID[$0] }
            .map { rows[$0].laneColor } ?? Palette.accent
    }

    private func handleSidebar(_ sel: SidebarItem?) {
        switch sel {
        case .branch(let ref), .tag(let ref):
            if indexByID[ref.target] != nil { reveal(ref.target) }
            else { pendingTarget = ref.target }
        default:
            break
        }
    }

    private func reveal(_ sha: String) {
        pendingTarget = nil
        if isSearching { store.searchText = "" }
        internalSelection = sha
        store.selectedCommitID = sha
        store.showCommitInspector = true
        scrollRequest = ScrollRequest(id: sha)
    }

    // MARK: Data

    /// The rows themselves are built by the store; this only reacts to a fresh set arriving.
    private func historyDidChange() {
        syncInspectorAccent()
        if let target = pendingTarget, indexByID[target] != nil { reveal(target) }
    }

    // MARK: Context menu & actions

    @ViewBuilder
    private func contextMenu(for commit: Commit) -> some View {
        let sha = commit.id
        Button("Checkout (Detached)…", systemImage: "arrow.uturn.right") {
            detachTarget = commit
            showDetachConfirm = true
        }
        Divider()
        Button("Create Branch Here…", systemImage: "arrow.triangle.branch") { prompt(.branch, sha) }
        Button("Create Tag Here…", systemImage: "tag") { prompt(.tag, sha) }
        Divider()
        Button("Cherry-pick", systemImage: "arrow.triangle.pull") {
            run("Cherry-picking…", success: "Cherry-picked \(commit.shortID)") { try await $0.cherryPick(sha) }
        }
        Button("Revert", systemImage: "arrow.uturn.backward") {
            run("Reverting…", success: "Reverted \(commit.shortID)") { try await $0.revert(sha) }
        }
        Menu("Reset Current Branch to Here", systemImage: "arrow.counterclockwise") {
            Button("Soft (Keep Changes Staged)") {
                run("Resetting…", success: "Reset to \(commit.shortID)") { try await $0.reset(to: sha, mode: "--soft") }
            }
            Button("Mixed (Keep Changes)") {
                run("Resetting…", success: "Reset to \(commit.shortID)") { try await $0.reset(to: sha, mode: "--mixed") }
            }
            Button("Hard (Discard Changes)…", role: .destructive) {
                hardResetTarget = commit
                showHardReset = true
            }
        }
        if commit.id == store.headSHA {
            Button("Undo Last Commit", systemImage: "arrow.uturn.backward.circle") {
                Task { await store.undoLastCommit() }
            }
        }
        Divider()
        Button("Copy SHA", systemImage: "doc.on.doc") { copy(sha) }
        Button("Copy Short SHA", systemImage: "number") { copy(String(sha.prefix(7))) }
        Button("Copy Message", systemImage: "text.quote") { copy(commit.fullMessage) }
    }

    private func prompt(_ kind: NamePrompt.Kind, _ sha: String) {
        namePrompt = NamePrompt(kind: kind, sha: sha)
        nameInput = ""
        showNamePrompt = true
    }

    private func commitNamePrompt() {
        let name = nameInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let p = namePrompt, !name.isEmpty else { return }
        let sha = p.sha
        switch p.kind {
        case .branch:
            run("Creating branch…", success: "Created branch \(name)") { try await $0.createBranch(name, from: sha, checkout: true) }
        case .tag:
            run("Creating tag…", success: "Created tag \(name)") { try await $0.createTag(name, at: sha) }
        }
    }

    private func run(_ label: String, success: String, _ op: @escaping @Sendable (GitRepository) async throws -> Void) {
        Task { await store.perform(label, success: success, op) }
    }

    private func copy(_ string: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(string, forType: .string)
    }
}

private struct RemoteBranchesButton: View {
    @Binding var isOn: Bool
    let disabled: Bool
    let showLabel: Bool
    let compact: Bool

    @State private var hovering = false

    private var active: Bool { isOn && !disabled }

    var body: some View {
        Button { isOn.toggle() } label: {
            HStack(spacing: Spacing.xs) {
                Image(systemName: "cloud").appFont(.caption)
                if !compact {
                    Text(showLabel ? "Remote Branches" : "Remotes")
                        .appFont(.control, .medium)
                        .lineLimit(1)
                }
            }
            .foregroundStyle(active ? Color.primary : Color.secondary.opacity(0.7))
            .padding(.horizontal, Spacing.m)
            .padding(.vertical, Spacing.xs + 1)
            .background(
                active
                    ? Color.primary.opacity(hovering ? 0.12 : 0.08)
                    : (hovering ? Color.primary.opacity(0.05) : .clear),
                in: Capsule()
            )
            .overlay(Capsule().strokeBorder(Color.primary.opacity(active ? 0.14 : 0.09), lineWidth: 0.5))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .fixedSize()
        .onHover { hovering = $0 }
        .disabled(disabled)
        .opacity(disabled ? 0.4 : 1)
        .help(disabled
              ? "Remote branches are hidden while filtering a local branch"
              : (isOn ? "Hide Remote Branches" : "Show Remote Branches"))
        .accessibilityLabel("Show Remote Branches")
        .accessibilityValue(isOn ? "On" : "Off")
    }
}

// MARK: - Rows

private struct CommitRowView: View, Equatable {
    let row: CommitRowModel
    let isSelected: Bool
    let cols: ColumnLayout

    @State private var hovering = false
    private let maxBadges = 3

    static func == (a: CommitRowView, b: CommitRowView) -> Bool {
        a.row == b.row && a.isSelected == b.isSelected && a.cols == b.cols
    }

    var body: some View {
        HStack(spacing: 0) {
            if cols.showGraph {
                GraphCanvas(row: row.layout, isHead: row.isHead, width: cols.graphWidth)
            }
            description
                .padding(.leading, cols.showGraph ? 4 : 14)
                .frame(maxWidth: .infinity, alignment: .leading)
            if cols.showDate {
                Text(row.dateText)
                    .foregroundStyle(.secondary)
                    .frame(width: GraphMetrics.dateWidth, alignment: .leading)
            }
            if cols.showAuthor {
                HStack(spacing: 6) {
                    AvatarView(name: row.commit.authorName, size: 16)
                    Text(row.commit.authorName).lineLimit(1)
                }
                .foregroundStyle(.secondary)
                .frame(width: GraphMetrics.authorWidth, alignment: .leading)
            }
            Text(row.commit.shortID)
                .appFont(.detail, design: .monospaced)
                .foregroundStyle(.secondary)
                .frame(width: GraphMetrics.commitWidth, alignment: .leading)
        }
        .appFont(.row)
        .padding(.trailing, 14)
        .frame(height: GraphMetrics.rowHeight)
        .background {
            RoundedRectangle(cornerRadius: Radius.chip, style: .continuous)
                .fill(isSelected ? Color.accentColor.opacity(0.22) : (hovering ? Color.primary.opacity(0.05) : .clear))
                .padding(.horizontal, 4)
        }
        .onHover { hovering = $0 }
    }

    private var description: some View {
        HStack(spacing: 6) {
            ForEach(row.badges.prefix(maxBadges)) { badge in
                RefBadgeView(badge: badge, color: row.laneColor)
            }
            if row.badges.count > maxBadges {
                Text("+\(row.badges.count - maxBadges)")
                    .appFont(.label, .semibold)
                    .foregroundStyle(.secondary)
                    .help(row.badges.dropFirst(maxBadges).map(\.label).joined(separator: "\n"))
            }
            Text(row.commit.subject)
                .fontWeight(row.isHead ? .bold : .regular)
                .lineLimit(1)
                .truncationMode(.tail)
        }
    }
}

private struct UncommittedRowView: View {
    let count: Int
    let cols: ColumnLayout
    let headLane: Int
    let colorIndex: Int
    let connectsToHead: Bool

    @State private var hovering = false

    var body: some View {
        HStack(spacing: 0) {
            if cols.showGraph {
            Canvas { ctx, size in
                let x = GraphMetrics.x(headLane), mid = size.height / 2
                let color = Palette.lane(colorIndex)
                if connectsToHead {
                    var line = Path()
                    line.move(to: CGPoint(x: x, y: mid)); line.addLine(to: CGPoint(x: x, y: size.height + 0.5))
                    ctx.stroke(line, with: .color(color.opacity(0.7)),
                               style: StrokeStyle(lineWidth: 2, lineCap: .butt, dash: [3, 3]))
                }
                let node = Path(ellipseIn: CGRect(x: x - 4.5, y: mid - 4.5, width: 9, height: 9))
                ctx.erase(node)
                ctx.stroke(node, with: .color(color), style: StrokeStyle(lineWidth: 1.75, dash: [2.2, 2]))
            }
            .frame(width: cols.graphWidth, height: GraphMetrics.rowHeight)
            }

            HStack(spacing: 6) {
                Image(systemName: "pencil.and.list.clipboard").foregroundStyle(.secondary).appFont(.caption)
                Text("Uncommitted Changes (\(count))").italic()
            }
            .padding(.leading, cols.showGraph ? 4 : 14)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .appFont(.row)
        .foregroundStyle(.secondary)
        .padding(.trailing, 14)
        .frame(height: GraphMetrics.rowHeight)
        .background {
            RoundedRectangle(cornerRadius: Radius.chip, style: .continuous)
                .fill(hovering ? Color.primary.opacity(0.05) : .clear)
                .padding(.horizontal, 4)
        }
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .help("Show uncommitted changes")
    }
}

// MARK: - Graph drawing

struct GraphCanvas: View {
    let row: GraphRow
    let isHead: Bool
    let width: CGFloat

    var body: some View {
        Canvas { ctx, size in
            GraphCanvas.draw(row, isHead: isHead, in: &ctx, size: size)
        }
        .frame(width: width, height: GraphMetrics.rowHeight)
        .clipped()
        .allowsHitTesting(false)
    }

    static func draw(_ row: GraphRow, isHead: Bool, in ctx: inout GraphicsContext, size: CGSize) {
        let h = size.height, mid = h / 2
        let style = StrokeStyle(lineWidth: 2, lineCap: .butt, lineJoin: .round)

        for seg in row.segments {
            let color = Palette.lane(seg.colorIndex)
            let start: CGPoint, end: CGPoint
            switch seg.part {
            case .full:
                start = CGPoint(x: GraphMetrics.x(seg.fromLane), y: -0.5)
                end = CGPoint(x: GraphMetrics.x(seg.toLane), y: h + 0.5)
            case .upper:
                start = CGPoint(x: GraphMetrics.x(seg.fromLane), y: -0.5)
                end = CGPoint(x: GraphMetrics.x(seg.toLane), y: mid)
            case .lower:
                start = CGPoint(x: GraphMetrics.x(seg.fromLane), y: mid)
                end = CGPoint(x: GraphMetrics.x(seg.toLane), y: h + 0.5)
            }
            var path = Path()
            path.move(to: start)
            if start.x == end.x {
                path.addLine(to: end)
            } else {
                let d = (end.y - start.y) * 0.6
                path.addCurve(to: end,
                              control1: CGPoint(x: start.x, y: start.y + d),
                              control2: CGPoint(x: end.x, y: end.y - d))
            }
            if seg.fades {
                let shading = GraphicsContext.Shading.linearGradient(
                    Gradient(colors: [color, color.opacity(0)]),
                    startPoint: CGPoint(x: start.x, y: mid), endPoint: CGPoint(x: start.x, y: h))
                ctx.stroke(path, with: shading, style: style)
            } else {
                ctx.stroke(path, with: .color(color), style: style)
            }
        }

        let color = Palette.lane(row.colorIndex)
        let c = CGPoint(x: GraphMetrics.x(row.nodeLane), y: mid)
        if isHead {
            let ring = Path(ellipseIn: CGRect(x: c.x - 5.5, y: c.y - 5.5, width: 11, height: 11))
            ctx.erase(ring)
            ctx.stroke(ring, with: .color(color), style: StrokeStyle(lineWidth: 2.5))
        } else {
            let dot = Path(ellipseIn: CGRect(x: c.x - 3.5, y: c.y - 3.5, width: 7, height: 7))
            ctx.fill(dot, with: .color(color))
            if row.isMerge {
                let hole = Path(ellipseIn: CGRect(x: c.x - 1.5, y: c.y - 1.5, width: 3, height: 3))
                ctx.erase(hole)
            }
        }
    }
}

private extension GraphicsContext {
    /// Punches a transparent hole so nodes stay hollow on the translucent window background.
    func erase(_ path: Path) {
        var c = self
        c.blendMode = .destinationOut
        c.fill(path, with: .color(.black))
    }
}
