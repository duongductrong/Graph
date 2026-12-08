import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Metadata comparison view for non-image binary files (and oversized visual files > 25 MB).
struct BinaryPreviewView: View {
    let model: DiffViewModel
    let payload: BinaryDiffPayload

    private var fileIcon: NSImage {
        let ext = payload.fileExtension
        if !ext.isEmpty, let type = UTType(filenameExtension: ext) {
            return NSWorkspace.shared.icon(for: type)
        }
        return NSWorkspace.shared.icon(for: .data)
    }

    private var typeDescription: String {
        let ext = payload.fileExtension
        if !ext.isEmpty, let type = UTType(filenameExtension: ext), let desc = type.localizedDescription {
            return "\(desc) (.\(ext))"
        }
        return "Binary File"
    }

    private var canOpenInWorkingTree: Bool {
        model.sideB.revision == .workingTree && payload.b.exists
    }

    private var canStageWholeFile: Bool {
        model.hunkEditing && !model.isStagedSource && !payload.a.exists && payload.b.exists
    }

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(spacing: Spacing.huge) {
                    headerSummary

                    if payload.a.isTooLargeForPreview || payload.b.isTooLargeForPreview {
                        HStack(spacing: Spacing.m) {
                            Image(systemName: "exclamationmark.circle")
                                .foregroundStyle(Palette.warning)
                            Text("Exceeds 25 MB inline preview limit — showing metadata only.")
                                .appFont(.control)
                        }
                        .padding(.horizontal, Spacing.l)
                        .padding(.vertical, Spacing.m)
                        .glassCard(cornerRadius: Radius.card)
                    }

                    HStack(alignment: .top, spacing: Spacing.xl) {
                        sideCard(label: "A", title: model.sideA.revision.label, side: payload.a, accent: false)
                        sideCard(label: "B", title: model.sideB.revision.label, side: payload.b, accent: true)
                    }
                    .frame(maxWidth: 680)

                    actionButtons
                }
                .padding(Spacing.huge * 1.5)
                .frame(maxWidth: .infinity)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(Palette.surface)
    }

    private var headerSummary: some View {
        VStack(spacing: Spacing.m) {
            Image(nsImage: fileIcon)
                .resizable()
                .interpolation(.high)
                .frame(width: 56, height: 56)

            VStack(spacing: Spacing.xs) {
                Text(model.sideB.fileName)
                    .appFont(.title, .semibold)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text(typeDescription)
                    .appFont(.control)
                    .foregroundStyle(.secondary)
            }

            HStack(spacing: Spacing.m) {
                statusBadge
                if let delta = payload.formattedDelta {
                    Text(delta)
                        .appFont(.caption, .medium, design: .monospaced)
                        .foregroundStyle(payload.sizeDelta > 0 ? Palette.addition : Palette.deletion)
                        .padding(.horizontal, Spacing.m)
                        .padding(.vertical, 3)
                        .background(
                            (payload.sizeDelta > 0 ? Palette.addition : Palette.deletion).opacity(0.12),
                            in: Capsule()
                        )
                }
            }
        }
    }

    private var statusBadge: some View {
        let color: Color = switch payload.statusLabel {
        case "Added": Palette.addition
        case "Deleted": Palette.deletion
        case "Identical": Palette.positive
        default: Palette.modification
        }
        return Text(payload.statusLabel)
            .appFont(.caption, .semibold)
            .foregroundStyle(color)
            .padding(.horizontal, Spacing.m)
            .padding(.vertical, 3)
            .background(color.opacity(0.14), in: Capsule())
    }

    private func sideCard(label: String, title: String, side: BinarySideData, accent: Bool) -> some View {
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

            if side.exists {
                metadataRow("Size", value: side.formattedSize)
                metadataRow("Bytes", value: NumberFormatter.localizedString(from: NSNumber(value: side.byteSize), number: .decimal))
                if let short = side.shortSHA256, let full = side.sha256 {
                    HStack {
                        Text("SHA-256")
                            .appFont(.caption)
                            .foregroundStyle(.secondary)
                        Spacer()
                        Text(short)
                            .appFont(.caption, .medium, design: .monospaced)
                            .textSelection(.enabled)
                        Button {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(full, forType: .string)
                        } label: {
                            Image(systemName: "doc.on.doc")
                                .appFont(.micro)
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                        .help("Copy full SHA-256")
                    }
                }
            } else {
                Text(label == "A" ? "Not present (new file)" : "Not present (deleted)")
                    .appFont(.control)
                    .foregroundStyle(.tertiary)
                    .padding(.vertical, Spacing.s)
            }
        }
        .padding(Spacing.xl)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassCard(cornerRadius: Radius.panel)
    }

    private func metadataRow(_ title: String, value: String) -> some View {
        HStack {
            Text(title)
                .appFont(.caption)
                .foregroundStyle(.secondary)
            Spacer()
            Text(value)
                .appFont(.caption, .medium, design: .monospaced)
        }
    }

    @ViewBuilder
    private var actionButtons: some View {
        if canOpenInWorkingTree || canStageWholeFile {
            GlassGroup(spacing: Spacing.m) {
                HStack(spacing: Spacing.m) {
                    if canOpenInWorkingTree {
                        let fileURL = model.repo.url.appendingPathComponent(model.sideB.path)
                        Button {
                            NSWorkspace.shared.open(fileURL)
                        } label: {
                            Label("Open with Default App", systemImage: "arrow.up.forward.app")
                        }
                        .glassButtonStyle()
                        .pointingHandCursor()

                        Button {
                            NSWorkspace.shared.activateFileViewerSelecting([fileURL])
                        } label: {
                            Label("Reveal in Finder", systemImage: "folder")
                        }
                        .glassButtonStyle()
                        .pointingHandCursor()
                    }
                    if canStageWholeFile {
                        Button {
                            model.performHunk(.stage, HunkEntry(block: 0, hunk: nil))
                        } label: {
                            Label("Stage File", systemImage: "plus.circle")
                        }
                        .glassButtonStyle(prominent: true)
                        .pointingHandCursor()
                    }
                }
            }
        }
    }
}
