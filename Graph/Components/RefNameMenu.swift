import SwiftUI

/// Native menus for small sets. A very long menu would create a control for every ref.
struct RefNameMenu<Label: View>: View {

    let names: [String]
    let selected: String?
    let pick: (String) -> Void
    @ViewBuilder let label: () -> Label
    @State private var showing = false

    var body: some View {
        if names.count > RefNameList.menuLimit {
            Button { showing = true } label: { label() }
                .popover(isPresented: $showing) {
                    RefNameList(names: names, selected: selected) { name in
                        if let name { pick(name) }
                        showing = false
                    }
                }
        } else {
            Menu {
                ForEach(names, id: \.self) { name in
                    Button { pick(name) } label: {
                        Text(name)
                        if selected == name { Image(systemName: "checkmark") }
                    }
                }
            } label: { label() }
            .menuStyle(.button)
            .menuIndicator(.hidden)
        }
    }
}

struct RefNameList: View {
    static let menuLimit = 100
    let names: [String]
    let selected: String?
    var clearTitle: String? = nil
    let pick: (String?) -> Void

    @State private var filter = ""
    @State private var result: (request: Request, names: [String])?
    @FocusState private var focused: Bool

    private struct Request: Equatable, Sendable {
        let names: [String]
        let query: String

        func matches() async -> [String] {
            let filter = RefNameQuery(query)
            var matched: [String] = []
            for name in names {
                if Task.isCancelled { return [] }
                if filter.matches(name.lowercased()) { matched.append(name) }
            }
            return matched
        }
    }

    var body: some View {
        let request = Request(names: names, query: filter.trimmingCharacters(in: .whitespaces).lowercased())
        let visible = request.query.isEmpty ? names : (result?.request == request ? result?.names : nil)
        VStack(alignment: .leading, spacing: Spacing.s) {
            TextField("Filter refs…", text: $filter)
                .textFieldStyle(.roundedBorder)
                .focused($focused)
                .onKeyPress(.return) {
                    if let first = visible?.first { pick(first) }
                    return .handled
                }
            if let clearTitle { Button(clearTitle) { pick(nil) }.buttonStyle(.plain) }
            Divider()
            if let visible {
                if visible.isEmpty { Text("No matching refs").foregroundStyle(.secondary) }
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: Spacing.xxs) {
                        ForEach(visible, id: \.self) { name in
                            Button { pick(name) } label: {
                                HStack {
                                    Text(name).lineLimit(1).truncationMode(.middle)
                                    Spacer()
                                    if name == selected { Image(systemName: "checkmark") }
                                }
                                .padding(.vertical, Spacing.xs)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .help(name)
                        }
                    }
                }
            } else {
                ProgressView().controlSize(.small)
            }
        }
        .appFont(.control)
        .padding(Spacing.l)
        .frame(width: Sizing.refSearchSize.width, height: Sizing.refSearchSize.height, alignment: .topLeading)
        .onAppear { focused = true }
        .task(id: request) {
            guard !request.query.isEmpty else { result = nil; return }
            let names = await request.matches()
            if !Task.isCancelled { result = (request, names) }
        }
    }
}
