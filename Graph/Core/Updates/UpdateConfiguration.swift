import Foundation

/// Which releases Graph offers. Beta users receive stable releases too.
enum UpdateChannel: String, CaseIterable, Identifiable, Sendable {
    case stable, beta

    static let storageKey = "graph.updates.channel"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .stable: "Stable"
        case .beta: "Beta"
        }
    }

    /// The Sparkle channels this choice adds to the default one, which carries the stable releases.
    var allowedChannels: Set<String> {
        self == .beta ? ["beta"] : []
    }

    static func current(_ defaults: UserDefaults = .standard) -> UpdateChannel {
        defaults.string(forKey: storageKey).flatMap(UpdateChannel.init(rawValue:)) ?? .stable
    }
}

/// Where a build looks for updates. `nil` when the build cannot update itself: no public key yet, or the
/// feed is still the placeholder. Both come from build settings in `project.yml` (see docs/RELEASE_GUIDE.md).
struct UpdateConfiguration: Equatable, Sendable {
    let feedURL: URL

    init?(info: [String: Any]) {
        guard let key = info["SUPublicEDKey"] as? String, Data(base64Encoded: key)?.count == 32,
              let feed = info["SUFeedURL"] as? String, let url = URL(string: feed),
              url.scheme == "https", let host = url.host(), !host.hasSuffix(".example.com")
        else { return nil }
        feedURL = url
    }
}
