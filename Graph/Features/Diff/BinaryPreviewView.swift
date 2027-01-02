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

    @State private var copiedSide: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Spacing.huge) {
                headerRow

                if payload.a.isTooLargeForPreview || payload.b.isTooLargeForPreview {
                    HStack(spacing: Spacing.m) {
                        Image(systemName: "exclamationmark.circle")
                            .foregroundStyle(Palette.warning)
                        Text("Exceeds 25 MB inline preview limit — showing metadata only.")
                            .appFont(.control)
                            .foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, Spacing.xl)
                    .padding(.vertical, Spacing.m)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Palette.warning.opacity(0.08), in: RoundedRectangle(cornerRadius: Radius.control, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: Radius.control, style: .continuous).strokeBorder(Palette.warning.opacity(0.28), lineWidth: 0.5))
                }

                comparisonTable
            }
            .frame(maxWidth: 740, alignment: .leading)
            .padding(.horizontal, Spacing.huge * 1.5)
            .padding(.vertical, Spacing.huge * 1.25)
            .frame(maxWidth: .infinity, alignment: .center)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Palette.surface)
    }

    private var headerRow: some View {
        HStack(alignment: .center, spacing: Spacing.xl) {
            Image(nsImage: fileIcon)
                .resizable()
                .interpolation(.high)
                .frame(width: 36, height: 36)

            VStack(alignment: .leading, spacing: Spacing.xs) {
                HStack(spacing: Spacing.m) {
                    Text(model.sideB.fileName)
                        .appFont(.heading, .semibold)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    statusBadge
                    if let delta = payload.formattedDelta {
                        Text(delta)
                            .appFont(.caption, .medium, design: .monospaced)
                            .monospacedDigit()
                            .foregroundStyle(payload.sizeDelta > 0 ? Palette.addition : Palette.deletion)
                    }
                }
                Text(typeDescription)
                    .appFont(.caption)
                    .foregroundStyle(.secondary)
            }

            Spacer(minLength: Spacing.m)

            actionButtons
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
            .appFont(.micro, .semibold)
            .foregroundStyle(color)
            .padding(.horizontal, Spacing.m)
            .padding(.vertical, Spacing.xxs)
            .background(color.opacity(0.12), in: Capsule())
            .overlay(Capsule().strokeBorder(color.opacity(0.30), lineWidth: 0.5))
    }

    /// Unified equal-height two-column comparison table sitting directly on the continuous sheet.
    private var comparisonTable: some View {
        HStack(alignment: .top, spacing: 0) {
            sideColumn(label: "A", title: model.sideA.revision.label, side: payload.a, accent: false)
            Divider().opacity(0.6)
            sideColumn(label: "B", title: model.sideB.revision.label, side: payload.b, accent: true)
        }
        .fixedSize(horizontal: false, vertical: true)
        .background(Palette.subtleFill, in: RoundedRectangle(cornerRadius: Radius.card, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Radius.card, style: .continuous).strokeBorder(Palette.subtleStroke, lineWidth: 0.5))
    }

    private func sideColumn(label: String, title: String, side: BinarySideData, accent: Bool) -> some View {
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

            if side.exists {
                metadataRow("Size", value: side.formattedSize)
                metadataRow("Bytes", value: NumberFormatter.localizedString(from: NSNumber(value: side.byteSize), number: .decimal))
                if let short = side.shortSHA256, let full = side.sha256 {
                    HStack(spacing: Spacing.s) {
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
                        .pointingHandCursor()
                        .help("Copy full SHA-256")
                    }
                }
            } else {
                Text(label == "A" ? "Not present (new file)" : "Not present (deleted)")
                    .appFont(.control)
                    .foregroundStyle(.tertiary)
                    .padding(.vertical, Spacing.s)
                Spacer(minLength: 0)
            }
        }
        .padding(Spacing.huge)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func metadataRow(_ title: String, value: String) -> some View {
        HStack {
            Text(title)
                .appFont(.caption)
                .foregroundStyle(.secondary)
            Spacer()
            Text(value)
                .appFont(.caption, .medium, design: .monospaced)
                .monospacedDigit()
        }
    }

    @ViewBuilder
    private var actionButtons: some View {
        if canOpenInWorkingTree || canStageWholeFile {
            GlassGroup(spacing: Spacing.s) {
                HStack(spacing: Spacing.s) {
                    if canOpenInWorkingTree {
                        let fileURL = model.repo.url.appendingPathComponent(model.sideB.path)
                        Button {
                            NSWorkspace.shared.open(fileURL)
                        } label: {
                            Label("Open", systemImage: "arrow.up.forward.app")
                        }
                        .glassButtonStyle()
                        .controlSize(.small)
                        .pointingHandCursor()
                        .help("Open with Default App")

                        Button {
                            NSWorkspace.shared.activateFileViewerSelecting([fileURL])
                        } label: {
                            Label("Reveal", systemImage: "folder")
                        }
                        .glassButtonStyle()
                        .controlSize(.small)
                        .pointingHandCursor()
                        .help("Reveal in Finder")
                    }
                    if canStageWholeFile {
                        Button {
                            model.performHunk(.stage, HunkEntry(block: 0, hunk: nil))
                        } label: {
                            Label("Stage File", systemImage: "plus.circle")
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
