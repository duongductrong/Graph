import SwiftUI

struct AISettingsView: View {
    @AppStorage(AISettings.Keys.provider) private var providerRaw = AIProvider.opencode.rawValue
    @AppStorage(AISettings.Keys.customCommand) private var customCommand = ""
    @AppStorage(AISettings.Keys.extraInstructions) private var extraInstructions = ""
    @AppStorage(AISettings.Keys.includeBody) private var includeBody = true

    @State private var model: String
    @State private var detected: [AIProvider: String] = [:]
    @State private var detecting = true
    @State private var testTask: Task<Void, Never>?
    @State private var testState = TestState.idle

    init() {
        let initialProvider = UserDefaults.standard.string(forKey: AISettings.Keys.provider)
            .flatMap(AIProvider.init(rawValue:)) ?? .opencode
        _model = State(initialValue: AISettings.storedModel(for: initialProvider))
    }

    private enum TestState: Equatable {
        case idle, running, success(String), failure(String)
    }

    private static let suggestions: [(title: String, instruction: String)] = [
        ("Conventional Commits", "Use the Conventional Commits format."),
        ("Vietnamese", "Write in Vietnamese."),
        ("Ticket ID", "Mention the ticket id from the diff if there is one."),
    ]

    private var provider: AIProvider { AIProvider(rawValue: providerRaw) ?? .opencode }

    var body: some View {
        Form {
            Section {
                Picker(selection: $providerRaw) {
                    ForEach(AIProvider.allCases) { p in
                        Text(label(for: p)).tag(p.rawValue)
                    }
                } label: {
                    SettingLabel("Assistant", detail: "A command-line tool already installed on this Mac.")
                }
                providerStatus
                if provider == .custom {
                    TextField("Command", text: $customCommand, prompt: Text("mytool --model {model} -p {prompt}"), axis: .vertical)
                        .lineLimit(2...4)
                        .appFont(.body, design: .monospaced)
                    DisclosureGroup("How the command is run") {
                        Text("It runs in your login shell inside the repository and receives the changes on standard input. {prompt} is replaced by the instruction and {model} by the model below; $GRAPH_PROMPT and $GRAPH_MODEL are set too. It should print only the message.")
                            .appFont(.caption).foregroundStyle(.secondary)
                    }
                }
                HStack {
                    TextField("Model", text: $model, prompt: Text(provider.modelPlaceholder))
                    if model != provider.defaultModel {
                        Button("Reset") { model = provider.defaultModel }
                            .buttonStyle(.borderless)
                    }
                }
            } header: {
                Text("Commit Message Writer")
            } footer: {
                Text("When you ask for a message, your changes are handed to this tool, which may send them to its online service.")
            }

            Section("Writing Style") {
                Toggle(isOn: $includeBody) {
                    SettingLabel("Add a description", detail: "Writes a short explanation under the summary line.")
                }
                TextField("Your instructions", text: $extraInstructions,
                          prompt: Text("Anything the assistant should always follow"), axis: .vertical)
                    .lineLimit(2...5)
                HStack(spacing: Spacing.m) {
                    Text("Quick add:").appFont(.caption).foregroundStyle(.secondary)
                    ForEach(Self.suggestions, id: \.title) { suggestion in
                        Button(suggestion.title) { append(suggestion.instruction) }
                            .glassButtonStyle()
                            .controlSize(.small)
                            .disabled(extraInstructions.contains(suggestion.instruction))
                            .help(suggestion.instruction)
                    }
                }
            }

            Section {
                HStack(spacing: Spacing.m) {
                    SettingLabel("Try it", detail: "Writes a message for a tiny made-up change, so you know the setup works.")
                    Spacer(minLength: Spacing.m)
                    if testState == .running { ProgressView().controlSize(.small) }
                    Button(testState == .running ? "Cancel" : "Run Test") { runTest() }
                        .glassButtonStyle()
                }
                switch testState {
                case .success(let text):
                    Text(text)
                        .appFont(.control, design: .monospaced)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                case .failure(let message):
                    Label(message, systemImage: "exclamationmark.triangle.fill")
                        .appFont(.caption).foregroundStyle(Palette.critical)
                        .textSelection(.enabled)
                default:
                    EmptyView()
                }
            }
        }
        .settingsPane()
        .onChange(of: providerRaw) { _, _ in
            let stored = AISettings.storedModel(for: provider)
            if model != stored { model = stored }
            testState = .idle
        }
        .onChange(of: model) { _, value in
            let key = AISettings.Keys.model(provider)
            if UserDefaults.standard.string(forKey: key) != value {
                UserDefaults.standard.set(value, forKey: key)
            }
        }
        .task { await detect(refresh: false) }
        .onDisappear { testTask?.cancel() }
    }

    // MARK: Pieces

    private func append(_ instruction: String) {
        let current = extraInstructions.trimmingCharacters(in: .whitespacesAndNewlines)
        extraInstructions = current.isEmpty ? instruction : "\(current) \(instruction)"
    }

    private func label(for p: AIProvider) -> String {
        guard p != .custom, !detecting else { return p.displayName }
        return detected[p] == nil ? "\(p.displayName) (not installed)" : p.displayName
    }

    @ViewBuilder
    private var providerStatus: some View {
        HStack(spacing: 6) {
            if provider == .custom {
                Image(systemName: "terminal").foregroundStyle(.secondary)
                Text("Use any tool that reads your changes and prints a message.")
            } else if detecting {
                ProgressView().controlSize(.small)
                Text("Looking for \(provider.executableName ?? "")…")
            } else if let path = detected[provider] {
                Image(systemName: "checkmark.circle.fill").foregroundStyle(Palette.addition)
                Text("Ready · \(path)").lineLimit(1).truncationMode(.middle)
            } else {
                Image(systemName: "xmark.circle.fill").foregroundStyle(Palette.warning)
                Text("\(provider.executableName ?? "") isn’t installed, or your shell can’t find it.")
            }
            Spacer(minLength: 0)
            if provider != .custom {
                Button("Check Again") { Task { await detect(refresh: true) } }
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
