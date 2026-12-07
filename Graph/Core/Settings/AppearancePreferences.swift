import AppKit
import CoreText
import Foundation
import SwiftUI

// MARK: - Font Style Descriptor

/// One selectable style/weight inside a font family (e.g. "Regular · 400", "Medium · 500").
struct FontStyleOption: Identifiable, Hashable, Sendable {
    let styleName: String
    let postScriptName: String?
    let cssWeight: Int
    let appKitWeight: Int

    var id: String { "\(styleName)-\(cssWeight)" }
}

// MARK: - Snapshot

/// Immutable value snapshot of Graph's visual & typography preferences.
/// Shared by SwiftUI views (via `EnvironmentValues.appearance`) and AppKit/CoreGraphics tables.
struct AppearanceSnapshot: Equatable, Hashable, Codable, Sendable {
    // Bounds & defaults
    static let uiScaleRange: ClosedRange<Double> = 0.85...1.35
    static let uiScaleStep: Double = 0.05
    static let defaultUIScale: Double = 1.0

    static let codeFontSizeRange: ClosedRange<Double> = 9.0...24.0
    static let codeFontSizeStep: Double = 0.5
    static let codeFontZoomStep: Double = 1.0
    static let defaultCodeFontSize: Double = 12.5

    static let defaultCodeFontFamily: String = ""
    static let defaultCodeFontStyle: String = "Regular"
    static let defaultCodeFontWeight: Int = 400

    static let lineHeightPercentRange: ClosedRange<Int> = -10...60
    static let lineHeightPercentStep: Int = 5
    static let defaultLineHeightPercent: Int = 0

    static let tabWidthOptions: [Int] = [2, 4, 8]
    static let defaultTabWidth: Int = 4

    static let letterSpacingRange: ClosedRange<Double> = -0.5...1.5
    static let letterSpacingStep: Double = 0.1
    static let defaultLetterSpacing: Double = 0.0

    static let defaultCodeLigatures: Bool = true
    static let defaultSyncGutterFontSize: Bool = true

    static let `default` = AppearanceSnapshot()

    /// Interface content scale multiplier (`0.85` to `1.35`, `1.0` = default).
    var uiScale: Double = defaultUIScale
    /// Monospace font family name for code/diffs; empty string means System Monospace (`SF Mono`).
    var codeFontFamily: String = defaultCodeFontFamily
    /// Selected style name within `codeFontFamily` (e.g. `"Regular"`, `"Medium"`).
    var codeFontStyle: String = defaultCodeFontStyle
    /// Code font size in points (`9.0` to `24.0`, default `12.5`).
    var codeFontSize: Double = defaultCodeFontSize
    /// Numeric CSS-style font weight (`100` to `900`, default `400`).
    var codeFontWeight: Int = defaultCodeFontWeight
    /// Line-height adjustment in percent relative to natural font height (`-10%` to `+60%`).
    var codeLineHeightPercent: Int = defaultLineHeightPercent
    /// Enables programming ligatures (`->`, `!=`, `===`) for fonts that support them.
    var codeLigatures: Bool = defaultCodeLigatures
    /// Number of spaces used to expand tab characters in diffs and merge views.
    var codeTabWidth: Int = defaultTabWidth
    /// Additional horizontal character tracking in points (`-0.5` to `1.5`).
    var codeLetterSpacing: Double = defaultLetterSpacing
    /// When true, line numbers in diff gutters scale with `codeFontSize`.
    var syncGutterFontSize: Bool = defaultSyncGutterFontSize

    var uiScalePercent: Int {
        Int((uiScale * 100).rounded())
    }

    var codeFontDisplayName: String {
        codeFontFamily.isEmpty ? "SF Mono" : codeFontFamily
    }

    var isDefault: Bool {
        self == .default
    }

