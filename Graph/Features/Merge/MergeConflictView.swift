import SwiftUI

/// Kaleidoscope-style three-way merge resolver. Shown when `store.sidebarSelection == .conflicts`.
struct MergeConflictView: View {
    @Bindable var store: RepositoryStore
    @State private var model: MergeResolverModel
    @State private var showAbortConfirm = false

    init(store: RepositoryStore, model: MergeResolverModel? = nil) {
        self.store = store
        _model = State(initialValue: model ?? MergeResolverModel(store: store))
    }

    var body: some View {
        Group {
            if store.status.conflicted.isEmpty {
                if store.status.mergeInProgress { resolvedState } else { emptyState }
            } else {
                resolver
            }
        }
        .onAppear { model.sync() }
        .onChange(of: model.conflictPaths) { _, _ in model.sync() }
        .confirmationDialog("Abort the merge?", isPresented: $showAbortConfirm, titleVisibility: .visible) {
            Button("Abort Merge", role: .destructive) { Task { await model.abortMerge() } }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("All conflict resolutions will be discarded and the branch returns to its state before the merge.")
        }
    }

    // MARK: States

    private var emptyState: some View {
        ContentUnavailableView {
            Label("No Merge in Progress", systemImage: "arrow.triangle.merge")
        } description: {
            Text("When a merge produces conflicts, they show up here so you can resolve them side by side.")
        }
    }

