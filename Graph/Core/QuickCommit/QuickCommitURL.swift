import Foundation

/// Deep links handled by Graph via the `graph://` URL scheme.
enum GraphDeepLink: Equatable, Sendable {
    /// Opens the floating Quick Commit panel, optionally targeting a specific repository path.
    case quickCommit(path: URL?)
    /// Opens a repository in the main workspace window.
    case openRepo(path: URL)
    /// Opens the license activation confirmation flow (optionally pre-filled with a key).
    case activateLicense(key: String?)

    /// Parses URLs such as:
    /// - `graph://quick-commit`
    /// - `graph://quick-commit?path=/Users/me/repo`
    /// - `graph://quick-commit?repo=~/Developer/Graph`
    /// - `graph://open?path=/Users/me/repo`
    static func parse(_ url: URL) -> GraphDeepLink? {
        guard url.scheme?.lowercased() == "graph" else { return nil }
        guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return nil }

        let action: String
        if let host = components.host, !host.isEmpty {
            action = host.lowercased()
        } else {
            let trimmed = components.path.trimmingCharacters(in: CharacterSet(charactersIn: "/")).lowercased()
            guard !trimmed.isEmpty else { return nil }
            action = trimmed
        }

        let pathParam = components.queryItems?
            .first(where: { $0.name == "path" || $0.name == "repo" })?
            .value?
            .trimmingCharacters(in: .whitespacesAndNewlines)

        let resolvedURL: URL? = pathParam.flatMap { raw in
            guard !raw.isEmpty else { return nil }
            let expanded = (raw as NSString).expandingTildeInPath
            return URL(fileURLWithPath: expanded).standardizedFileURL
        }

        switch action {
        case "quick-commit", "quickcommit", "commit":
            return .quickCommit(path: resolvedURL)
        case "open", "open-repo":
            guard let resolvedURL else { return nil }
            return .openRepo(path: resolvedURL)
        case "activate", "license":
            let keyParam = components.queryItems?
                .first(where: { $0.name == "key" || $0.name == "license" })?
                .value?
                .trimmingCharacters(in: .whitespacesAndNewlines)
            return .activateLicense(key: keyParam?.isEmpty == true ? nil : keyParam)
        default:
            return nil
        }
    }

    static func quickCommitURL(for path: URL? = nil) -> URL {
        var components = URLComponents()
        components.scheme = "graph"
        components.host = "quick-commit"
        if let path {
            components.queryItems = [URLQueryItem(name: "path", value: path.standardizedFileURL.path)]
        }
        return components.url ?? URL(string: "graph://quick-commit")!
    }

    static func openRepoURL(for path: URL) -> URL {
        var components = URLComponents()
        components.scheme = "graph"
        components.host = "open"
        components.queryItems = [URLQueryItem(name: "path", value: path.standardizedFileURL.path)]
        return components.url ?? URL(string: "graph://open")!
    }
}