    /// Clamps every numeric field into valid ranges and normalizes discrete choices.
    mutating func sanitize() {
        uiScale = Self.snap(uiScale, step: Self.uiScaleStep, range: Self.uiScaleRange)
        codeFontSize = Self.snap(codeFontSize, step: Self.codeFontSizeStep, range: Self.codeFontSizeRange)
        codeFontWeight = max(100, min(900, (codeFontWeight / 100) * 100))
        if codeFontWeight == 0 { codeFontWeight = Self.defaultCodeFontWeight }
        codeLineHeightPercent = max(Self.lineHeightPercentRange.lowerBound,
                                    min(Self.lineHeightPercentRange.upperBound, codeLineHeightPercent))
        if !Self.tabWidthOptions.contains(codeTabWidth) {
            codeTabWidth = Self.defaultTabWidth
        }
        codeLetterSpacing = Self.snap(codeLetterSpacing, step: Self.letterSpacingStep, range: Self.letterSpacingRange)
        if codeFontStyle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            codeFontStyle = Self.defaultCodeFontStyle
        }
    }

    static func snap(_ value: Double, step: Double, range: ClosedRange<Double>) -> Double {
        let clamped = min(range.upperBound, max(range.lowerBound, value))
        let snapped = (clamped / step).rounded() * step
        // Avoid floating-point artifacts like 1.1500000000000001
        return (snapped * 1000).rounded() / 1000
    }

    // MARK: - Interface Typography

    /// Scaled point size for an `AppFont` token.
    /// Large decorative tokens (`hero`, `glyph`) scale with damping so welcome/empty views remain balanced.
    func scaledSize(for style: AppFont) -> CGFloat {
        guard abs(uiScale - 1.0) > 0.001 else { return style.size }
        let factor: Double = switch style {
        case .hero, .glyph:
            1.0 + (uiScale - 1.0) * 0.45
        default:
            uiScale
        }
        let raw = Double(style.size) * factor
        let snapped = (raw * 2.0).rounded() / 2.0
        return CGFloat(max(8.0, snapped))
    }

    func swiftUIFont(_ style: AppFont, _ weight: Font.Weight = .regular, design: Font.Design = .default) -> Font {
        .system(size: scaledSize(for: style), weight: weight, design: design)
    }

    // MARK: - Code Typography

    var nsCodeFontWeight: NSFont.Weight {
        Self.nsWeight(forCSSWeight: codeFontWeight)
    }

    var swiftUICodeFontWeight: Font.Weight {
        Self.swiftUIWeight(forCSSWeight: codeFontWeight)
    }

    var gutterFontSize: CGFloat {
        if syncGutterFontSize {
            let raw = max(9.0, codeFontSize - 1.5)
            return CGFloat((raw * 2.0).rounded() / 2.0)
        }
        return scaledSize(for: .caption)
    }

    /// Resolves the `NSFont` for source code in Diff / Merge views, falling back cleanly to SF Mono.
    func resolveNSCodeFont(size overrideSize: CGFloat? = nil) -> NSFont {
        let pt = overrideSize ?? CGFloat(codeFontSize)
        if codeFontFamily.isEmpty {
            return NSFont.monospacedSystemFont(ofSize: pt, weight: nsCodeFontWeight)
        }
        return CodeFontCatalog.resolveFont(
            family: codeFontFamily,
            styleName: codeFontStyle,
            cssWeight: codeFontWeight,
            size: pt
        ) ?? NSFont.monospacedSystemFont(ofSize: pt, weight: nsCodeFontWeight)
    }

    /// Resolves the gutter (line number) `NSFont` matching the selected code family.
    func resolveNSGutterFont() -> NSFont {
        let pt = gutterFontSize
        if codeFontFamily.isEmpty {
            return NSFont.monospacedSystemFont(ofSize: pt, weight: .regular)
        }
        return CodeFontCatalog.resolveFont(
            family: codeFontFamily,
            styleName: "Regular",
            cssWeight: 400,
            size: pt
        ) ?? NSFont.monospacedSystemFont(ofSize: pt, weight: .regular)
    }

    /// SwiftUI `Font` matching `resolveNSCodeFont` pixel-for-pixel via CoreText bridging.
    func swiftUICodeFont(size overrideSize: CGFloat? = nil) -> Font {
        Font(resolveNSCodeFont(size: overrideSize) as CTFont)
    }

    func swiftUIGutterFont() -> Font {
        Font(resolveNSGutterFont() as CTFont)
    }

    /// Computed line height (wrapped sub-line) and full single-line row height for code views.
    /// At defaults (`12.5 pt` SF Mono, `0%`), yields `wrapLineHeight = 15`, `rowHeight = 18`.
    func codeLineMetrics(for font: NSFont? = nil) -> (wrapLineHeight: CGFloat, rowHeight: CGFloat) {
        let f = font ?? resolveNSCodeFont()
        let natural = ceil(f.ascender - f.descender + f.leading)
        let baseWrap = max(natural, ceil(f.pointSize * 1.2))
        let baseRow = baseWrap + 3
        let extra = (baseWrap * CGFloat(codeLineHeightPercent) / 100.0).rounded()
        let minLine = ceil(f.pointSize * 1.05)
        let wrapHeight = max(minLine, baseWrap + extra)
        let rowHeight = max(wrapHeight + 2, baseRow + extra)
        return (wrapHeight, rowHeight)
    }

    /// Expands tab characters using the user's configured `codeTabWidth`.
    func expandTabs(_ text: String) -> String {
        guard text.contains("\t") else { return text }
        return text.replacingOccurrences(of: "\t", with: String(repeating: " ", count: codeTabWidth))
    }

    // MARK: - Weight Mapping

    static func nsWeight(forCSSWeight css: Int) -> NSFont.Weight {
        switch css {
        case ..<150: .ultraLight
        case 150..<250: .thin
        case 250..<350: .light
        case 350..<450: .regular
        case 450..<550: .medium
        case 550..<650: .semibold
        case 650..<750: .bold
        case 750..<850: .heavy
        default: .black
        }
    }

    static func swiftUIWeight(forCSSWeight css: Int) -> Font.Weight {
        switch css {
        case ..<150: .ultraLight
        case 150..<250: .thin
        case 250..<350: .light
        case 350..<450: .regular
        case 450..<550: .medium
        case 550..<650: .semibold
        case 650..<750: .bold
        case 750..<850: .heavy
        default: .black
        }
    }

    static func cssWeight(forAppKitWeight w: Int) -> Int {
        switch w {
        case ..<2: 100
        case 2: 200
        case 3...4: 300
        case 5: 400
        case 6...7: 500
        case 8: 600
        case 9: 700
        case 10: 800
        default: 900
        }
    }

    static func appKitWeight(forCSSWeight css: Int) -> Int {
        switch css {
        case ..<150: 1
        case 150..<250: 2
        case 250..<350: 3
        case 350..<450: 5
        case 450..<550: 6
        case 550..<650: 8
        case 650..<750: 9
        case 750..<850: 10
        default: 11
        }
    }
}

