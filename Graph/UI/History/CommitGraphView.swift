import SwiftUI
// STUB — replaced by the history module.
struct CommitGraphView: View {
    @Bindable var store: RepositoryStore
    var body: some View { List(store.commits) { Text($0.subject) } }
}
