import AppKit

/// A button on a toast.
enum ToastAction: Hashable {
    case chooseSSHKey
    case editRemote(String)
    case copyCommand(String)
    case retry
    case copyDetails

    var title: String {
        switch self {
        case .chooseSSHKey: "Choose SSH Key…"
        case .editRemote: "Edit Remote…"
        case .copyCommand: "Copy Command"
        case .retry: "Retry"
        case .copyDetails: "Copy Details"
        }
    }
}

/// Drives the SSH key sheet. `remote` is the one to test against; `retry` reruns what failed.
struct SSHKeyRequest: Identifiable {
    let id = UUID()
    var remote: GitRemote? = nil
    var url: String? = nil
    var retry: (@MainActor () async -> Void)? = nil
}

extension RepositoryStore {
    /// An error toast that offers the next step when git couldn't reach or get into a remote.
    func accessToast(for error: GitError, remote name: String?, prefix: String?,
                     retry: (@MainActor () async -> Void)?) -> Toast {
        let remote = failedRemote(for: error, named: name)
        let url = remote.map { error.command.hasPrefix("push") ? $0.pushURL : $0.fetchURL }
        let parsed = url.flatMap(RemoteURL.init)
        var actions: [ToastAction] = []
        switch error.failure {
        case .sshKeyRejected:
            actions = [.chooseSSHKey]
        case .repositoryNotFound:
            if parsed?.transport == .ssh { actions.append(.chooseSSHKey) }
            if let remote { actions.append(.editRemote(remote.name)) }
        case .hostKeyUnknown:
            if let command = parsed?.trustCommand { actions.append(.copyCommand(command)) }
        default:
            break
        }
        if retry != nil, error.failure != .hostKeyChanged { actions.append(.retry) }
        actions.append(.copyDetails)
        let message = [prefix, error.localizedDescription].compactMap { $0 }.joined(separator: " ")
        return Toast(kind: .error, message: message, actions: actions, details: error.rawMessage,
                     remote: remote, url: url, retry: retry)
    }

    /// The remote a failed command was talking to: the one asked for, the one `fetch --all` names, the
    /// current branch's upstream, then `origin`.
    private func failedRemote(for error: GitError, named name: String?) -> GitRemote? {
        let reported = error.stderr.range(of: #"(?i)could not fetch \S+"#, options: .regularExpression)
            .flatMap { error.stderr[$0].split(separator: " ").last.map(String.init) }
        let upstream = status.upstream?.split(separator: "/").first.map(String.init)
        for candidate in [name, reported, upstream, "origin"].compactMap({ $0 }) {
            if let remote = remotes.first(where: { $0.name == candidate }) { return remote }
        }
        return remotes.first
    }

    func perform(_ action: ToastAction, from toast: Toast) {
        switch action {
        case .chooseSSHKey:
            self.toast = nil
            sshKeyRequest = SSHKeyRequest(remote: toast.remote, url: toast.url, retry: toast.retry)
        case .editRemote(let name):
            self.toast = nil
            if let remote = remotes.first(where: { $0.name == name }) { presentEditRemote(remote) }
        case .copyCommand(let command):
            copyToPasteboard(command)
            info("Copied “\(command)”. Run it in Terminal, then retry.")
        case .retry:
            self.toast = nil
            if let retry = toast.retry { Task { await retry() } }
        case .copyDetails:
            copyToPasteboard(toast.details ?? toast.message)
            info("Copied error details")
        }
    }

    func presentSSHKey(for remote: GitRemote? = nil) {
        let remote = remote ?? remotes.first { RemoteURL($0.fetchURL)?.transport == .ssh } ?? remotes.first
        sshKeyRequest = SSHKeyRequest(remote: remote, url: remote?.fetchURL)
    }

    private func copyToPasteboard(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }
}
