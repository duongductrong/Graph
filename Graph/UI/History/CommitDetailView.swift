import SwiftUI
import AppKit

/// Inspector content for the selected commit: author, sha, parents, refs, message and changed files.
struct CommitDetailView: View {
    @Bindable var store: RepositoryStore
    let commit: Commit
    var accent: Color = GraphPalette.accent

    @State private var files: [CommitFile] = []
    @State private var loadingFiles = false
    @State private var filesError: String?
    @State private var copied = false
    @State private var hoveredFile: String?

    private var badges: [RefBadge] { RefBadge.make(from: commit.refs, isHead: commit.id == store.headSHA) }
    private var totalAdditions: Int { files.reduce(0) { $0 + $1.additions } }
    private var totalDeletions: Int { files.reduce(0) { $0 + $1.deletions } }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                header
                if !badges.isEmpty { refsRow }
                message
                fileSection
            }
            .padding(12)
        }
        .background(GraphPalette.surface)
        .task(id: commit.id) { await loadFiles() }
    }

    // MARK: Header

    private var header: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 10) {
                AvatarView(name: commit.authorName, size: 40)
                VStack(alignment: .leading, spacing: 2) {
                    Text(commit.authorName).font(.system(size: 14, weight: .semibold)).lineLimit(1)
                    Text(commit.authorEmail)
                        .font(.system(size: 11.5)).foregroundStyle(.secondary)
                        .lineLimit(1).truncationMode(.middle).textSelection(.enabled)
                    Text(commit.date.longGraphDate)
                        .font(.system(size: 11.5)).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                Button { store.showCommitInspector = false } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(.tertiary).font(.system(size: 15))
                }
                .buttonStyle(.plain)
                .help("Close Inspector (⇧⌘B)")
            }

            Divider().opacity(0.5)

            VStack(alignment: .leading, spacing: 8) {
                labeled("Commit") {
                    HStack(spacing: 6) {
                        Text(commit.id)
                            .font(.system(size: 11, design: .monospaced))
                            .lineLimit(1).truncationMode(.middle)
                            .textSelection(.enabled)
                        Button { copySHA() } label: {
                            Image(systemName: copied ? "checkmark" : "doc.on.doc")
                                .font(.system(size: 11))
                                .foregroundStyle(copied ? Color.green : Color.secondary)
                                .frame(width: 16)
                        }
                        .buttonStyle(.plain)
                        .help("Copy SHA (⇧⌘C)")
                    }
                }
                if !commit.parents.isEmpty {
                    labeled(commit.parents.count > 1 ? "Parents" : "Parent") {
                        HStack(spacing: 6) {
                            ForEach(commit.parents, id: \.self) { parent in
                                Button { selectParent(parent) } label: {
                                    Text(String(parent.prefix(8)))
                                        .font(.system(size: 11, design: .monospaced))
                                        .padding(.horizontal, 7).padding(.vertical, 2)
                                        .background(accent.opacity(0.16), in: Capsule())
                                        .foregroundStyle(accent)
                                }
                                .buttonStyle(.plain)
                                .help("Go to parent")
                            }
                        }
                    }
                }
            }
        }
        .padding(12)
        .glassCard(cornerRadius: 14)
    }

    private func labeled<C: View>(_ title: String, @ViewBuilder _ content: () -> C) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(title).font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary)
                .frame(width: 52, alignment: .leading)
            content()
            Spacer(minLength: 0)
        }
    }

    private var refsRow: some View {
        FlowLayout(spacing: 6) {
            ForEach(badges) { RefBadgeView(badge: $0, color: accent) }
        }
    }

    // MARK: Message

    private var message: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(commit.subject)
                .font(.system(size: 14, weight: .semibold))
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
            if !commit.body.isEmpty {
                Text(commit.body)
                    .font(.system(size: 12.5))
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 2)
    }

    // MARK: Files

    private var fileSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Text(files.isEmpty && loadingFiles ? "Changed Files" : "Changed Files (\(files.count))")
                    .font(.system(size: 11.5, weight: .semibold)).foregroundStyle(.secondary)
                Spacer()
                if !files.isEmpty {
                    HStack(spacing: 6) {
                        Text("+\(totalAdditions)").foregroundStyle(GraphPalette.addition)
                        Text("−\(totalDeletions)").foregroundStyle(GraphPalette.deletion)
                    }
                    .font(.system(size: 11.5, weight: .medium, design: .monospaced))
                }
            }
            .padding(.horizontal, 2)

            if loadingFiles && files.isEmpty {
                HStack { ProgressView().controlSize(.small); Text("Loading files…").foregroundStyle(.secondary) }
                    .font(.system(size: 12)).padding(8)
            } else if let filesError {
                Label(filesError, systemImage: "exclamationmark.triangle").font(.system(size: 12)).foregroundStyle(.secondary)
            } else if files.isEmpty {
                Text("No file changes").font(.system(size: 12)).foregroundStyle(.secondary).padding(8)
            } else {
                LazyVStack(spacing: 1) {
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
            HStack(spacing: 8) {
                FileStatusBadge(status: file.status)
                VStack(alignment: .leading, spacing: 0) {
                    Text(name).font(.system(size: 12.5, weight: .medium)).lineLimit(1).truncationMode(.middle)
                    if !dir.isEmpty {
                        Text(dir).font(.system(size: 10.5)).foregroundStyle(.secondary).lineLimit(1).truncationMode(.head)
                    }
                }
                Spacer(minLength: 4)
                if file.additions > 0 || file.deletions > 0 {
                    HStack(spacing: 4) {
                        if file.additions > 0 { Text("+\(file.additions)").foregroundStyle(GraphPalette.addition) }
                        if file.deletions > 0 { Text("−\(file.deletions)").foregroundStyle(GraphPalette.deletion) }
                    }
                    .font(.system(size: 11, weight: .medium, design: .monospaced))
                }
            }
            .padding(.horizontal, 8).padding(.vertical, 5)
            .background(hoveredFile == file.id ? Color.primary.opacity(0.07) : Color.clear,
                        in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hoveredFile = $0 ? file.id : (hoveredFile == file.id ? nil : hoveredFile) }
        .help(file.oldPath.map { "\($0) → \(file.path)" } ?? file.path)
    }

    // MARK: Actions

    private func loadFiles() async {
        files = []
        filesError = nil
        loadingFiles = true
        defer { loadingFiles = false }
        let sha = commit.id
        do {
            let result = try await store.repo.commitFiles(sha)
            guard !Task.isCancelled, sha == commit.id else { return }
            files = result
        } catch {
            if !Task.isCancelled { filesError = error.localizedDescription }
        }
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

/// Simple wrapping layout for badges.
struct FlowLayout: Layout {
    var spacing: CGFloat = 6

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
        var origins: [CGPoint] = []
        var x: CGFloat = 0, y: CGFloat = 0, rowHeight: CGFloat = 0, maxX: CGFloat = 0
        for sub in subviews {
            let s = sub.sizeThatFits(.unspecified)
            if x > 0, x + s.width > width { x = 0; y += rowHeight + spacing; rowHeight = 0 }
            origins.append(CGPoint(x: x, y: y))
            x += s.width + spacing
            rowHeight = max(rowHeight, s.height)
            maxX = max(maxX, x - spacing)
        }
        return (CGSize(width: maxX, height: y + rowHeight), origins)
    }
}
