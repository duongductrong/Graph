import SwiftUI

/// What git and ssh sign in with on this Mac. Apart from adding an HTTPS token, changes are made with the
/// copied commands, or per repository from a remote's menu.
struct AccountsSettingsView: View {
    @State private var overview: AccountsOverview?
    @State private var errorMessage: String?
    @State private var generation = 0
    @State private var isAddingToken = false
    @State private var savedMessage: String?

    var body: some View {
        Form {
            if let overview {
                AccountsSections(overview: overview, savedMessage: savedMessage) { isAddingToken = true }
            }
            Section {
                HStack(spacing: Spacing.m) {
                    if overview == nil, errorMessage == nil {
                        ProgressView().controlSize(.small)
                        Text("Looking…").foregroundStyle(.secondary)
                    }
                    if let errorMessage {
                        Label(errorMessage, systemImage: "exclamationmark.triangle.fill").foregroundStyle(Palette.critical)
                    }
                    Spacer(minLength: 0)
                    Button("Check Again") {
                        overview = nil
                        generation += 1
                    }
                    .glassButtonStyle()
                    .disabled(overview == nil && errorMessage == nil)
                }
                .appFont(.control)
            } footer: {
                Text("Graph keeps no passwords or tokens of its own; this shows what git and SSH already use on this Mac. To pick an account or key for one repository, right-click its remote and choose HTTPS Account… or SSH Key….")
            }
        }
        .settingsPane()
        .task(id: generation) { await load() }
        .sheet(isPresented: $isAddingToken) {
            AddTokenSheet { savedMessage = $0 }
        }
        // Adding a token may have written a git setting shown above.
        .onChange(of: isAddingToken) { if !isAddingToken { generation += 1 } }
    }

    private func load() async {
        errorMessage = nil
        do {
            overview = try await AccountsOverview.load()
        } catch is CancellationError {
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

/// The loaded content of the Accounts settings.
struct AccountsSections: View {
    let overview: AccountsOverview
    var savedMessage: String? = nil
    let onAddToken: () -> Void

    var body: some View {
        Section {
            gitHub
        } header: {
            Text("GitHub")
        } footer: {
            Text("Accounts signed in with GitHub’s command-line tool, gh.")
        }
        Section {
            helpers
        } header: {
            Text("Web Sign-ins (HTTPS)")
        } footer: {
            VStack(alignment: .leading, spacing: Spacing.xs) {
                Text("For remotes that start with https://. The helper listed here is what remembers your password or token.")
                if overview.usesHttpPath {
                    Text("credential.useHttpPath is on: sign-ins are kept per repository, where the helper supports it.")
                }
            }
        }
        Section {
            ssh
        } header: {
            Text("SSH Keys")
        } footer: {
            Text("For remotes such as git@github.com:… The agent holds unlocked keys so you aren’t asked for a passphrase each time.")
        }
    }

    @ViewBuilder
    private var gitHub: some View {
        switch overview.github {
        case .notInstalled:
            Text("The gh tool isn’t installed. You only need it to manage GitHub accounts here.").foregroundStyle(.secondary).appFont(.control)
        case .unavailable(let why):
            Text(why).foregroundStyle(.secondary).appFont(.control).textSelection(.enabled)
        case .accounts(let accounts):
            if accounts.isEmpty {
                Text("Not signed in.").foregroundStyle(.secondary).appFont(.control)
            }
            ForEach(accounts) { account in
                GitHubAccountRow(account: account, showsHost: true) { EmptyView() }
                    .help(account.scopes.map { "Token scopes: \($0)" } ?? "")
            }
            HStack(spacing: Spacing.m) {
                CopyButton(title: "Copy “gh auth login”", text: "gh auth login")
                if accounts.count > 1 { CopyButton(title: "Copy “gh auth switch”", text: "gh auth switch") }
            }
            .controlSize(.small)
        }
    }

    @ViewBuilder
    private var helpers: some View {
        ForEach(overview.rules) { rule in
            LabeledContent(rule.context ?? (overview.rules.count > 1 ? "Other hosts" : "All hosts")) {
                Text(rule.helpers.isEmpty ? "None: sign-ins aren't saved" : rule.helpers.names)
                    .lineLimit(2)
                    .truncationMode(.middle)
                    .help(rule.helpers.map { "\($0.command)  (\($0.origin))" }.joined(separator: "\n"))
            }
            .appFont(.control)
        }
        if overview.rules.allSatisfy(\.helpers.isEmpty) {
            CopyButton(title: "Copy Keychain Setup Command", text: "git config --global credential.helper osxkeychain")
                .controlSize(.small)
        }
        if let savedMessage {
            Label(savedMessage, systemImage: "checkmark.circle.fill")
                .appFont(.control)
                .foregroundStyle(Palette.positive)
                .textSelection(.enabled)
        }
        Button("Add HTTPS Token…", action: onAddToken)
            .glassButtonStyle()
            .controlSize(.small)
            .pointingHandCursor()
    }

    @ViewBuilder
    private var ssh: some View {
        LabeledContent("SSH agent") {
            switch overview.agent {
            case .unreachable: Text("Not running")
            case .keys(let keys): Text(keys.isEmpty ? "Running, holds no keys" : "Running, holds \(keys.count) key\(keys.count == 1 ? "" : "s")")
            }
        }
        .appFont(.control)
        if overview.keys.isEmpty {
            Text("No private keys in ~/.ssh.").foregroundStyle(.secondary).appFont(.control)
        }
        ForEach(overview.keys) { item in
            row(name: item.key.name, detail: item.key.comment) {
                if item.isInAgent {
                    Label("In agent", systemImage: "checkmark.circle.fill")
                        .appFont(.detail)
                        .foregroundStyle(Palette.positive)
                } else {
                    CopyButton(title: "Copy Add Command",
                               text: "ssh-add --apple-use-keychain \(SSHKey.quoted(item.key.path))")
                        .controlSize(.small)
                }
            }
        }
        ForEach(overview.otherAgentKeys) { key in
            row(name: key.comment.isEmpty ? key.fingerprint : key.comment, detail: "\(key.type), held by the agent") {
                EmptyView()
            }
        }
    }

    private func row(name: String, detail: String?, @ViewBuilder trailing: () -> some View) -> some View {
        HStack(spacing: Spacing.m) {
            Image(systemName: "key").foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: Spacing.xxs) {
                Text(name).appFont(.control).lineLimit(1).truncationMode(.middle)
                if let detail {
                    Text(detail).appFont(.detail).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                }
            }
            Spacer(minLength: Spacing.m)
            trailing()
        }
    }
}
