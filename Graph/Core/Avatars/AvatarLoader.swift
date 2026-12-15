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
        Task.detached(priority: .background) {
            pruneExpiredCache(in: url)
        }
        return url
    }()

    /// Removes cached `.img` and `.miss` entries older than `maxAge` (default: `2 * pictureLifetime`).
    static func pruneExpiredCache(in targetDirectory: URL? = nil, maxAge: TimeInterval? = nil, now: Date = Date()) {
        let dir = targetDirectory ?? directory
        let cutoff = maxAge ?? (2 * pictureLifetime)
        let fm = FileManager.default
        guard let entries = try? fm.contentsOfDirectory(
            at: dir,
            includingPropertiesForKeys: [.contentModificationDateKey, .isRegularFileKey],
            options: [.skipsHiddenFiles]
        ) else { return }
        for url in entries {
            let ext = url.pathExtension
            guard ext == "img" || ext == "miss" else { continue }
            guard let values = try? url.resourceValues(forKeys: [.contentModificationDateKey, .isRegularFileKey]),
                  values.isRegularFile == true,
                  let modified = values.contentModificationDate else { continue }
            if now.timeIntervalSince(modified) >= cutoff {
                try? fm.removeItem(at: url)
            }
        }
    }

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

    /// Asks GitHub who authored one of the commits via the user's authenticated `gh` CLI.
    /// Never falls back to unauthenticated `api.github.com` so private `<owner>/<repo>` slugs and commit SHAs
    /// cannot leak when `gh` is absent or signed out (and the 60/hour anonymous IP limit is never burned).
    /// Outer nil: no answer; inner nil: answered, no linked account.
    private static func gitHubAvatarURL(_ hint: AvatarHint) async -> URL?? {
        for sha in hint.shas {
            let endpoint = "repos/\(hint.slug)/commits/\(sha)"
            if let answer = await viaCLI(endpoint) {
                return .some(AvatarSource.sizedAvatarURL(answer))
            }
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
}
