import XCTest
@testable import Graph

/// The Licenses pane must not fall behind what the project actually links.
final class ThirdPartyComponentsTests: XCTestCase {
    private let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()

    /// `Package.resolved` identity → name in the catalogue.
    private let packages = [
        "Sparkle": "Sparkle",
        "SwiftTreeSitter": "SwiftTreeSitter",
        "TreeSitter": "tree-sitter",
        "TreeSitterSwift": "tree-sitter-swift",
        "TreeSitterTypeScript": "tree-sitter-typescript",
    ]

    func testEveryResolvedPackageIsListedAtItsVersion() throws {
        let url = root.appendingPathComponent("Graph.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved")
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        // Version 1 nests the pins under `object`; later versions do not.
        let pins = try XCTUnwrap((json["object"] as? [String: Any] ?? json)["pins"] as? [[String: Any]])
        XCTAssertFalse(pins.isEmpty)
        for pin in pins {
            let location = try XCTUnwrap(pin["repositoryURL"] as? String ?? pin["location"] as? String)
            let normalizedURL = location.replacingOccurrences(of: ".git", with: "")
            // First-party proprietary packages owned by the same author are not third-party OSS.
            if normalizedURL.caseInsensitiveCompare("https://github.com/atcharm/LicenseKit") == .orderedSame {
                continue
            }
            let version = try XCTUnwrap((pin["state"] as? [String: Any])?["version"] as? String)
            let component = ThirdPartyComponent.all.first {
                $0.url.absoluteString.caseInsensitiveCompare(normalizedURL) == .orderedSame
            }
            XCTAssertNotNil(component, "\(location) is missing from ThirdPartyComponent.all")
            XCTAssertEqual(component?.version, version, "version of \(location)")
        }
    }

    func testEveryVendoredPackageIsListed() throws {
        let vendored = try FileManager.default.contentsOfDirectory(atPath: root.appendingPathComponent("Vendor").path)
            .filter { !$0.hasPrefix(".") }
        for folder in vendored {
            let license = try String(contentsOf: root.appendingPathComponent("Vendor/\(folder)/LICENSE"), encoding: .utf8)
            // The manifest's header comment records what was copied: "(v1.2.3, MIT)".
            let manifest = try String(contentsOf: root.appendingPathComponent("Vendor/\(folder)/Package.swift"), encoding: .utf8)
            let tag = try XCTUnwrap(manifest.range(of: #"\(v[0-9.]+,"#, options: .regularExpression), folder)
            let version = String(manifest[tag].dropFirst(2).dropLast())
            let name = folder.replacingOccurrences(of: "TreeSitter", with: "tree-sitter-").lowercased()
            let component = ThirdPartyComponent.all.first { $0.name == name }
            XCTAssertNotNil(component, "\(folder) is missing from ThirdPartyComponent.all")
            XCTAssertEqual(component?.version, version, "version of \(folder)")
            XCTAssertEqual(component.map { normalized($0.licenseText) }, normalized(license), "licence of \(folder)")
        }
    }

    func testEveryLicenseTextIsAlsoInTheDocument() throws {
        let document = normalized(try String(contentsOf: root.appendingPathComponent("docs/THIRD_PARTY_LICENSES.md"),
                                             encoding: .utf8))
        for component in ThirdPartyComponent.all {
            XCTAssertTrue(document.contains(normalized(component.licenseText)), component.name)
        }
    }

    private func normalized(_ text: String) -> String {
        text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }
}
