import AppKit
import SwiftUI

/// Drives the HTTPS account sheet. `retry` reruns what failed.
struct AccountRequest: Identifiable {
    let id = UUID()
    let url: String
    var retry: (@MainActor () async -> Void)? = nil
}

/// Which account an HTTPS remote signs in with. Graph holds no secrets: this edits a user name or a pinned
/// GitHub CLI account in the repository's settings, or asks GitHub CLI and git's helpers to change what they
/// hold.
struct AccountSheet: View {
    let store: RepositoryStore
    let request: AccountRequest

    @Environment(\.dismiss) private var dismiss

    @State private var setup: CredentialSetup?
    @State private var github: GitHubCLI.Status?
    @State private var username = ""
    @State private var access = AccessState.idle
    @State private var test: Task<Void, Never>?
    @State private var note: AccountNote?
    @State private var errorMessage: String?
    @State private var isWorking = false
    @State private var confirmForget = false
    @State private var pendingSwitch: GitHubAccount?
    @State private var askScope = AskpassScope.sheet(UUID())

    private var typed: String { username.trimmingCharacters(in: .whitespacesAndNewlines) }

    private var hasChange: Bool {
        guard let setup, setup.asksForUsername else { return false }
        return typed != (setup.localUsername ?? "")
    }

    private var confirmTitle: String {
        if request.retry != nil { return hasChange ? "Save & Retry" : "Retry" }
        return setup?.usesGitHubCLI == true ? "Done" : "Save"
    }

    var body: some View {
        SheetScaffold(title: "HTTPS Account",
                      subtitle: RemoteURL.redactingCredentials(in: request.url),
                      confirmTitle: confirmTitle,
                      canConfirm: setup != nil && !isWorking,
                      onCancel: { dismiss() },
                      onConfirm: save) {
            if let setup {
                AccountForm(setup: setup, github: github, username: $username, note: note, isWorking: isWorking,
                            onForget: { confirmForget = true },
                            onSwitch: { pendingSwitch = $0 },
                            onUse: use,
                            onStopUsing: stopUsing,
                            onRemoveSetting: removeSetting)
                AccessStatusView(state: access, onCheckAgain: runTest)
            } else if errorMessage == nil {
                SheetProgress(label: "Reading git settings…")
            }
            if let errorMessage {
                SheetNotice(kind: .error, message: errorMessage)
            }
        } accessory: {
            TestConnectionButton(isTesting: access == .checking, isDisabled: setup == nil || isWorking, action: runTest)
        }
        .confirmationDialog("Forget the saved sign-in?", isPresented: $confirmForget, titleVisibility: .visible) {
            Button("Forget Sign-In", role: .destructive, action: forget)
            Button("Cancel", role: .cancel) {}
        } message: {
            if let setup { Text(setup.forgetWarning) }
        }
        .confirmationDialog("Switch GitHub CLI to \(pendingSwitch?.login ?? "")?",
                            isPresented: Binding(get: { pendingSwitch != nil }, set: { if !$0 { pendingSwitch = nil } }),
                            titleVisibility: .visible, presenting: pendingSwitch) { account in
            Button("Switch Account") { switchAccount(account) }
            Button("Cancel", role: .cancel) {}
        } message: { account in
            Text("Every repository on this Mac, and Terminal, will use \(account.login) for \(account.host).")
        }
        .task { await load() }
        .onChange(of: username) {
            test?.cancel()
            access = .idle
        }
        .onDisappear { test?.cancel() }
        .askpassPrompts(askScope)
    }

