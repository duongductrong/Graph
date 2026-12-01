import SwiftUI
// STUB — replaced by the sidebar/changes module.
struct ChangesView: View {
    @Bindable var store: RepositoryStore
    var body: some View { Text("Changes") }
}
struct StashDetailView: View {
    @Bindable var store: RepositoryStore
    let stash: Stash
    var body: some View { Text(stash.message) }
}
