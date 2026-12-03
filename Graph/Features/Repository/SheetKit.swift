import SwiftUI

// The building blocks of the repository sheets (clone, create, worktree, remote, SSH key), so they share one
// header, field, notice and footer.

/// A form sheet: title, content, then a footer with an accessory on the left and Cancel + primary on the right.
struct SheetScaffold<Content: View, Accessory: View>: View {
    let title: String
    var subtitle: String? = nil
    var cancelTitle = "Cancel"
    var canCancel = true
    let confirmTitle: String
    let canConfirm: Bool
    /// False when confirming must be a deliberate click rather than Return.
    var confirmIsDefault = true
    /// Keeps Esc and click-away from closing the sheet while work is running.
    var isBusy = false
    let onCancel: () -> Void
    let onConfirm: () -> Void
    @ViewBuilder var content: Content
    @ViewBuilder var accessory: Accessory

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.huge) {
            VStack(alignment: .leading, spacing: Spacing.xs) {
                Text(title)
                    .appFont(.title, .semibold)
                    .lineLimit(1)
                    .truncationMode(.middle)
                if let subtitle {
                    Text(subtitle)
                        .appFont(.label, design: .monospaced)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }

            VStack(alignment: .leading, spacing: Spacing.xl) { content }

            HStack(spacing: Spacing.m) {
                accessory
                Spacer(minLength: Spacing.m)
                GlassGroup(spacing: Spacing.m) {
                    HStack(spacing: Spacing.m) {
                        Button(cancelTitle, action: onCancel)
                            .glassButtonStyle()
                            .keyboardShortcut(.cancelAction)
                            .disabled(!canCancel)
                            .pointingHandCursor(canCancel)
                        Button(confirmTitle, action: onConfirm)
                            .glassButtonStyle(prominent: true)
                            .keyboardShortcut(confirmIsDefault ? .defaultAction : nil)
                            .disabled(!canConfirm)
                            .pointingHandCursor(canConfirm)
                    }
                }
            }
        }
        .padding(Spacing.huge + Spacing.xs)
        .frame(width: Sizing.sheetWidth)
        .interactiveDismissDisabled(isBusy)
    }
}

/// A captioned control, with an optional line explaining what it affects.
struct SheetField<Content: View>: View {
    let title: String
    var hint: String? = nil
    @ViewBuilder var content: Content

    init(_ title: String, hint: String? = nil, @ViewBuilder content: () -> Content) {
        self.title = title
        self.hint = hint
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            Text(title)
                .appFont(.caption, .semibold)
                .foregroundStyle(.secondary)
            content
            if let hint { SheetHint(hint) }
        }
    }
}

struct SheetHint: View {
    let text: String
    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text)
            .appFont(.detail)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// The chosen parent folder and the button that changes it.
struct SheetFolderField: View {
    let url: URL
    var isDisabled = false
    let choose: () -> Void

    var body: some View {
        HStack(spacing: Spacing.m) {
            Text(url.abbreviatedPath)
                .appFont(.control)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.middle)
                .padding(.horizontal, Spacing.m)
                // As tall as the button beside it, whatever the system's control height is.
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                .background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: Radius.control, style: .continuous))
            Button("Choose…", action: choose)
                .glassButtonStyle()
                .disabled(isDisabled)
                .pointingHandCursor(!isDisabled)
        }
        .fixedSize(horizontal: false, vertical: true)
    }
}

/// Where the result of the sheet will be written.
struct SheetPathPreview: View {
    let url: URL

    var body: some View {
        Text(url.abbreviatedPath)
            .appFont(.label, design: .monospaced)
            .foregroundStyle(.secondary)
            .lineLimit(1)
            .truncationMode(.middle)
    }
}

/// Footer accessory while the sheet works. With a `fraction` the bar is determinate.
struct SheetProgress: View {
    let label: String
    var fraction: Double? = nil

    var body: some View {
        HStack(spacing: Spacing.s) {
            if let fraction {
                ProgressView(value: fraction).frame(width: Sizing.progressBarWidth)
            } else {
                ProgressView().controlSize(.small)
            }
            Text(label)
                .appFont(.control)
                .foregroundStyle(.secondary)
                .monospacedDigit()
                .lineLimit(1)
        }
    }
}

/// An inline card for something that needs attention, with the buttons that deal with it.
struct SheetNotice<Actions: View>: View {
    enum Kind { case info, warning, error }

    let kind: Kind
    let message: String
    /// A command to show verbatim under the message.
    var command: String? = nil
    @ViewBuilder var actions: Actions

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: Spacing.m) {
            Image(systemName: icon).foregroundStyle(color)
            VStack(alignment: .leading, spacing: Spacing.m) {
                Text(message)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                if let command {
                    Text(command)
                        .appFont(.detail, design: .monospaced)
                        .textSelection(.enabled)
                        .foregroundStyle(.secondary)
                }
                if Actions.self != EmptyView.self {
                    GlassGroup(spacing: Spacing.m) {
                        HStack(spacing: Spacing.m) { actions }
                    }
                    .controlSize(.small)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .appFont(.control)
        .padding(Spacing.xl)
        .frame(maxWidth: .infinity)
        .glassCard(cornerRadius: Radius.card, tint: color)
    }

    private var icon: String {
        switch kind { case .info: "info.circle.fill"; case .warning: "exclamationmark.circle.fill"; case .error: "exclamationmark.triangle.fill" }
    }
    private var color: Color {
        switch kind { case .info: Palette.info; case .warning: Palette.warning; case .error: Palette.critical }
    }
}

extension SheetNotice where Actions == EmptyView {
    init(kind: Kind, message: String, command: String? = nil) {
        self.init(kind: kind, message: message, command: command) { EmptyView() }
    }
}

extension URL {
    /// The path with the home folder written as `~`.
    var abbreviatedPath: String { (path as NSString).abbreviatingWithTildeInPath }
}
