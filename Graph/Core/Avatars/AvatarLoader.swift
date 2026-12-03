import Foundation

/// Where an author can be looked up on GitHub: the repository and a few of their commits in it.
struct AvatarHint: Equatable, Sendable {
    let slug: String
    let shas: [String]
}

enum AvatarLookup: Sendable {
    case found(Data)
    /// Every service answered and none has a picture.
    case missing
    /// Offline, rate limited, commit not pushed yet…: worth asking again later.
    case failed
}

/// Fetches avatar bytes, keeping pictures and definite misses on disk.
enum AvatarLoader {
    private static let pictureLifetime: TimeInterval = 7 * 24 * 3600
    private static let missLifetime: TimeInterval = 24 * 3600

    private static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 15
        return URLSession(configuration: config)
    }()

    private static let directory: URL = {
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        let url = caches.appendingPathComponent("com.trongduong.graph/Avatars", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }()

    /// `email` must already be normalized.
    static func load(email: String, hint: AvatarHint?) async -> AvatarLookup {
        let key = AvatarSource.digest(email)
        let picture = directory.appendingPathComponent(key + ".img")
        let miss = directory.appendingPathComponent(key + ".miss")

        if isFresh(picture, lifetime: pictureLifetime), let data = try? Data(contentsOf: picture) {
            return .found(data)
        }
        // A miss recorded without this repository's help doesn't count once there is one to ask.
        if isFresh(miss, lifetime: missLifetime), let slug = try? String(contentsOf: miss, encoding: .utf8),
           hint == nil || hint?.slug == slug {
            return .missing
        }

        let result = await fetch(email: email, hint: hint)
        switch result {
        case .found(let data):
            try? data.write(to: picture, options: .atomic)
            try? FileManager.default.removeItem(at: miss)
        case .missing:
            try? (hint?.slug ?? "").write(to: miss, atomically: true, encoding: .utf8)
        case .failed:
            // An expired picture beats initials while the network is away.
            if let data = try? Data(contentsOf: picture) { return .found(data) }
        }
        return result
    }

    private static func isFresh(_ file: URL, lifetime: TimeInterval) -> Bool {
        guard let date = (try? FileManager.default.attributesOfItem(atPath: file.path))?[.modificationDate] as? Date else { return false }
        return Date().timeIntervalSince(date) < lifetime
    }

    private static func fetch(email: String, hint: AvatarHint?) async -> AvatarLookup {
        var incomplete = false
        var candidates: [URL] = []
        if let url = AvatarSource.noReplyAvatarURL(email: email) {
            candidates.append(url)
        } else if let hint {
            switch await gitHubAvatarURL(hint) {
            case .some(.some(let url)): candidates.append(url)
            case .some(.none): break                    // GitHub doesn't link this email to an account.
            case .none: incomplete = true
            }
        }
        if let url = AvatarSource.gravatarURL(email: email) { candidates.append(url) }

        for url in candidates {
            guard let (data, response) = try? await session.data(from: url),
                  let status = (response as? HTTPURLResponse)?.statusCode else { incomplete = true; continue }
            if status == 200, !data.isEmpty { return .found(data) }
            if status != 404 { incomplete = true }
        }
        return incomplete ? .failed : .missing
    }

    /// Asks GitHub who authored one of the commits. Outer nil: no answer; inner nil: answered, no linked account.
    private static func gitHubAvatarURL(_ hint: AvatarHint) async -> URL?? {
        for sha in hint.shas {
            let endpoint = "repos/\(hint.slug)/commits/\(sha)"
            var answer = await viaCLI(endpoint)
            if answer == nil { answer = await viaPublicAPI(endpoint) }
            if let answer { return .some(AvatarSource.sizedAvatarURL(answer)) }
        }
        return .none
    }

    /// The user's own `gh` CLI, which also reaches private repositories. Graph never sees the token.
    private static func viaCLI(_ endpoint: String) async -> String? {
        guard let gh = await ExecutableLocator.shared.resolve("gh") else { return nil }
        var environment = ProcessInfo.processInfo.environment
        environment["PATH"] = await ExecutableLocator.shared.childPATH()
        environment["GH_PROMPT_DISABLED"] = "1"
        guard let output = try? await ProcessRunner.run(
            executable: gh,
            arguments: ["api", "--hostname", "github.com", endpoint, "--jq", ".author.avatar_url // \"\""],
            environment: environment,
            timeout: 15), output.status == 0 else { return nil }
        return output.stdout
    }

    /// Anonymous fallback for public repositories when `gh` is missing or signed out.
    private static func viaPublicAPI(_ endpoint: String) async -> String? {
        struct Response: Decodable {
            struct Author: Decodable { let avatar_url: String }
            let author: Author?
        }
        guard let url = URL(string: "https://api.github.com/" + endpoint),
              let (data, response) = try? await session.data(from: url),
              (response as? HTTPURLResponse)?.statusCode == 200,
              let decoded = try? JSONDecoder().decode(Response.self, from: data) else { return nil }
        return decoded.author?.avatar_url ?? ""
    }
}
