import SwiftUI
// STUB — replaced by the sidebar/changes module.
struct SidebarView: View {
    @Bindable var store: RepositoryStore
    var body: some View {
        List(selection: $store.sidebarSelection) {
            Label("Changes", systemImage: "pencil").tag(SidebarItem.changes)
            Label("History", systemImage: "clock").tag(SidebarItem.history)
        }
    }
}
