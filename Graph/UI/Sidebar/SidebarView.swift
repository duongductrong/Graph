import SwiftUI
import AppKit

/// Native source-list sidebar: workspace, branches, remotes, tags and stashes.
struct SidebarView: View {
    @Bindable var store: RepositoryStore

    @State private var filter = ""
    @State private var expandedRemotes: Set<String> = []
    @State private var branchesExpanded = true
    @State private var remotesExpanded = true
    @State private var tagsExpanded = false
    @State private var stashesExpanded = true

    @State private var branchToDelete: GitRef?
    @State private var stashAction: StashAction?
    @State private var createFrom: GitRef?
    @State private var newBranchName = ""
    @State private var renaming: GitRef?
    @State private var renameInput = ""
    @State private var remoteBranchToDelete: GitRef?
    @State private var tagToDelete: GitRef?
    @FocusState private var filterFocused: Bool

    struct StashAction: Identifiable {
        enum Kind { case drop }
        let id = UUID()
        let kind: Kind
        let stash: Stash
    }

    private var query: String { filter.trimmingCharacters(in: .whitespaces).lowercased() }
    private func matches(_ name: String) -> Bool { query.isEmpty || name.lowercased().contains(query) }

    private var locals: [GitRef] {
        store.localBranches.filter { matches($0.name) }
            .sorted { ($0.isCurrent ? 0 : 1, $0.name.lowercased()) < ($1.isCurrent ? 0 : 1, $1.name.lowercased()) }
    }
    private var remoteGroups: [(name: String, refs: [GitRef])] {
        let grouped = Dictionary(grouping: store.remoteBranches.filter { matches($0.name) && !$0.name.hasSuffix("/HEAD") }) { $0.remoteName ?? "origin" }
        return grouped.keys.sorted().map { ($0, grouped[$0]!.sorted { $0.name < $1.name }) }
    }
    private var tags: [GitRef] { store.tags.filter { matches($0.name) }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedDescending } }

    var body: some View {
        List(selection: $store.sidebarSelection) {
            Section("Workspace") {
                Label("Changes", systemImage: "square.and.pencil")
                    .badge(store.status.staged.count + store.status.unstaged.count)
                    .tag(SidebarItem.changes)
                Label("History", systemImage: "clock.arrow.circlepath")
                    .tag(SidebarItem.history)
                if !store.status.conflicted.isEmpty {
                    Label { Text("Conflicts") } icon: {
                        Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(GraphPalette.conflict)
                    }
                    .badge(store.status.conflicted.count)
                    .tag(SidebarItem.conflicts)
                }
            }

            Section("Branches", isExpanded: $branchesExpanded) {
                ForEach(locals) { ref in
                    BranchRow(ref: ref)
                        .contentShape(Rectangle())
                        .onTapGesture(count: 2) { if !ref.isCurrent { Task { await store.checkout(.local(ref.name)) } } }
                        .tag(SidebarItem.branch(ref))
                        .contextMenu { branchMenu(ref) }
                }
                if locals.isEmpty { emptyHint("No branches") }
            }

            Section("Remotes", isExpanded: $remotesExpanded) {
                ForEach(remoteGroups, id: \.name) { group in
                    DisclosureGroup(isExpanded: remoteBinding(group.name)) {
                        ForEach(group.refs) { ref in
                            Label(String(ref.name.dropFirst(group.name.count + 1)), systemImage: "arrow.triangle.branch")
                                .lineLimit(1)
                                .contentShape(Rectangle())
                                .onTapGesture(count: 2) { Task { await store.checkoutRemoteBranch(ref) } }
                                .tag(SidebarItem.branch(ref))
                                .contextMenu { remoteMenu(ref) }
                        }
                    } label: {
                        Label(group.name, systemImage: "cloud")
                    }
                }
                if remoteGroups.isEmpty { emptyHint("No remotes") }
            }

            Section("Tags", isExpanded: $tagsExpanded) {
                ForEach(tags) { ref in
                    Label(ref.name, systemImage: "tag").lineLimit(1)
                        .tag(SidebarItem.tag(ref))
                        .contextMenu { tagMenu(ref) }
                }
                if tags.isEmpty { emptyHint("No tags") }
            }

            Section("Stashes", isExpanded: $stashesExpanded) {
                ForEach(store.stashes) { stash in
                    Label {
                        Text(stash.message).lineLimit(1)
                    } icon: { Image(systemName: "tray") }
                    .tag(SidebarItem.stash(stash))
                    .contextMenu {
                        Button("Apply") { run("Applying stash…", success: "Stash applied") { try await $0.stashApply(stash.ref) } }
                        Button("Pop") { run("Popping stash…", success: "Stash popped") { try await $0.stashPop(stash.ref) } }
                        Divider()
                        Button("Drop…", role: .destructive) { stashAction = StashAction(kind: .drop, stash: stash) }
                    }
                }
                if store.stashes.isEmpty { emptyHint("No stashes") }
            }
        }
        .listStyle(.sidebar)
        .safeAreaInset(edge: .bottom, spacing: 0) { filterField }
        .onChange(of: store.focusSidebarFilterToken) { _, _ in filterFocused = true }
        .confirmationDialog("Delete branch “\(branchToDelete?.name ?? "")”?",
                            isPresented: Binding(get: { branchToDelete != nil }, set: { if !$0 { branchToDelete = nil } }),
                            titleVisibility: .visible) {
            Button("Delete", role: .destructive) {
                if let b = branchToDelete {
                    let name = b.name
                    run("Deleting branch…", success: "Deleted \(name)") { try await $0.deleteBranch(name, force: false) }
                }
                branchToDelete = nil
            }
            Button("Force Delete", role: .destructive) {
                if let b = branchToDelete {
                    let name = b.name
                    run("Deleting branch…", success: "Deleted \(name)") { try await $0.deleteBranch(name, force: true) }
                }
                branchToDelete = nil
            }
            Button("Cancel", role: .cancel) { branchToDelete = nil }
        } message: {
            Text("Force delete removes the branch even if it has unmerged commits.")
        }
        .confirmationDialog("Drop \(stashAction?.stash.ref ?? "stash")?",
                            isPresented: Binding(get: { stashAction != nil }, set: { if !$0 { stashAction = nil } }),
                            titleVisibility: .visible) {
            Button("Drop Stash", role: .destructive) {
                if let s = stashAction?.stash {
                    run("Dropping stash…", success: "Stash dropped") { try await $0.stashDrop(s.ref) }
                }
                stashAction = nil
            }
            Button("Cancel", role: .cancel) { stashAction = nil }
        } message: {
            Text("This cannot be undone.")
        }
        .confirmationDialog("Delete “\(remoteBranchToDelete?.name ?? "")” from the remote?",
                            isPresented: Binding(get: { remoteBranchToDelete != nil }, set: { if !$0 { remoteBranchToDelete = nil } }),
                            titleVisibility: .visible) {
            Button("Delete Remote Branch", role: .destructive) {
                if let b = remoteBranchToDelete {
                    let name = b.name
                    run("Deleting remote branch…", success: "Deleted \(name)") { try await $0.deleteRemoteBranch(name) }
                }
                remoteBranchToDelete = nil
            }
            Button("Cancel", role: .cancel) { remoteBranchToDelete = nil }
        } message: {
            Text("The branch is removed from the server for everyone. Local branches are not affected.")
        }
        .confirmationDialog("Delete tag “\(tagToDelete?.name ?? "")”?",
                            isPresented: Binding(get: { tagToDelete != nil }, set: { if !$0 { tagToDelete = nil } }),
                            titleVisibility: .visible) {
            Button("Delete Local Tag", role: .destructive) {
                if let t = tagToDelete {
                    let name = t.name
                    run("Deleting tag…", success: "Deleted tag \(name)") { try await $0.deleteTag(name, alsoRemote: false) }
                }
                tagToDelete = nil
            }
            Button("Delete Local & Remote", role: .destructive) {
                if let t = tagToDelete {
                    let name = t.name
                    run("Deleting tag…", success: "Deleted tag \(name) locally and on the remote") { try await $0.deleteTag(name, alsoRemote: true) }
                }
                tagToDelete = nil
            }
            Button("Cancel", role: .cancel) { tagToDelete = nil }
        } message: {
            Text("Deleting from the remote affects everyone who fetches it.")
        }
        .alert("Rename Branch", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
            TextField("New name", text: $renameInput)
            Button("Rename") {
                let old = renaming?.name
                let new = renameInput.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: " ", with: "-")
                if let old, !new.isEmpty, new != old {
                    run("Renaming branch…", success: "Renamed \(old) to \(new)") { try await $0.renameBranch(old, to: new) }
                }
                renaming = nil
            }
            Button("Cancel", role: .cancel) { renaming = nil }
        } message: {
            Text("Renames the local branch “\(renaming?.name ?? "")”. Its remote branch is not renamed.")
        }
        .alert("Create Branch", isPresented: Binding(get: { createFrom != nil }, set: { if !$0 { createFrom = nil } })) {
            TextField("Branch name", text: $newBranchName)
            Button("Create & Checkout") {
                let name = newBranchName.trimmingCharacters(in: .whitespaces)
                let from = createFrom?.name
                if !name.isEmpty {
                    run("Creating branch…", success: "Created \(name)") { try await $0.createBranch(name, from: from, checkout: true) }
                }
                createFrom = nil
            }
            Button("Cancel", role: .cancel) { createFrom = nil }
        } message: {
            Text("New branch starting at \(createFrom?.name ?? "").")
        }
    }

    // MARK: - Pieces

    private var filterField: some View {
        HStack(spacing: 6) {
            Image(systemName: "line.3.horizontal.decrease").foregroundStyle(.secondary).font(.system(size: 11))
            TextField("Filter branches & tags", text: $filter)
                .textFieldStyle(.plain)
                .font(.callout)
                .focused($filterFocused)
                .onKeyPress(.escape) {
                    if !filter.isEmpty { filter = "" }
                    else { filterFocused = false }
                    return .handled
                }
            if !filter.isEmpty {
                Button { filter = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary) }
                    .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 10).padding(.vertical, 6)
        .glassCapsule()
        .padding(.horizontal, 10).padding(.vertical, 8)
        .help("Filter branches & tags (⌥⌘F)")
    }

    private func emptyHint(_ text: String) -> some View {
        Text(text).font(.caption).foregroundStyle(.tertiary).selectionDisabled()
    }

    private func remoteBinding(_ name: String) -> Binding<Bool> {
        Binding(get: { expandedRemotes.contains(name) || !query.isEmpty },
                set: { if $0 { expandedRemotes.insert(name) } else { expandedRemotes.remove(name) } })
    }

    @ViewBuilder
    private func branchMenu(_ ref: GitRef) -> some View {
        let name = ref.name
        Button("Checkout") { Task { await store.checkout(.local(name)) } }
            .disabled(ref.isCurrent)
        Button("Merge into Current") { run("Merging…", success: "Merged \(name)") { try await $0.merge(name) } }
            .disabled(ref.isCurrent)
        Button("Rebase Current onto This") { run("Rebasing…", success: "Rebased onto \(name)") { try await $0.rebase(onto: name) } }
            .disabled(ref.isCurrent)
        Divider()
        Button("Create Branch from…") { newBranchName = ""; createFrom = ref }
        Button("Rename…") { renameInput = name; renaming = ref }
        Divider()
        Button("Push (Set Upstream)") { run("Pushing…", success: "Pushed \(name)") { try await $0.push(setUpstream: name) } }
        Divider()
        Button("Copy Name") { copy(name) }
        Button("Delete…", role: .destructive) { branchToDelete = ref }
            .disabled(ref.isCurrent)
    }

    @ViewBuilder
    private func remoteMenu(_ ref: GitRef) -> some View {
        let name = ref.name
        Button("Checkout as Local Tracking Branch") { Task { await store.checkoutRemoteBranch(ref) } }
        Button("Merge into Current") { run("Merging…", success: "Merged \(name)") { try await $0.merge(name) } }
        Button("Rebase Current onto This") { run("Rebasing…", success: "Rebased onto \(name)") { try await $0.rebase(onto: name) } }
        Button("Create Branch from…") { newBranchName = ""; createFrom = ref }
        Divider()
        Button("Copy Name") { copy(name) }
        Divider()
        Button("Delete Remote Branch…", role: .destructive) { remoteBranchToDelete = ref }
    }

    @ViewBuilder
    private func tagMenu(_ ref: GitRef) -> some View {
        let name = ref.name
        Button("Push Tag") { run("Pushing tag…", success: "Pushed tag \(name)") { try await $0.pushTag(name) } }
        Button("Create Branch from…") { newBranchName = ""; createFrom = ref }
        Divider()
        Button("Copy Name") { copy(name) }
        Divider()
        Button("Delete Tag…", role: .destructive) { tagToDelete = ref }
    }

    private func run(_ label: String, success: String, _ op: @escaping @Sendable (GitRepository) async throws -> Void) {
        Task { await store.perform(label, success: success, op) }
    }

    private func copy(_ s: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(s, forType: .string)
    }
}

private struct BranchRow: View {
    let ref: GitRef
    var body: some View {
        Label {
            HStack(spacing: 6) {
                Text(ref.name).lineLimit(1).fontWeight(ref.isCurrent ? .semibold : .regular)
                Spacer(minLength: 4)
                if ref.ahead > 0 { counter("arrow.up", ref.ahead) }
                if ref.behind > 0 { counter("arrow.down", ref.behind) }
                if ref.isCurrent {
                    Image(systemName: "checkmark").font(.system(size: 10, weight: .bold)).foregroundStyle(GraphPalette.accent)
                }
            }
        } icon: {
            Image(systemName: "arrow.triangle.branch")
        }
    }
    private func counter(_ symbol: String, _ n: Int) -> some View {
        HStack(spacing: 1) {
            Image(systemName: symbol).font(.system(size: 8, weight: .bold))
            Text("\(n)").font(.system(size: 10, weight: .medium)).monospacedDigit()
        }
        .foregroundStyle(.secondary)
    }
}
