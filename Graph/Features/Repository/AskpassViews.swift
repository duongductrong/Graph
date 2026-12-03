import SwiftUI

extension View {
    /// Shows the questions git and ssh ask during operations of `scope`, as a sheet over this view.
    func askpassPrompts(_ scope: AskpassScope) -> some View { modifier(AskpassPrompts(scope: scope)) }
}

private struct AskpassPrompts: ViewModifier {
    let scope: AskpassScope

    func body(content: Content) -> some View {
        content
            .sheet(item: Binding(get: { AskpassCenter.shared.current(for: scope) }, set: { _ in })) { item in
                AskpassSheet(prompt: item.prompt, label: item.session.label, isRepeat: item.isRepeat,
                             onAnswer: { AskpassCenter.shared.submit($0, for: item.id) },
                             onCancel: { AskpassCenter.shared.cancel(item.id) })
                    // A following question starts with empty fields.
                    .id(item.id)
                    // However it closes, an unanswered question is a cancelled one.
                    .onDisappear { AskpassCenter.shared.cancel(item.id) }
            }
            .onAppear { AskpassCenter.shared.addPresenter(for: scope) }
            .onDisappear { AskpassCenter.shared.removePresenter(for: scope) }
    }
}

/// One question from git or ssh. What is typed lives only as long as the sheet.
struct AskpassSheet: View {
    let prompt: AskpassPrompt
    let label: String
    var isRepeat = false
    let onAnswer: (AskpassAnswer) -> Void
    let onCancel: () -> Void

    @State private var username = ""
    @State private var secret = ""
    @FocusState private var focus: Field?

    private enum Field { case username, secret }

    var body: some View {
        SheetScaffold(title: title,
                      subtitle: subtitle,
                      confirmTitle: confirmTitle,
                      canConfirm: canConfirm,
                      // Trusting a server takes a deliberate click, never a stray Return.
                      confirmIsDefault: !isHostKey,
                      onCancel: onCancel,
                      onConfirm: confirm) {
            if isRepeat {
                SheetNotice(kind: .error, message: "That didn't work. Try again.")
            }
            fields
            SheetHint("Needed for: \(label)")
        } accessory: {
        }
        .onAppear { focus = needsUsername ? .username : .secret }
    }

    @ViewBuilder
    private var fields: some View {
        switch prompt.kind {
        case .username:
            SheetField("User Name") { input($username, "User name", .username) }
            secretField("Password or Token", hint: tokenHint)
        case .password:
            secretField("Password or Token", hint: tokenHint)
        case .passphrase(let key):
            secretField("Passphrase", hint: nil)
            SheetNotice(kind: .info, message: "To stop being asked, add the key to your ssh agent:",
                        command: "ssh-add --apple-use-keychain \(key)")
        case .hostKey(let host, let keyType, let fingerprint):
            SheetNotice(kind: .warning,
                        message: "This is the first connection to \(host). Compare the fingerprint with the one the server's owner publishes before trusting it.",
                        command: "\(keyType) \(fingerprint)")
            if let more = hostKeyDetails { SheetHint(more) }
        case .confirm, .notice:
            SheetNotice(kind: .info, message: prompt.text)
        case .secret:
            SheetNotice(kind: .info, message: prompt.text.trimmingCharacters(in: .whitespacesAndNewlines))
            secretField("Answer", hint: nil)
        }
    }

    private func secretField(_ title: String, hint: String?) -> some View {
        SheetField(title, hint: hint) {
            SecureField(title, text: $secret)
                .textFieldStyle(.roundedBorder)
                .appFont(.control)
                .focused($focus, equals: .secret)
                .onSubmit { if canConfirm { confirm() } }
        }
    }

    private func input(_ text: Binding<String>, _ placeholder: String, _ field: Field) -> some View {
        TextField(placeholder, text: text)
            .textFieldStyle(.roundedBorder)
            .appFont(.control)
            .autocorrectionDisabled()
            .focused($focus, equals: field)
            .onSubmit { focus = .secret }
    }

    /// What ssh added beyond the standard question, such as other names the key is known by.
    private var hostKeyDetails: String? {
        let boilerplate = ["The authenticity of host", "key fingerprint is", "Are you sure you want to continue",
                           "This key is not known by any other names"]
        let extra = prompt.text.split(separator: "\n").filter { line in
            !line.trimmingCharacters(in: .whitespaces).isEmpty && !boilerplate.contains { line.contains($0) }
        }
        return extra.isEmpty ? nil : extra.joined(separator: "\n")
    }

    private var tokenHint: String {
        "GitHub, GitLab and most other hosts expect a personal access token here, not your account password. Your git credential helper saves it if it can."
    }

    private var needsUsername: Bool { if case .username = prompt.kind { true } else { false } }
    private var isHostKey: Bool { if case .hostKey = prompt.kind { true } else { false } }

    private var title: String {
        switch prompt.kind {
        case .username, .password: "Sign In"
        case .passphrase: "Unlock SSH Key"
        case .hostKey: "Trust This Server?"
        case .confirm: "Allow SSH Request?"
        case .notice: "Waiting for SSH"
        case .secret: "SSH or Git Is Asking"
        }
    }

    private var subtitle: String? {
        switch prompt.kind {
        case .username(let url), .password(let url, _): RemoteURL.redactingUser(in: url)
        case .passphrase(let key): key
        case .hostKey(let host, _, _): host
        case .confirm, .notice, .secret: nil
        }
    }

    private var confirmTitle: String {
        switch prompt.kind {
        case .username, .password: "Sign In"
        case .passphrase: "Unlock"
        case .hostKey: "Trust"
        case .confirm: "Allow"
        case .notice, .secret: "Continue"
        }
    }

    private var canConfirm: Bool {
        switch prompt.kind {
        case .username: !username.isEmpty && !secret.isEmpty
        case .password, .passphrase, .secret: !secret.isEmpty
        case .hostKey, .confirm: true
        case .notice: false
        }
    }

    private func confirm() {
        guard canConfirm else { return }
        let answer: AskpassAnswer = switch prompt.kind {
        case .username, .password: .credentials(username: username, password: secret)
        case .hostKey, .confirm: .text("yes")
        case .passphrase, .secret, .notice: .text(secret)
        }
        secret = ""
        onAnswer(answer)
    }
}
