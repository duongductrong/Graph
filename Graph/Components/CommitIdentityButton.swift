import SwiftUI

extension Notification.Name {
    static let commitIdentityChanged = Self("Graph.commitIdentityChanged")
}

/// Shows the identity resolved by the same Git environment as the composer.
struct CommitIdentityButton: View {
    let repository: URL
    let branch: String?
    let authorRef: String?
    let onEdit: () -> Void

    @Environment(\.controlActiveState) private var activeState
    @State private var revision = 0
    @State private var loaded: Request?
    @State private var identity: CommitIdentity?
    @State private var error: String?

    private struct Request: Equatable {
        let repository: URL
        let branch: String?
        let authorRef: String?
        let revision: Int
    }

    var body: some View {
        let request = Request(repository: repository, branch: branch, authorRef: authorRef, revision: revision)
        let current = loaded == request ? identity : nil
        let failed = loaded == request && error != nil
        Button(action: onEdit) {
            HStack(spacing: Spacing.xs) {
                Image(systemName: failed ? "exclamationmark.circle" : "person.crop.circle")
                VStack(alignment: .leading, spacing: 0) {
                    if let current, current.author != current.committer {
                        Text("Author · \(current.author)")
                        Text("Committer · \(current.committer)")
                    } else {
                        Text(current?.author ?? (failed ? "Configure Commit Identity…" : "Reading identity…"))
                    }
                }
                .lineLimit(1)
                .truncationMode(.middle)
            }
            .appFont(.caption)
        }
        .buttonStyle(.borderless)
        .pointingHandCursor()
        .accessibilityIdentifier("commitIdentity")
        .help(current.map { "Author: \($0.author)\nCommitter: \($0.committer)\nEdit repository identity" }
              ?? (failed ? error ?? "" : "Edit repository identity"))
        .task(id: request) {
            do {
                let next = try await CommitIdentitySettings(repository: repository).resolved(authorFrom: authorRef)
                guard !Task.isCancelled else { return }
                identity = next
                error = nil
            } catch {
                guard !Task.isCancelled else { return }
                identity = nil
                self.error = error.localizedDescription
            }
            loaded = request
        }
        .onChange(of: activeState) { _, state in
            if state == .key { revision += 1 }
        }
        .onReceive(NotificationCenter.default.publisher(for: .commitIdentityChanged)) { _ in revision += 1 }
    }
}
