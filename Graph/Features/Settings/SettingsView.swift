import SwiftUI

/// Preferences window (⌘,).
struct SettingsView: View {
    var body: some View {
        TabView {
            GeneralSettingsView()
                .tabItem { Label("General", systemImage: "gearshape") }
            DiffSettingsView()
                .tabItem { Label("Diff", systemImage: "plusminus") }
            AccountsSettingsView()
                .tabItem { Label("Accounts", systemImage: "person.crop.circle") }
            AISettingsView()
                .tabItem { Label("AI", systemImage: "sparkles") }
        }
        .frame(width: 560)
    }
}

// MARK: - General tab

struct GeneralSettingsView: View {
    @AppStorage(CommitInspectorStyle.storageKey) private var inspectorStyleRaw = CommitInspectorStyle.rightPanel.rawValue
    @AppStorage(CommitFilesViewMode.storageKey) private var filesViewModeRaw = CommitFilesViewMode.tree.rawValue
    @AppStorage(AvatarSettings.enabledKey) private var loadAvatars = true

    var body: some View {
        Form {
            Section {
                Picker("Commit details", selection: $inspectorStyleRaw) {
                    ForEach(CommitInspectorStyle.allCases) { style in
                        Label(style.title, systemImage: style.symbol).tag(style.rawValue)
                    }
                }
                Text("Show commit details in the right-hand inspector panel or expand them inline directly beneath the selected commit in the graph.")
                    .appFont(.micro).foregroundStyle(.secondary)

                Picker("Inline file list", selection: $filesViewModeRaw) {
                    ForEach(CommitFilesViewMode.allCases) { mode in
                        Label(mode.title, systemImage: mode.symbol).tag(mode.rawValue)
                    }
                }
            } header: { Text("Commit Graph") }

            Section {
                Toggle("Load profile pictures", isOn: $loadAvatars)
                    .onChange(of: loadAvatars) { AvatarStore.shared.settingsChanged() }
                Text("Looks up commit authors on GitHub (through the gh CLI when installed) and Gravatar. This sends the repository name, commit IDs and a hash of author emails to those services. Off shows initials only.")
                    .appFont(.micro).foregroundStyle(.secondary)
            } header: { Text("Authors") }
        }
        .formStyle(.grouped)
    }
}

// MARK: - Diff tab

struct DiffSettingsView: View {
    @AppStorage(SyntaxSettings.enabledKey) private var syntaxEnabled = true

    var body: some View {
        Form {
            Section {
                Toggle("Syntax highlighting", isOn: $syntaxEnabled)
                Text("Colours keywords, strings, comments and types in diffs. Swift, Python, TypeScript/TSX and JavaScript/JSX are supported; other files stay plain, and very large files are skipped.")
                    .appFont(.micro).foregroundStyle(.secondary)
            } header: { Text("Code") }
        }
        .formStyle(.grouped)
    }
}

// MARK: - AI tab

struct AISettingsView: View {
    @AppStorage(AISettings.Keys.provider) private var providerRaw = AIProvider.opencode.rawValue
    @AppStorage(AISettings.Keys.customCommand) private var customCommand = ""
    @AppStorage(AISettings.Keys.extraInstructions) private var extraInstructions = ""
    @AppStorage(AISettings.Keys.includeBody) private var includeBody = true

    @State private var model = ""
    @State private var detected: [AIProvider: String] = [:]
    @State private var detecting = true
    @State private var testTask: Task<Void, Never>?
    @State private var testState = TestState.idle

    private enum TestState: Equatable {
        case idle, running, success(String), failure(String)
    }

    private var provider: AIProvider { AIProvider(rawValue: providerRaw) ?? .opencode }