// MARK: - Installed Monospace Font Discovery

enum CodeFontCatalog {
    /// Well-known developer monospace fonts highlighted first when installed.
    static let preferredFamilies: [String] = [
        "JetBrains Mono",
        "Geist Mono",
        "Berkeley Mono",
        "Fira Code",
        "Cascadia Code",
        "Hack",
        "IBM Plex Mono",
        "Iosevka",
        "Maple Mono",
        "MesloLGS NF",
        "Menlo",
        "Monaco",
        "Courier New",
    ]

    /// Standard weights available for macOS's built-in `SF Mono`.
    static let systemMonoStyles: [FontStyleOption] = [
        FontStyleOption(styleName: "Light", postScriptName: nil, cssWeight: 300, appKitWeight: 3),
        FontStyleOption(styleName: "Regular", postScriptName: nil, cssWeight: 400, appKitWeight: 5),
        FontStyleOption(styleName: "Medium", postScriptName: nil, cssWeight: 500, appKitWeight: 6),
        FontStyleOption(styleName: "Semibold", postScriptName: nil, cssWeight: 600, appKitWeight: 8),
        FontStyleOption(styleName: "Bold", postScriptName: nil, cssWeight: 700, appKitWeight: 9),
    ]

    private static let cacheLock = NSLock()
    private static var cachedMonospaceFamilies: [String]?
    private static var cachedStylesByFamily: [String: [FontStyleOption]] = [:]
    private static var cachedResolvedFonts: [ResolvedFontKey: NSFont] = [:]

