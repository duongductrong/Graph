import SwiftUI

struct RepositoryToolbar: ToolbarContent {
    @Bindable var store: RepositoryStore
    @State private var showNewBranch = false
    @State private var newBranchName = ""

    var body: some ToolbarContent {
        ToolbarItem(placement: .navigation) {
            branchMenu
        }

        ToolbarItemGroup(placement: .primaryAction) {
            if let op = store.busyOperation {
                HStack(spacing: 6) {
                    ProgressView().controlSize(.small)
                    Text(op).font(.callout).foregroundStyle(.secondary)
                }
                .padding(.horizontal, 8)
            }

            Button {
                Task { await store.perform("Fetching…", success: "Fetched all remotes") { try await $0.fetch() } }
            } label: { Label("Fetch", systemImage: "arrow.triangle.2.circlepath") }
            .help("Fetch all remotes")

            Button {
                Task { await store.perform("Pulling…", success: "Pulled") { try await $0.pull() } }
            } label: { Label("Pull", systemImage: "arrow.down") }
            .help("Pull")
            .badgeIfAvailable(store.status.behind)

            Button {
                let branch = store.status.branch
                let needsUpstream = store.status.upstream == nil
                Task {
                    await store.perform("Pushing…", success: "Pushed") { repo in
                        try await repo.push(setUpstream: needsUpstream ? branch : nil)
                    }
                }
            } label: { Label("Push", systemImage: "arrow.up") }
            .help("Push")
            .badgeIfAvailable(store.status.ahead)
        }

        ToolbarItemGroup(placement: .primaryAction) {
            Menu {
                Button("Stash Changes") {
                    Task { await store.perform("Stashing…", success: "Changes stashed") { try await $0.stashPush() } }
                }
                .disabled(store.status.isClean)
                Button("Pop Latest Stash") {
                    Task { await store.perform("Popping stash…", success: "Stash applied") { try await $0.stashPop() } }
                }
                .disabled(store.stashes.isEmpty)
            } label: {
                Label("Stash", systemImage: "tray.and.arrow.down")
            }
            .help("Stash")

            Button { showNewBranch = true } label: { Label("New Branch", systemImage: "arrow.branch") }
                .help("Create a branch from HEAD")
                .popover(isPresented: $showNewBranch, arrowEdge: .bottom) { newBranchPopover }

            Button {
                Task { await store.reload() }
            } label: { Label("Refresh", systemImage: "arrow.clockwise") }
            .keyboardShortcut("r")
            .help("Reload repository")
        }
    }

    private var branchMenu: some View {
        Menu {
            Section("Local Branches") {
                ForEach(store.localBranches) { ref in
                    Button {
                        Task { await store.perform("Checking out \(ref.name)…", success: "Switched to \(ref.name)") { try await $0.checkout(ref.name) } }
                    } label: {
                        if ref.isCurrent { Label(ref.name, systemImage: "checkmark") } else { Text(ref.name) }
                    }
                }
            }
        } label: {
            Label(store.status.branch ?? "Detached HEAD", systemImage: "arrow.triangle.branch")
                .labelStyle(.titleAndIcon)
        }
        .help("Switch branch")
    }

    private var newBranchPopover: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("New Branch").font(.headline)
            TextField("branch-name", text: $newBranchName)
                .textFieldStyle(.roundedBorder)
                .frame(width: 240)
                .onSubmit(createBranch)
            HStack {
                Spacer()
                Button("Cancel") { showNewBranch = false }
                Button("Create", action: createBranch)
                    .keyboardShortcut(.defaultAction)
                    .disabled(newBranchName.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .padding(16)
    }

    private func createBranch() {
        let name = newBranchName.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: " ", with: "-")
        guard !name.isEmpty else { return }
        showNewBranch = false
        newBranchName = ""
        Task { await store.perform("Creating \(name)…", success: "Created and switched to \(name)") { try await $0.createBranch(name) } }
    }
}

private extension View {
    @ViewBuilder
    func badgeIfAvailable(_ count: Int) -> some View {
        if count > 0 { self.badge(count) } else { self }
    }
}
