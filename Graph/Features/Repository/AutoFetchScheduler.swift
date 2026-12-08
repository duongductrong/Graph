import Foundation
import Observation

/// Periodically runs silent background `git fetch` across open repository tabs and notifies when upstream advances.
@MainActor
@Observable
final class AutoFetchScheduler {
    static let shared = AutoFetchScheduler()

    private(set) var isFetching = false
    private(set) var lastRunAt: Date?

    @ObservationIgnored private weak var workspace: WorkspaceStore?
    @ObservationIgnored private var loopTask: Task<Void, Never>?
    @ObservationIgnored private var defaultsObserver: NSObjectProtocol?
    @ObservationIgnored private var tracker = AutoFetchTracker()
    @ObservationIgnored private var scheduledInterval: AutoFetchInterval?

    func start(workspace: WorkspaceStore) {
        self.workspace = workspace
        // Never run background network fetches during automated test runs.
        guard ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil else { return }

        if defaultsObserver == nil {
            defaultsObserver = NotificationCenter.default.addObserver(
                forName: UserDefaults.didChangeNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated { self?.syncScheduleIfNeeded() }
            }
        }
        reschedule()
    }

    func stop() {
        loopTask?.cancel()
        loopTask = nil
        scheduledInterval = nil
    }

    func reschedule() {
        guard ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil else { return }
        loopTask?.cancel()
        loopTask = nil
        let interval = AutoFetchSettings.interval()
        scheduledInterval = interval
        guard let seconds = interval.seconds else { return }

        loopTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(seconds))
                guard !Task.isCancelled, let self else { break }
                await self.fetchOpenRepositories()
            }
        }
    }

    /// Runs a quiet background fetch sequentially across all loaded open tabs that have at least one remote.
    func fetchOpenRepositories() async {
        guard !isFetching, let workspace else { return }
        isFetching = true
        defer {
            isFetching = false
            lastRunAt = Date()
        }

        let stores = workspace.tabs.compactMap(\.store)
        for store in stores {
            guard !Task.isCancelled else { break }
            guard store.hasLoadedOnce, !store.isBusy, !store.isLoading, !store.remotes.isEmpty else { continue }
            let isActive = (workspace.activeStore === store)
            if let snapshot = await store.backgroundFetch(isActiveTab: isActive) {
                let canonical = GitRepository.canonicalPath(store.repo.url.path)
                if let update = tracker.evaluate(
                    repoPath: canonical,
                    repoName: store.name,
                    beforeStatus: snapshot.beforeStatus,
                    afterStatus: snapshot.afterStatus,
                    beforeRefs: snapshot.beforeRefs,
                    afterRefs: snapshot.afterRefs
                ) {
                    NotificationService.shared.notifyNewUpstreamCommits(update)
                }
            }
        }
    }

    private func syncScheduleIfNeeded() {
        let current = AutoFetchSettings.interval()
        if current != scheduledInterval {
            reschedule()
        }
    }
}
