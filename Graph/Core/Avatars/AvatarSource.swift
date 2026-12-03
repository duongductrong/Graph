import CryptoKit
import Foundation

/// Pure rules for finding a profile picture from a commit author: email and remote URL parsing, and the URLs to ask.
enum AvatarSource {
    /// Pixel size requested from the avatar services (the largest avatar is 44pt at 2x).
    static let pixelSize = 96

    static func normalize(_ email: String) -> String {
        email.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    /// GitHub's private commit addresses name the account, so no lookup is needed:
    /// `12345+login@users.noreply.github.com` or the older `login@users.noreply.github.com`.
    static func noReplyAvatarURL(email: String) -> URL? {
        let suffix = "@users.noreply.github.com"
        let email = normalize(email)
        guard email.hasSuffix(suffix) else { return nil }
        let local = email.dropLast(suffix.count)
        if let plus = local.firstIndex(of: "+"), let id = UInt64(local[..<plus]) {
            return URL(string: "https://avatars.githubusercontent.com/u/\(id)?s=\(pixelSize)&v=4")
        }
        guard !local.isEmpty, local.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") }) else { return nil }
        return URL(string: "https://github.com/\(local).png?size=\(pixelSize)")
    }

    /// `owner/repo` for a github.com remote URL (https, ssh:// or scp-like), otherwise nil.
    static func gitHubSlug(remoteURL: String) -> String? {
        var url = remoteURL.trimmingCharacters(in: .whitespacesAndNewlines)
        let path: Substring
        if let scheme = url.range(of: "://") {
            guard let parsed = URLComponents(string: url), parsed.host?.lowercased() == "github.com",
                  ["https", "http", "ssh", "git"].contains(url[..<scheme.lowerBound].lowercased()) else { return nil }
            path = Substring(parsed.path)
        } else {
            guard let colon = url.firstIndex(of: ":") else { return nil }
            let host = url[..<colon].split(separator: "@").last.map(String.init)?.lowercased()
            guard host == "github.com" else { return nil }
            url = String(url[url.index(after: colon)...])
            path = Substring(url)
        }
        var parts = path.split(separator: "/").map(String.init)
        guard parts.count == 2 else { return nil }
        if parts[1].hasSuffix(".git") { parts[1].removeLast(4) }
        // The slug ends up in an API path, so only accept the characters GitHub allows.
        let valid = parts.allSatisfy { part in
            !part.isEmpty && part != "." && part != ".."
                && part.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || "-_.".contains($0)) }
        }
        return valid ? parts.joined(separator: "/") : nil
    }

    /// The GitHub repository to ask about authors: `origin` when it is on GitHub, else the first remote that is.
    static func gitHubSlug(remotes: [GitRemote]) -> String? {
        let ordered = remotes.filter { $0.name == "origin" } + remotes.filter { $0.name != "origin" }
        return ordered.lazy.compactMap { gitHubSlug(remoteURL: $0.fetchURL) }.first
    }

    /// Gravatar image for the address; `d=404` makes "no picture" an error instead of a placeholder.
    static func gravatarURL(email: String) -> URL? {
        let hash = digest(normalize(email))
        return URL(string: "https://www.gravatar.com/avatar/\(hash)?s=\(pixelSize)&d=404")
    }

    static func digest(_ text: String) -> String {
        SHA256.hash(data: Data(text.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    /// Appends the requested size to an `avatar_url` returned by the GitHub API.
    static func sizedAvatarURL(_ raw: String) -> URL? {
        guard var parts = URLComponents(string: raw.trimmingCharacters(in: .whitespacesAndNewlines)),
              parts.scheme == "https", let host = parts.host, host.hasSuffix(".githubusercontent.com") else { return nil }
        parts.queryItems = (parts.queryItems ?? []).filter { $0.name != "s" } + [URLQueryItem(name: "s", value: String(pixelSize))]
        return parts.url
    }
}