    private struct ResolvedFontKey: Hashable {
        let family: String
        let styleName: String
        let cssWeight: Int
        let sizeTenths: Int
    }

    /// Clears cached font discovery & resolution entries (for tests or after system font changes).
    static func clearCache() {
        cacheLock.lock()
        cachedMonospaceFamilies = nil
        cachedStylesByFamily.removeAll()
        cachedResolvedFonts.removeAll()
        cacheLock.unlock()
    }

    /// Returns all installed monospace font families on the current Mac (excluding hidden `.` system fonts).
    /// Uses `NSFontManager` trait masks without instantiating proportional fonts, and caches the result.
    static func installedMonospaceFamilies() -> [String] {
        cacheLock.lock()
        if let cached = cachedMonospaceFamilies {
            cacheLock.unlock()
            return cached
        }
        cacheLock.unlock()

        let manager = NSFontManager.shared
        let allFamilies = manager.availableFontFamilies
        var families = Set<String>()

        for family in allFamilies {
            guard !family.hasPrefix(".") else { continue }
            guard let members = manager.availableMembers(ofFontFamily: family), !members.isEmpty else { continue }
            let isMono = members.contains { member in
                if let traitsRaw = member[3] as? UInt,
                   NSFontTraitMask(rawValue: traitsRaw).contains(.fixedPitchFontMask) {
                    return true
                }
                return false
            }
            if isMono {
                families.insert(family)
            }
        }

        // Fallback check limited to well-known developer fonts whose metadata may omit `.fixedPitchFontMask`.
        let allFamilySet = Set(allFamilies)
        for preferred in preferredFamilies where !families.contains(preferred) && allFamilySet.contains(preferred) {
            if let members = manager.availableMembers(ofFontFamily: preferred),
               members.contains(where: { ($0[0] as? String).flatMap({ NSFont(name: $0, size: 12) })?.isFixedPitch == true }) {
                families.insert(preferred)
            }
        }

        let sorted = families.sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
        cacheLock.lock()
        cachedMonospaceFamilies = sorted
        cacheLock.unlock()
        return sorted
    }

    /// Returns cached monospace families if already discovered, or `nil` without blocking.
    static func cachedInstalledMonospaceFamilies() -> [String]? {
        cacheLock.lock()
        defer { cacheLock.unlock() }
        return cachedMonospaceFamilies
    }

    /// Returns selectable non-italic styles for `family` (or `systemMonoStyles` when `family` is empty).
    static func availableStyles(forFamily family: String) -> [FontStyleOption] {
        guard !family.isEmpty else { return systemMonoStyles }
        cacheLock.lock()
        if let cached = cachedStylesByFamily[family] {
            cacheLock.unlock()
            return cached
        }
        cacheLock.unlock()

        guard let members = NSFontManager.shared.availableMembers(ofFontFamily: family) else {
            return systemMonoStyles
        }

        var regularStyles: [FontStyleOption] = []
        var allStyles: [FontStyleOption] = []
        var seenNames = Set<String>()

        for member in members {
            guard let psName = member[0] as? String,
                  let styleName = member[1] as? String,
                  let weight = member[2] as? Int,
                  let traitsRaw = member[3] as? UInt else { continue }
            let traits = NSFontTraitMask(rawValue: traitsRaw)
            let option = FontStyleOption(
                styleName: styleName,
                postScriptName: psName,
                cssWeight: AppearanceSnapshot.cssWeight(forAppKitWeight: weight),
                appKitWeight: weight
            )
            allStyles.append(option)
            if !traits.contains(.italicFontMask), seenNames.insert(styleName).inserted {
                regularStyles.append(option)
            }
        }

        let result = regularStyles.isEmpty ? allStyles : regularStyles
        let sorted = result.sorted { lhs, rhs in
            if lhs.cssWeight != rhs.cssWeight { return lhs.cssWeight < rhs.cssWeight }
            return lhs.styleName.localizedCaseInsensitiveCompare(rhs.styleName) == .orderedAscending
        }
        let final = sorted.isEmpty ? systemMonoStyles : sorted
        cacheLock.lock()
        cachedStylesByFamily[family] = final
        cacheLock.unlock()
        return final
    }

