import XCTest
@testable import Graph

final class UpdateConfigurationTests: XCTestCase {
    private let key = Data(repeating: 7, count: 32).base64EncodedString()
    private let feed = "https://updates.graph.test/appcast.xml"

    func testAConfiguredBuildCanUpdate() {
        let configuration = UpdateConfiguration(info: ["SUPublicEDKey": key, "SUFeedURL": feed])
        XCTAssertEqual(configuration?.feedURL.absoluteString, feed)
    }

    func testABuildWithoutARealKeyOrFeedCannotUpdate() {
        XCTAssertNil(UpdateConfiguration(info: [:]))
        XCTAssertNil(UpdateConfiguration(info: ["SUPublicEDKey": "", "SUFeedURL": feed]))
        XCTAssertNil(UpdateConfiguration(info: ["SUPublicEDKey": "dG9vIHNob3J0", "SUFeedURL": feed]))
        XCTAssertNil(UpdateConfiguration(info: ["SUPublicEDKey": key,
                                                "SUFeedURL": "https://updates.example.com/appcast.xml"]))
        XCTAssertNil(UpdateConfiguration(info: ["SUPublicEDKey": key,
                                                "SUFeedURL": "http://updates.graph.test/appcast.xml"]))
    }

    func testOnlyBetaOptsIntoTheBetaChannel() {
        XCTAssertEqual(UpdateChannel.stable.allowedChannels, [])
        XCTAssertEqual(UpdateChannel.beta.allowedChannels, ["beta"])
    }

    func testAnUnknownStoredChannelIsStable() throws {
        let suite = "graph.tests.updates"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        XCTAssertEqual(UpdateChannel.current(defaults), .stable)
        defaults.set("nightly", forKey: UpdateChannel.storageKey)
        XCTAssertEqual(UpdateChannel.current(defaults), .stable)
        defaults.set("beta", forKey: UpdateChannel.storageKey)
        XCTAssertEqual(UpdateChannel.current(defaults), .beta)
    }
}
