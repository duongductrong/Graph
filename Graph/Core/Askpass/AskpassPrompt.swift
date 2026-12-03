import Foundation

/// A question from git or ssh, recognised well enough to ask it properly.
struct AskpassPrompt: Equatable, Sendable {
    enum Kind: Equatable, Sendable {
        /// git wants a user name; the password question follows.
        case username(url: String)
        case password(url: String, username: String?)
        case hostKey(host: String, keyType: String, fingerprint: String)
        case passphrase(key: String)
        /// A yes-or-no from ssh, such as an agent confirming the use of a key.
        case confirm
        /// Something to read while ssh waits, such as touching a security key.
        case notice
        case secret
    }

    let kind: Kind
    /// Exactly what git or ssh asked.
    let text: String

    init(text: String, sshKind: String? = nil) {
        self.text = text
        kind = Self.recognise(text, sshKind: sshKind)
    }

    private static func recognise(_ text: String, sshKind: String?) -> Kind {
        if sshKind == "none" { return .notice }
        if let url = capture(text, #"^Username for '(.+)': ?$"#)?.first { return .username(url: url) }
        if let url = capture(text, #"^Password for '(.+)': ?$"#)?.first {
            return .password(url: url, username: URLComponents(string: url)?.user)
        }
        if text.contains("authenticity of host"),
           let host = capture(text, #"authenticity of host '([^' ]+)"#)?.first,
           let key = capture(text, #"(\S+) key fingerprint is:? (SHA256:[A-Za-z0-9+/=]+|MD5:[0-9a-f:]+)"#) {
            return .hostKey(host: host, keyType: key[0], fingerprint: key[1])
        }
        if let key = capture(text, #"^Enter passphrase for(?: key)? '?(.+?)'?: ?$"#)?.first { return .passphrase(key: key) }
        if sshKind == "confirm" { return .confirm }
        return .secret
    }

    private static func capture(_ text: String, _ pattern: String) -> [String]? {
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) else { return nil }
        return (1..<match.numberOfRanges).compactMap { Range(match.range(at: $0), in: text).map { String(text[$0]) } }
    }

    /// A credential URL without its user name, so the two halves of a sign-in can be matched.
    static func target(of url: String) -> String {
        guard var parts = URLComponents(string: url) else { return url }
        parts.user = nil
        parts.password = nil
        return parts.string ?? url
    }
}

enum AskpassAnswer: Sendable {
    case text(String)
    case credentials(username: String, password: String)
}