    static func resolveFont(family: String, styleName: String, cssWeight: Int, size: CGFloat) -> NSFont? {
        let key = ResolvedFontKey(
            family: family,
            styleName: styleName.lowercased(),
            cssWeight: cssWeight,
            sizeTenths: Int((size * 10).rounded())
        )
        cacheLock.lock()
        if let cached = cachedResolvedFonts[key] {
            cacheLock.unlock()
            return cached
        }
        cacheLock.unlock()

        let styles = availableStyles(forFamily: family)
        var resolved: NSFont?
        if let exact = styles.first(where: { $0.styleName.caseInsensitiveCompare(styleName) == .orderedSame }),
           let ps = exact.postScriptName,
           let font = NSFont(name: ps, size: size) {
            resolved = font
        } else if let closest = styles.min(by: { abs($0.cssWeight - cssWeight) < abs($1.cssWeight - cssWeight) }),
                  let ps = closest.postScriptName,
                  let font = NSFont(name: ps, size: size) {
            resolved = font
        } else {
            resolved = NSFontManager.shared.font(
                withFamily: family,
                traits: [],
                weight: AppearanceSnapshot.appKitWeight(forCSSWeight: cssWeight),
                size: size
            )
        }
        if let resolved {
            cacheLock.lock()
            cachedResolvedFonts[key] = resolved
            cacheLock.unlock()
        }
        return resolved
    }
}

// MARK: - Persistence Keys & Store

enum AppearanceSettings {
    static let uiScaleKey = "graph.appearance.uiScale"
    static let codeFontFamilyKey = "graph.appearance.codeFontFamily"
    static let codeFontStyleKey = "graph.appearance.codeFontStyle"
    static let codeFontSizeKey = "graph.appearance.codeFontSize"
    static let codeFontWeightKey = "graph.appearance.codeFontWeight"
    static let codeLineHeightPercentKey = "graph.appearance.codeLineHeightPercent"
    static let codeLigaturesKey = "graph.appearance.codeLigatures"
    static let codeTabWidthKey = "graph.appearance.codeTabWidth"
    static let codeLetterSpacingKey = "graph.appearance.codeLetterSpacing"
    static let syncGutterFontSizeKey = "graph.appearance.syncGutterFontSize"

    static func load(_ defaults: UserDefaults = .standard) -> AppearanceSnapshot {
        var s = AppearanceSnapshot()
        if let v = defaults.object(forKey: uiScaleKey) as? Double { s.uiScale = v }
        if let v = defaults.string(forKey: codeFontFamilyKey) { s.codeFontFamily = v }
        if let v = defaults.string(forKey: codeFontStyleKey) { s.codeFontStyle = v }
        if let v = defaults.object(forKey: codeFontSizeKey) as? Double { s.codeFontSize = v }
        if let v = defaults.object(forKey: codeFontWeightKey) as? Int { s.codeFontWeight = v }
        if let v = defaults.object(forKey: codeLineHeightPercentKey) as? Int { s.codeLineHeightPercent = v }
        if let v = defaults.object(forKey: codeLigaturesKey) as? Bool { s.codeLigatures = v }
        if let v = defaults.object(forKey: codeTabWidthKey) as? Int { s.codeTabWidth = v }
        if let v = defaults.object(forKey: codeLetterSpacingKey) as? Double { s.codeLetterSpacing = v }
        if let v = defaults.object(forKey: syncGutterFontSizeKey) as? Bool { s.syncGutterFontSize = v }
        s.sanitize()
        return s
    }

