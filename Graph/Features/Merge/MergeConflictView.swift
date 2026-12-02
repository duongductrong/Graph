import SwiftUI

/// Kaleidoscope-style three-way merge resolver. Shown when `store.sidebarSelection == .conflicts`.
struct MergeConflictView: View {
    @Bindable var store: RepositoryStore
    @State private var model: MergeResolverModel
    @State private var showAbortConfirm = false

    init(store: RepositoryStore) {
        self.store = store
        _model = State(initialValue: MergeResolverModel(store: store))
    }

    var body: some View {
        Group {
            if store.status.conflicted.isEmpty {
                if store.status.mergeInProgress { resolvedCard } else { emptyState }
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

    private var resolvedCard: some View {
        VStack(spacing: 14) {
            Image(systemName: "checkmark.seal.fill")
                .font(.system(size: 40))
                .foregroundStyle(GraphPalette.addition)
            Text("All conflicts resolved — commit the merge")
                .font(.title3.weight(.semibold))
            Text("Review the staged result and create the merge commit from Changes.")
                .font(.callout).foregroundStyle(.secondary)
            HStack(spacing: 10) {
                Button("Go to Changes") { store.sidebarSelection = .changes }
                    .glassButtonStyle(prominent: true)
                Button("Abort Merge", role: .destructive) { showAbortConfirm = true }
                    .glassButtonStyle()
            }
        }
        .padding(32)
        .glassCard(cornerRadius: 22)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: Main layout

    private var resolver: some View {
        HStack(spacing: 0) {
            MergeFileList(model: model)
                .frame(width: 220)
            Divider()
            VStack(spacing: 0) {
                topBar
                MergeHeaderCards(header: model.header, session: model.session)
                    .padding(.horizontal, 14).padding(.bottom, 10)
                panes
                Divider()
                bottomBar
            }
        }
    }

    private var title: String {
        guard let s = model.session else { return model.selectedPath.map { ($0 as NSString).lastPathComponent } ?? "Conflicts" }
        let l = model.layout
        let name = (s.path as NSString).lastPathComponent
        return "\(name) — \(l.additions) Additions, \(l.deletions) Deletions, \(l.changes) Changes, \(s.hunks.count) Conflicts"
    }

    private var topBar: some View {
        HStack(spacing: 12) {
            Text(title).font(.headline).lineLimit(1).truncationMode(.middle)
                .frame(maxWidth: .infinity, alignment: .leading)
            statusCapsule.fixedSize()
        }
        .padding(.horizontal, 16).padding(.vertical, 10)
    }

    private var statusCapsule: some View {
        let n = model.totalUnresolved
        return HStack(spacing: 8) {
            Text(n == 0 ? "All Conflicts Resolved" : "\(n) Unresolved Conflict\(n == 1 ? "" : "s")")
                .font(.system(size: 13, weight: .semibold))
            Image(systemName: n == 0 ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                .foregroundStyle(n == 0 ? GraphPalette.addition : GraphPalette.conflict)
        }
        .padding(.horizontal, 16).padding(.vertical, 7)
        .glassCapsule(tint: n == 0 ? GraphPalette.addition : nil)
        .animation(.snappy, value: n == 0)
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
        .background(GraphPalette.surface)
    }

    // MARK: Bottom bar

    private var bottomBar: some View {
        let s = model.session
        let count = s?.hunks.count ?? 0
        let idx = (model.hunkIndex ?? 0) + 1
        let currentRes = s?.resolution(model.currentHunk) ?? .unresolved
        let fileLevel = s?.fileLevel != nil
        return HStack(spacing: 12) {
            HStack(spacing: 8) {
                if count > 0 {
                    Text("Conflict \(idx) of \(count)").font(.system(size: 12, weight: .medium))
                    Image(systemName: currentRes == .unresolved ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                        .foregroundStyle(currentRes == .unresolved ? GraphPalette.conflict : GraphPalette.addition)
                } else {
                    Text(s == nil ? "Loading…" : "No conflict markers").font(.system(size: 12)).foregroundStyle(.secondary)
                }
                GlassGroup(spacing: 4) {
                    HStack(spacing: 2) {
                        Button { model.goto(delta: -1) } label: { Image(systemName: "chevron.up") }
                            .help("Previous conflict (⌥⌘↑)")
                            .keyboardShortcut(.upArrow, modifiers: [.command, .option])
                        Button { model.goto(delta: 1) } label: { Image(systemName: "chevron.down") }
                            .help("Next conflict (⌥⌘↓)")
                            .keyboardShortcut(.downArrow, modifiers: [.command, .option])
                    }
                    .glassButtonStyle()
                    .disabled(count < 2 || model.isEditing)
                }
            }
            .frame(minWidth: 190, alignment: .leading)

            Spacer(minLength: 0)

            GlassGroup(spacing: 6) {
                HStack(spacing: 6) {
                    resolveButton(.ours, "Take A (ours) (⌃1)", current: currentRes) { Image(systemName: "a.square.fill") }
                        .keyboardShortcut("1", modifiers: .control)
                    resolveButton(.theirs, "Take B (theirs) (⌃2)", current: currentRes) { Image(systemName: "b.square.fill") }
                        .keyboardShortcut("2", modifiers: .control)
                    resolveButton(.oursThenTheirs, "Take A, then B (⌃3)", current: currentRes, enabled: !fileLevel) {
                        HStack(spacing: 1) { Image(systemName: "a.square"); Image(systemName: "arrow.right").font(.system(size: 8, weight: .bold)); Image(systemName: "b.square") }
                    }
                    .keyboardShortcut("3", modifiers: .control)
                    resolveButton(.theirsThenOurs, "Take B, then A (⌃4)", current: currentRes, enabled: !fileLevel) {
                        HStack(spacing: 1) { Image(systemName: "b.square"); Image(systemName: "arrow.right").font(.system(size: 8, weight: .bold)); Image(systemName: "a.square") }
                    }
                    .keyboardShortcut("4", modifiers: .control)
                    if model.canTakeBase(model.currentHunk) {
                        resolveButton(.base, "Take the common ancestor (BASE)", current: currentRes) { Image(systemName: "clock.arrow.circlepath") }
                    }
                    Button { model.resolve(as: .unresolved) } label: { Image(systemName: "arrow.uturn.backward") }
                        .help("Mark this conflict unresolved again (⌃0)")
                        .keyboardShortcut("0", modifiers: .control)
                        .glassButtonStyle()
                        .disabled(currentRes == .unresolved)
                }
                .disabled(count == 0 || model.isEditing)
            }

            Spacer(minLength: 0)

            ViewThatFits(in: .horizontal) {
                fileActions.labelStyle(.titleAndIcon).fixedSize()
                fileActions.labelStyle(.iconOnly).fixedSize()
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 10)
        .background(GraphPalette.surface)
    }

    @ViewBuilder
    private var fileActions: some View {
        let s = model.session
        let fileLevel = s?.fileLevel != nil
        HStack(spacing: 8) {
            if s?.edited == true {
                Button { model.resetResult() } label: { Label("Reset", systemImage: "arrow.counterclockwise") }
                    .help("Discard manual edits and reload the conflict from the working tree")
                    .glassButtonStyle()
            }
            Button { model.toggleEdit() } label: {
                Label(model.isEditing ? "Done Editing" : "Edit Result", systemImage: model.isEditing ? "checkmark" : "pencil")
            }
            .help("Edit the merged result as plain text (⌘E)")
            .keyboardShortcut("e", modifiers: .command)
            .glassButtonStyle()
            .disabled(s == nil || fileLevel)

            Button { Task { await model.markResolved() } } label: {
                Label("Mark as Resolved", systemImage: "checkmark.circle")
            }
            .help("Write the result and stage \(model.selectedPath ?? "the file") (⌘↩)")
            .keyboardShortcut(.return, modifiers: .command)
            .glassButtonStyle(prominent: true)
            .disabled(!model.canMarkResolved)

            Button(role: .destructive) { showAbortConfirm = true } label: {
                Label("Abort Merge", systemImage: "xmark.octagon")
            }
            .help("Abort the merge and discard all resolutions")
            .glassButtonStyle()
        }
    }

    private func resolveButton<L: View>(_ r: ConflictResolution, _ help: String, current: ConflictResolution,
                                        enabled: Bool = true, @ViewBuilder label: () -> L) -> some View {
        Button { model.resolve(as: r) } label: { label().frame(minWidth: 22) }
            .help(help)
            .glassButtonStyle()
            .disabled(!enabled)
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(GraphPalette.accent, lineWidth: current == r ? 2 : 0)
            )
    }
}

enum MergeMetrics {
    static let connector: CGFloat = 26
    static let rowHeight: CGFloat = 19
    static let numberWidth: CGFloat = 44
}

// MARK: - File list

private struct MergeFileList: View {
    let model: MergeResolverModel

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Conflicted Files").font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary)
                Spacer()
                Button { model.reloadAll() } label: { Image(systemName: "arrow.clockwise") }
                    .buttonStyle(.plain).foregroundStyle(.secondary)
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
        return Button { model.select(path) } label: {
            HStack(spacing: 8) {
                Image(systemName: resolved ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                    .foregroundStyle(resolved ? GraphPalette.addition : GraphPalette.conflict)
                    .font(.system(size: 13))
                VStack(alignment: .leading, spacing: 1) {
                    Text(name).font(.system(size: 12.5, weight: .medium)).lineLimit(1)
                    if !dir.isEmpty {
                        Text(dir).font(.system(size: 10.5)).foregroundStyle(.secondary).lineLimit(1).truncationMode(.head)
                    }
                }
                Spacer(minLength: 4)
                if let s, !s.hunks.isEmpty {
                    Text("\(s.resolvedCount)/\(s.hunks.count)")
                        .font(.system(size: 10.5, weight: .semibold, design: .rounded))
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 8).padding(.vertical, 6)
            .background(selected ? Color.accentColor.opacity(0.18) : .clear, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(path)
    }
}

// MARK: - Header cards

private struct MergeHeaderCards: View {
    let header: MergeHeaderInfo?
    let session: MergeFileSession?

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
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(Color.orange)
            if let h = header {
                Text("Merging branch \(h.theirsBranch) (\(MergeHeaderInfo.shortSHA(h.theirsSHA))) into branch \(h.oursBranch) (\(MergeHeaderInfo.shortSHA(h.oursSHA)))")
                    .font(.system(size: 11.5)).foregroundStyle(.secondary)
                    .multilineTextAlignment(.center).lineLimit(2)
            }
            if let fl = session?.fileLevel {
                Text(fl.title).font(.system(size: 11, weight: .medium)).foregroundStyle(GraphPalette.conflict)
            }
        }
        .frame(maxWidth: .infinity, minHeight: 52)
    }
}

private struct CommitCard: View {
    let commit: Commit?
    let sha: String?
    let marker: String

    var body: some View {
        HStack(spacing: 10) {
            SideMarker(label: marker)
            AvatarView(name: commit?.authorName ?? "?", size: 30)
            VStack(alignment: .leading, spacing: 2) {
                Text(commit?.authorName ?? "—").font(.system(size: 12.5, weight: .bold)).lineLimit(1)
                Text(commit?.subject ?? (sha == nil ? "No commit" : "Loading…"))
                    .font(.system(size: 11.5)).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 6)
            VStack(alignment: .trailing, spacing: 3) {
                Text(MergeHeaderInfo.shortSHA(sha))
                    .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                    .padding(.horizontal, 6).padding(.vertical, 2)
                    .background(Color.secondary.opacity(0.15), in: Capsule())
                Text(commit?.date.shortGraphDate ?? "")
                    .font(.system(size: 10.5)).foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 9)
        .frame(maxWidth: .infinity)
        .glassCard(cornerRadius: 14)
    }
}
