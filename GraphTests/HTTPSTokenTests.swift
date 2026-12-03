import XCTest
@testable import Graph

final class HTTPSTokenTests: XCTestCase {
    private var root: URL!
    private var saved: URL { root.appendingPathComponent("credentials") }
    /// git's plain-text store, kept inside the test's folder.
    private var storeHelper: String { "store --file=\(saved.path)" }

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("graph-token-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: root) }

    private func isolated(_ config: String) throws -> [String: String] {
        let file = root.appendingPathComponent("gitconfig-\(UUID().uuidString)")
        try config.write(to: file, atomically: true, encoding: .utf8)
        return ["GIT_CONFIG_GLOBAL": file.path, "GIT_CONFIG_NOSYSTEM": "1"]
    }

    private func destination(_ text: String, _ environment: [String: String]) async throws -> TokenDestination {
        try await TokenDestination.read(for: TokenAddress(text), environment: environment)
    }

    /// The password git itself gets for `url`, or nil.
    private func password(for url: String, _ environment: [String: String]) async -> String? {
        let output = try? await GitRunner(workingDirectory: root)
            .runCancellable(["credential", "fill"], stdin: "url=\(url)\n\n", environment: environment, timeout: 10)
        return output?.split(separator: "\n").first { $0.hasPrefix("password=") }.map { String($0.dropFirst(9)) }
    }

    func testAddresses() throws {
        let bare = try TokenAddress("  gitlab.example.com ")
        XCTAssertEqual(bare.url, "https://gitlab.example.com")
        XCTAssertEqual(bare.path, "")
        let repo = try TokenAddress("HTTPS://host.test:8443/group/sub/repo.git/")
        XCTAssertEqual(repo.url, "https://host.test:8443/group/sub/repo.git")
        XCTAssertEqual(repo.host, "host.test:8443")
        XCTAssertEqual(repo.path, "group/sub/repo.git")
        XCTAssertEqual(try TokenAddress("host.test/").url, "https://host.test")
        for bad in ["", "two words", "ssh://host.test/r", "git@host.test:team/repo", "https://me:tok@host.test/r",
                    "https://me@host.test", "https://host.test/r?token=1", "https://"] {
            XCTAssertThrowsError(try TokenAddress(bad), bad)
        }
    }

    func testObstacles() async throws {
        let none = try await destination("host.test", try isolated(""))
        XCTAssertEqual(none.obstacle, .noHelper)

        let environment = try isolated("""
        [credential]
            helper = osxkeychain
            useHttpPath = true
        [credential "https://github.com"]
            helper =
            helper = !/opt/homebrew/bin/gh auth git-credential
        """)
        let gitHub = try await destination("github.com/me/repo.git", environment)
        XCTAssertEqual(gitHub.obstacle, .gitHubCLI)
        let server = try await destination("host.test", environment)
        XCTAssertEqual(server.obstacle, .needsRepository)
        let repository = try await destination("host.test/me/repo.git", environment)
        XCTAssertNil(repository.obstacle)
    }

    func testSavedTokenIsWhatGitGets() async throws {
        let environment = try isolated("[credential]\n\thelper = \(storeHelper)\n")
        let target = try await destination("host.test", environment)
        let outcome = try await TokenSaving.save(username: " me ", token: " tok-1\n", to: target, environment: environment)
        XCTAssertEqual(outcome, .saved)
        let got = await password(for: "https://host.test/any/repo.git", environment)
        XCTAssertEqual(got, "tok-1")
    }

    /// Why a server alone isn't enough with `useHttpPath`: a repository's sign-in is found only by its own URL.
    func testPerRepositorySignIn() async throws {
        let environment = try isolated("[credential]\n\thelper = \(storeHelper)\n\tuseHttpPath = true\n")
        let target = try await destination("host.test/team/repo.git", environment)
        let outcome = try await TokenSaving.save(username: "me", token: "tok-2", to: target, environment: environment)
        XCTAssertEqual(outcome, .saved)
        let own = await password(for: "https://host.test/team/repo.git", environment)
        let other = await password(for: "https://host.test/team/other.git", environment)
        XCTAssertEqual(own, "tok-2")
        XCTAssertNil(other)
    }

    func testOneSignInForServer() async throws {
        let environment = try isolated("[credential]\n\thelper = \(storeHelper)\n\tuseHttpPath = true\n")
        let before = try await destination("host.test", environment)
        let after = try await before.useOneSignInForServer(environment: environment)
        XCTAssertNil(after.obstacle)
        let outcome = try await TokenSaving.save(username: "me", token: "tok-3", to: after, environment: environment)
        XCTAssertEqual(outcome, .saved)
        let got = await password(for: "https://host.test/team/repo.git", environment)
        XCTAssertEqual(got, "tok-3")
        // Other servers still keep one per repository.
        let elsewhere = try await destination("else.test", environment)
        XCTAssertEqual(elsewhere.obstacle, .needsRepository)
    }

    /// git lets a later general setting win over an earlier one for the server; the read-back must say so.
    func testLaterGeneralSettingStillWins() async throws {
        let environment = try isolated("""
        [credential "https://host.test"]
            username = me
        [credential]
            helper = \(storeHelper)
            useHttpPath = true
        """)
        let after = try await destination("host.test", environment).useOneSignInForServer(environment: environment)
        XCTAssertEqual(after.obstacle, .needsRepository)
        let target = try await destination("host.test/a.git", environment)
        _ = try await TokenSaving.save(username: "me", token: "tok-4", to: target, environment: environment)
        let other = await password(for: "https://host.test/b.git", environment)
        XCTAssertNil(other, "git should still be keying by repository")
    }

    func testHelperThatDiscards() async throws {
        let environment = try isolated("[credential]\n\thelper = \"!f() { cat >/dev/null; }; f\"\n")
        let target = try await destination("host.test", environment)
        let outcome = try await TokenSaving.save(username: "me", token: "tok", to: target, environment: environment)
        XCTAssertEqual(outcome, .notKept)
    }

    func testAnotherSignInComesFirst() async throws {
        let environment = try isolated("[credential]\n\thelper = \(storeHelper)\n")
        // The store answers with the first line that matches, and adds new ones at the top, so the earlier
        // sign-in has to come from a helper listed before it.
        let first = "!f() { test \"$1\" = get || return 0; if ! grep -q username=me; then echo username=old; echo password=stale; fi; }; f"
        try await GitRunner(workingDirectory: root)
            .runCancellable(["config", "--global", "--replace-all", "credential.helper", first], environment: environment, timeout: 10)
        try await GitRunner(workingDirectory: root)
            .runCancellable(["config", "--global", "--add", "credential.helper", storeHelper], environment: environment, timeout: 10)
        let target = try await destination("host.test", environment)
        let outcome = try await TokenSaving.save(username: "me", token: "tok", to: target, environment: environment)
        XCTAssertEqual(outcome, .savedBehindAnother(username: "old"))
    }

    func testNewlinesAreRefused() async throws {
        let environment = try isolated("[credential]\n\thelper = \(storeHelper)\n")
        let target = try await destination("host.test", environment)
        for (user, token) in [("me\nhost=evil.test", "t"), ("me", "a\nb"), ("", "t"), ("me", "  ")] {
            do {
                _ = try await TokenSaving.save(username: user, token: token, to: target, environment: environment)
                XCTFail("saved \(user.debugDescription)")
            } catch is TokenAddress.Invalid {}
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: saved.path))
    }
}