    static func save(_ snapshot: AppearanceSnapshot, defaults: UserDefaults = .standard) {
        defaults.set(snapshot.uiScale, forKey: uiScaleKey)
        defaults.set(snapshot.codeFontFamily, forKey: codeFontFamilyKey)
        defaults.set(snapshot.codeFontStyle, forKey: codeFontStyleKey)
        defaults.set(snapshot.codeFontSize, forKey: codeFontSizeKey)
        defaults.set(snapshot.codeFontWeight, forKey: codeFontWeightKey)
        defaults.set(snapshot.codeLineHeightPercent, forKey: codeLineHeightPercentKey)
        defaults.set(snapshot.codeLigatures, forKey: codeLigaturesKey)
        defaults.set(snapshot.codeTabWidth, forKey: codeTabWidthKey)
        defaults.set(snapshot.codeLetterSpacing, forKey: codeLetterSpacingKey)
        defaults.set(snapshot.syncGutterFontSize, forKey: syncGutterFontSizeKey)
    }

    static func tabWidth(_ defaults: UserDefaults = .standard) -> Int {
        guard let v = defaults.object(forKey: codeTabWidthKey) as? Int,
              AppearanceSnapshot.tabWidthOptions.contains(v) else {
            return AppearanceSnapshot.defaultTabWidth
        }
        return v
    }
}

/// Live observable store driving real-time appearance & typography updates across all windows.
@Observable @MainActor
final class AppearanceStore {
    static let shared = AppearanceStore()

    private let defaults: UserDefaults
    private var hudDismissTask: Task<Void, Never>?

    var snapshot: AppearanceSnapshot {
        didSet {
            var sanitized = snapshot
            sanitized.sanitize()
            if sanitized != snapshot {
                snapshot = sanitized
                return
            }
            guard sanitized != oldValue else { return }
            AppearanceSettings.save(sanitized, defaults: defaults)
        }
    }

