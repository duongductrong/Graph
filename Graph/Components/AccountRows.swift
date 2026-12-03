import AppKit
import SwiftUI

/// One GitHub CLI account: login, whether it is the active one, and what the caller offers for it.
struct GitHubAccountRow<Trailing: View>: View {
    let account: GitHubAccount
    var showsHost = false
    @ViewBuilder var trailing: Trailing

    var body: some View {
        HStack(spacing: Spacing.m) {
            Image(systemName: account.problem == nil ? "person.crop.circle" : "exclamationmark.triangle.fill")
                .foregroundStyle(account.problem == nil ? Color.secondary : Palette.warning)
            VStack(alignment: .leading, spacing: Spacing.xxs) {
                Text(showsHost ? "\(account.login) on \(account.host)" : account.login)
                    .appFont(.control)
                if let problem = account.problem {
                    Text(problem)
                        .appFont(.detail)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
            }
            Spacer(minLength: Spacing.m)
            if account.isActive {
                Label("Active", systemImage: "checkmark.circle.fill")
                    .appFont(.detail)
                    .foregroundStyle(Palette.positive)
            }
            trailing
        }
    }
}

/// A button that puts a command on the pasteboard and says so for a moment.
struct CopyButton: View {
    let title: String
    let text: String

    @State private var copied = false

    var body: some View {
        Button(copied ? "Copied" : title) {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
            copied = true
            Task {
                try? await Task.sleep(for: .seconds(1.5))
                copied = false
            }
        }
        .glassButtonStyle()
        .help(text)
        .pointingHandCursor()
    }
}
