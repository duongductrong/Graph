import XCTest
@testable import Graph

final class RemoteAccessTests: XCTestCase {
    private func failure(_ stderr: String) -> GitError.Failure { GitError(command: "x", status: 128, stderr: stderr).failure }

    func testAccessFailureClassification() {
        XCTAssertEqual(failure("git@github.com: Permission denied (publickey).\nfatal: Could not read from remote repository."), .sshKeyRejected)
        XCTAssertEqual(failure("No ED25519 host key is known for github.com and you have requested strict checking.\nHost key verification failed.\nfatal: Could not read from remote repository."), .hostKeyUnknown)
        XCTAssertEqual(failure("@    WARNING: REMOTE HOST IDENTIFICATION HAS CHANGED!     @\nHost key verification failed."), .hostKeyChanged)
        XCTAssertEqual(failure("ERROR: Repository not found.\nfatal: Could not read from remote repository."), .repositoryNotFound)
        XCTAssertEqual(failure("remote: Repository not found.\nfatal: repository 'https://github.com/a/b.git/' not found"), .repositoryNotFound)
        XCTAssertEqual(failure("ssh: connect to host example.com port 22: Operation timed out"), .network)
        XCTAssertEqual(failure("fatal: could not read Username for 'https://x': terminal prompts disabled"), .signInRequired)
        XCTAssertEqual(failure("remote: Invalid username or password.\nfatal: Authentication failed for 'https://x/'"), .authentication)
        XCTAssertEqual(failure("fatal: unable to access 'https://x/': The requested URL returned error: 403"), .accessDenied)
        XCTAssertTrue(GitError.Failure.sshKeyRejected.isAccess)
        XCTAssertFalse(GitError.Failure.network.isAccess)
    }

    func testCredentialsNeverSurviveInErrors() {
        let error = GitError(command: "clone -- https://me:s3cret@host/r.git /tmp/r", status: 128,
                             stderr: "fatal: unable to access 'https://ghp_abc123@host/r.git/'\nssh://git:hunter2@host/r")
        for text in [error.command, error.stderr, error.rawMessage] {
            for secret in ["s3cret", "ghp_abc123", "hunter2"] { XCTAssertFalse(text.contains(secret), text) }
        }
        XCTAssertEqual(RemoteURL.redactingCredentials(in: "ssh://git@host/r and git@host:o/r"), "ssh://git@host/r and git@host:o/r")
    }

    func testRemoteURLParsing() {
        XCTAssertEqual(RemoteURL("git@github.com:o/r.git")?.transport, .ssh)
        XCTAssertEqual(RemoteURL("ssh://git@host:2222/o/r")?.trustCommand, "ssh -T -p 2222 git@host")
        XCTAssertEqual(RemoteURL("work:o/r")?.trustCommand, "ssh -T work")
        XCTAssertEqual(RemoteURL("https://github.com/o/r")?.transport, .http)
        XCTAssertNil(RemoteURL("https://github.com/o/r")?.trustCommand)
        for incomplete in ["", "https://", "https://github.com", "/Users/me/repo", "../repo", "./a:b", "C:repo", "ext::sh -c x", "git@host:"] {
            XCTAssertNil(RemoteURL(incomplete), incomplete)
        }
        XCTAssertNil(RemoteURL("git@ho$(id)st:o/r")?.trustCommand)
        XCTAssertNil(RemoteURL("-oProxyCommand=x@host:o/r")?.trustCommand)
    }

    func testEmbeddedCredentialDetection() {
        let pair = EmbeddedCredential("https://me:tok@host:8443/o/r.git")
        XCTAssertEqual(pair?.username, "me")
        XCTAssertEqual(pair?.secret, "tok")
        XCTAssertEqual(pair?.host, "host:8443")
        XCTAssertEqual(pair?.cleanURL, "https://host:8443/o/r.git")
        XCTAssertEqual(EmbeddedCredential("https://ghp_abc@github.com/o/r")?.secret, "ghp_abc")
        XCTAssertNil(EmbeddedCredential("https://me@host/o/r"))
        XCTAssertNil(EmbeddedCredential("git@host:o/r"))

        // Email usernames containing an unencoded `@` must parse cleanly in RemoteURL and EmbeddedCredential.
        let emailRemote = RemoteURL("https://alice@example.com@gitlab.example.com:8443/org/repo.git")
        XCTAssertEqual(emailRemote?.transport, .http)
        XCTAssertEqual(emailRemote?.user, "alice@example.com")
        XCTAssertEqual(emailRemote?.host, "gitlab.example.com")
        XCTAssertEqual(emailRemote?.port, 8443)
        XCTAssertEqual(emailRemote?.path, "org/repo.git")

        let emailCred = EmbeddedCredential("https://alice@example.com:glpat-secret@gitlab.example.com:8443/org/repo.git")
        XCTAssertEqual(emailCred?.username, "alice@example.com")
        XCTAssertEqual(emailCred?.secret, "glpat-secret")
        XCTAssertEqual(emailCred?.host, "gitlab.example.com:8443")
        XCTAssertEqual(emailCred?.cleanURL, "https://gitlab.example.com:8443/org/repo.git")

        let readbackCred = EmbeddedCredential(
            url: "https://alice@example.com@gitlab.example.com/org/repo.git",
            username: "alice@example.com",
            secret: "pw"
        )
        XCTAssertEqual(readbackCred?.host, "gitlab.example.com")
        XCTAssertEqual(readbackCred?.path, "org/repo.git")
        XCTAssertEqual(readbackCred?.cleanURL, "https://gitlab.example.com/org/repo.git")
    }

