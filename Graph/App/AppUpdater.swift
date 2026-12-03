import Combine
import Foundation
import Observation
import Sparkle

/// Graph's updater, built on Sparkle. It starts only in a release build that carries a real feed URL and
/// public key; otherwise nothing touches the network and Settings says so.
@MainActor
@Observable
final class AppUpdater: NSObject {
    static let shared = AppUpdater()

    private(set) var canCheckForUpdates = false
    private(set) var automaticallyChecksForUpdates = false
    private(set) var lastUpdateCheckDate: Date?

    /// False in development builds and in builds made before the update feed was set up.
    let isAvailable: Bool

    @ObservationIgnored private var controller: SPUStandardUpdaterController?
    @ObservationIgnored private var subscriptions: Set<AnyCancellable> = []

    private override init() {
        #if DEBUG
        // A development build must never offer to replace itself with a release.
        isAvailable = false
        #else
        isAvailable = UpdateConfiguration(info: Bundle.main.infoDictionary ?? [:]) != nil
        #endif
        super.init()
    }

    /// Called once the app has launched. Sparkle asks the user before it starts checking on its own.
    func start() {
        guard isAvailable, controller == nil else { return }
        let controller = SPUStandardUpdaterController(startingUpdater: true, updaterDelegate: self,
                                                      userDriverDelegate: nil)
        self.controller = controller

        let updater = controller.updater
        updater.publisher(for: \.canCheckForUpdates)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] value in MainActor.assumeIsolated { self?.canCheckForUpdates = value } }
            .store(in: &subscriptions)
        updater.publisher(for: \.automaticallyChecksForUpdates)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] value in MainActor.assumeIsolated { self?.automaticallyChecksForUpdates = value } }
            .store(in: &subscriptions)
        updater.publisher(for: \.lastUpdateCheckDate)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] value in MainActor.assumeIsolated { self?.lastUpdateCheckDate = value } }
            .store(in: &subscriptions)
    }

    func checkForUpdates() {
        controller?.updater.checkForUpdates()
    }

    func setAutomaticallyChecksForUpdates(_ value: Bool) {
        controller?.updater.automaticallyChecksForUpdates = value
    }
}

extension AppUpdater: SPUUpdaterDelegate {
    func allowedChannels(for updater: SPUUpdater) -> Set<String> {
        UpdateChannel.current().allowedChannels
    }
}
