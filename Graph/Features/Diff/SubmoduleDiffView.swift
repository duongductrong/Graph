import AppKit
import SwiftUI

/// Rich comparison card for a Git submodule (mode `160000` gitlink) shown inside `DiffBody`.
struct SubmoduleDiffView: View {
    let model: DiffViewModel
    let payload: SubmoduleDiffPayload

    @Environment(WorkspaceStore.self) private var workspace: WorkspaceStore?

    private var submoduleURL: URL {
        model.repo.url.appendingPathComponent(payload.path)
    }

    private var isWorkingCopyTarget: Bool {
        model.sideB.revision == .workingTree
    }

    private var canOpenInTab: Bool {
        !payload.isUninitialized && FileManager.default.fileExists(atPath: submoduleURL.appendingPathComponent(".git").path)
    }

    private var canUpdateSubmodule: Bool {
        isWorkingCopyTarget && (payload.isUninitialized || (payload.oldSHA != nil && payload.oldSHA != payload.newSHA))
    }

    private var canStageOrUnstage: Bool {
        guard model.hunkEditing else { return false }
        if model.isStagedSource { return true }
        // Only stageable when the gitlink pointer itself changed (or was added/removed).
        return payload.direction != .dirtyOnly && payload.direction != .unchanged
    }

    var body: some View {
        ScrollView {
            VStack(spacing: Spacing.huge) {
                headerSummary

                if payload.isUninitialized {
                    noticeCard(
                        icon: "arrow.down.circle",
                        tint: Palette.warning,
                        message: "This submodule is not initialized yet. Initialize and update it to inspect its commits."
                    )
                } else if payload.isDirty || payload.hasUntracked {
                    let detail = payload.isDirty && payload.hasUntracked
                        ? "modified and untracked files"
                        : (payload.hasUntracked ? "untracked files" : "uncommitted changes")
                    noticeCard(
                        icon: "exclamationmark.circle",
                        tint: Palette.warning,
                        message: "Submodule working tree has \(detail). Open it in a tab to review or commit them."
                    )
                }

                HStack(alignment: .top, spacing: Spacing.xl) {
                    commitCard(label: "A", title: model.sideA.revision.label, sha: payload.oldSHA, commit: payload.oldCommit, accent: false)
                    commitCard(label: "B", title: model.sideB.revision.label, sha: payload.newSHA, commit: payload.newCommit, accent: true)
                }
                .frame(maxWidth: 720)

                if !payload.commits.isEmpty {
                    commitsCard
                        .frame(maxWidth: 720)
                }

                actionButtons
            }
            .padding(Spacing.huge * 1.5)
            .frame(maxWidth: .infinity)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Palette.surface)
    }

    // MARK: - Header

    private var headerSummary: some View {
        VStack(spacing: Spacing.m) {
            ZStack {
                RoundedRectangle(cornerRadius: Radius.panel, style: .continuous)
                    .fill(Palette.accent.opacity(0.12))
                    .frame(width: 52, height: 52)
                Image(systemName: "shippingbox")
                    .font(.system(size: 24, weight: .medium))
                    .foregroundStyle(Palette.accent)
            }

            VStack(spacing: Spacing.xs) {
                Text(payload.path)
                    .appFont(.title, .semibold)
                    .lineLimit(1)
                    .truncationMode(.middle)
                if let url = payload.url, !url.isEmpty {
                    Text(url)
                        .appFont(.control, design: .monospaced)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .textSelection(.enabled)
                } else {
                    Text("Git Submodule")
                        .appFont(.control)
                        .foregroundStyle(.secondary)
                }
            }

            HStack(spacing: Spacing.m) {
                statusBadge
                if let delta = payload.deltaLabel {
                    let deltaColor = deltaBadgeColor
                    Text(delta)
                        .appFont(.caption, .medium, design: .monospaced)
                        .foregroundStyle(deltaColor)
                        .padding(.horizontal, Spacing.m)
                        .padding(.vertical, 3)
                        .background(deltaColor.opacity(0.12), in: Capsule())
                }
            }
        }
    }

    private var statusBadgeColor: Color {
        if payload.isUninitialized { return Palette.warning }
        switch payload.direction {
        case .added: return Palette.addition
        case .removed: return Palette.deletion
        case .fastForward: return Palette.accent
        case .rewound, .diverged, .dirtyOnly: return Palette.warning
        case .unchanged: return Palette.positive
        }
    }

    private var deltaBadgeColor: Color {
        switch payload.direction {
        case .fastForward: return Palette.addition
        case .rewound: return Palette.deletion
        case .diverged, .dirtyOnly: return Palette.warning
        default: return .secondary
        }
    }

    private var statusBadge: some View {
        Text(payload.statusLabel)
            .appFont(.caption, .semibold)
            .foregroundStyle(statusBadgeColor)
            .padding(.horizontal, Spacing.m)
            .padding(.vertical, 3)
            .background(statusBadgeColor.opacity(0.14), in: Capsule())
    }