    func testGitRunnerRunDataSupportsTaskCancellationAndLargeStdinEarlyExitWithoutSIGPIPE() async throws {
        let t = try await TempRepo()
        // 512 KB stdin piped to `git version` (which exits immediately without reading stdin) must not crash with SIGPIPE.
        let largeStdin = Data(repeating: 0x41, count: 512 * 1024)
        let versionData = try await t.git.runData(["--version"], stdin: largeStdin)
        let versionText = String(decoding: versionData, as: UTF8.self)
        XCTAssertTrue(versionText.contains("git version"), versionText)

        // Task cancellation on `GitRunner.run` / `runData` must terminate the spawned git child promptly.
        let start = Date()
        let task = Task {
            try await t.git.run(["-c", "alias.hang=!sleep 30", "hang"])
        }
        try await Task.sleep(for: .milliseconds(300))
        task.cancel()
        do {
            _ = try await task.value
            XCTFail("Expected CancellationError from cancelled GitRunner.run")
        } catch is CancellationError {}
        XCTAssertLessThan(Date().timeIntervalSince(start), 5.0)
    }

    func testCancellingGitRunDoesNotWaitForInheritedOutputPipes() async throws {
        let t = try await TempRepo()
        let marker = t.git.workingDirectory.appendingPathComponent(".git/pipe-parent")
        let task = Task {
            try await t.git.run(["-c", #"alias.hold-pipe=!/bin/sleep 6 & echo "$PPID" > .git/pipe-parent"#, "hold-pipe"])
        }
        defer { task.cancel() }

        // Wait for git to exit while the background child still has its output pipes.
        var gitExited = false
        for _ in 0..<100 {
            if let text = try? String(contentsOf: marker, encoding: .utf8),
               let pid = pid_t(text.trimmingCharacters(in: .whitespacesAndNewlines)), pid > 1,
               kill(pid, 0) == -1, errno == ESRCH {
                gitExited = true
                break
            }
            try await Task.sleep(for: .milliseconds(20))
        }
        XCTAssertTrue(gitExited, "Git should exit before the child releases its pipes")

        let started = ContinuousClock.now
        task.cancel()
        do {
            _ = try await task.value
            XCTFail("Expected CancellationError")
        } catch is CancellationError {}
        XCTAssertLessThan(started.duration(to: .now), .seconds(2))
    }

    func testSSHCommandRoundTripsThroughTheShell() async throws {
        let path = "/tmp/dir with space/it's $HOME `id`"
        let command = SSHKey.command(for: path)
        XCTAssertEqual(SSHKey.keyPath(fromCommand: command), path)
        XCTAssertNil(SSHKey.keyPath(fromCommand: "ssh -i ~/.ssh/x -F other"))
        let echoed = try await ProcessRunner.run(executable: "/bin/sh",
                                                 arguments: ["-c", "ssh() { printf '%s' \"$2\"; }; \(command)"],
                                                 environment: [:], timeout: 10)
        XCTAssertEqual(echoed.stdout, path)
    }

    func testKeyDiscoveryListsOnlyPrivateKeys() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("graph-keys-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        func write(_ name: String, _ text: String) throws {
            try text.write(to: dir.appendingPathComponent(name), atomically: true, encoding: .utf8)
        }
        try write("id_work", "-----BEGIN OPENSSH PRIVATE KEY-----\nx\n")
        try write("id_work.pub", "ssh-ed25519 AAAA me@work laptop\n")
        try write("config", "Host x\n")
        try write("known_hosts", "x ssh-ed25519 AAAA\n")
        let keys = SSHKey.discover(in: dir)
        XCTAssertEqual(keys.map(\.name), ["id_work"])
        XCTAssertEqual(keys.first?.comment, "me@work laptop")
    }

    func testRepositoryKeyChoiceIsSavedLocallyAndRemoved() async throws {
        let t = try await TempRepo()
        var choice = try await t.repo.sshKeyChoice()
        XCTAssertEqual(choice, .automatic)
        try await t.repo.setSSHKeyChoice(.key("/k/id a"))
        choice = try await t.repo.sshKeyChoice()
        XCTAssertEqual(choice, .key("/k/id a"))
        try await t.repo.setSSHKeyChoice(.custom("ssh -v"))
        choice = try await t.repo.sshKeyChoice()
        XCTAssertEqual(choice, .custom("ssh -v"))
        try await t.repo.setSSHKeyChoice(.automatic)
        try await t.repo.setSSHKeyChoice(.automatic)
        choice = try await t.repo.sshKeyChoice()
        XCTAssertEqual(choice, .automatic)
    }

    func testAccessCheckUsesTheGivenCommandAndReportsRejection() async throws {
        do {
            try await GitRepository.checkAccess(url: "git@example.invalid:o/r.git",
                                                sshCommand: "sh -c 'echo \"x: Permission denied (publickey).\" >&2; exit 255' x")
            XCTFail("expected rejection")
        } catch let e as GitError {
            XCTAssertEqual(e.failure, .sshKeyRejected, e.stderr)
        }
    }

    /// The hanging transport is git's child: stopping git alone would leave it holding the pipes.
    func testHungAccessCheckTimesOutAndCancelsPromptly() async throws {
        let hang = "sh -c 'sleep 30' x"
        var start = Date()
        do {
            try await GitRepository.checkAccess(url: "git@example.invalid:o/r.git", sshCommand: hang, timeout: 1)
            XCTFail("expected timeout")
        } catch ProcessRunError.timedOut {}
        XCTAssertLessThan(Date().timeIntervalSince(start), 8)

        start = Date()
        let task = Task { try await GitRepository.checkAccess(url: "git@example.invalid:o/r.git", sshCommand: hang) }
        try await Task.sleep(for: .seconds(1))
        task.cancel()
        do { try await task.value; XCTFail("expected cancellation") } catch is CancellationError {}
        XCTAssertLessThan(Date().timeIntervalSince(start), 8)
    }

    func testCloneProgressParsing() {
        XCTAssertEqual(CloneProgress.latest(in: "Receiving objects:  10% (1/10)\rReceiving objects:  45% (9/20), 1 MiB\r"),
                       CloneProgress(phase: "Receiving objects", fraction: 0.45))
        XCTAssertEqual(CloneProgress.latest(in: "remote: Compressing objects: 100% (3/3)")?.phase, "Compressing objects")
        XCTAssertNil(CloneProgress.latest(in: "Cloning into 'r'..."))
        XCTAssertEqual(CloneProgress.removing(from: "Receiving objects: 5% (1/20)\rfatal: early EOF\n"), "fatal: early EOF")
    }

    func testCloneSucceedsAndCancelledCloneLeavesNothing() async throws {
        let t = try await TempRepo()
        let copy = t.root.appendingPathComponent("copy")
        let repo = try await GitRepository.clone(remoteURL: t.dir.path, to: copy, sshKey: "/k/id work")
        let head = try await repo.headSHA()
        XCTAssertNotNil(head)
        let choice = try await repo.sshKeyChoice()
        XCTAssertEqual(choice, .key("/k/id work"))

        // A transport that never answers, set through the environment because clone has no repository yet.
        setenv("GIT_SSH_COMMAND", "sh -c 'sleep 30' x", 1)
        defer { unsetenv("GIT_SSH_COMMAND") }
        let target = t.root.appendingPathComponent("hung")
        let hung = Task { try await GitRepository.clone(remoteURL: "git@example.invalid:o/r.git", to: target) }
        try await Task.sleep(for: .seconds(1))
        let start = Date()
        hung.cancel()
        do { _ = try await hung.value; XCTFail("expected cancellation") } catch is CancellationError {}
        XCTAssertLessThan(Date().timeIntervalSince(start), 6)
        XCTAssertFalse(FileManager.default.fileExists(atPath: target.path))
    }

    @MainActor
    func testFailedFetchOffersAFixAndRetry() async throws {
        let t = try await TempRepo()
        try await t.g("remote", "add", "origin", "git@example.invalid:o/r.git")
        try await t.g("config", "core.sshCommand", "sh -c 'echo \"x: Permission denied (publickey).\" >&2; exit 255' x")
        let store = RepositoryStore(repo: t.repo)
        await store.reload()
        await store.fetch(remote: "origin")
        let toast = try XCTUnwrap(store.toast)
        XCTAssertEqual(toast.actions, [.chooseSSHKey, .retry, .showLog, .copyDetails])
        XCTAssertTrue(store.lastRemoteLog?.lines.contains { $0.contains("Permission denied") } == true)
        store.perform(.chooseSSHKey, from: toast)
        XCTAssertEqual(store.sshKeyRequest?.url, "git@example.invalid:o/r.git")
        XCTAssertNotNil(store.sshKeyRequest?.retry)
    }
}
