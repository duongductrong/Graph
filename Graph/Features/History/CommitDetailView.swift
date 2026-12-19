import SwiftUI
import AppKit

/// Inspector content for the selected commit: author, sha, parents, refs, message and changed files.
struct CommitDetailView: View {
    @Bindable var store: RepositoryStore
    let commit: Commit
    var accent: Color = Palette.accent

    @State private var files: [CommitFile] = []
    @State private var loadingFiles = false
    @State private var filesError: String?
    @State private var copied = false
    @State private var hoveredFile: String?
    @State private var hoveredParent: String?
    @State private var isInlineHovered = false
    @State private var isCloseHovered = false
    @State private var isCopyHovered = false
    @AppStorage(CommitInspectorStyle.storageKey) private var inspectorStyleRaw = CommitInspectorStyle.rightPanel.rawValue

    private var badges: [RefBadge] { RefBadge.make(from: commit.refs, isHead: commit.id == store.headSHA) }
    private var totalAdditions: Int { files.reduce(0) { $0 + $1.additions } }
    private var totalDeletions: Int { files.reduce(0) { $0 + $1.deletions } }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Spacing.xxl) {
                header
                if !badges.isEmpty { refsRow }
                Divider().opacity(0.6)
                message
                if commit.parents.count == 2 {
                    Button("Review Merge Resolution…", systemImage: "arrow.triangle.merge") {
                        store.presentMergeReview(.commit(commit.id))
                    }.glassButtonStyle()
                }
                Divider().opacity(0.6)
                fileSection
            }
            .padding(Spacing.huge)
        }
        .background(Palette.surface)
        .task(id: commit.id) { await loadFiles() }
    }

    // MARK: Header

    private var header: some View {
        VStack(alignment: .leading, spacing: Spacing.xl) {
            HStack(alignment: .top, spacing: Spacing.l) {
                AvatarView(name: commit.authorName, email: commit.authorEmail, size: 36)
                VStack(alignment: .leading, spacing: Spacing.xxs) {
                    Text(commit.authorName).appFont(.subtitle, .semibold).lineLimit(1)
                    if !commit.authorEmail.isEmpty {
                        Text(commit.authorEmail)
                            .appFont(.detail).foregroundStyle(.secondary)
                            .lineLimit(1).truncationMode(.middle).textSelection(.enabled)
                    }
                    Text(commit.date.longGraphDate)
                        .appFont(.caption).foregroundStyle(.tertiary)
                        .monospacedDigit()
                }
                Spacer(minLength: Spacing.xs)
                HStack(spacing: Spacing.xs) {
                    Button { inspectorStyleRaw = CommitInspectorStyle.inline.rawValue } label: {
                        Image(systemName: CommitInspectorStyle.inline.symbol)
                            .appFont(.caption, .medium)
                            .foregroundStyle(isInlineHovered ? .primary : .secondary)
                            .frame(width: 24, height: 24)
                            .background(isInlineHovered ? Palette.subtleHoverFill : .clear,
                                        in: RoundedRectangle(cornerRadius: Radius.chip, style: .continuous))
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .onHover { isInlineHovered = $0 }
                    .pointingHandCursor()
                    .help("Switch to Inline Commit Details")

                    Button { store.showCommitInspector = false } label: {
                        Image(systemName: "xmark")
                            .appFont(.micro, .bold)
                            .foregroundStyle(isCloseHovered ? .primary : .secondary)
                            .frame(width: 24, height: 24)
                            .background(isCloseHovered ? Palette.subtleHoverFill : .clear,
                                        in: RoundedRectangle(cornerRadius: Radius.chip, style: .continuous))
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .onHover { isCloseHovered = $0 }
                    .pointingHandCursor()
                    .help("Close Inspector (⇧⌘B)")
                }
            }

            VStack(alignment: .leading, spacing: Spacing.s) {
                labeled("Commit") {
                    HStack(spacing: Spacing.s) {
                        Text(commit.id)
                            .appFont(.caption, design: .monospaced)
                            .foregroundStyle(.primary.opacity(0.9))
                            .lineLimit(1).truncationMode(.middle)
                            .textSelection(.enabled)
                        Button { copySHA() } label: {
                            Image(systemName: copied ? "checkmark" : "doc.on.doc")
                                .appFont(.micro, .medium)
                                .foregroundStyle(copied ? Palette.positive : (isCopyHovered ? .primary : .secondary))
                                .frame(width: 20, height: 20)
                                .background(isCopyHovered ? Palette.subtleHoverFill : .clear,
                                            in: RoundedRectangle(cornerRadius: Radius.badge, style: .continuous))
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .onHover { isCopyHovered = $0 }
                        .pointingHandCursor()
                        .help("Copy SHA (⇧⌘C)")
                    }
                }
                if !commit.parents.isEmpty {
                    labeled(commit.parents.count > 1 ? "Parents" : "Parent") {
                        FlowLayout(spacing: Spacing.s) {
                            ForEach(commit.parents, id: \.self) { parent in
                                let isHovered = hoveredParent == parent
                                Button { selectParent(parent) } label: {
                                    Text(String(parent.prefix(8)))
                                        .appFont(.caption, .medium, design: .monospaced)
                                        .foregroundStyle(isHovered ? .primary : .secondary)
                                        .padding(.horizontal, Spacing.m)
                                        .padding(.vertical, Spacing.xxs)
                                        .background(isHovered ? Palette.subtleActiveFill : Palette.subtleFill, in: Capsule())
                                        .overlay(Capsule().strokeBorder(Palette.subtleStroke, lineWidth: 0.5))
                                }
                                .buttonStyle(.plain)
                                .onHover { hoveredParent = $0 ? parent : (hoveredParent == parent ? nil : hoveredParent) }
                                .pointingHandCursor()
                                .help("Go to parent \(parent.prefix(8))")
                            }
                        }
                    }
                }
            }
            .padding(.horizontal, Spacing.l)
            .padding(.vertical, Spacing.m)
            .background(Palette.subtleFill, in: RoundedRectangle(cornerRadius: Radius.control, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: Radius.control, style: .continuous).strokeBorder(Palette.subtleStroke, lineWidth: 0.5))
        }
    }

    private func labeled<C: View>(_ title: String, @ViewBuilder _ content: () -> C) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: Spacing.m) {
            Text(title).appFont(.caption, .medium).foregroundStyle(.tertiary)
                .frame(width: 48, alignment: .leading)
            content()
            Spacer(minLength: 0)
        }
    }

    private var refsRow: some View {
        FlowLayout(spacing: Spacing.s) {
            ForEach(badges) { RefBadgeView(badge: $0, color: accent) }
        }
    }

    // MARK: Message

    private var message: some View {
        VStack(alignment: .leading, spacing: Spacing.s) {
            Text(commit.subject)
                .appFont(.subtitle, .semibold)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
            if !commit.body.isEmpty {
                Text(commit.body)
                    .appFont(.row)
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: Files

    private var fileSection: some View {
        VStack(alignment: .leading, spacing: Spacing.s) {
            HStack(spacing: Spacing.m) {
                Text(files.isEmpty && loadingFiles ? "Changed Files" : "Changed Files (\(files.count))")
                    .appFont(.detail, .semibold).foregroundStyle(.secondary)
                Spacer()
                if !files.isEmpty {
                    HStack(spacing: Spacing.s) {
                        if totalAdditions > 0 { Text("+\(totalAdditions)").foregroundStyle(Palette.addition) }
                        if totalDeletions > 0 { Text("−\(totalDeletions)").foregroundStyle(Palette.deletion) }
                    }
                    .appFont(.detail, .medium, design: .monospaced)
                    .monospacedDigit()
                }
            }

            if loadingFiles && files.isEmpty {
                HStack(spacing: Spacing.m) {
                    ProgressView().controlSize(.small)
                    Text("Loading files…").foregroundStyle(.secondary)
                }
                .appFont(.control)
                .padding(.vertical, Spacing.m)
            } else if let filesError {
                Label(filesError, systemImage: "exclamationmark.triangle")
                    .appFont(.control).foregroundStyle(.secondary)
            } else if files.isEmpty {
                Text("No file changes")
                    .appFont(.control).foregroundStyle(.tertiary)
                    .padding(.vertical, Spacing.s)
            } else {
                LazyVStack(spacing: Spacing.xxs) {
                    ForEach(files) { file in fileRow(file) }
                }
            }
        }
    }

    private func fileRow(_ file: CommitFile) -> some View {
        let name = (file.path as NSString).lastPathComponent
        let dir = (file.path as NSString).deletingLastPathComponent
        return Button {
            store.diffRequest = .commit(sha: commit.id, path: file.path)
        } label: {
            HStack(spacing: Spacing.m) {
                FileStatusBadge(status: file.status)
                VStack(alignment: .leading, spacing: 0) {
                    Text(name).appFont(.row, .medium).lineLimit(1).truncationMode(.middle)
                    if !dir.isEmpty {
                        Text(dir).appFont(.label).foregroundStyle(.tertiary).lineLimit(1).truncationMode(.head)
                    }
                }
                Spacer(minLength: Spacing.xs)
                if file.additions > 0 || file.deletions > 0 {
                    HStack(spacing: Spacing.xs) {
                        if file.additions > 0 { Text("+\(file.additions)").foregroundStyle(Palette.addition) }
                        if file.deletions > 0 { Text("−\(file.deletions)").foregroundStyle(Palette.deletion) }
                    }
                    .appFont(.caption, .medium, design: .monospaced)
                    .monospacedDigit()
                }
            }
            .padding(.horizontal, Spacing.m).padding(.vertical, Spacing.s)
            .background(hoveredFile == file.id ? Palette.subtleHoverFill : Color.clear,
                        in: RoundedRectangle(cornerRadius: Radius.chip, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .pointingHandCursor()
        .onHover { hoveredFile = $0 ? file.id : (hoveredFile == file.id ? nil : hoveredFile) }
        .help(file.oldPath.map { "\($0) → \(file.path)" } ?? file.path)
        .contextMenu {
            Button("Open Diff") {
                store.openDiff(.commit(sha: commit.id, path: file.path), showBlame: false)
            }
            Button("Show Blame") {
                store.openDiff(.commit(sha: commit.id, path: file.path), showBlame: true)
            }
            Divider()
            Button("Copy File Path") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(file.path, forType: .string)
            }
        }
    }

    // MARK: Actions

    private func loadFiles() async {
        let sha = commit.id
        if let cached = store.cachedCommitFiles(for: sha) {
            files = cached
            filesError = nil
            loadingFiles = false
            return
        }
        files = []
        filesError = nil
        loadingFiles = true
        // A cancelled load must leave the state alone: it already belongs to the next commit's load.
        do {
            let result = try await store.loadCommitFiles(for: sha)
            guard !Task.isCancelled, sha == commit.id else { return }
            files = result
        } catch {
            guard !Task.isCancelled else { return }
            filesError = error.localizedDescription
        }
        loadingFiles = false
    }

    private func copySHA() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(commit.id, forType: .string)
        withAnimation { copied = true }
        Task {
            try? await Task.sleep(for: .seconds(1.4))
            withAnimation { copied = false }
        }
    }

    private func selectParent(_ sha: String) {
        if store.commits.contains(where: { $0.id == sha }) {
            store.selectedCommitID = sha
        } else {
            store.info("Parent \(sha.prefix(8)) is outside the loaded history")
        }
    }
}

/// Wrapping layout for badges and action clusters. Centers items vertically within each row;
/// when `balanced` is true, multi-row wraps distribute items evenly across the minimum line count.
struct FlowLayout: Layout {
    var spacing: CGFloat = 6
    var balanced: Bool = false

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        arrange(subviews, width: proposal.width ?? .infinity).size
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let result = arrange(subviews, width: bounds.width)
        for (i, origin) in result.origins.enumerated() {
            subviews[i].place(at: CGPoint(x: bounds.minX + origin.x, y: bounds.minY + origin.y), proposal: .unspecified)
        }
    }

    private func arrange(_ subviews: Subviews, width: CGFloat) -> (size: CGSize, origins: [CGPoint]) {
        arrange(sizes: subviews.map { $0.sizeThatFits(.unspecified) }, width: width)
    }

    func arrange(sizes: [CGSize], width: CGFloat) -> (size: CGSize, origins: [CGPoint]) {
        guard !sizes.isEmpty else { return (.zero, []) }

        let rows = layoutRows(for: sizes, width: width)
        var origins = Array(repeating: CGPoint.zero, count: sizes.count)
        var y: CGFloat = 0, maxX: CGFloat = 0

        for (rowIndex, range) in rows.enumerated() {
            if rowIndex > 0 { y += spacing }
            let rowHeight = range.reduce(CGFloat.zero) { max($0, sizes[$1].height) }
            var x: CGFloat = 0
            for i in range {
                let s = sizes[i]
                origins[i] = CGPoint(x: x, y: y + (rowHeight - s.height) / 2)
                x += s.width + spacing
            }
            maxX = max(maxX, x - spacing)
            y += rowHeight
        }
        return (CGSize(width: maxX, height: y), origins)
    }

    private func layoutRows(for sizes: [CGSize], width: CGFloat) -> [Range<Int>] {
        let greedy = greedyRows(for: sizes, width: width)
        guard balanced, greedy.count > 1, sizes.count > 2, sizes.count <= 16 else { return greedy }
        return balancedRows(for: sizes, lineCount: greedy.count, width: width) ?? greedy
    }

    private func greedyRows(for sizes: [CGSize], width: CGFloat) -> [Range<Int>] {
        var rows: [Range<Int>] = []
        var start = 0
        var rowWidth: CGFloat = 0
        for (i, s) in sizes.enumerated() {
            let nextWidth = rowWidth == 0 ? s.width : rowWidth + spacing + s.width
            if i > start, nextWidth > width {
                rows.append(start..<i)
                start = i
                rowWidth = s.width
            } else {
                rowWidth = nextWidth
            }
        }
        rows.append(start..<sizes.count)
        return rows
    }

    /// Finds a `lineCount`-row partition of `sizes` whose row widths fit within `width` and whose item counts
    /// are non-increasing, minimizing the widest row (and breaking ties by smallest width spread).
    private func balancedRows(for sizes: [CGSize], lineCount: Int, width: CGFloat) -> [Range<Int>]? {
        var bestRows: [Range<Int>]?
        var bestScore: (maxWidth: CGFloat, spread: CGFloat) = (.infinity, .infinity)
        var current: [Range<Int>] = []
        current.reserveCapacity(lineCount)

        func rowWidth(_ range: Range<Int>) -> CGFloat {
            var total: CGFloat = 0
            for i in range {
                if i > range.lowerBound { total += spacing }
                total += sizes[i].width
            }
            return total
        }

        func search(start: Int, remainingLines: Int, maxItems: Int, curMax: CGFloat, curMin: CGFloat) {
            let remainingItems = sizes.count - start
            if remainingLines == 1 {
                guard remainingItems >= 1, remainingItems <= maxItems else { return }
                let range = start..<sizes.count
                let w = rowWidth(range)
                guard remainingItems == 1 || w <= width else { return }
                let hi = max(curMax, w), lo = min(curMin, w)
                let score = (hi, hi - lo)
                if score.0 < bestScore.maxWidth - 0.5 ||
                    (abs(score.0 - bestScore.maxWidth) <= 0.5 && score.1 < bestScore.spread - 0.5) {
                    bestScore = score
                    bestRows = current + [range]
                }
                return
            }

            let minItems = max(1, (remainingItems + remainingLines - 1) / remainingLines)
            let upper = min(maxItems, remainingItems - (remainingLines - 1))
            guard minItems <= upper else { return }

            for count in minItems...upper {
                let end = start + count
                let range = start..<end
                let w = rowWidth(range)
                if count > 1, w > width { break }
                current.append(range)
                search(start: end, remainingLines: remainingLines - 1, maxItems: count,
                       curMax: max(curMax, w), curMin: min(curMin, w))
                current.removeLast()
            }
        }

        search(start: 0, remainingLines: lineCount, maxItems: sizes.count, curMax: 0, curMin: .infinity)
        return bestRows
    }
}
