import SwiftUI

/// Saves a token for an HTTPS server or repository through git's credential helper. Graph keeps no copy.
struct AddTokenSheet: View {
    /// Called with what to say once the token is saved and nothing is left to read here.
    let onSaved: (String) -> Void

    @Environment(\.dismiss) private var dismiss

    @State private var address = ""
    @State private var username = ""
    @State private var token = ""
    @State private var destination: TokenDestination?
    @State private var addressError: String?
    @State private var note: AccountNote?
    @State private var errorMessage: String?
    @State private var isWorking = false

    /// The settings were read for what is typed now, not for an earlier keystroke.
    private var current: TokenDestination? {
        destination.flatMap { (try? TokenAddress(address)) == $0.address ? $0 : nil }
    }

    private var canSave: Bool {
        guard let current, current.obstacle == nil, !isWorking else { return false }
        return ![username, token].contains { $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    }

    var body: some View {
        SheetScaffold(title: "Add HTTPS Token",
                      cancelTitle: note == nil ? "Cancel" : "Close",
                      canCancel: !isWorking,
                      confirmTitle: "Save Token",
                      canConfirm: canSave,
                      isBusy: isWorking,
                      onCancel: { dismiss() },
                      onConfirm: save) {
            AddTokenForm(address: $address, username: $username, token: $token,
                         destination: current, addressError: addressError, isWorking: isWorking,
                         onUseOneSignIn: useOneSignIn)
            if let note {
                SheetNotice(kind: note.kind == .info ? .info : .warning, message: note.message)
            }
            if let errorMessage {
                SheetNotice(kind: .error, message: errorMessage)
            }
        } accessory: {
            if isWorking { SheetProgress(label: "Asking git…") }
        }
        .task(id: address) { await inspect() }
        .onChange(of: [address, username]) { clearOutcome() }
        // Not when saving empties the field: the note about that save has to stay.
        .onChange(of: token) { if !token.isEmpty { clearOutcome() } }
    }

    private func inspect() async {
        addressError = nil
        guard !address.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        do {
            // Waits for a pause in typing, so half an address isn't judged.
            try await Task.sleep(for: .milliseconds(400))
            destination = try await TokenDestination.read(for: TokenAddress(address))
        } catch is CancellationError {
        } catch {
            addressError = error.localizedDescription
        }
    }

    private func clearOutcome() {
        note = nil
        errorMessage = nil
    }

    private func useOneSignIn() {
        guard let current else { return }
        act {
            let updated = try await current.useOneSignInForServer()
            destination = updated
            if updated.usesHttpPath {
                note = AccountNote(kind: .warning, message: "git still keeps a sign-in per repository: a later setting in your git configuration wins. Paste a repository's URL instead.")
            }
        }
    }

    private func save() {
        guard canSave, let current else { return }
        let user = username
        act {
            let helpers = current.helpers.names
            switch try await TokenSaving.save(username: user, token: token, to: current) {
            case .saved:
                onSaved("Saved the token for \(current.address.url) in \(helpers).")
                dismiss()
            case .savedBehindAnother(let other):
                token = ""
                let who = other.map { "the one for \($0)" } ?? "another one"
                note = AccountNote(kind: .warning, message: "Saved, but git offers \(who) first for this address. To use yours, right-click a repository's remote, choose HTTPS Account… and enter \(user).")
            case .notKept:
                note = AccountNote(kind: .warning, message: "\(helpers) didn't keep the token.")
            }
        }
    }

    /// Runs a change the user asked for, with the buttons held until it ends.
    private func act(_ change: @escaping @MainActor () async throws -> Void) {
        isWorking = true
        errorMessage = nil
        note = nil
        Task {
            do { try await change() } catch { errorMessage = error.localizedDescription }
            isWorking = false
        }
    }
}

/// The fields of the token sheet, and what stands in the way of saving to the typed address.
struct AddTokenForm: View {
    @Binding var address: String
    @Binding var username: String
    @Binding var token: String
    let destination: TokenDestination?
    var addressError: String? = nil
    var isWorking = false
    let onUseOneSignIn: () -> Void

    var body: some View {
        SheetField("Server or Repository URL", hint: addressHint) {
            field(TextField("gitlab.example.com", text: $address))
        }
        if let addressError {
            SheetNotice(kind: .warning, message: addressError)
        } else if let destination {
            notices(destination)
        }
        SheetField("User Name", hint: "Your account on the server. Some servers accept any name with a token.") {
            field(TextField("", text: $username))
        }
        SheetField("Token", hint: "git hands it to your credential helper. Graph keeps no copy, and doesn't check it against the server.") {
            field(SecureField("", text: $token))
        }
    }

    private var addressHint: String? {
        guard let destination, destination.obstacle == nil else { return nil }
        let keeper = destination.helpers.names
        if destination.usesHttpPath {
            return "\(keeper) keeps it for this repository only. Use the URL exactly as the remote has it."
        }
        return "\(keeper) keeps one sign-in for \(destination.address.host)."
    }

    @ViewBuilder
    private func notices(_ destination: TokenDestination) -> some View {
        let host = destination.address.host
        switch destination.obstacle {
        case .noHelper:
            let command = "git config --global credential.helper osxkeychain"
            SheetNotice(kind: .warning, message: "No credential helper is set up for this address, so the token wouldn't be saved. This command makes git keep sign-ins in the macOS Keychain:",
                        command: command) {
                CopyButton(title: "Copy Command", text: command)
            }
        case .gitHubCLI:
            let command = "gh auth login --hostname \(host)"
            SheetNotice(kind: .warning, message: "GitHub CLI signs in for \(host) and discards tokens handed to it. Add the account there:",
                        command: command) {
                CopyButton(title: "Copy Command", text: command)
            }
        case .needsRepository:
            SheetNotice(kind: .info, message: "git keeps a separate sign-in for each repository here. Paste a repository's URL, or have one sign-in serve all of \(host). That changes your global git settings, for Terminal too, and repositories there with different tokens may then be offered one another's:",
                        command: destination.serverWideCommand) {
                Button("Use One Sign-In for \(host)", action: onUseOneSignIn)
                    .glassButtonStyle()
                    .disabled(isWorking)
                    .pointingHandCursor(!isWorking)
            }
        case nil:
            if destination.address.scheme == "http" {
                SheetNotice(kind: .warning, message: "This address isn't encrypted: the token would be sent as readable text.")
            }
            if destination.helpers.contains(where: { $0.kind == .store }) {
                SheetNotice(kind: .warning, message: "git's plain-text store writes the token to a file without encryption.")
            }
        }
    }

    private func field(_ content: some View) -> some View {
        content
            .textFieldStyle(.roundedBorder)
            .appFont(.control)
            .autocorrectionDisabled()
            .disabled(isWorking)
    }
}
