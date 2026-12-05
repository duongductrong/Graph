import SwiftUI

/// Popover for configuring server-side `git log` search filters (mode, author, path, date range, case sensitivity).
struct HistorySearchFilterPopover: View {
    @Bindable var store: RepositoryStore
    var onDismiss: () -> Void

    private var sinceEnabled: Binding<Bool> {
        Binding(
            get: { store.historySearch.sinceDate != nil },
            set: { enabled in
                if enabled {
                    let defaultStart = Calendar.current.date(byAdding: .month, value: -1, to: Date()) ?? Date()
                    store.historySearch.sinceDate = Calendar.current.startOfDay(for: defaultStart)
                } else {
                    store.historySearch.sinceDate = nil
                }
                store.scheduleHistorySearch(immediate: true)
            }
        )
    }

    private var sinceDateBinding: Binding<Date> {
        Binding(
            get: { store.historySearch.sinceDate ?? Date() },
            set: { date in
                store.historySearch.sinceDate = Calendar.current.startOfDay(for: date)
                store.scheduleHistorySearch(immediate: true)
            }
        )
    }

    private var untilEnabled: Binding<Bool> {
        Binding(
            get: { store.historySearch.untilDate != nil },
            set: { enabled in
                if enabled {
                    store.historySearch.untilDate = endOfDay(Date())
                } else {
                    store.historySearch.untilDate = nil
                }
                store.scheduleHistorySearch(immediate: true)
            }
        )
    }

    private var untilDateBinding: Binding<Date> {
        Binding(
            get: { store.historySearch.untilDate ?? Date() },
            set: { date in
                store.historySearch.untilDate = endOfDay(date)
                store.scheduleHistorySearch(immediate: true)
            }
        )
    }

    private var authorBinding: Binding<String> {
        Binding(
            get: { store.historySearch.authorFilter },
            set: { value in
                store.historySearch.authorFilter = value
                store.scheduleHistorySearch()
            }
        )
    }

    private var pathBinding: Binding<String> {
        Binding(
            get: { store.historySearch.pathFilter },
            set: { value in
                store.historySearch.pathFilter = value
                store.scheduleHistorySearch()
            }
        )
    }

    private var caseSensitiveBinding: Binding<Bool> {
        Binding(
            get: { store.historySearch.caseSensitive },
            set: { value in
                store.historySearch.caseSensitive = value
                store.scheduleHistorySearch(immediate: true)
            }
        )
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.xl) {
            HStack {
                Text("History Search Filters")
                    .appFont(.body, .semibold)
                Spacer()
                if store.historySearch.isActive || store.historySearch.mode != .quick {
                    Button("Reset") {
                        store.clearHistorySearch()
                    }
                    .buttonStyle(.plain)
                    .appFont(.caption, .medium)
                    .foregroundStyle(Palette.accent)
                    .pointingHandCursor()
                }
            }

            VStack(alignment: .leading, spacing: Spacing.xs) {
                Text("Search Mode")
                    .appFont(.caption, .semibold)
                    .foregroundStyle(.secondary)
                Picker("Search Mode", selection: Binding(
                    get: { store.historySearch.mode },
                    set: { store.setHistorySearchMode($0) }
                )) {
                    ForEach(HistorySearchMode.allCases) { mode in
                        Label(mode.title, systemImage: mode.symbol).tag(mode)
                    }
                }
                .labelsHidden()
                .fillsWidth()
                Text(modeDescription(store.historySearch.mode))
                    .appFont(.micro)
                    .foregroundStyle(.tertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Divider()

            VStack(alignment: .leading, spacing: Spacing.m) {
                if store.historySearch.mode != .author {
                    filterField(
                        title: "Author (--author)",
                        placeholder: "Name or email",
                        text: authorBinding
                    )
                }

                if store.historySearch.mode != .path {
                    filterField(
                        title: "File or Folder Path (-- <path>)",
                        placeholder: "e.g. Graph/Core/, README.md",
                        text: pathBinding,
                        monospaced: true
                    )
                }

                VStack(alignment: .leading, spacing: Spacing.s) {
                    Text("Date Range")
                        .appFont(.caption, .semibold)
                        .foregroundStyle(.secondary)

                    HStack {
                        Toggle("After", isOn: sinceEnabled)
                            .appFont(.control)
                            .frame(width: 72, alignment: .leading)
                        if store.historySearch.sinceDate != nil {
                            DatePicker("", selection: sinceDateBinding, displayedComponents: .date)
                                .labelsHidden()
                                .datePickerStyle(.compact)
                        } else {
                            Text("Any date")
                                .appFont(.caption)
                                .foregroundStyle(.tertiary)
                        }
                        Spacer(minLength: 0)
                    }

                    HStack {
                        Toggle("Before", isOn: untilEnabled)
                            .appFont(.control)
                            .frame(width: 72, alignment: .leading)
                        if store.historySearch.untilDate != nil {
                            DatePicker("", selection: untilDateBinding, displayedComponents: .date)
                                .labelsHidden()
                                .datePickerStyle(.compact)
                        } else {
                            Text("Any date")
                                .appFont(.caption)
                                .foregroundStyle(.tertiary)
                        }
                        Spacer(minLength: 0)
                    }
                }

                Toggle("Case sensitive matching", isOn: caseSensitiveBinding)
                    .appFont(.control)
            }

            Divider()

            HStack {
                if store.isSearchingHistory {
                    HStack(spacing: Spacing.s) {
                        ProgressView().controlSize(.small).scaleEffect(0.75)
                        Text("Searching…").appFont(.caption).foregroundStyle(.secondary)
                    }
                } else {
                    Text("Runs git log across full history")
                        .appFont(.micro)
                        .foregroundStyle(.tertiary)
                }
                Spacer()
                Button("Search") {
                    store.triggerFullHistorySearch()
                    onDismiss()
                }
                .glassButtonStyle(prominent: true)
                .controlSize(.small)
                .disabled(!store.historySearch.isActive)
                .pointingHandCursor(store.historySearch.isActive)
            }
        }
        .padding(Spacing.huge)
        .frame(width: 340)
    }

    private func filterField(
        title: String,
        placeholder: String,
        text: Binding<String>,
        monospaced: Bool = false
    ) -> some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            Text(title)
                .appFont(.caption, .semibold)
                .foregroundStyle(.secondary)
            HStack(spacing: Spacing.s) {
                TextField(placeholder, text: text)
                    .textFieldStyle(.roundedBorder)
                    .font(monospaced ? Font.app(.control, design: .monospaced) : Font.app(.control))
                    .onSubmit {
                        store.triggerFullHistorySearch()
                        onDismiss()
                    }
                if !text.wrappedValue.isEmpty {
                    Button {
                        text.wrappedValue = ""
                        store.scheduleHistorySearch(immediate: true)
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .pointingHandCursor()
                }
            }
        }
    }

    private func endOfDay(_ date: Date) -> Date {
        let start = Calendar.current.startOfDay(for: date)
        return Calendar.current.date(byAdding: DateComponents(day: 1, second: -1), to: start) ?? date
    }

    private func modeDescription(_ mode: HistorySearchMode) -> String {
        switch mode {
        case .quick: "Instant filter on loaded commits. Press Return to search full Git history."
        case .message: "Searches full commit subjects and bodies across the repository (--grep)."
        case .content: "Pickaxe: finds commits that added or removed an exact string in diffs (-S)."
        case .regex: "Finds commits whose diff patch lines match a regular expression (-G)."
        case .author: "Searches commits across full history by author name or email (--author)."
        case .path: "Shows commit history touching the given file or folder path (-- <path>)."
        }
    }
}
