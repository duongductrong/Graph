import AppKit
import SwiftUI

/// Popover shown when clicking a line in the blame gutter.
struct BlameCommitPopover: View {
    let commit: BlameCommit
    let line: BlameLine
    let repo: GitRepository
    var onRevealInGraph: ((String) -> Void)?
    var onCompareWithPrevious: ((String, String) -> Void)?
    var onBlamePriorCommit: ((String, String) -> Void)?
    var onDismiss: (() -> Void)?

    @State private var fullCommit: Commit?
    @State private var copied = false

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.xl) {
            header
            messageBody
            Divider()
            actions
        }
        .padding(Spacing.huge)
        .frame(width: 360)
        .task(id: commit.sha) {
            guard !commit.isUncommitted else { return }
            fullCommit = try? await repo.commit(commit.sha)
        }
    }

    private var header: some View {
        HStack(alignment: .center, spacing: Spacing.l) {
            AvatarView(name: commit.isUncommitted ? "Working Copy" : commit.authorName,
                       email: commit.authorEmail,
                       size: 38)
            VStack(alignment: .leading, spacing: Spacing.xxs) {
                Text(commit.isUncommitted ? "Not Committed Yet" : commit.authorName)
                    .appFont(.body, .bold)
                    .foregroundStyle(commit.isUncommitted ? Palette.addition : Palette.accent)
                    .lineLimit(1)
                if !commit.isUncommitted {
                    Text(commit.authorDate.longGraphDate)
                        .appFont(.micro)
                        .foregroundStyle(.secondary)
                } else {
                    Text("Local working-tree edit")
                        .appFont(.micro)
                        .foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: Spacing.xs)
            if !commit.isUncommitted {
                Button { copySHA() } label: {
                    HStack(spacing: Spacing.xs) {
                        Text(commit.shortSHA)
                            .appFont(.label, design: .monospaced)
                        Image(systemName: copied ? "checkmark" : "doc.on.doc")
                            .appFont(.micro)
                            .foregroundStyle(copied ? Palette.positive : .secondary)
                    }
                    .padding(.horizontal, Spacing.m)
                    .padding(.vertical, Spacing.xxs)
                    .background(Color.secondary.opacity(0.12), in: Capsule())
                }
                .buttonStyle(.plain)
                .pointingHandCursor()
                .help("Copy Commit SHA")
            }
        }
    }

    private var messageBody: some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            Text(fullCommit?.subject ?? (commit.summary.isEmpty ? "No commit message" : commit.summary))
                .appFont(.row, .semibold)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
            if let body = fullCommit?.body, !body.isEmpty {
                ScrollView {
                    Text(body)
                        .appFont(.detail)
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(maxHeight: 120)
                .fixedSize(horizontal: false, vertical: true)
            }
            if let filename = line.filename, filename != repo.name {
                Text("\(filename):\(line.originalLineNumber)")
                    .appFont(.micro, design: .monospaced)
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
        }
    }

    @ViewBuilder
    private var actions: some View {
        if commit.isUncommitted {
            Text("Stage or commit this change to inspect its history.")
                .appFont(.caption)
                .foregroundStyle(.secondary)
        } else {
            HStack(spacing: Spacing.s) {
                if let onRevealInGraph {
                    Button("Reveal in Graph") {
                        onDismiss?()
                        onRevealInGraph(commit.sha)
                    }
                    .glassButtonStyle(prominent: true)
                    .controlSize(.small)
                    .pointingHandCursor()
                }
                if let onCompareWithPrevious {
                    Button("Compare") {
                        onDismiss?()
                        onCompareWithPrevious(commit.sha, line.filename ?? "")
                    }
                    .glassButtonStyle()
                    .controlSize(.small)
                    .pointingHandCursor()
                    .help("Compare this commit with its parent")
                }
                if let prior = commit.previousSHA, let onBlamePriorCommit {
                    Button("Blame Prior") {
                        onDismiss?()
                        onBlamePriorCommit(prior, commit.previousFilename ?? line.filename ?? "")
                    }
                    .glassButtonStyle()
                    .controlSize(.small)
                    .pointingHandCursor()
                    .help("Inspect blame at parent commit \(prior.prefix(8))")
                }
            }
        }
    }

    private func copySHA() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(commit.sha, forType: .string)
        withAnimation { copied = true }
        Task {
            try? await Task.sleep(for: .seconds(1.2))
            withAnimation { copied = false }
        }
    }
}
