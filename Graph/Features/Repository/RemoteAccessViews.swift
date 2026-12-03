import AppKit
import SwiftUI

/// Result of asking a remote whether git can get in.
enum AccessState: Equatable {
    case idle, checking, accessible
    case failed(message: String, trustCommand: String?)

    static func failure(_ error: Error, url: String) -> AccessState {
        let git = error as? GitError
        let message = if case ProcessRunError.timedOut = error {
            "The remote didn't answer in time. Check the URL and your network or VPN."
        } else {
            error.localizedDescription
        }
        return .failed(message: message,
                       trustCommand: git?.failure == .hostKeyUnknown ? RemoteURL(url)?.trustCommand : nil)
    }

    /// Runs `check` and reports it. Nil when the task was cancelled and the answer no longer matters.
    static func run(url: String, _ check: () async throws -> Void) async -> AccessState? {
        do {
            try await check()
            return Task.isCancelled ? nil : .accessible
        } catch is CancellationError {
            return nil
        } catch {
            return Task.isCancelled ? nil : .failure(error, url: url)
        }
    }
}

struct AccessStatusView: View {
    let state: AccessState
    var onCheckAgain: (() -> Void)? = nil

    var body: some View {
        switch state {
        case .idle:
            EmptyView()
        case .checking:
            SheetProgress(label: "Checking access…")
        case .accessible:
            Label {
                Text("You can read this repository.").foregroundStyle(.secondary)
            } icon: {
                Image(systemName: "checkmark.circle.fill").foregroundStyle(Palette.positive)
            }
            .appFont(.control)
        case .failed(let message, let trustCommand):
            if trustCommand == nil, onCheckAgain == nil {
                SheetNotice(kind: .error, message: message)
            } else {
                SheetNotice(kind: .error, message: message, command: trustCommand) {
                    if let trustCommand {
                        Button("Copy Command") {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(trustCommand, forType: .string)
                        }
                        .glassButtonStyle()
                        .pointingHandCursor()
                    }
                    if let onCheckAgain {
                        Button("Check Again", action: onCheckAgain)
                            .glassButtonStyle()
                            .pointingHandCursor()
                    }
                }
            }
        }
    }
}

/// The footer accessory of sheets that can try a remote before saving.
struct TestConnectionButton: View {
    var isTesting = false
    var isDisabled = false
    let action: () -> Void

    var body: some View {
        Button("Test Connection", action: action)
            .glassButtonStyle()
            .disabled(isTesting || isDisabled)
            .pointingHandCursor(!isTesting && !isDisabled)
    }
}

/// Picks the key a repository uses: automatic, a file from `~/.ssh` (or elsewhere), or the existing
/// hand-written command.
struct SSHKeyPicker: View {
    @Binding var choice: SSHKeyChoice
    /// The repository's hand-written command, offered so that choosing something else can be undone.
    var customCommand: String? = nil

    @State private var keys: [SSHKey] = []

    var body: some View {
        HStack(spacing: Spacing.m) {
            Picker("SSH Key", selection: $choice) {
                Text("Automatic (ssh config and agent)").tag(SSHKeyChoice.automatic)
                if !listed.isEmpty { Divider() }
                ForEach(listed) { key in
                    Text(label(for: key)).tag(SSHKeyChoice.key(key.path))
                }
                if let customCommand {
                    Divider()
                    Text("Custom command (keep)").tag(SSHKeyChoice.custom(customCommand))
                }
            }
            .labelsHidden()
            .fillsWidth()
            Button("Other…", action: chooseFile)
                .glassButtonStyle()
                .pointingHandCursor()
        }
        .appFont(.control)
        .task { keys = await Task.detached { SSHKey.discover() }.value }
    }

    /// Keys in `~/.ssh`, plus the selected one when it lives somewhere else.
    private var listed: [SSHKey] {
        guard case .key(let path) = choice, !keys.contains(where: { $0.path == path }) else { return keys }
        return keys + [SSHKey(path: path)]
    }

    private func label(for key: SSHKey) -> String {
        key.comment.map { "\(key.name)  (\($0))" } ?? key.name
    }

    private func chooseFile() {
        let panel = NSOpenPanel()
        panel.message = "Choose a private SSH key"
        panel.prompt = "Use Key"
        panel.directoryURL = SSHKey.defaultDirectory
        panel.showsHiddenFiles = true
        panel.canChooseDirectories = false
        if panel.runModal() == .OK, let url = panel.url { choice = .key(url.path) }
    }
}

/// Sheet for choosing the repository's SSH key, opened from a rejected connection or the Remotes menus.
struct SSHKeySheet: View {
    let store: RepositoryStore
    let request: SSHKeyRequest

    @Environment(\.dismiss) private var dismiss

    @State private var choice = SSHKeyChoice.automatic
    @State private var saved: SSHKeyChoice?
    @State private var access = AccessState.idle
    @State private var test: Task<Void, Never>?
    @State private var errorMessage: String?

    private var customCommand: String? {
        if case .custom(let command) = saved { command } else { nil }
    }

    var body: some View {
        SheetScaffold(title: "SSH Key",
                      subtitle: request.url.map(RemoteURL.redactingCredentials(in:)),
                      confirmTitle: request.retry == nil ? "Save" : "Save & Retry",
                      canConfirm: saved != nil,
                      onCancel: { dismiss() },
                      onConfirm: save) {
            SheetField("Key", hint: "Saved in this repository's settings, so it applies to all its remotes and worktrees, in Terminal too.") {
                SSHKeyPicker(choice: $choice, customCommand: customCommand)
            }
            AccessStatusView(state: access)
            if let errorMessage {
                SheetNotice(kind: .error, message: errorMessage)
            }
        } accessory: {
            TestConnectionButton(isTesting: access == .checking, isDisabled: request.url == nil, action: runTest)
        }
        .task {
            do {
                let current = try await store.repo.sshKeyChoice()
                choice = current
                saved = current
            } catch {
                errorMessage = error.localizedDescription
            }
        }
        .onChange(of: choice) {
            test?.cancel()
            access = .idle
        }
        .onDisappear { test?.cancel() }
    }

    private func runTest() {
        guard let url = request.url else { return }
        test?.cancel()
        access = .checking
        let repo = store.repo, choice = choice
        test = Task {
            if let result = await AccessState.run(url: url, { try await repo.checkAccess(url: url, using: choice) }) {
                access = result
            }
        }
    }

    private func save() {
        let choice = choice
        Task {
            do {
                if choice != saved { try await store.repo.setSSHKeyChoice(choice) }
                dismiss()
                if let retry = request.retry { await retry() }
                else { store.info("Saved SSH key setting") }
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }
}
