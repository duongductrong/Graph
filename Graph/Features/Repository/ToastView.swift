import SwiftUI

/// Glass toast overlay bound to `RepositoryStore.toast`. A toast with actions is a card that stays until
/// one is used or it is closed.
struct ToastView: View {
    let toast: Toast
    var onAction: (ToastAction) -> Void = { _ in }
    var onDismiss: () -> Void = {}

    var body: some View {
        if toast.actions.isEmpty {
            HStack(spacing: Spacing.m) {
                Image(systemName: icon).foregroundStyle(color)
                Text(toast.message).appFont(.control).lineLimit(3)
            }
            .padding(.horizontal, Spacing.xxl).padding(.vertical, Spacing.m)
            .glassCapsule()
            .frame(maxWidth: Sizing.toastMaxWidth)
            .onTapGesture(perform: onDismiss)
        } else if let action = singleCompactAction {
            HStack(spacing: Spacing.m) {
                Image(systemName: icon).foregroundStyle(color)
                Text(toast.message)
                    .appFont(.control)
                    .lineLimit(2)
                button(for: action)
                dismissButton
            }
            .padding(.leading, Spacing.xxl)
            .padding(.trailing, Spacing.l)
            .padding(.vertical, Spacing.s)
            .glassCapsule()
            .frame(maxWidth: Sizing.toastMaxWidth)
        } else {
            HStack(alignment: .firstTextBaseline, spacing: Spacing.m) {
                Image(systemName: icon).foregroundStyle(color)
                VStack(alignment: .leading, spacing: Spacing.l) {
                    Text(toast.message)
                        .appFont(.control)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: Spacing.m) {
                        ForEach(toast.actions, id: \.self) { action in
                            // Copying details helps with reporting, not fixing: it sits apart.
                            if action == .copyDetails { Spacer(minLength: 0) }
                            button(for: action)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                dismissButton
            }
            .padding(Spacing.xl)
            .frame(width: Sizing.toastMaxWidth)
            .glassCard(cornerRadius: Radius.card)
        }
    }

    private var singleCompactAction: ToastAction? {
        guard toast.actions.count == 1, let action = toast.actions.first else { return nil }
        if case .undoAction = action { return action }
        return nil
    }

    private var dismissButton: some View {
        Button(action: onDismiss) {
            Image(systemName: "xmark")
                .appFont(.micro, .semibold)
                .frame(width: 20, height: 20)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(.secondary)
        .help("Dismiss")
        .accessibilityLabel("Dismiss")
        .pointingHandCursor()
    }

    /// Flat capsule actions inside a glass toast (never glass-on-glass).
    private func button(for action: ToastAction) -> some View {
        let isPrimary = action == toast.actions.first && action != .copyDetails
        return Button { onAction(action) } label: {
            Text(action.title)
                .appFont(.caption, isPrimary ? .semibold : .medium)
                .foregroundStyle(isPrimary ? Palette.onFill : .primary)
                .padding(.horizontal, Spacing.l)
                .padding(.vertical, Spacing.xs)
                .background(isPrimary ? Palette.accent : Palette.subtleHoverFill, in: Capsule())
                .overlay(Capsule().strokeBorder(isPrimary ? Color.clear : Palette.subtleStroke, lineWidth: 0.5))
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .help(help(for: action))
        .pointingHandCursor()
    }

    private func help(for action: ToastAction) -> String {
        if case .copyCommand(let command) = action { command } else { "" }
    }

    private var icon: String {
        switch toast.kind { case .info: "info.circle.fill"; case .success: "checkmark.circle.fill"; case .error: "exclamationmark.triangle.fill" }
    }
    private var color: Color {
        switch toast.kind { case .info: Palette.info; case .success: Palette.positive; case .error: Palette.critical }
    }
}
