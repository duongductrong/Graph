import AppKit
import SwiftUI

/// Settings sidebar styled after Snapzy / macOS System Settings:
/// search field, app profile header, and grouped dark-squircle icon rows.
struct SettingsSidebarView: View {
    let navigation: SettingsNavigationState

    @State private var query = ""
    @FocusState private var isSearchFocused: Bool

    private var trimmedQuery: String {
        query.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var isSearching: Bool { !trimmedQuery.isEmpty }

    private var filteredPanes: [SettingsPane] {
        SettingsPane.sidebarOrder.filter { $0.matches(trimmedQuery) }
    }

    var body: some View {
        VStack(spacing: 0) {
            searchField
                .padding(.horizontal, Spacing.xl)
                .padding(.top, Spacing.xs)
                .padding(.bottom, Spacing.l)

            ScrollView(.vertical, showsIndicators: false) {
                Group {
                    if isSearching {
                        searchResultList
                    } else {
                        browseContent
                    }
                }
                .padding(.horizontal, Spacing.xl)
                .padding(.bottom, Spacing.xl)
            }
            .focusable()
            .focusEffectDisabled()
            .onMoveCommand(perform: moveSelection)
        }
        .background {
            Button("") { isSearchFocused = true }
                .keyboardShortcut("f", modifiers: .command)
                .hidden()
        }
    }

    // MARK: - Search

    private var searchField: some View {
        HStack(spacing: Spacing.s) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.secondary)

            TextField("Search", text: $query)
                .textFieldStyle(.plain)
                .font(.system(size: 13))
                .focused($isSearchFocused)
                .onSubmit {
                    if let first = filteredPanes.first {
                        navigation.select(first)
                    }
                }
                .onMoveCommand(perform: moveSelection)
                .onExitCommand { query = "" }

            if isSearching {
                Button {
                    query = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 12))
                        .foregroundStyle(.tertiary)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, Spacing.l)
        .frame(height: 30)
        .background(Capsule().fill(Color.primary.opacity(0.06)))
        .overlay(Capsule().strokeBorder(Color.primary.opacity(isSearchFocused ? 0.12 : 0.04), lineWidth: 1))
    }

    @ViewBuilder
    private var searchResultList: some View {
        if filteredPanes.isEmpty {
            Text("No matching settings")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity)
                .padding(.top, 24)
        } else {
            VStack(spacing: Spacing.xxs) {
                ForEach(filteredPanes) { pane in
                    row(for: pane)
                }
            }
        }
    }

    // MARK: - Browse

    private var browseContent: some View {
        VStack(alignment: .leading, spacing: Spacing.xxl) {
            SettingsSidebarProfileHeader {
                navigation.select(.licenses)
            }

            ForEach(Array(SettingsPane.groups.enumerated()), id: \.offset) { _, group in
                VStack(spacing: Spacing.xxs) {
                    ForEach(group) { pane in
                        row(for: pane)
                    }
                }
            }
        }
    }

    private func row(for pane: SettingsPane) -> some View {
        SettingsSidebarRow(pane: pane, isSelected: navigation.selectedPane == pane) {
            navigation.select(pane)
        }
    }

    // MARK: - Keyboard

    private func moveSelection(_ direction: MoveCommandDirection) {
        let step: Int
        switch direction {
        case .up: step = -1
        case .down: step = 1
        default: return
        }

        let order = isSearching ? filteredPanes : SettingsPane.sidebarOrder
        guard !order.isEmpty else { return }
        let current = order.firstIndex(of: navigation.selectedPane)
        let next = current.map { min(max($0 + step, 0), order.count - 1) } ?? (step > 0 ? 0 : order.count - 1)
        navigation.select(order[next])
    }
}

// MARK: - Profile Header

/// Top sidebar card matching Snapzy / System Settings: app icon, name, version and update channel.
/// Clicking opens About & Open Source; right-clicking checks for updates or switches channel.
private struct SettingsSidebarProfileHeader: View {
    let action: () -> Void

    @AppStorage(UpdateChannel.storageKey) private var channel = UpdateChannel.stable
    @State private var isHovering = false

    private static let iconSize: CGFloat = 40
    private static let height: CGFloat = 52

