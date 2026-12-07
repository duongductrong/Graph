import AppKit
import Foundation
import Observation
import UserNotifications

/// Delivers native macOS notifications for background auto-fetch updates and long-running remote operations.
/// Guards all `UNUserNotificationCenter` access so unit tests and non-bundled executions never crash.
@MainActor
@Observable
final class NotificationService: NSObject, UNUserNotificationCenterDelegate {
    static let shared = NotificationService()

    enum PermissionState: Equatable {
        case unavailable
        case notDetermined
        case denied
        case authorized
    }

    private(set) var permissionState: PermissionState = .notDetermined
    private var started = false

    private static var canUseUserNotifications: Bool {
        guard ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil else { return false }
        guard Bundle.main.bundleURL.pathExtension == "app",
              let id = Bundle.main.bundleIdentifier, !id.isEmpty else { return false }
        return true
    }

    func start() {
        guard !started else { return }
        started = true
        guard Self.canUseUserNotifications else {
            permissionState = .unavailable
            return
        }
        let center = UNUserNotificationCenter.current()
        center.delegate = self
        Task { await refreshAuthorizationStatus() }
    }

    func refreshAuthorizationStatus() async {
        guard Self.canUseUserNotifications else {
            if permissionState != .unavailable { permissionState = .unavailable }
            return
        }
        let settings = await UNUserNotificationCenter.current().notificationSettings()
        let next: PermissionState = switch settings.authorizationStatus {
        case .authorized, .provisional, .ephemeral:
            .authorized
        case .denied:
            .denied
        case .notDetermined:
            .notDetermined
        @unknown default:
            .notDetermined
        }
        if permissionState != next { permissionState = next }
    }

    @discardableResult
    func requestAuthorizationIfNeeded() async -> Bool {
        guard Self.canUseUserNotifications else { return false }
        await refreshAuthorizationStatus()
        switch permissionState {
        case .authorized:
            return true
        case .denied, .unavailable:
            return false
        case .notDetermined:
            let granted = (try? await UNUserNotificationCenter.current()
                .requestAuthorization(options: [.alert, .sound, .badge])) ?? false
            await refreshAuthorizationStatus()
            return granted
        }
    }

    func openSystemNotificationSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension") {
            NSWorkspace.shared.open(url)
        }
    }

    func notifyNewUpstreamCommits(_ update: AutoFetchUpdate) {
        guard NotificationSettings.notifiesNewCommits() else { return }
        Task {
            guard await requestAuthorizationIfNeeded() else { return }
            let content = UNMutableNotificationContent()
            content.title = update.title
            content.body = update.body
            content.sound = .default
            content.userInfo = ["repoPath": update.repoPath]
            let identifier = "graph.autofetch.\(update.repoPath.hashValue).\(update.upstreamSHA.prefix(12))"
            let request = UNNotificationRequest(identifier: identifier, content: content, trigger: nil)
            try? await UNUserNotificationCenter.current().add(request)
        }
    }

    func notifyLongOperation(repoName: String, repoPath: String, title: String, detail: String, succeeded: Bool) {
        guard NotificationSettings.notifiesLongOps() else { return }
        // Only interrupt with a system banner when Graph is not the active app.
        guard !NSApp.isActive else { return }
        Task {
            guard await requestAuthorizationIfNeeded() else { return }
            let content = UNMutableNotificationContent()
            content.title = "\(repoName) · \(title)"
            content.body = detail
            content.sound = succeeded ? .default : .defaultCritical
            content.userInfo = ["repoPath": repoPath]
            let request = UNNotificationRequest(identifier: "graph.op.\(UUID().uuidString)", content: content, trigger: nil)
            try? await UNUserNotificationCenter.current().add(request)
        }
    }

    // MARK: - UNUserNotificationCenterDelegate

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        let isActive = await MainActor.run { NSApp.isActive }
        return isActive ? [.banner, .list] : [.banner, .sound, .list]
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse
    ) async {
        let repoPath = response.notification.request.content.userInfo["repoPath"] as? String
        await MainActor.run {
            if let repoPath {
                WorkspaceStore.shared.openRepositoryReplacingNewTab(URL(fileURLWithPath: repoPath))
            }
            QuickCommitController.shared.activateWorkspaceWindow()
        }
    }
}
