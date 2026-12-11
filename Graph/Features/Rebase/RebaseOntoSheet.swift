import SwiftUI

/// `git rebase --onto <newBase> <upstream>`: moves the commits after `upstream` on the current branch onto `newBase`.
/// Shows which commits will move before anything runs.
struct RebaseOntoSheet: View {
    @Bindable var store: RepositoryStore
    let request: RebaseOntoRequest
    @Environment(\.dismiss) private var dismiss

    @State private var newBase: String
    @State private var upstream: String
    @State private var preview = Preview.idle
    @State private var isSubmitting = false
    @State private var previewTask: Task<Void, Never>?

    private enum Preview: Equatable {
        case idle
        case loading
        /// `upstream` is the resolved old base; `commits` are the ones that move, oldest first.
        case ready(upstream: String, commits: [Commit], newBaseSHA: String)
        case invalid(String)
    }

    init(store: RepositoryStore, request: RebaseOntoRequest) {
        self.store = store
        self.request = request
        _newBase = State(initialValue: request.newBase)
        _upstream = State(initialValue: request.upstream)
    }

    private var trimmedNewBase: String { newBase.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var trimmedUpstream: String { upstream.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var branch: String { store.status.branch ?? "HEAD" }

    private var canConfirm: Bool {
        guard !isSubmitting, case .ready(_, let commits, _) = preview else { return false }
        return !commits.isEmpty
    }

    private var refNames: [String] {
        store.refs.filter { $0.kind == .localBranch || $0.kind == .remoteBranch || $0.kind == .tag }
            .filter { !$0.isCurrent && !$0.name.hasSuffix("/HEAD") }
            .map(\.name)
    }

    var body: some View {
        SheetScaffold(
            title: "Rebase onto…",
            subtitle: "git rebase --onto \(trimmedNewBase.isEmpty ? "<new base>" : trimmedNewBase) \(upstreamLabel)",
            canCancel: !isSubmitting,
            confirmTitle: "Rebase",
            canConfirm: canConfirm,
            isBusy: isSubmitting,
            onCancel: { dismiss() },
            onConfirm: submit
        ) {
            SheetField("New base", hint: "The branch, tag or commit the moved commits will sit on.") {
                HStack(spacing: Spacing.s) {
                    TextField("main, origin/main, v1.2, or a SHA", text: $newBase)
                        .textFieldStyle(.roundedBorder)
                        .appFont(.control, design: .monospaced)
                    refMenu { newBase = $0 }
                }
                .disabled(isSubmitting)
            }

            SheetField("Old base (upstream)",
                       hint: "Commits after this one on \(branch) are moved. Leave empty to use where \(branch) forked from the new base.") {
                HStack(spacing: Spacing.s) {
                    TextField("Merge base with the new base", text: $upstream)
                        .textFieldStyle(.roundedBorder)
                        .appFont(.control, design: .monospaced)
                    refMenu { upstream = $0 }
                }
                .disabled(isSubmitting)
            }

            previewSection
        } accessory: {
            if isSubmitting { SheetProgress(label: "Rebasing…") }
        }
        .task { schedulePreview(delay: false) }
        .onChange(of: newBase) { schedulePreview() }
        .onChange(of: upstream) { schedulePreview() }
        .onDisappear { previewTask?.cancel() }
    }

    private var upstreamLabel: String {
        if !trimmedUpstream.isEmpty { return trimmedUpstream }
        if case .ready(let resolved, _, _) = preview { return String(resolved.prefix(8)) }
        return "<old base>"
    }

    private func refMenu(_ pick: @escaping (String) -> Void) -> some View {
        Menu {
            ForEach(refNames, id: \.self) { name in
                Button(name) { pick(name) }
            }
        } label: {
            Image(systemName: "chevron.down")
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .disabled(refNames.isEmpty)
        .help("Pick a branch or tag")
    }

    @ViewBuilder
    private var previewSection: some View {
        switch preview {
        case .idle:
            EmptyView()
        case .loading:
            SheetProgress(label: "Checking…")
        case .invalid(let message):
            SheetNotice(kind: .warning, message: message)
        case .ready(_, let commits, let newBaseSHA):
            if commits.isEmpty {
                SheetNotice(kind: .info, message: "No commits to move: \(branch) has nothing after the old base.")
            } else {
                VStack(alignment: .leading, spacing: Spacing.s) {
                    Text(commits.count == 1
                         ? "1 commit will move onto \(newBaseSHA.prefix(8))"
                         : "\(commits.count) commits will move onto \(newBaseSHA.prefix(8))")
                        .appFont(.caption, .semibold)
                        .foregroundStyle(.secondary)
                    VStack(alignment: .leading, spacing: 3) {
                        ForEach(commits.suffix(8).reversed(), id: \.id) { commit in
                            HStack(spacing: Spacing.s) {
                                Text(commit.shortID)
                                    .appFont(.label, design: .monospaced)
                                    .foregroundStyle(.secondary)
                                Text(commit.subject)
                                    .appFont(.label)
                                    .lineLimit(1)
                                    .truncationMode(.tail)
                            }
                        }
                        if commits.count > 8 {
                            Text("and \(commits.count - 8) older…")
                                .appFont(.micro)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .padding(Spacing.m)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: Radius.control, style: .continuous))
                }
            }
        }
    }

    private func schedulePreview(delay: Bool = true) {
        previewTask?.cancel()
        let newBase = trimmedNewBase
        let upstream = trimmedUpstream
        guard !newBase.isEmpty else {
            preview = .idle
            return
        }
        preview = .loading
        let repo = store.repo
        previewTask = Task {
            if delay { try? await Task.sleep(for: .milliseconds(250)) }
            guard !Task.isCancelled else { return }
            let result = await Self.loadPreview(repo: repo, newBase: newBase, upstream: upstream)
            guard !Task.isCancelled else { return }
            preview = result
        }
    }

    private static func loadPreview(repo: GitRepository, newBase: String, upstream: String) async -> Preview {
        func resolve(_ rev: String) async -> String? {
            let out = try? await repo.raw(["rev-parse", "--verify", "-q", "\(rev)^{commit}"], allowedExitCodes: [0, 1, 128])
            let sha = out?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return sha.isEmpty ? nil : sha
        }
        guard let newBaseSHA = await resolve(newBase) else {
            return .invalid("“\(newBase)” isn’t a branch, tag or commit.")
        }
        let upstreamSHA: String
        if upstream.isEmpty {
            guard let base = try? await repo.mergeBase("HEAD", newBaseSHA) else {
                return .invalid("The current branch shares no history with “\(newBase)”. Enter an old base.")
            }
            upstreamSHA = base
        } else {
            guard let sha = await resolve(upstream) else {
                return .invalid("“\(upstream)” isn’t a branch, tag or commit.")
            }
            upstreamSHA = sha
        }
        guard (try? await repo.isAncestor(upstreamSHA, of: "HEAD")) == true else {
            return .invalid("The old base must be a commit in the current branch’s history.")
        }
        do {
            let commits = try await repo.rebaseableCommits(onto: upstreamSHA)
            return .ready(upstream: upstreamSHA, commits: commits, newBaseSHA: newBaseSHA)
        } catch {
            return .invalid(error.localizedDescription)
        }
    }

    private func submit() {
        guard case .ready(let upstreamSHA, _, _) = preview else { return }
        let newBase = trimmedNewBase
        isSubmitting = true
        Task {
            await store.rebase(onto: newBase, upstream: upstreamSHA)
            isSubmitting = false
            // Success, or a pause on conflicts: either way the banner / toast takes over from here.
            dismiss()
        }
    }
}
