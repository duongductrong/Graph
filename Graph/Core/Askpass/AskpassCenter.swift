import Foundation
import Observation

/// Questions waiting for the user. Views show the ones for their scope; identical questions are asked once.
@MainActor
@Observable
final class AskpassCenter {
    static let shared = AskpassCenter()

    struct Pending: Identifiable {
        let id = UUID()
        let session: AskpassSession
        let prompt: AskpassPrompt
        /// The same question was already answered in this operation, so that answer was wrong.
        let isRepeat: Bool
        let directory: String
    }

    private(set) var pending: [Pending] = []
    @ObservationIgnored private var waiting: [UUID: CheckedContinuation<String?, Never>] = [:]
    @ObservationIgnored private var sessions: [String: AskpassSession] = [:]
    @ObservationIgnored private var presenters: [AskpassScope: Int] = [:]
    /// Answers in place of the user (tests).
    @ObservationIgnored var responder: ((AskpassPrompt) -> AskpassAnswer?)?

    func begin(_ session: AskpassSession) { sessions[session.id] = session }

    func end(_ session: AskpassSession) {
        sessions[session.id] = nil
        for item in pending where item.session === session { finish(item.id, with: nil) }
    }

    func current(for scope: AskpassScope) -> Pending? { pending.first { $0.session.scope == scope } }

    func addPresenter(for scope: AskpassScope) { presenters[scope, default: 0] += 1 }

    func removePresenter(for scope: AskpassScope) {
        presenters[scope, default: 0] -= 1
        guard presenters[scope, default: 0] <= 0 else { return }
        presenters[scope] = nil
        for item in pending where item.session.scope == scope { cancel(item.id) }
    }

    // MARK: - Asking

    /// The answer to print for git or ssh; nil to give none.
    func answer(operation: String, prompt: AskpassPrompt, directory: String) async -> String? {
        guard let session = sessions[operation], !session.cancelledByUser else { return nil }
        if case .password(let url, _) = prompt.kind,
           let held = session.takeHeldPassword(for: AskpassPrompt.target(of: url)) { return held }
        let item = Pending(session: session, prompt: prompt, isRepeat: session.noteAsked(prompt.text), directory: directory)
        if let responder {
            guard let answer = responder(prompt) else { session.cancelByUser(); return nil }
            return reply(to: item, with: answer)
        }
        // Nowhere to show it (the window is closed): fail rather than wait unseen.
        guard presenters[session.scope] != nil else { return nil }
        session.promptOpened()
        defer { session.promptClosed() }
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                if Task.isCancelled { continuation.resume(returning: nil); return }
                waiting[item.id] = continuation
                pending.append(item)
            }
        } onCancel: {
            // git or ssh went away (the operation was stopped): withdraw the question.
            Task { @MainActor in self.finish(item.id, with: nil) }
        }
    }

    /// The user's answer. Others waiting on the same question get it too.
    func submit(_ answer: AskpassAnswer, for id: UUID) {
        for item in sameQuestion(as: id) { finish(item.id, with: reply(to: item, with: answer)) }
    }

    /// The user dismissed the question: its operation, and any waiting on the same question, ask nothing more.
    func cancel(_ id: UUID) {
        let cancelled = sameQuestion(as: id).map(\.session)
        for item in pending where cancelled.contains(where: { $0 === item.session }) {
            item.session.cancelByUser()
            finish(item.id, with: nil)
        }
    }

    private func sameQuestion(as id: UUID) -> [Pending] {
        guard let item = pending.first(where: { $0.id == id }) else { return [] }
        return pending.filter { $0.prompt == item.prompt }
    }

    private func reply(to item: Pending, with answer: AskpassAnswer) -> String {
        switch (item.prompt.kind, answer) {
        case (.username(let url), .credentials(let username, let password)):
            item.session.hold(password: password, for: AskpassPrompt.target(of: url))
            item.session.remember(.init(url: url, username: username, password: password, directory: item.directory))
            return username
        case (.password(let url, let username), .credentials(let typed, let password)):
            item.session.remember(.init(url: url, username: username ?? typed, password: password, directory: item.directory))
            return password
        case (_, .credentials(_, let password)):
            return password
        case (_, .text(let text)):
            return text
        }
    }

    private func finish(_ id: UUID, with answer: String?) {
        pending.removeAll { $0.id == id }
        waiting.removeValue(forKey: id)?.resume(returning: answer)
    }
}
