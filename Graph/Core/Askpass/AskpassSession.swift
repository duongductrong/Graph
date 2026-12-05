import Foundation

/// Where a session's questions are shown.
enum AskpassScope: Hashable, Sendable {
    /// The workspace window: fetch, pull, push and other repository operations.
    case window
    /// The floating Quick Commit panel: push operations run without opening the workspace window.
    case quickCommit
    /// A sheet that is itself running git, and so has to show the question on top of itself.
    case sheet(UUID)
}

/// One user-started operation that may ask questions. Git commands run while it is current get the bridge.
final class AskpassSession: @unchecked Sendable {
    @TaskLocal static var current: AskpassSession?

    let id = UUID().uuidString
    let scope: AskpassScope
    /// Shown with each question, so the user knows what is asking.
    let label: String

    private let lock = NSLock()
    private var _cancelledByUser = false
    private var _openPrompts = 0
    private var _asked: Set<String> = []
    private var _heldPassword: (target: String, password: String)?
    private var _typed: TypedCredential?

    struct TypedCredential: Sendable {
        let url: String
        let username: String
        let password: String
        let directory: String
    }

    init(scope: AskpassScope, label: String) {
        self.scope = scope
        self.label = label
    }

    private func locked<T>(_ body: () -> T) -> T {
        lock.lock(); defer { lock.unlock() }
        return body()
    }

    var cancelledByUser: Bool { locked { _cancelledByUser } }
    func cancelByUser() { locked { _cancelledByUser = true } }

    /// True while a question waits for the user: timeouts must not run out meanwhile.
    var isPrompting: Bool { locked { _openPrompts > 0 } }
    func promptOpened() { locked { _openPrompts += 1 } }
    func promptClosed() { locked { _openPrompts -= 1 } }

    /// Records a question and says whether this session had already asked it (a wrong answer).
    func noteAsked(_ text: String) -> Bool { locked { !_asked.insert(text).inserted } }

    /// The password typed together with a user name, kept only until git asks for it.
    func hold(password: String, for target: String) { locked { _heldPassword = (target, password) } }
    func takeHeldPassword(for target: String) -> String? {
        locked {
            guard let held = _heldPassword, held.target == target else { return nil }
            _heldPassword = nil
            return held.password
        }
    }

    /// What the user typed to sign in, kept until the session ends to learn whether a helper saved it.
    var typed: TypedCredential? { locked { _typed } }
    func remember(_ credential: TypedCredential) { locked { _typed = credential } }
    func wipe() { locked { _heldPassword = nil; _typed = nil } }

    // MARK: - Running

    /// Runs an operation the user started, so git and ssh may ask them questions. If the user dismisses a
    /// question, a resulting failure is reported as `CancellationError`. `onUnsaved` is called with the host
    /// when a sign-in worked but no credential helper kept it.
    static func interactive<T>(scope: AskpassScope, label: String,
                               onUnsaved: (@MainActor (String) -> Void)? = nil,
                               readbackEnvironment: [String: String] = [:],
                               _ operation: () async throws -> T) async throws -> T {
        let session = AskpassSession(scope: scope, label: label)
        await AskpassCenter.shared.begin(session)
        let result: Result<T, Error>
        do {
            result = .success(try await $current.withValue(session) { try await operation() })
        } catch {
            result = .failure(session.cancelledByUser ? CancellationError() : error)
        }
        await AskpassCenter.shared.end(session)
        // Read back outside the session: this must not be able to ask anything.
        let typed = session.typed
        session.wipe()
        if case .success = result, let typed, let onUnsaved, await isUnsaved(typed, environment: readbackEnvironment) {
            await onUnsaved(URLComponents(string: typed.url)?.host ?? typed.url)
        }
        return try result.get()
    }

    private static func isUnsaved(_ typed: TypedCredential, environment: [String: String]) async -> Bool {
        guard let credential = EmbeddedCredential(url: typed.url, username: typed.username, secret: typed.password) else { return false }
        let kept = try? await credential.isStored(in: URL(fileURLWithPath: typed.directory), environment: environment)
        return kept == false
    }
}