    private func load() async {
        // A sign-in question can set this sheet aside and bring it back, which runs this again.
        guard setup == nil else { return }
        do {
            guard let loaded = try await store.repo.credentialSetup(for: request.url) else {
                errorMessage = "This remote doesn't use HTTPS."
                return
            }
            username = loaded.localUsername ?? ""
            setup = loaded
            if loaded.usesGitHubCLI { github = try await GitHubCLI.status() }
        } catch is CancellationError {
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func runTest() {
        test?.cancel()
        access = .checking
        let repo = store.repo, url = request.url, scope = askScope
        let trying = hasChange ? typed : nil
        test = Task {
            let result = await AccessState.asking(scope: scope, url: url) {
                if let trying { try await repo.checkAccess(url: url, tryingUsername: trying) }
                else { try await GitRepository.checkAccess(url: url, directory: repo.url) }
            }
            if let result { access = result }
        }
    }

    private func forget() {
        guard let setup else { return }
        act {
            if try await store.repo.forgetSignIn(for: setup.url, username: setup.username) {
                note = AccountNote(kind: .info, message: "Forgot the saved sign-in. The next operation asks for it.")
            } else {
                note = AccountNote(kind: .warning, message: "A sign-in is still offered for this URL. \(setup.helpers.names) may have ignored the request, or holds another account.")
            }
        }
    }

    private func switchAccount(_ account: GitHubAccount) {
        act {
            try await GitHubCLI.switchAccount(host: account.host, login: account.login)
            github = try await GitHubCLI.status()
            note = AccountNote(kind: .info, message: "GitHub CLI now uses \(account.login) for \(account.host).")
        }
    }

    private func use(_ account: GitHubAccount) {
        guard let setup else { return }
        act {
            let pin = try await GitHubCLI.pin(host: account.host, login: account.login)
            try await store.repo.setGitHubPin(pin, for: setup.url)
            username = ""
            self.setup = try await store.repo.credentialSetup(for: request.url)
            runTest()
        }
    }

    private func stopUsing() {
        guard let setup else { return }
        act {
            try await store.repo.removeGitHubPin(for: setup.url)
            self.setup = try await store.repo.credentialSetup(for: request.url)
        }
    }

    private func removeSetting() {
        guard let setup else { return }
        act {
            try await store.repo.setCredentialUsername(nil, for: setup.url)
            username = ""
            self.setup = try await store.repo.credentialSetup(for: request.url)
        }
    }

    /// Runs a change the user asked for, with the buttons held until it ends.
    private func act(_ change: @escaping @MainActor () async throws -> Void) {
        isWorking = true
        errorMessage = nil
        note = nil
        test?.cancel()
        access = .idle
        Task {
            do { try await change() } catch { errorMessage = error.localizedDescription }
            isWorking = false
        }
    }

    private func save() {
        guard let setup else { return }
        let name = typed, changed = hasChange
        Task {
            do {
                if changed { try await store.repo.setCredentialUsername(name, for: setup.url) }
                dismiss()
                if let retry = request.retry { await retry() }
                else if changed { store.info("Saved account setting") }
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }
}

/// The outcome of a change made from the account sheet.
struct AccountNote: Equatable {
    enum Kind { case info, warning }
    let kind: Kind
    let message: String
}

/// The body of the account sheet: GitHub CLI's accounts when it signs in for the host, otherwise the user
/// name and the saved sign-in.
struct AccountForm: View {
    let setup: CredentialSetup
    let github: GitHubCLI.Status?
    @Binding var username: String
    var note: AccountNote? = nil
    var isWorking = false
    let onForget: () -> Void
    let onSwitch: (GitHubAccount) -> Void
    let onUse: (GitHubAccount) -> Void
    let onStopUsing: () -> Void
    let onRemoveSetting: () -> Void

    var body: some View {
        if setup.usesGitHubCLI {
            gitHub
        } else {
            userName
            savedSignIn
        }
        if let note {
            SheetNotice(kind: note.kind == .info ? .info : .warning, message: note.message)
        }
    }

    @ViewBuilder
    private var gitHub: some View {
        let pinned = setup.pinnedAccount
        let accounts = github?.accounts(for: setup.host) ?? []
        SheetField("GitHub CLI Account",
                   hint: pinned.map { "This URL signs in as \($0.login) in this repository, in Terminal too. If you edit the remote's URL, choose again." }
                       ?? "GitHub CLI signs in for \(setup.host) with its active account. Choose one to always use it for this URL in this repository.") {
            GitHubAccountsContent(status: github, host: setup.host) { accounts in
                VStack(alignment: .leading, spacing: Spacing.m) {
                    ForEach(accounts) { account in
                        GitHubAccountRow(account: account) {
                            if pinned?.login.caseInsensitiveCompare(account.login) == .orderedSame {
                                Label("Used Here", systemImage: "pin.fill")
                                    .appFont(.detail)
                                    .foregroundStyle(.secondary)
                                if setup.localPin != nil { action("Stop Using", onStopUsing) }
                            } else {
                                action("Use Here") { onUse(account) }
                            }
                            if !account.isActive { action("Make Active…") { onSwitch(account) } }
                        }
                    }
                    copyButton("Copy “Add Account” Command", "gh auth login --hostname \(setup.host)")
                        .controlSize(.small)
                }
            }
        }
        if let local = setup.localPin, github != nil,
           !accounts.contains(where: { $0.login.caseInsensitiveCompare(local.login) == .orderedSame }) {
            SheetNotice(kind: .warning, message: "This repository signs in as \(local.login), which GitHub CLI doesn't list for \(setup.host).") {
                action("Stop Using", onStopUsing)
            }
        }
        if pinned == nil, let local = setup.localUsername, !accounts.contains(where: { $0.isActive && $0.login.caseInsensitiveCompare(local) == .orderedSame }) {
            SheetNotice(kind: .warning, message: "This repository asks for the user \(local), which GitHub CLI only answers while that account is active.") {
                Button("Remove Setting", action: onRemoveSetting)
                    .glassButtonStyle()
                    .disabled(isWorking)
                    .pointingHandCursor(!isWorking)
            }
        }
    }

    private func action(_ title: String, _ perform: @escaping () -> Void) -> some View {
        Button(title, action: perform)
            .glassButtonStyle()
            .controlSize(.small)
            .disabled(isWorking)
            .pointingHandCursor(!isWorking)
    }

    @ViewBuilder
    private var userName: some View {
        if let named = setup.urlUsername {
            SheetNotice(kind: .info, message: "The remote URL names the user \(named), which wins over any setting. Edit the remote to change it.")
        } else {
            SheetField("User Name",
                       hint: "Saved in this repository's settings for this URL, so its worktrees and Terminal use it too. Leave it empty to let git decide.") {
                TextField(setup.localUsername == nil ? setup.username ?? "Not set" : "Not set", text: $username)
                    .textFieldStyle(.roundedBorder)
                    .appFont(.control)
                    .autocorrectionDisabled()
            }
        }
    }

    @ViewBuilder
    private var savedSignIn: some View {
        if setup.helpers.isEmpty {
            SheetNotice(kind: .warning, message: "No credential helper is set up, so sign-ins aren't saved. This command makes git keep them in the macOS Keychain:",
                        command: "git config --global credential.helper osxkeychain") {
                copyButton("Copy Command", "git config --global credential.helper osxkeychain")
            }
        } else {
            let kept = setup.usesHttpPath ? "a separate sign-in for each repository" : "one sign-in for each host and user"
            SheetField("Saved Sign-In", hint: "\(setup.helpers.names) keeps \(kept).") {
                Button("Forget Saved Sign-In…", action: onForget)
                    .glassButtonStyle()
                    .disabled(isWorking)
                    .pointingHandCursor(!isWorking)
            }
        }
    }

    private func copyButton(_ title: String, _ command: String) -> some View {
        CopyButton(title: title, text: command)
    }
}

/// GitHub CLI's accounts for `host`, or why there are none to show.
struct GitHubAccountsContent<Content: View>: View {
    let status: GitHubCLI.Status?
    let host: String
    @ViewBuilder var content: ([GitHubAccount]) -> Content

    var body: some View {
        switch status {
        case nil:
            SheetProgress(label: "Asking GitHub CLI…")
        case .notInstalled:
            SheetNotice(kind: .warning, message: "git is set to use GitHub CLI for this host, but it isn't installed.")
        case .unavailable(let why):
            SheetNotice(kind: .warning, message: why, command: "gh auth status")
        case .accounts:
            let accounts = status?.accounts(for: host) ?? []
            if accounts.isEmpty {
                SheetNotice(kind: .warning, message: "GitHub CLI isn't signed in to \(host).",
                            command: "gh auth login --hostname \(host)") {
                    CopyButton(title: "Copy Command", text: "gh auth login --hostname \(host)")
                }
            } else {
                content(accounts)
            }
        }
    }
}
