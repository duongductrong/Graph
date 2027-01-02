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

    @State private var copiedSide: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Spacing.huge) {
                headerRow

                if payload.isUninitialized {
                    noticeBanner(
                        icon: "arrow.down.circle",
                        tint: Palette.warning,
                        message: "This submodule is not initialized yet. Initialize and update it to inspect its commits."
                    )
                } else if payload.isDirty || payload.hasUntracked {
                    let detail = payload.isDirty && payload.hasUntracked
                        ? "modified and untracked files"
                        : (payload.hasUntracked ? "untracked files" : "uncommitted changes")
                    noticeBanner(
                        icon: "exclamationmark.circle",
                        tint: Palette.warning,
                        message: "Submodule working tree has \(detail). Open it in a tab to review or commit them."
                    )
                }

                comparisonTable

                if !payload.commits.isEmpty {
                    commitsSection
                }
            }
            .frame(maxWidth: 740, alignment: .leading)
            .padding(.horizontal, Spacing.huge * 1.5)
            .padding(.vertical, Spacing.huge * 1.25)
            .frame(maxWidth: .infinity, alignment: .center)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Palette.surface)
    }

    // MARK: - Header

    private var headerRow: some View {
        HStack(alignment: .center, spacing: Spacing.xl) {
            Image(systemName: "shippingbox")
                .appFont(.title, .medium)
                .foregroundStyle(.secondary)
                .frame(width: 36, height: 36)
                .background(Palette.subtleFill, in: RoundedRectangle(cornerRadius: Radius.control, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: Radius.control, style: .continuous).strokeBorder(Palette.subtleStroke, lineWidth: 0.5))

            VStack(alignment: .leading, spacing: Spacing.xs) {
                HStack(spacing: Spacing.m) {
                    Text(payload.path)
                        .appFont(.heading, .semibold)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    statusBadge
                    if let delta = payload.deltaLabel {
                        Text(delta)
                            .appFont(.caption, .medium, design: .monospaced)
                            .monospacedDigit()
                            .foregroundStyle(deltaBadgeColor)
                    }
                }
                if let url = payload.url, !url.isEmpty {
                    Text(url)
                        .appFont(.caption, design: .monospaced)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .textSelection(.enabled)
                } else {
                    Text("Git Submodule")
                        .appFont(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            Spacer(minLength: Spacing.m)

            actionButtons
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
            .appFont(.micro, .semibold)
            .foregroundStyle(statusBadgeColor)
            .padding(.horizontal, Spacing.m)
            .padding(.vertical, Spacing.xxs)
            .background(statusBadgeColor.opacity(0.12), in: Capsule())
            .overlay(Capsule().strokeBorder(statusBadgeColor.opacity(0.30), lineWidth: 0.5))
    }

    private func noticeBanner(icon: String, tint: Color, message: String) -> some View {
        HStack(spacing: Spacing.m) {
            Image(systemName: icon)
                .foregroundStyle(tint)
            Text(message)
                .appFont(.control)
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, Spacing.xl)
        .padding(.vertical, Spacing.m)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(tint.opacity(0.08), in: RoundedRectangle(cornerRadius: Radius.control, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Radius.control, style: .continuous).strokeBorder(tint.opacity(0.28), lineWidth: 0.5))
    }

    // MARK: - Comparison table

    private var comparisonTable: some View {
        HStack(alignment: .top, spacing: 0) {
            commitColumn(label: "A", title: model.sideA.revision.label, sha: payload.oldSHA, commit: payload.oldCommit, accent: false)
            Divider().opacity(0.6)
            commitColumn(label: "B", title: model.sideB.revision.label, sha: payload.newSHA, commit: payload.newCommit, accent: true)
        }
        .fixedSize(horizontal: false, vertical: true)
        .background(Palette.subtleFill, in: RoundedRectangle(cornerRadius: Radius.card, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Radius.card, style: .continuous).strokeBorder(Palette.subtleStroke, lineWidth: 0.5))
    }

    private func commitColumn(label: String, title: String, sha: String?, commit: SubmoduleCommitSummary?, accent: Bool) -> some View {
        VStack(alignment: .leading, spacing: Spacing.m) {
            HStack(spacing: Spacing.s) {
                SideMarker(label: label, active: true, color: accent ? Palette.accent : .secondary)
                Text(title)
                    .appFont(.control, .semibold, design: .monospaced)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer()
            }

            Divider().opacity(0.45)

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
                        withAnimation(.easeOut(duration: 0.15)) { copiedSide = label }
                        Task {
                            try? await Task.sleep(for: .seconds(1.2))
                            if copiedSide == label {
                                withAnimation(.easeOut(duration: 0.15)) { copiedSide = nil }
                            }
                        }
                    } label: {
                        Image(systemName: copiedSide == label ? "checkmark" : "doc.on.doc")
                            .appFont(.micro, .medium)
                            .foregroundStyle(copiedSide == label ? Palette.positive : .secondary)
                            .frame(width: 18, height: 18)
                            .contentShape(Rectangle())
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
                Spacer(minLength: 0)
            }
        }
        .padding(Spacing.huge)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    // MARK: - Commit list

    private var commitsSection: some View {
        VStack(alignment: .leading, spacing: Spacing.m) {
            HStack {
                Text(payload.direction == .rewound ? "Commits Rewound" : "Commits Included")
                    .appFont(.detail, .semibold)
                    .foregroundStyle(.secondary)
                Spacer()
                Text("\(payload.commits.count)")
                    .appFont(.caption, .medium)
                    .monospacedDigit()
                    .foregroundStyle(.tertiary)
            }

            Divider().opacity(0.6)

            VStack(alignment: .leading, spacing: Spacing.s) {
                ForEach(payload.commits) { commit in
                    HStack(alignment: .firstTextBaseline, spacing: Spacing.m) {
                        Text(commit.shortSHA)
                            .appFont(.caption, .medium, design: .monospaced)
                            .foregroundStyle(.secondary)
                            .frame(width: 68, alignment: .leading)
                        Text(commit.subject)
                            .appFont(.control)
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                            .truncationMode(.tail)
                        Spacer(minLength: Spacing.s)
                        Text(commit.authorName)
                            .appFont(.caption)
                            .foregroundStyle(.tertiary)
                            .lineLimit(1)
                    }
                    .padding(.vertical, Spacing.xxs)
                }
            }
        }
    }

    // MARK: - Actions

    @ViewBuilder
    private var actionButtons: some View {
        if canOpenInTab || canUpdateSubmodule || canStageOrUnstage {
            GlassGroup(spacing: Spacing.s) {
                HStack(spacing: Spacing.s) {
                    if canOpenInTab {
                        Button {
                            if let workspace {
                                workspace.openSubmodule(submoduleURL)
                            } else {
                                NSWorkspace.shared.activateFileViewerSelecting([submoduleURL])
                            }
                        } label: {
                            Label(workspace != nil ? "Open in Tab" : "Reveal",
                                  systemImage: workspace != nil ? "macwindow.badge.plus" : "folder")
                        }
                        .glassButtonStyle()
                        .controlSize(.small)
                        .pointingHandCursor()
                    }

                    if canUpdateSubmodule, let store = workspace?.activeStore {
                        Button {
                            let path = payload.path
                            Task { await store.updateSubmodule(at: path) }
                        } label: {
                            Label(payload.isUninitialized ? "Init & Update" : "Update",
                                  systemImage: "arrow.triangle.2.circlepath")
                        }
                        .glassButtonStyle()
                        .controlSize(.small)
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
                        .controlSize(.small)
                        .pointingHandCursor()
                    }
                }
            }
        }
    }
}
