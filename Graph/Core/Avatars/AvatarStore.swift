import Foundation
import ImageIO
import Observation

enum AvatarSettings {
    static let enabledKey = "avatars.loadRemote"

    static var isEnabled: Bool { UserDefaults.standard.object(forKey: enabledKey) as? Bool ?? true }
}

extension Notification.Name {
    /// Posted on the main thread when pictures change; `object` is the normalized email, or nil for "all".
    static let avatarsDidChange = Notification.Name("GraphAvatarsDidChange")
}

/// In-memory avatar pictures. `image(for:)` is cheap enough for `draw(_:)`: it only reads the cache and queues a
/// load, then SwiftUI views update through observation and AppKit views through `avatarsDidChange`.
@MainActor
@Observable
final class AvatarStore {
    static let shared = AvatarStore()

    private var images: [String: CGImage] = [:]
    private var revision = 0
    @ObservationIgnored private var hints: [String: AvatarHint] = [:]
    @ObservationIgnored private var queue: [String] = []
    @ObservationIgnored private var pending: Set<String> = []
    @ObservationIgnored private var retryAfter: [String: Date] = [:]
    @ObservationIgnored private var active = 0

    private static let maxConcurrent = 4
    private static let retryDelay: TimeInterval = 5 * 60
    /// Unit tests host the app: they must never reach the network.
    private static let isTesting = ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil

    func image(for email: String) -> CGImage? {
        _ = revision
        guard AvatarSettings.isEnabled else { return nil }
        let key = AvatarSource.normalize(email)
        if let image = images[key] { return image }
        enqueue(key)
        return nil
    }

    struct RegistrationBatch: Sendable {
        let slug: String
        let entries: [(key: String, hint: AvatarHint)]
    }

    /// Computes author avatar lookup hints off the main actor so registering large histories does not iterate on MainActor.
    nonisolated static func prepareRegistration(commits: [Commit], remotes: [GitRemote]) -> RegistrationBatch? {
        guard let slug = AvatarSource.gitHubSlug(remotes: remotes) else { return nil }
        var range: [String: (newest: String, oldest: String)] = [:]
        for commit in commits {
            range[commit.authorEmail, default: (commit.id, commit.id)].oldest = commit.id
        }
        var entries: [(key: String, hint: AvatarHint)] = []
        entries.reserveCapacity(range.count)
        for (email, shas) in range {
            let key = AvatarSource.normalize(email)
            // Oldest first: the newest commit is the one most likely not pushed yet.
            let hint = AvatarHint(slug: slug, shas: shas.oldest == shas.newest ? [shas.oldest] : [shas.oldest, shas.newest])
            entries.append((key: key, hint: hint))
        }
        return RegistrationBatch(slug: slug, entries: entries)
    }

    func applyRegistration(_ batch: RegistrationBatch?) {
        guard let batch else { return }
        for (key, hint) in batch.entries {
            if hints[key]?.slug != batch.slug { retryAfter[key] = nil }
            hints[key] = hint
        }
    }

    /// Tells the store which GitHub repository these authors can be looked up in. Call before showing the commits.
    func register(commits: [Commit], remotes: [GitRemote]) {
        applyRegistration(Self.prepareRegistration(commits: commits, remotes: remotes))
    }

    func settingsChanged() {
        retryAfter.removeAll()
        revision += 1
        NotificationCenter.default.post(name: .avatarsDidChange, object: nil)
    }

    private func enqueue(_ key: String) {
        guard !key.isEmpty, !Self.isTesting, !pending.contains(key) else { return }
        if let date = retryAfter[key], date > Date() { return }
        pending.insert(key)
        queue.append(key)
        startNext()
    }

    private func startNext() {
        while active < Self.maxConcurrent, let key = queue.popLast() {   // newest request first: it is on screen
            active += 1
            let hint = hints[key]
            Task {
                let result = await Task.detached(priority: .utility) {
                    switch await AvatarLoader.load(email: key, hint: hint) {
                    case .found(let data): return (Self.decode(data), false)
                    case .missing: return (nil, true)
                    case .failed: return (nil, false)
                    }
                }.value
                finish(key, image: result.0, definite: result.1, usedHint: hint)
            }
        }
    }

    private func finish(_ key: String, image: CGImage?, definite: Bool, usedHint: AvatarHint?) {
        active -= 1
        pending.remove(key)
        if let image {
            images[key] = image
            NotificationCenter.default.post(name: .avatarsDidChange, object: key)
        } else if hints[key]?.slug != usedHint?.slug {
            enqueue(key)   // A repository was registered while this load ran without it.
        } else {
            retryAfter[key] = definite ? .distantFuture : Date().addingTimeInterval(Self.retryDelay)
        }
        startNext()
    }

    private nonisolated static func decode(_ data: Data) -> CGImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: AvatarSource.pixelSize,
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }
}
