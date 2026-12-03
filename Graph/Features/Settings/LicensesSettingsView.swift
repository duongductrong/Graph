import SwiftUI

extension ThirdPartyComponent.Purpose {
    var title: String {
        switch self {
        case .syntaxHighlighting: "Syntax Highlighting"
        case .updates: "Updates"
        }
    }
}

/// The open-source code that ships inside Graph, and the licence each part is used under.
struct LicensesSettingsView: View {
    @State private var shown: ThirdPartyComponent?

    var body: some View {
        Form {
            Section {
                ThanksHeader()
            }

            ForEach(ThirdPartyComponent.Purpose.allCases, id: \.self) { purpose in
                Section(purpose.title) {
                    ForEach(ThirdPartyComponent.all.filter { $0.purpose == purpose }) { component in
                        row(component)
                    }
                }
            }

            Section {
                Text("Graph also runs tools already installed on your Mac, such as git, SSH, the GitHub tool gh and the AI tool you choose. They are not part of Graph and come with their own licenses.")
                    .appFont(.control)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } header: {
                Text("Not Included")
            }
        }
        .settingsPane()
        .sheet(item: $shown) { LicenseSheet(component: $0) }
    }

    private func row(_ component: ThirdPartyComponent) -> some View {
        HStack(spacing: Spacing.m) {
            SettingLabel(component.name, detail: "\(component.summary)\n\(component.facts)")
            Spacer(minLength: Spacing.m)
            Button("View License") { shown = component }
                .glassButtonStyle()
                .controlSize(.small)
                .pointingHandCursor()
                .accessibilityLabel("View license of \(component.name)")
        }
    }
}

/// Graph introducing itself and thanking the projects it stands on.
private struct ThanksHeader: View {
    var body: some View {
        VStack(spacing: Spacing.m) {
            Image(nsImage: NSApplication.shared.applicationIconImage)
                .resizable()
                .frame(width: Sizing.aboutIconSize, height: Sizing.aboutIconSize)
                .accessibilityHidden(true)
            VStack(spacing: Spacing.xxs) {
                Text("Graph")
                    .appFont(.title, .bold)
                Text("Version \(Bundle.main.versionLabel)")
                    .appFont(.detail)
                    .foregroundStyle(.secondary)
            }
            HStack(spacing: Spacing.s) {
                Image(systemName: "heart.fill")
                    .foregroundStyle(Palette.accent)
                    .accessibilityHidden(true)
                Text("Built with the help of open source")
            }
            .appFont(.subtitle, .semibold)
            .padding(.top, Spacing.s)
            Text("Thank you to everyone who writes, maintains and shares these projects. Graph is better because of your work. Each one belongs to its authors and is used under its own license.")
                .appFont(.control)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            if let copyright = Bundle.main.object(forInfoDictionaryKey: "NSHumanReadableCopyright") as? String {
                Text(copyright)
                    .appFont(.caption)
                    .foregroundStyle(.tertiary)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, Spacing.xl)
    }
}

private extension ThirdPartyComponent {
    /// Version and licence on one line.
    var facts: String {
        [version.map { "Version \($0)" }, license].compactMap { $0 }.joined(separator: " · ")
    }
}

/// The full licence of one component.
private struct LicenseSheet: View {
    let component: ThirdPartyComponent
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.xl) {
            VStack(alignment: .leading, spacing: Spacing.xs) {
                Text(component.name)
                    .appFont(.title, .semibold)
                Text(component.facts)
                    .appFont(.detail)
                    .foregroundStyle(.secondary)
            }

            ScrollView {
                Text(component.licenseText)
                    .appFont(.label, design: .monospaced)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(Spacing.m)
            }
            .background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: Radius.card, style: .continuous))

            HStack {
                Link("Project Website", destination: component.url)
                    .pointingHandCursor()
                Spacer(minLength: Spacing.m)
                Button("Done") { dismiss() }
                    .glassButtonStyle(prominent: true)
                    .keyboardShortcut(.defaultAction)
                    .pointingHandCursor()
            }
        }
        .padding(Spacing.huge + Spacing.xs)
        .frame(width: Sizing.licenseSheetSize.width, height: Sizing.licenseSheetSize.height)
        .onExitCommand { dismiss() }
    }
}