    /// Brief floating HUD text shown when the user zooms via keyboard shortcuts (e.g. "Code Size · 14.0 pt").
    private(set) var zoomHUDMessage: String?

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        self.snapshot = AppearanceSettings.load(defaults)
    }

    // MARK: - Code Font Actions

    func selectCodeFontFamily(_ family: String) {
        var next = snapshot
        next.codeFontFamily = family
        let styles = CodeFontCatalog.availableStyles(forFamily: family)
        if let matching = styles.first(where: { $0.styleName.caseInsensitiveCompare(next.codeFontStyle) == .orderedSame })
            ?? styles.first(where: { $0.cssWeight == 400 })
            ?? styles.first {
            next.codeFontStyle = matching.styleName
            next.codeFontWeight = matching.cssWeight
        }
        snapshot = next
    }

    func selectCodeFontStyle(_ option: FontStyleOption) {
        var next = snapshot
        next.codeFontStyle = option.styleName
        next.codeFontWeight = option.cssWeight
        snapshot = next
    }

    func applyNSFont(_ font: NSFont) {
        let family = font.familyName ?? ""
        let pt = AppearanceSnapshot.snap(Double(font.pointSize),
                                         step: AppearanceSnapshot.codeFontSizeStep,
                                         range: AppearanceSnapshot.codeFontSizeRange)
        let manager = NSFontManager.shared
        let appKitWeight = manager.weight(of: font)
        let cssWeight = AppearanceSnapshot.cssWeight(forAppKitWeight: appKitWeight)

        var next = snapshot
        if family.hasPrefix(".") || family == "SF Mono" {
            next.codeFontFamily = ""
        } else {
            next.codeFontFamily = family
        }
        next.codeFontSize = pt
        let styles = CodeFontCatalog.availableStyles(forFamily: next.codeFontFamily)
        if let byPS = styles.first(where: { $0.postScriptName == font.fontName })
            ?? styles.min(by: { abs($0.cssWeight - cssWeight) < abs($1.cssWeight - cssWeight) }) {
            next.codeFontStyle = byPS.styleName
            next.codeFontWeight = byPS.cssWeight
        } else {
            next.codeFontStyle = AppearanceSnapshot.defaultCodeFontStyle
            next.codeFontWeight = cssWeight
        }
        snapshot = next
    }

    // MARK: - Keyboard Zoom Shortcuts

    func zoomCodeIn() {
        var next = snapshot
        next.codeFontSize = AppearanceSnapshot.snap(
            next.codeFontSize + AppearanceSnapshot.codeFontZoomStep,
            step: AppearanceSnapshot.codeFontSizeStep,
            range: AppearanceSnapshot.codeFontSizeRange
        )
        snapshot = next
        showHUD("Code Size · \(Self.formatPoints(snapshot.codeFontSize)) pt")
    }

    func zoomCodeOut() {
        var next = snapshot
        next.codeFontSize = AppearanceSnapshot.snap(
            next.codeFontSize - AppearanceSnapshot.codeFontZoomStep,
            step: AppearanceSnapshot.codeFontSizeStep,
            range: AppearanceSnapshot.codeFontSizeRange
        )
        snapshot = next
        showHUD("Code Size · \(Self.formatPoints(snapshot.codeFontSize)) pt")
    }

    func resetCodeSize() {
        var next = snapshot
        next.codeFontSize = AppearanceSnapshot.defaultCodeFontSize
        snapshot = next
        showHUD("Code Size · \(Self.formatPoints(snapshot.codeFontSize)) pt")
    }

    func zoomInterfaceIn() {
        var next = snapshot
        next.uiScale = AppearanceSnapshot.snap(
            next.uiScale + AppearanceSnapshot.uiScaleStep,
            step: AppearanceSnapshot.uiScaleStep,
            range: AppearanceSnapshot.uiScaleRange
        )
        snapshot = next
        showHUD("Interface Size · \(snapshot.uiScalePercent)%")
    }

    func zoomInterfaceOut() {
        var next = snapshot
        next.uiScale = AppearanceSnapshot.snap(
            next.uiScale - AppearanceSnapshot.uiScaleStep,
            step: AppearanceSnapshot.uiScaleStep,
            range: AppearanceSnapshot.uiScaleRange
        )
        snapshot = next
        showHUD("Interface Size · \(snapshot.uiScalePercent)%")
    }

    func resetInterfaceScale() {
        var next = snapshot
        next.uiScale = AppearanceSnapshot.defaultUIScale
        snapshot = next
        showHUD("Interface Size · \(snapshot.uiScalePercent)%")
    }

    func restoreDefaults() {
        snapshot = .default
    }

    private func showHUD(_ message: String) {
        zoomHUDMessage = message
        hudDismissTask?.cancel()
        hudDismissTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(1100))
            guard !Task.isCancelled else { return }
            self?.zoomHUDMessage = nil
        }
    }

    static func formatPoints(_ value: Double) -> String {
        value.truncatingRemainder(dividingBy: 1) == 0
            ? String(format: "%.0f", value)
            : String(format: "%.1f", value)
    }
}

// MARK: - SwiftUI Environment

private struct AppearanceSnapshotKey: EnvironmentKey {
    static let defaultValue = AppearanceSnapshot.default
}

extension EnvironmentValues {
    var appearance: AppearanceSnapshot {
        get { self[AppearanceSnapshotKey.self] }
        set { self[AppearanceSnapshotKey.self] = newValue }
    }
}

/// Floating pill displayed briefly at the bottom of a window when the user adjusts zoom via shortcuts.
struct ZoomHUDOverlay: View {
    let message: String?

    var body: some View {
        if let message {
            Label(message, systemImage: "textformat.size")
                .appFont(.control, .medium)
                .monospacedDigit()
                .padding(.horizontal, Spacing.xl)
                .padding(.vertical, Spacing.s)
                .glassCapsule()
                .padding(.bottom, Spacing.huge)
                .allowsHitTesting(false)
                .transition(.opacity.combined(with: .scale(scale: 0.94)))
        }
    }
}
