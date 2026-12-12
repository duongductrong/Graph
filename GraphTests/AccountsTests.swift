import XCTest
@testable import Graph

final class AccountsTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("graph-accounts-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: root) }

    /// A git that sees only `config` as the user's settings.
    private func isolated(_ config: String) throws -> [String: String] {
        let file = root.appendingPathComponent("gitconfig-\(UUID().uuidString)")
        try config.write(to: file, atomically: true, encoding: .utf8)
        return ["GIT_CONFIG_GLOBAL": file.path, "GIT_CONFIG_NOSYSTEM": "1"]
    }

    private func repository() async throws -> GitRepository {
        try await GitRepository.create(at: root.appendingPathComponent("repo-\(UUID().uuidString)"),
                                       initialBranch: "main", createReadme: false)
    }

    // MARK: - Reading git's settings

    /// The resolver has to agree with git itself, so each helper here writes its name down when git asks it.
    func testHelperOrderMatchesGit() async throws {
        let log = root.appendingPathComponent("asked")
        func helper(_ name: String) -> String { "\"!f() { echo \(name) >> '\(log.path)'; }; f\"" }
        let config = """
        [credential "https://specific.test"]
            helper = \(helper("early-specific"))
        [credential]
            helper = \(helper("general"))
        [credential "https://reset.test"]
            helper =
            helper = \(helper("after-reset"))
        [credential "https://*.wild.test"]
            helper = \(helper("wildcard"))
        [credential "https://port.test:8443"]
            helper = \(helper("port"))
        [credential "https://path.test/team"]
            helper = \(helper("path"))
        [credential "https://bob@user.test"]
            helper = \(helper("user"))
        [credential "bare.test"]
            helper = \(helper("bare"))
        [credential "http://plain.test"]
            helper = \(helper("plain"))
        [credential]
            helper = \(helper("late-general"))
        """
        let environment = try isolated(config)
        let entries = try await CredentialConfigEntry.read(in: root, environment: environment)

        let urls = ["https://specific.test/a.git", "https://other.test/a.git", "https://reset.test/a.git",
                    "https://a.wild.test/a.git", "https://a.b.wild.test/a.git", "https://wild.test/a.git",
                    "https://port.test:8443/a.git", "https://port.test/a.git", "https://path.test/team/a.git",
                    "https://path.test/teammate/a.git", "https://bob@user.test/a.git", "https://user.test/a.git",
                    "https://bare.test/a.git", "http://plain.test/a.git", "https://plain.test/a.git",
                    "https://specific.test:443/a.git", "https://SPECIFIC.test/a.git"]
        for url in urls {
            try? FileManager.default.removeItem(at: log)
            _ = try? await GitRunner(workingDirectory: root)
                .runCancellable(["credential", "fill"], stdin: "url=\(url)\n\n", environment: environment, timeout: 10)
            let asked = ((try? String(contentsOf: log, encoding: .utf8)) ?? "").split(separator: "\n").map(String.init)
            let predicted = CredentialHelper.effective(from: entries, url: try XCTUnwrap(URL(string: url)))
                .map { String($0.command.split(separator: " ")[3]) }
            XCTAssertEqual(predicted, asked, url)
        }
    }

    func testSetupOfGitHubCLILayout() async throws {
        let environment = try isolated("""
        [credential]
            helper = osxkeychain
            useHttpPath = true
        [credential "https://github.com"]
            helper =
            helper = !/opt/homebrew/bin/gh auth git-credential
        """)
        let entries = try await CredentialConfigEntry.read(in: root, environment: environment)
        XCTAssertTrue(entries.allSatisfy { $0.file?.hasPrefix(root.path) == true })

        let github = try XCTUnwrap(CredentialSetup(remoteURL: "https://github.com/me/repo.git", entries: entries, localUsername: nil))
        XCTAssertEqual(github.helpers.map(\.kind), [.gitHubCLI])
        XCTAssertTrue(github.isManagedByGitHubCLI)
        XCTAssertTrue(github.usesHttpPath)

        let other = try XCTUnwrap(CredentialSetup(remoteURL: "https://me:secret@example.com/repo.git", entries: entries, localUsername: nil))
        XCTAssertEqual(other.helpers.map(\.kind), [.keychain])
        XCTAssertEqual(other.url, "https://example.com/repo.git")
        XCTAssertEqual(other.urlUsername, "me")
        XCTAssertNil(CredentialSetup(remoteURL: "git@github.com:me/repo.git", entries: entries, localUsername: nil))

        let rules = AccountsOverview.rules(from: entries)
        XCTAssertEqual(rules.map(\.context), [nil, "https://github.com"])
        XCTAssertEqual(rules.map { $0.helpers.names }, ["macOS Keychain", "GitHub CLI"])
    }

    func testNoSettingsMeansNoHelpers() async throws {
        let entries = try await CredentialConfigEntry.read(in: root, environment: try isolated(""))
        XCTAssertEqual(entries, [])
    }

    func testUsernameIsSavedPerURLInTheRepository() async throws {
        let repo = try await repository()
        let environment = try isolated("[credential]\n\tusername = everyone\n")
        let url = "https://example.com/team/repo.git"

        try await repo.setCredentialUsername("work", for: url)
        var setup = try await repo.credentialSetup(for: url, environment: environment)
        XCTAssertEqual(setup?.localUsername, "work")
        XCTAssertEqual(setup?.username, "work")
        // git agrees.
        let answer = try await GitRunner(workingDirectory: repo.url)
            .runCancellable(["-c", "credential.helper=!f() { echo password=p; }; f", "credential", "fill"],
                            stdin: "url=\(url)\n\n", environment: environment, timeout: 10)
        XCTAssertTrue(answer.contains("username=work\n"), answer)

        try await repo.setCredentialUsername(nil, for: url)
        try await repo.setCredentialUsername("", for: url)
        setup = try await repo.credentialSetup(for: url, environment: environment)
        XCTAssertNil(setup?.localUsername)
        XCTAssertEqual(setup?.username, "everyone")
    }

    func testForgettingASavedSignIn() async throws {
        for useHttpPath in [true, false] {
            let repo = try await repository()
            let file = root.appendingPathComponent("store-\(useHttpPath)")
            let environment = try isolated("[credential]\n\thelper = store --file=\(file.path)\n\tuseHttpPath = \(useHttpPath)\n")
            let url = "https://example.com/team/repo.git"
            for user in ["me", "other"] {
                try await GitRunner(workingDirectory: repo.url)
                    .runCancellable(["credential", "approve"], stdin: "url=\(url)\nusername=\(user)\npassword=pw-\(user)\n\n",
                                    environment: environment, timeout: 10)
            }
            let gone = try await repo.forgetSignIn(for: url, username: "me", environment: environment)
            XCTAssertTrue(gone, "useHttpPath \(useHttpPath)")
            let left = try String(contentsOf: file, encoding: .utf8)
            XCTAssertFalse(left.contains("pw-me"))
            XCTAssertTrue(left.contains("pw-other"), "the other account stays")
        }
    }

    /// The confirmation has to name the user git will be asked to erase, saved here or not.
    func testForgetWarningNamesTheUserThatIsErased() async throws {
        let url = "https://example.com/team/repo.git"
        let global = try await CredentialConfigEntry.read(in: root, environment: try isolated("[credential]\n\thelper = osxkeychain\n\tusername = everyone\n"))
        let named = try XCTUnwrap(CredentialSetup(remoteURL: url, entries: global, localUsername: nil))
        XCTAssertEqual(named.username, "everyone")
        XCTAssertTrue(named.forgetWarning.contains("for the user everyone."), named.forgetWarning)

        let plain = try await CredentialConfigEntry.read(in: root, environment: try isolated("[credential]\n\thelper = osxkeychain\n"))
        let anyone = try XCTUnwrap(CredentialSetup(remoteURL: url, entries: plain, localUsername: nil))
        XCTAssertNil(anyone.username)
        XCTAssertTrue(anyone.forgetWarning.contains("may remove every sign-in"), anyone.forgetWarning)
        XCTAssertTrue(anyone.forgetWarning.contains("can't be undone"))
    }

    func testForgettingReportsAHelperThatKeepsTheSignIn() async throws {
        let repo = try await repository()
        let environment = try isolated("[credential]\n\thelper = \"!f() { test $1 = get && echo username=u && echo password=p; }; f\"\n")
        let gone = try await repo.forgetSignIn(for: "https://example.com/repo.git", username: nil, environment: environment)
        XCTAssertFalse(gone)
    }

    // MARK: - Cloning with an account

    func testCloneUsernameAppliesOnlyToHTTPURLsWithoutOne() {
        XCTAssertEqual(GitRepository.usernameConfig(" work ", for: "https://example.com/team/repo.git"),
                       ["credential.https://example.com/team/repo.git.username=work"])
        for url in ["https://me@example.com/team/repo.git", "git@example.com:team/repo.git", "/tmp/repo.git"] {
            XCTAssertEqual(GitRepository.usernameConfig("work", for: url), [], url)
        }
        XCTAssertEqual(GitRepository.usernameConfig("  ", for: "https://example.com/team/repo.git"), [])
    }

    func testCloneAsksForAUserNameOnlyWhereItWouldCount() async throws {
        let environment = try isolated("""
        [credential]
            helper = osxkeychain
            username = everyone
        [credential "https://github.com"]
            helper =
            helper = !gh auth git-credential
        """)
        let other = try await CredentialSetup.forClone(url: "https://example.com/repo.git", environment: environment)
        XCTAssertEqual(other?.asksForUsername, true)
        XCTAssertEqual(other?.username, "everyone")
        let github = try await CredentialSetup.forClone(url: "https://github.com/me/repo.git", environment: environment)
        XCTAssertEqual(github?.asksForUsername, false)
        XCTAssertEqual(github?.usesGitHubCLI, true)
        XCTAssertEqual(other?.usesGitHubCLI, false)
        let named = try await CredentialSetup.forClone(url: "https://me@example.com/repo.git", environment: environment)
        XCTAssertEqual(named?.asksForUsername, false)
        let ssh = try await CredentialSetup.forClone(url: "git@github.com:me/repo.git", environment: environment)
        XCTAssertNil(ssh)
    }

    // MARK: - Pinning a GitHub CLI account

    func testPinCommandRoundTripsAndRefusesUnsafeNames() throws {
        let pin = try XCTUnwrap(GitHubCLIPin(executable: "/opt/it's here/gh", host: "github.com", login: "work_corp-1"))
        XCTAssertEqual(GitHubCLIPin(command: pin.command), pin)
        XCTAssertNil(GitHubCLIPin(command: pin.command + "; rm -rf /"))
        XCTAssertNil(GitHubCLIPin(command: "!/opt/homebrew/bin/gh auth git-credential"))
        for login in ["", "-x", "a b", "a;b", "$(id)", "a'b", "a\nb"] {
            XCTAssertNil(GitHubCLIPin(executable: "/usr/bin/gh", host: "github.com", login: login), login)
        }
        for host in ["", "-h", "a b", "a'b", "a/b"] {
            XCTAssertNil(GitHubCLIPin(executable: "/usr/bin/gh", host: host, login: "me"), host)
        }
        XCTAssertNil(GitHubCLIPin(executable: "gh", host: "github.com", login: "me"), "needs a full path")
    }

    /// git against the user's usual layout: GitHub CLI answers for the host, one URL is pinned.
    func testPinDecidesTheAccountForItsURLOnly() async throws {
        let repo = try await repository()
        let environment = try isolated("""
        [credential]
            helper = "!f() { echo username=keychain; echo password=k; }; f"
        [credential "https://github.com"]
            helper =
            helper = "!f() { : gh auth git-credential; echo username=active; echo password=a; }; f"
        """)
        let url = "https://github.com/work/repo.git"
        let gh = try fakeCLI(#"[ "$*" = "auth token --hostname github.com --user work-me" ] && echo secret-work"#)
        let pin = try XCTUnwrap(GitHubCLIPin(executable: gh, host: "github.com", login: "work-me"))
        func answer(_ url: String) async throws -> String {
            try await GitRunner(workingDirectory: repo.url)
                .runCancellable(["credential", "fill"], stdin: "url=\(url)\n\n", environment: environment, timeout: 10)
        }

        try await repo.setCredentialUsername("stale", for: url)
        try await repo.setGitHubPin(pin, for: url)
        try await repo.setGitHubPin(pin, for: url)
        var setup = try await repo.credentialSetup(for: url, environment: environment)
        XCTAssertEqual(setup?.pinnedAccount, pin)
        XCTAssertEqual(setup?.localPin, pin)
        XCTAssertNil(setup?.localUsername)
        XCTAssertEqual(setup?.usesGitHubCLI, true)
        XCTAssertEqual(setup?.asksForUsername, false)
        XCTAssertEqual(setup?.helpers.names, "GitHub CLI as work-me")
        let pinned = try await answer(url)
        XCTAssertTrue(pinned.contains("username=work-me\npassword=secret-work\n"), pinned)
        let other = try await answer("https://github.com/personal/repo.git")
        XCTAssertTrue(other.contains("username=active\n"), other)
        let config = try String(contentsOf: repo.url.appendingPathComponent(".git/config"), encoding: .utf8)
        XCTAssertFalse(config.contains("secret-work"), "no token is written")

        try await repo.removeGitHubPin(for: url)
        setup = try await repo.credentialSetup(for: url, environment: environment)
        XCTAssertNil(setup?.pinnedAccount)
        XCTAssertEqual(setup?.isManagedByGitHubCLI, true)
        let after = try await answer(url)
        XCTAssertTrue(after.contains("username=active\n"), after)
    }

    /// A signed-out account answers nothing, so git moves on to asking rather than sending an empty password.
    func testPinStaysQuietWhenGitHubCLIFails() async throws {
        let repo = try await repository()
        let url = "https://github.com/work/repo.git"
        for script in ["echo 'no oauth token' >&2; exit 1", "exit 0"] {
            let pin = try XCTUnwrap(GitHubCLIPin(executable: try fakeCLI(script), host: "github.com", login: "gone"))
            try await repo.setGitHubPin(pin, for: url)
            do {
                let output = try await GitRunner(workingDirectory: repo.url)
                    .runCancellable(["-c", "core.askPass=", "credential", "fill"], stdin: "url=\(url)\n\n",
                                    environment: try isolated(""), timeout: 10)
                XCTFail(output)
            } catch let error as GitError {
                XCTAssertEqual(error.failure, .signInRequired, error.stderr)
            }
        }
    }

    func testPinningLeavesAHandWrittenHelperAlone() async throws {
        let repo = try await repository()
        let url = "https://github.com/work/repo.git"
        _ = try await repo.raw(["config", "--local", "credential.\(url).helper", "store"])
        let pin = try XCTUnwrap(GitHubCLIPin(executable: "/usr/bin/gh", host: "github.com", login: "me"))
        do {
            try await repo.setGitHubPin(pin, for: url)
            XCTFail("expected a refusal")
        } catch {}
        try await repo.removeGitHubPin(for: url)
        let kept = try await repo.raw(["config", "--local", "--get-all", "credential.\(url).helper"])
        XCTAssertEqual(kept, "store\n")
    }

    // MARK: - GitHub CLI

    /// A stand-in `gh` running `script`.
    private func fakeCLI(_ script: String) throws -> String {
        let file = root.appendingPathComponent("gh-\(UUID().uuidString)")
        try "#!/bin/sh\n\(script)\n".write(to: file, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: file.path)
        return file.path
    }

    func testGitHubAccountsAreListedEvenWhenOneFails() async throws {
        let json = #"{"hosts":{"github.com":[{"state":"success","active":true,"host":"github.com","login":"me","scopes":"repo"},{"state":"error","error":"HTTP 401","active":false,"host":"github.com","login":"work"}]}}"#
        let status = try await GitHubCLI.status(executable: try fakeCLI("echo '\(json)'; exit 1"))
        XCTAssertEqual(status.accounts(for: "gist.github.com").map(\.login), ["me", "work"])
        XCTAssertEqual(status.accounts(for: "github.com").map(\.isActive), [true, false])
        XCTAssertEqual(status.accounts(for: "github.com").map(\.problem), [nil, "HTTP 401"])
        XCTAssertEqual(status.accounts(for: "example.com"), [])
    }

    func testGitHubCLIProblemsAreNotReportedAsSignedOut() async throws {
        let old = try await GitHubCLI.status(executable: try fakeCLI("echo 'unknown flag: --json' >&2; exit 1"))
        guard case .unavailable(let why) = old else { return XCTFail("\(old)") }
        XCTAssertTrue(why.contains("Update"))
        let broken = try await GitHubCLI.status(executable: root.appendingPathComponent("missing").path)
        guard case .unavailable = broken else { return XCTFail("\(broken)") }
        let none = try await GitHubCLI.status(executable: try fakeCLI(#"echo '{"hosts":{}}'"#))
        XCTAssertEqual(none, .accounts([]))
    }

    func testSwitchingAccountNamesHostAndUser() async throws {
        let log = root.appendingPathComponent("args")
        try await GitHubCLI.switchAccount(host: "github.com", login: "work", executable: try fakeCLI("echo \"$@\" > '\(log.path)'"))
        XCTAssertEqual(try String(contentsOf: log, encoding: .utf8), "auth switch --hostname github.com --user work\n")
        do {
            try await GitHubCLI.switchAccount(host: "github.com", login: "x", executable: try fakeCLI("echo 'no such account' >&2; exit 1"))
            XCTFail("expected a failure")
        } catch {
            XCTAssertEqual(error.localizedDescription, "no such account")
        }
    }

    // MARK: - SSH agent

    func testAgentKeysAreReadFromARealAgent() async throws {
        let missing = try await SSHAgent.state(environment: ["SSH_AUTH_SOCK": root.appendingPathComponent("none").path])
        XCTAssertEqual(missing, .unreachable)

        // Socket paths are short-limited, so not under the long temporary directory.
        let socket = "/tmp/graph-agent-\(UUID().uuidString.prefix(8))"
        let agent = Process()
        agent.executableURL = URL(fileURLWithPath: "/usr/bin/ssh-agent")
        agent.arguments = ["-D", "-a", socket]
        agent.standardOutput = FileHandle.nullDevice
        let agentExited = XCTestExpectation(description: "SSH agent exits")
        agent.terminationHandler = { _ in agentExited.fulfill() }
        try agent.run()
        addTeardownBlock {
            if agent.isRunning { agent.terminate() }
            // An async test can resume on a different thread from the one that launched Process.
            // Wait asynchronously for its exit notification instead of blocking in waitUntilExit().
            await self.fulfillment(of: [agentExited], timeout: 5)
            unlink(socket)
        }
        for _ in 0..<100 where !FileManager.default.fileExists(atPath: socket) { try await Task.sleep(for: .milliseconds(20)) }
        let environment = ["SSH_AUTH_SOCK": socket]
        let empty = try await SSHAgent.state(environment: environment)
        XCTAssertEqual(empty, .keys([]))

        let key = root.appendingPathComponent("id_test").path
        for (tool, arguments) in [("/usr/bin/ssh-keygen", ["-q", "-t", "ed25519", "-N", "", "-C", "two words", "-f", key]),
                                  ("/usr/bin/ssh-add", ["-q", key])] {
            let result = try await ProcessRunner.run(executable: tool, arguments: arguments,
                                                     environment: environment, timeout: 20)
            XCTAssertEqual(result.status, 0, result.stderr)
        }
        guard case .keys(let keys) = try await SSHAgent.state(environment: environment) else { return XCTFail("no agent") }
        let fingerprint = try await SSHAgent.fingerprint(of: SSHKey(path: key))
        XCTAssertEqual(keys.map(\.fingerprint), [try XCTUnwrap(fingerprint)])
        XCTAssertEqual(keys.first?.comment, "two words")
        XCTAssertEqual(keys.first?.type, "ED25519")
    }

    // MARK: - From a failure

    @MainActor
    func testDeniedAccessOverHTTPSOffersAnotherAccount() async throws {
        let repo = try await repository()
        try await repo.addRemote(name: "origin", url: "https://example.invalid/team/repo.git")
        try await repo.addRemote(name: "ssh", url: "git@example.invalid:team/repo.git")
        let store = RepositoryStore(repo: repo)
        await store.reload()
        for stderr in ["fatal: unable to access: The requested URL returned error: 403",
                       "remote: Repository not found."] {
            let error = GitError(command: "fetch origin", status: 128, stderr: stderr)
            let toast = store.accessToast(for: error, remote: "origin", prefix: nil, retry: {})
            XCTAssertEqual(toast.actions.first, .chooseAccount, stderr)
            store.perform(.chooseAccount, from: toast)
            XCTAssertEqual(store.accountRequest?.url, "https://example.invalid/team/repo.git")
            XCTAssertNotNil(store.accountRequest?.retry)
            XCTAssertFalse(store.accessToast(for: error, remote: "ssh", prefix: nil, retry: {}).actions.contains(.chooseAccount))
        }
    }

    @MainActor
    func testDeniedPushOverSSHOffersAnotherKey() async throws {
        let repo = try await repository()
        try await repo.addRemote(name: "origin", url: "git@example.invalid:team/repo.git")
        let store = RepositoryStore(repo: repo)
        await store.reload()
        let error = GitError(command: "push origin main", status: 128,
                             stderr: "ERROR: Permission to team/repo.git denied to someone.\nfatal: Could not read from remote repository.")
        XCTAssertEqual(error.failure, .accessDenied)
        let toast = store.accessToast(for: error, remote: "origin", prefix: nil, retry: {})
        XCTAssertEqual(toast.actions, [.chooseSSHKey, .retry, .copyDetails])
        store.perform(.chooseSSHKey, from: toast)
        XCTAssertEqual(store.sshKeyRequest?.url, "git@example.invalid:team/repo.git")
        XCTAssertNotNil(store.sshKeyRequest?.retry)
    }
}