    var body: some View {
        Form {
            Section {
                Picker("Provider", selection: $providerRaw) {
                    ForEach(AIProvider.allCases) { p in
                        Text(label(for: p)).tag(p.rawValue)
                    }
                }
                providerStatus
                if provider == .custom {
                    TextField("Command", text: $customCommand, prompt: Text("mytool --model {model} -p {prompt}"), axis: .vertical)
                        .lineLimit(2...4)
                        .appFont(.body, design: .monospaced)
                    Text("Runs in your login shell inside the repository. The diff arrives on stdin. {prompt} expands to the instruction, {model} to the model below; $GRAPH_PROMPT and $GRAPH_MODEL are also set. Print only the message to stdout.")
                        .appFont(.micro).foregroundStyle(.secondary)
                }
                HStack {
                    TextField("Model", text: $model, prompt: Text(provider.modelPlaceholder))
                    if model != provider.defaultModel {
                        Button("Reset") { model = provider.defaultModel }
                            .buttonStyle(.borderless)
                    }
                }
            } header: { Text("Agent") }

            Section {
                Toggle("Include a description body", isOn: $includeBody)
                TextField("Extra instructions", text: $extraInstructions,
                          prompt: Text("e.g. Write in Vietnamese. Mention ticket ids as (#123)."), axis: .vertical)
                    .lineLimit(2...5)
            } header: { Text("Message") }

            Section {
                HStack(alignment: .top) {
                    Button(testState == .running ? "Cancel" : "Test") { runTest() }
                        .glassButtonStyle()
                    if testState == .running { ProgressView().controlSize(.small) }
                    Spacer(minLength: 0)
                }
                switch testState {
                case .success(let text):
                    Text(text)
                        .appFont(.control, design: .monospaced)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                case .failure(let message):
                    Label(message, systemImage: "exclamationmark.triangle.fill")
                        .appFont(.micro).foregroundStyle(Palette.critical)
                        .textSelection(.enabled)
                default:
                    EmptyView()
                }
            } header: { Text("Test") } footer: {
                Text("Sends a tiny sample diff through the selected agent to check that it runs and answers.")
            }
        }
        .formStyle(.grouped)
        .onAppear { model = AISettings.storedModel(for: provider) }
        .onChange(of: providerRaw) { _, _ in
            model = AISettings.storedModel(for: provider)
            testState = .idle
        }
        .onChange(of: model) { _, value in
            UserDefaults.standard.set(value, forKey: AISettings.Keys.model(provider))
        }
        .task { await detect(refresh: false) }
        .onDisappear { testTask?.cancel() }
    }

    // MARK: Pieces

    private func label(for p: AIProvider) -> String {
        guard p != .custom, !detecting else { return p.displayName }
        return detected[p] == nil ? "\(p.displayName) (not found)" : p.displayName
    }

    @ViewBuilder
    private var providerStatus: some View {
        HStack(spacing: 6) {
            if provider == .custom {
                Image(systemName: "terminal").foregroundStyle(.secondary)
                Text("Any command that reads a diff on stdin and prints a message.")
            } else if detecting {
                ProgressView().controlSize(.small)
                Text("Looking for \(provider.executableName ?? "")…")
            } else if let path = detected[provider] {
                Image(systemName: "checkmark.circle.fill").foregroundStyle(Palette.addition)
                Text(path).lineLimit(1).truncationMode(.middle)
            } else {
                Image(systemName: "xmark.circle.fill").foregroundStyle(Palette.warning)
                Text("\(provider.executableName ?? "") wasn't found on your login shell's PATH.")
            }
            Spacer(minLength: 0)
            if provider != .custom {
                Button("Re-detect") { Task { await detect(refresh: true) } }
                    .buttonStyle(.borderless)
                    .disabled(detecting)
            }
        }
        .appFont(.micro)
        .foregroundStyle(.secondary)
    }

    private func detect(refresh: Bool) async {
        detecting = true
        if refresh { await ExecutableLocator.shared.refresh() }
        var found: [AIProvider: String] = [:]
        for p in AIProvider.allCases {
            if let name = p.executableName, let path = await ExecutableLocator.shared.resolve(name) { found[p] = path }
        }
        detected = found
        detecting = false
    }

    private func runTest() {
        if let task = testTask { task.cancel(); return }
        testState = .running
        let settings = AISettings(provider: provider, model: model, customCommand: customCommand,
                                  extraInstructions: extraInstructions, includeBody: includeBody)
        testTask = Task {
            defer { testTask = nil }
            do {
                let result = try await CommitMessageGenerator(settings: settings, timeout: 60)
                    .generate(context: .sample, directory: FileManager.default.temporaryDirectory)
                testState = .success(result.text)
            } catch is CancellationError {
                testState = .idle
            } catch {
                testState = .failure(error.localizedDescription)
            }
        }
    }
}
