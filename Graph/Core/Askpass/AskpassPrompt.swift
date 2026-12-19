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
            let username = URLComponents(string: url)?.user ?? Self.extractUnencodedUser(from: url)?.user
            return .password(url: url, username: username)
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
        if var parts = URLComponents(string: url), parts.host?.isEmpty == false {
            parts.user = nil
            parts.password = nil
            return parts.string ?? url
        }
        if let split = extractUnencodedUser(from: url) {
            return split.cleanURL
        }
        return url
    }

    /// Parses URLs whose authority contains an unencoded `@` inside the username (e.g. `https://alice@example.com@gitlab.example.com/o/r`),
    /// where `URLComponents(string:)` returns `nil`. Splits the authority at the last `@` before the first `/`, `?`, or `#`.
    static func extractUnencodedUser(from url: String) -> (user: String, password: String?, cleanURL: String)? {
        guard let schemeRange = url.range(of: "://") else { return nil }
        let scheme = String(url[..<schemeRange.lowerBound])
        guard !scheme.isEmpty,
              scheme.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || "+-.".contains($0)) }) else {
            return nil
        }
        let afterScheme = url[schemeRange.upperBound...]
        let authorityEnd = afterScheme.firstIndex(where: { $0 == "/" || $0 == "?" || $0 == "#" }) ?? afterScheme.endIndex
        let authority = afterScheme[..<authorityEnd]
        let tail = afterScheme[authorityEnd...]
        guard let lastAt = authority.lastIndex(of: "@") else { return nil }
        let userInfo = authority[..<lastAt]
        let hostPort = authority[authority.index(after: lastAt)...]
        guard !userInfo.isEmpty, !hostPort.isEmpty else { return nil }

        let cleanCandidate = "\(scheme)://\(hostPort)\(tail)"
        guard let cleanParts = URLComponents(string: cleanCandidate),
              let host = cleanParts.host, !host.isEmpty else { return nil }

        let rawUser: String
        let rawPassword: String?
        if let colon = userInfo.firstIndex(of: ":") {
            rawUser = String(userInfo[..<colon])
            rawPassword = String(userInfo[userInfo.index(after: colon)...])
        } else {
            rawUser = String(userInfo)
            rawPassword = nil
        }
        let user = rawUser.removingPercentEncoding ?? rawUser
        let password = rawPassword.map { $0.removingPercentEncoding ?? $0 }
        return (user: user, password: password, cleanURL: cleanParts.string ?? cleanCandidate)
    }
}

enum AskpassAnswer: Sendable {
    case text(String)
    case credentials(username: String, password: String)
}