    private var shortVersion: String {
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0"
        return "v\(version)"
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Radius.card, style: .continuous)
        Button(action: action) {
            HStack(spacing: Spacing.l) {
                Image(nsImage: NSApp.applicationIconImage)
                    .resizable()
                    .scaledToFit()
                    .frame(width: Self.iconSize, height: Self.iconSize)
                    .shadow(color: Color.black.opacity(0.15), radius: 3, y: 1)

                VStack(alignment: .leading, spacing: 1) {
                    Text(verbatim: "Graph")
                        .font(.system(size: 14, weight: .bold, design: .rounded))
                        .foregroundStyle(.primary)
                        .lineLimit(1)

                    HStack(spacing: 5) {
                        Circle()
                            .fill(channel == .beta ? Color.orange : Color.green)
                            .frame(width: 6, height: 6)

                        Text(verbatim: "\(shortVersion) · \(channel.title)")
                            .font(.system(size: 11.5))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }

                Spacer(minLength: 0)
            }
            .padding(.horizontal, Spacing.s)
            .frame(height: Self.height)
            .background(shape.fill(Color.primary.opacity(isHovering ? 0.05 : 0)))
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .pointingHandCursor()
        .onHover { isHovering = $0 }
        .help("Open Source & About")
        .contextMenu {
            Button("Check for Updates…") {
                AppUpdater.shared.checkForUpdates()
            }
            .disabled(!AppUpdater.shared.canCheckForUpdates)

            Divider()

            ForEach(UpdateChannel.allCases) { item in
                Button {
                    channel = item
                } label: {
                    HStack {
                        Text(item.title)
                        if channel == item {
                            Image(systemName: "checkmark")
                        }
                    }
                }
            }
        }
    }
}

// MARK: - Sidebar Row

private struct SettingsSidebarRow: View {
    let pane: SettingsPane
    let isSelected: Bool
    let action: () -> Void

    @State private var isHovering = false

    private static let height: CGFloat = 32

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Radius.control, style: .continuous)
        Button(action: action) {
            HStack(spacing: 9) {
                SettingsSidebarIcon(pane: pane)
                Text(pane.title)
                    .font(.system(size: 13, weight: isSelected ? .medium : .regular))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 7)
            .frame(height: Self.height)
            .background(shape.fill(Color.primary.opacity(isSelected ? 0.12 : (isHovering ? 0.045 : 0))))
            .overlay {
                if isSelected {
                    shape.strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5)
                }
            }
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .pointingHandCursor()
        .onHover { isHovering = $0 }
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

// MARK: - Squircle Icon Tile

/// Pastel glyph tint on the near-black glossy settings tile, matching Snapzy's dark-icon sidebar family.
struct SettingsIconTint: Equatable {
    var hue: Double
    var saturation: Double = 0.6

    static let graphite = SettingsIconTint(hue: 225, saturation: 0.07)

    var gradient: LinearGradient {
        LinearGradient(
            colors: [
                Color(hue: wrapped(hue - 3), saturation: saturation * 0.55, brightness: 1),
                Color(hue: wrapped(hue + 3), saturation: saturation, brightness: 0.86),
            ],
            startPoint: .top,
            endPoint: .bottom
        )
    }

    private func wrapped(_ degrees: Double) -> Double {
        (degrees.truncatingRemainder(dividingBy: 360) + 360).truncatingRemainder(dividingBy: 360) / 360
    }
}

private struct SettingsSidebarIcon: View {
    let pane: SettingsPane
    var size: CGFloat = 22

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Radius.chip, style: .continuous)
        Image(systemName: pane.symbol)
            .symbolRenderingMode(.monochrome)
            .font(.system(size: size * 0.52, weight: .semibold, design: .rounded))
            .foregroundStyle(pane.iconTint.gradient)
            .frame(width: size, height: size)
            .background {
                shape.fill(
                    LinearGradient(
                        colors: [Color(white: 0.18), Color(white: 0.05)],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )
            }
            .overlay {
                shape.strokeBorder(
                    LinearGradient(
                        colors: [Color.white.opacity(0.24), Color.white.opacity(0.04)],
                        startPoint: .top,
                        endPoint: .bottom
                    ),
                    lineWidth: 0.5
                )
            }
            .accessibilityHidden(true)
    }
}