    private var resolvedState: some View {
        ContentUnavailableView {
            Label("All Conflicts Resolved", systemImage: "checkmark.circle")
        } description: {
            resolvedDescription
        } actions: {
            GlassGroup(spacing: Spacing.m) {
                HStack(spacing: Spacing.m) {
                    Button("Abort Merge…", role: .destructive) { showAbortConfirm = true }
                        .glassButtonStyle()
                        .controlSize(.large)
                        .pointingHandCursor()
                    Button("Review in Changes") { store.sidebarSelection = .changes }
                        .glassButtonStyle(prominent: true)
                        .controlSize(.large)
                        .pointingHandCursor()
                        .keyboardShortcut(.defaultAction)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    @ViewBuilder
    private var resolvedDescription: some View {
        let stagedCount = store.status.staged.count
        if let h = model.header, h.inMerge {
            if stagedCount > 0 {
                Text("Merging \(Text(h.theirsBranch).monospaced()) into \(Text(h.oursBranch).monospaced()) with \(stagedCount) staged \(stagedCount == 1 ? "file" : "files"). Review the result and commit from Changes.")
            } else {
                Text("Merging \(Text(h.theirsBranch).monospaced()) into \(Text(h.oursBranch).monospaced()). Review the result and commit from Changes.")
            }
        } else if stagedCount > 0 {
            Text("\(stagedCount) staged \(stagedCount == 1 ? "file is" : "files are") ready. Review the result and commit the merge from Changes.")
        } else {
            Text("Review the staged result and commit the merge from Changes.")
        }
    }

    // MARK: Main layout

    private var resolver: some View {
        HStack(spacing: 0) {
            MergeFileList(model: model)
                .frame(width: 220)
            Divider()
            VStack(spacing: 0) {
                MergeTopBar(model: model)
                MergeHeaderCards(header: model.header, fileLevelTitle: model.session?.fileLevel?.title)
                    .equatable()
                    .padding(.horizontal, 14).padding(.bottom, 10)
                panes
                Divider()
                MergeBottomBar(model: model, showAbortConfirm: $showAbortConfirm)
            }
        }
    }

    private var panes: some View {
        GeometryReader { geo in
            let conn = MergeMetrics.connector
            let colW = max((geo.size.width - 2 * conn) / 3, 80)
            VStack(spacing: 0) {
                MergeBreadcrumbs(model: model, colW: colW, conn: conn)
                Divider()
                if let s = model.session {
                    if model.isEditing {
                        MergeEditPanes(model: model, session: s, colW: colW, conn: conn)
                    } else {
                        MergeRowsScroll(model: model, colW: colW, conn: conn)
                    }
                } else if let path = model.selectedPath, let err = model.loadErrors[path] {
                    ContentUnavailableView("Couldn't load \(path)", systemImage: "exclamationmark.triangle", description: Text(err))
                } else {
                    ProgressView().controlSize(.small).frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        }
        .background(Palette.surface)
    }
}

enum MergeMetrics {
    static let connector: CGFloat = 44
    static let rowHeight: CGFloat = 19
    static let numberWidth: CGFloat = 44
}

// MARK: - Top bar

private struct MergeTopBar: View {
    let model: MergeResolverModel

    private var title: String {
        guard let s = model.session else { return model.selectedPath.map { ($0 as NSString).lastPathComponent } ?? "Conflicts" }
        let l = model.layout
        let name = (s.path as NSString).lastPathComponent
        return "\(name) — \(l.additions) Additions, \(l.deletions) Deletions, \(l.changes) Changes, \(s.hunks.count) Conflicts"
    }

    var body: some View {
        HStack(spacing: 12) {
            Text(title).appFont(.body, .bold).lineLimit(1).truncationMode(.middle)
                .frame(maxWidth: .infinity, alignment: .leading)
            statusCapsule.fixedSize()
        }
        .padding(.horizontal, 16).padding(.vertical, 10)
    }

    /// The glass stays constant; "all resolved" is a cheap tint laid over it. Swapping the glass tint
    /// (or animating it) re-renders the glass and costs ~150ms per toggle.
    private var statusCapsule: some View {
        let n = model.totalUnresolved
        let done = n == 0
        return HStack(spacing: 8) {
            Text(done ? "All Conflicts Resolved" : "\(n) Unresolved Conflict\(n == 1 ? "" : "s")")
                .appFont(.body, .semibold)
            Image(systemName: done ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                .foregroundStyle(done ? Palette.addition : Palette.conflict)
        }
        .padding(.horizontal, 16).padding(.vertical, 7)
        .glassCapsule()
        .overlay { Capsule().fill(Palette.addition.opacity(done ? 0.2 : 0)).allowsHitTesting(false) }
    }
}

// MARK: - Bottom bar

private struct BarWidthKey: PreferenceKey {
    static let defaultValue: CGFloat = .infinity
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = nextValue() }
}

private struct MergeBottomBar: View {
    let model: MergeResolverModel
    @Binding var showAbortConfirm: Bool
    /// Below this width the file actions drop their text labels. (Replaces `ViewThatFits`, which re-measured two
    /// copies of every glass button on each update — ~250ms per conflict action.)
    @State private var compact = false
    private static let compactBelow: CGFloat = 1160

    var body: some View {
        let s = model.session
        let count = s?.hunks.count ?? 0
        let idx = (model.hunkIndex ?? 0) + 1
        let currentRes = s?.resolution(model.currentHunk) ?? .unresolved
        let fileLevel = s?.fileLevel != nil
        return HStack(spacing: 12) {
            HStack(spacing: 8) {
                if count > 0 {
                    Text("Conflict \(idx) of \(count)").appFont(.control, .medium)
                    Image(systemName: currentRes == .unresolved ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                        .foregroundStyle(currentRes == .unresolved ? Palette.conflict : Palette.addition)
                } else {
                    Text(s == nil ? "Loading…" : "No conflict markers").appFont(.control).foregroundStyle(.secondary)
                }
                GlassGroup(spacing: 4) {
                    HStack(spacing: 2) {
                        Button { model.goto(delta: -1) } label: { Image(systemName: "chevron.up") }
                            .help("Previous conflict (⌥⌘↑)")
                            .keyboardShortcut(.upArrow, modifiers: [.command, .option])
                            .pointingHandCursor(!(count < 2 || model.isEditing))
                        Button { model.goto(delta: 1) } label: { Image(systemName: "chevron.down") }
                            .help("Next conflict (⌥⌘↓)")
                            .keyboardShortcut(.downArrow, modifiers: [.command, .option])
                            .pointingHandCursor(!(count < 2 || model.isEditing))
                    }
                    .glassButtonStyle()
                    .disabled(count < 2 || model.isEditing)
                }
            }
            .frame(minWidth: 190, alignment: .leading)

            Spacer(minLength: 0)

            GlassGroup(spacing: 6) {
                let actionsEnabled = count > 0 && !model.isEditing
                HStack(spacing: 6) {
                    resolveButton(.ours, "Take A (ours) (⌃1)", current: currentRes, enabled: actionsEnabled) { Image(systemName: "a.square.fill") }
                        .keyboardShortcut("1", modifiers: .control)
                    resolveButton(.theirs, "Take B (theirs) (⌃2)", current: currentRes, enabled: actionsEnabled) { Image(systemName: "b.square.fill") }
                        .keyboardShortcut("2", modifiers: .control)
                    resolveButton(.oursThenTheirs, "Take A, then B (⌃3)", current: currentRes, enabled: actionsEnabled && !fileLevel) {
                        HStack(spacing: 1) { Image(systemName: "a.square"); Image(systemName: "arrow.right").appFont(.nano, .bold); Image(systemName: "b.square") }
                    }
                    .keyboardShortcut("3", modifiers: .control)
                    resolveButton(.theirsThenOurs, "Take B, then A (⌃4)", current: currentRes, enabled: actionsEnabled && !fileLevel) {
                        HStack(spacing: 1) { Image(systemName: "b.square"); Image(systemName: "arrow.right").appFont(.nano, .bold); Image(systemName: "a.square") }
                    }
                    .keyboardShortcut("4", modifiers: .control)
                    if model.canTakeBase(model.currentHunk) {
                        resolveButton(.base, "Take the common ancestor (BASE)", current: currentRes, enabled: actionsEnabled) { Image(systemName: "clock.arrow.circlepath") }
                    }
                    Button { model.resolve(as: .unresolved) } label: { Image(systemName: "arrow.uturn.backward") }
                        .help("Mark this conflict unresolved again (⌃0)")
                        .keyboardShortcut("0", modifiers: .control)
                        .glassButtonStyle()
                        .disabled(currentRes == .unresolved)
                        .pointingHandCursor(actionsEnabled && currentRes != .unresolved)
                }
                .disabled(count == 0 || model.isEditing)
            }

            Spacer(minLength: 0)

            if compact {
                fileActions.labelStyle(.iconOnly).fixedSize()
            } else {
                fileActions.labelStyle(.titleAndIcon).fixedSize()
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 10)
        .background(Palette.surface)
        .background(GeometryReader { Color.clear.preference(key: BarWidthKey.self, value: $0.size.width) })
        .onPreferenceChange(BarWidthKey.self) { w in
            let c = w < Self.compactBelow
            if c != compact { compact = c }
        }
    }

    @ViewBuilder
    private var fileActions: some View {
        let s = model.session
        let fileLevel = s?.fileLevel != nil
        GlassGroup(spacing: Spacing.m) {
            HStack(spacing: Spacing.m) {
                if s?.edited == true {
                    Button { model.resetResult() } label: { Label("Reset", systemImage: "arrow.counterclockwise") }
                        .help("Discard manual edits and reload the conflict from the working tree")
                        .glassButtonStyle()
                        .pointingHandCursor()
                }
                resolveAllMenu

                Button { model.toggleEdit() } label: {
                    Label(model.isEditing ? "Done Editing" : "Edit Result", systemImage: model.isEditing ? "checkmark" : "pencil")
                }
                .help("Edit the merged result as plain text (⌘E)")
                .keyboardShortcut("e", modifiers: .command)
                .glassButtonStyle()
                .disabled(s == nil || fileLevel)
                .pointingHandCursor(s != nil && !fileLevel)

                Button { Task { await model.markResolved() } } label: {
                    Label("Mark as Resolved", systemImage: "checkmark.circle")
                }
                .help("Write the result and stage \(model.selectedPath ?? "the file") (⌘↩)")
                .keyboardShortcut(.return, modifiers: .command)
                .glassButtonStyle(prominent: true)
                .disabled(!model.canMarkResolved)
                .pointingHandCursor(model.canMarkResolved)

                Button(role: .destructive) { showAbortConfirm = true } label: {
                    Label("Abort Merge", systemImage: "xmark.octagon")
                }
                .help("Abort the merge and discard all resolutions")
                .glassButtonStyle()
                .pointingHandCursor()
            }
        }
    }

    /// Native menu: bulk resolve the remaining hunks of this file or of every loaded file, then stage them.
    private var resolveAllMenu: some View {
        Menu {
            Section("This file") {
                Button("Take A for Remaining Conflicts") { model.resolveRemaining(as: .ours) }
                    .keyboardShortcut("1", modifiers: [.control, .option])
                Button("Take B for Remaining Conflicts") { model.resolveRemaining(as: .theirs) }
                    .keyboardShortcut("2", modifiers: [.control, .option])
                Button("Take A, then B for Remaining Conflicts") { model.resolveRemaining(as: .oursThenTheirs) }
                    .disabled(model.session?.fileLevel != nil)
            }
            Section("All files") {
                Button("Take A in All Files") { model.resolveRemainingInAllFiles(as: .ours) }
                Button("Take B in All Files") { model.resolveRemainingInAllFiles(as: .theirs) }
                Button("Mark All Ready Files as Resolved") { Task { await model.markAllReadyResolved() } }
                    .disabled(model.readyFileCount == 0)
            }
        } label: {
            GlassMenuLabel {
                Label("Resolve All", systemImage: "checklist")
            }
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .disabled(model.isEditing || model.session == nil)
        .pointingHandCursor(!model.isEditing && model.session != nil)
        .help("Resolve every remaining conflict in this file or in all files")
    }

    private func resolveButton<L: View>(_ r: ConflictResolution, _ help: String, current: ConflictResolution,
                                        enabled: Bool = true, @ViewBuilder label: () -> L) -> some View {
        Button { model.resolve(as: r) } label: { label().frame(minWidth: 22) }
            .help(help)
            .glassButtonStyle()
            .disabled(!enabled)
            .pointingHandCursor(enabled)
            .overlay(
                Capsule()
                    .strokeBorder(Palette.accent, lineWidth: current == r ? 2 : 0)
            )
    }
}

// MARK: - File list

private struct MergeFileList: View {
    let model: MergeResolverModel
    @State private var hoveredPath: String?
    @State private var reloadHovered = false

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Conflicted Files").appFont(.control, .semibold).foregroundStyle(.secondary)
                Spacer()
                Button { model.reloadAll() } label: {
                    Image(systemName: "arrow.clockwise")
                        .foregroundStyle(reloadHovered ? .primary : .secondary)
                        .padding(4)
                        .background(reloadHovered ? Color.primary.opacity(0.08) : .clear,
                                    in: RoundedRectangle(cornerRadius: Radius.badge, style: .continuous))
                }
                .buttonStyle(.plain)
                .onHover { reloadHovered = $0 }
                .pointingHandCursor()
                .help("Reload conflicts from the working tree (discards unsaved choices)")
            }
            .padding(.horizontal, 12).padding(.vertical, 10)
            Divider()
            ScrollView {
                LazyVStack(spacing: 2) {
                    ForEach(model.conflictPaths, id: \.self) { path in row(path) }
                }
                .padding(6)
            }
        }
        .background(.regularMaterial)
    }

    private func row(_ path: String) -> some View {
        let s = model.sessions[path]
        let resolved = s?.readyToResolve ?? false
        let name = (path as NSString).lastPathComponent
        let dir = (path as NSString).deletingLastPathComponent
        let selected = model.selectedPath == path
        let hovered = hoveredPath == path && !selected
        return Button { model.select(path) } label: {
            HStack(spacing: 8) {
                Image(systemName: resolved ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                    .foregroundStyle(resolved ? Palette.addition : Palette.conflict)
                    .appFont(.body)
                VStack(alignment: .leading, spacing: 1) {
                    Text(name).appFont(.row, .medium).lineLimit(1)
                    if !dir.isEmpty {
                        Text(dir).appFont(.label).foregroundStyle(.secondary).lineLimit(1).truncationMode(.head)
                    }
                }
                Spacer(minLength: 4)
                if let s, !s.hunks.isEmpty {
                    Text("\(s.resolvedCount)/\(s.hunks.count)")
                        .appFont(.label, .semibold, design: .rounded)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 8).padding(.vertical, 6)
            .background(
                selected ? Color.accentColor.opacity(0.18) : (hovered ? Color.primary.opacity(0.06) : .clear),
                in: RoundedRectangle(cornerRadius: Radius.control, style: .continuous)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hoveredPath = $0 ? path : (hoveredPath == path ? nil : hoveredPath) }
        .pointingHandCursor()
        .help(path)
    }
}

// MARK: - Header cards

private struct MergeHeaderCards: View, Equatable {
    let header: MergeHeaderInfo?
    let fileLevelTitle: String?

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            CommitCard(commit: header?.oursCommit, sha: header?.oursSHA, marker: "A")
            middle.frame(maxWidth: .infinity)
            CommitCard(commit: header?.theirsCommit, sha: header?.theirsSHA, marker: "B")
        }
    }

    private var middle: some View {
        VStack(spacing: 3) {
            Text(header?.inMerge == false ? "Conflict during Operation" : "Conflict during Merge")
                .appFont(.subtitle, .semibold)
                .foregroundStyle(Palette.warning)
            if let h = header {
                Text("Merging branch \(h.theirsBranch) (\(MergeHeaderInfo.shortSHA(h.theirsSHA))) into branch \(h.oursBranch) (\(MergeHeaderInfo.shortSHA(h.oursSHA)))")
                    .appFont(.detail).foregroundStyle(.secondary)
                    .multilineTextAlignment(.center).lineLimit(2)
            }
            if let title = fileLevelTitle {
                Text(title).appFont(.caption, .medium).foregroundStyle(Palette.conflict)
            }
        }
        .frame(maxWidth: .infinity, minHeight: 52)
    }
}

private struct CommitCard: View {
    let commit: Commit?
    let sha: String?
    let marker: String

    private var sideColor: Color { marker == "A" ? Palette.mergeOurs : Palette.mergeTheirs }

    var body: some View {
        HStack(spacing: 10) {
            SideMarker(label: marker, color: sideColor)
            AvatarView(name: commit?.authorName ?? "?", email: commit?.authorEmail ?? "", size: 30)
            VStack(alignment: .leading, spacing: 2) {
                Text(commit?.authorName ?? "—").appFont(.row, .bold).lineLimit(1)
                Text(commit?.subject ?? (sha == nil ? "No commit" : "Loading…"))
                    .appFont(.detail).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 6)
            VStack(alignment: .trailing, spacing: 3) {
                Text(MergeHeaderInfo.shortSHA(sha))
                    .appFont(.label, .medium, design: .monospaced)
                    .padding(.horizontal, 6).padding(.vertical, 2)
                    .background(Color.secondary.opacity(0.15), in: Capsule())
                Text(commit?.date.shortGraphDate ?? "")
                    .appFont(.label).foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 9)
        .frame(maxWidth: .infinity)
        .glassCard(cornerRadius: Radius.panel)
        .overlay(alignment: .leading) {
            RoundedRectangle(cornerRadius: 2, style: .continuous)
                .fill(sideColor)
                .frame(width: 3)
                .padding(.vertical, 8)
                .padding(.leading, 3)
        }
    }
}
