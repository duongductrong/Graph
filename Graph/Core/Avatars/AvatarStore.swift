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
    @ObservationIgnored private var imageLRU: [String] = []
    @ObservationIgnored private var hints: [String: AvatarHint] = [:]
    @ObservationIgnored private var hintLRU: [String] = []
    @ObservationIgnored private var queue: [String] = []
    @ObservationIgnored private var pending: Set<String> = []
    @ObservationIgnored private var retryAfter: [String: Date] = [:]
    @ObservationIgnored private var active = 0

    @ObservationIgnored private let maxCachedImages: Int
    @ObservationIgnored private let maxCachedHints: Int
    @ObservationIgnored private let isEnabledProvider: () -> Bool
    @ObservationIgnored private let allowLoadsInTests: Bool
    @ObservationIgnored private let loader: @Sendable (String, AvatarHint?) async -> AvatarLookup

    private static let maxConcurrent = 4
    private static let retryDelay: TimeInterval = 5 * 60
    /// Unit tests host the app: they must never reach the network unless injecting a mock loader.
    private static let isTesting = ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil

    init(
        maxCachedImages: Int = 512,
        maxCachedHints: Int = 2_048,
        isEnabled: @escaping () -> Bool = { AvatarSettings.isEnabled },
        allowLoadsInTests: Bool = false,
        loader: @escaping @Sendable (String, AvatarHint?) async -> AvatarLookup = { email, hint in
            await AvatarLoader.load(email: email, hint: hint)
        }
    ) {
        self.maxCachedImages = max(1, maxCachedImages)
        self.maxCachedHints = max(1, maxCachedHints)
        self.isEnabledProvider = isEnabled
        self.allowLoadsInTests = allowLoadsInTests
        self.loader = loader
    }

    var cachedImageCount: Int { images.count }
    var cachedHintCount: Int { hints.count }

    func hint(for email: String) -> AvatarHint? {
        hints[AvatarSource.normalize(email)]
    }

    func image(for email: String) -> CGImage? {
        _ = revision
        guard isEnabledProvider() else { return nil }
        let key = AvatarSource.normalize(email)
        if let image = images[key] {
            touchLRU(&imageLRU, key: key)
            return image
        }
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
        var orderedKeys: [String] = []
        for commit in commits {
            let key = AvatarSource.normalize(commit.authorEmail)
            guard !key.isEmpty else { continue }
            if range[key] == nil {
                orderedKeys.append(key)
                range[key] = (commit.id, commit.id)
            } else {
                range[key]?.oldest = commit.id
            }
        }
        var entries: [(key: String, hint: AvatarHint)] = []
        entries.reserveCapacity(orderedKeys.count)
        for key in orderedKeys {
            guard let shas = range[key] else { continue }
            // Oldest first: the newest commit is the one most likely not pushed yet.
            let hint = AvatarHint(slug: slug, shas: shas.oldest == shas.newest ? [shas.oldest] : [shas.oldest, shas.newest])
            entries.append((key: key, hint: hint))
        }
        return RegistrationBatch(slug: slug, entries: entries)
    }

    func applyRegistration(_ batch: RegistrationBatch?) {
        guard let batch else { return }
        // History is newest-first. Insert the capped batch oldest-first so recent authors stay in the cache.
        for (key, hint) in batch.entries.prefix(maxCachedHints).reversed() {
            if hints[key]?.slug != batch.slug { retryAfter[key] = nil }
            hints[key] = hint
            touchLRU(&hintLRU, key: key)
            while hintLRU.count > maxCachedHints {
                let evicted = hintLRU.removeFirst()
                hints.removeValue(forKey: evicted)
                retryAfter.removeValue(forKey: evicted)
            }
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
        guard !key.isEmpty, (!Self.isTesting || allowLoadsInTests), !pending.contains(key) else { return }
        if let date = retryAfter[key], date > Date() { return }
        pending.insert(key)
        queue.append(key)
        startNext()
    }

    private func startNext() {
        while active < Self.maxConcurrent, let key = queue.popLast() {   // newest request first: it is on screen
            active += 1
            let hint = hints[key]
            if hint != nil { touchLRU(&hintLRU, key: key) }
            let loader = self.loader
            Task {
                let result = await Task.detached(priority: .utility) {
                    switch await loader(key, hint) {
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
            touchLRU(&imageLRU, key: key)
            while imageLRU.count > maxCachedImages {
                let evicted = imageLRU.removeFirst()
                images.removeValue(forKey: evicted)
            }
            revision += 1
            NotificationCenter.default.post(name: .avatarsDidChange, object: key)
        } else if hints[key]?.slug != usedHint?.slug {
            enqueue(key)   // A repository was registered while this load ran without it.
        } else {
            retryAfter[key] = definite ? .distantFuture : Date().addingTimeInterval(Self.retryDelay)
        }
        startNext()
    }

    private func touchLRU(_ order: inout [String], key: String) {
        if let idx = order.firstIndex(of: key) {
            order.remove(at: idx)
        }
        order.append(key)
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