    private func noticeCard(icon: String, tint: Color, message: String) -> some View {
        HStack(spacing: Spacing.m) {
            Image(systemName: icon)
                .foregroundStyle(tint)
            Text(message)
                .appFont(.control)
        }
        .padding(.horizontal, Spacing.l)
        .padding(.vertical, Spacing.m)
        .glassCard(cornerRadius: Radius.card)
    }

    // MARK: - Side cards

    private func commitCard(label: String, title: String, sha: String?, commit: SubmoduleCommitSummary?, accent: Bool) -> some View {
        VStack(alignment: .leading, spacing: Spacing.m) {
            HStack(spacing: Spacing.s) {
                SideMarker(label: label, active: true, color: accent ? Palette.accent : .secondary)
                Text(title)
                    .appFont(.control, .semibold, design: .monospaced)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer()
            }

            Divider().opacity(0.5)

            if let sha {
                HStack(spacing: Spacing.s) {
                    Text("Commit")
                        .appFont(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Text(String(sha.prefix(8)))
                        .appFont(.caption, .semibold, design: .monospaced)
                        .textSelection(.enabled)
                    Button {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(sha, forType: .string)
                    } label: {
                        Image(systemName: "doc.on.doc")
                            .appFont(.micro)
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .help("Copy full SHA")
                    .pointingHandCursor()
                }

                if let commit {
                    Text(commit.subject)
                        .appFont(.control, .medium)
                        .foregroundStyle(.primary)
                        .lineLimit(3)
                        .textSelection(.enabled)
                    HStack(spacing: Spacing.s) {
                        Text(commit.authorName)
                            .appFont(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                        Spacer()
                        Text(commit.date, style: .relative)
                            .appFont(.caption)
                            .foregroundStyle(.tertiary)
                    }
                } else {
                    Text(payload.isUninitialized ? "Initialize submodule to read commit details." : "Commit not fetched locally.")
                        .appFont(.caption)
                        .foregroundStyle(.tertiary)
                }
            } else {
                Text(label == "A" ? "Not present (added)" : (payload.isUninitialized ? "Not initialized" : "Not present (removed)"))
                    .appFont(.control)
                    .foregroundStyle(.tertiary)
                    .padding(.vertical, Spacing.s)
            }
        }
        .padding(Spacing.xl)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassCard(cornerRadius: Radius.panel)
    }

    // MARK: - Commit list

    private var commitsCard: some View {
        VStack(alignment: .leading, spacing: Spacing.m) {
            HStack {
                Text(payload.direction == .rewound ? "Commits Rewound" : "Commits Included")
                    .appFont(.caption, .semibold)
                    .foregroundStyle(.secondary)
                Spacer()
                Text("\(payload.commits.count)")
                    .appFont(.caption, .medium)
                    .monospacedDigit()
                    .foregroundStyle(.tertiary)
            }

            Divider().opacity(0.5)

            VStack(alignment: .leading, spacing: Spacing.s) {
                ForEach(payload.commits) { commit in
                    HStack(alignment: .firstTextBaseline, spacing: Spacing.m) {
                        Text(commit.shortSHA)
                            .appFont(.caption, .medium, design: .monospaced)
                            .foregroundStyle(Palette.accent)
                            .frame(width: 68, alignment: .leading)
                        Text(commit.subject)
                            .appFont(.control)
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                            .truncationMode(.tail)
                        Spacer(minLength: Spacing.s)
                        Text(commit.authorName)
                            .appFont(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
            }
        }
        .padding(Spacing.xl)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassCard(cornerRadius: Radius.panel)
    }

    // MARK: - Actions

    @ViewBuilder
    private var actionButtons: some View {
        if canOpenInTab || canUpdateSubmodule || canStageOrUnstage {
            GlassGroup(spacing: Spacing.m) {
                HStack(spacing: Spacing.m) {
                    if canOpenInTab {
                        Button {
                            if let workspace {
                                workspace.openSubmodule(submoduleURL)
                            } else {
                                NSWorkspace.shared.activateFileViewerSelecting([submoduleURL])
                            }
                        } label: {
                            Label(workspace != nil ? "Open in Tab" : "Reveal in Finder",
                                  systemImage: workspace != nil ? "macwindow.badge.plus" : "folder")
                        }
                        .glassButtonStyle()
                        .pointingHandCursor()
                    }

                    if canUpdateSubmodule, let store = workspace?.activeStore {
                        Button {
                            let path = payload.path
                            Task { await store.updateSubmodule(at: path) }
                        } label: {
                            Label(payload.isUninitialized ? "Init & Update" : "Update Submodule",
                                  systemImage: "arrow.triangle.2.circlepath")
                        }
                        .glassButtonStyle()
                        .pointingHandCursor()
                    }

                    if canStageOrUnstage {
                        let staged = model.isStagedSource
                        Button {
                            model.performHunk(staged ? .unstage : .stage, HunkEntry(block: 0, hunk: nil))
                        } label: {
                            Label(staged ? "Unstage Pointer" : "Stage Pointer",
                                  systemImage: staged ? "minus.circle" : "plus.circle")
                        }
                        .glassButtonStyle(prominent: true)
                        .pointingHandCursor()
                    }
                }
            }
        }
    }
}
