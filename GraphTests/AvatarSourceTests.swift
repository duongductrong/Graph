import XCTest
@testable import Graph

final class AvatarSourceTests: XCTestCase {
    func testNoReplyAddressesNameTheAccount() {
        XCTAssertEqual(AvatarSource.noReplyAvatarURL(email: "583231+octocat@users.noreply.github.com")?.absoluteString,
                       "https://avatars.githubusercontent.com/u/583231?s=96&v=4")
        XCTAssertEqual(AvatarSource.noReplyAvatarURL(email: "Octocat@users.noreply.github.com")?.absoluteString,
                       "https://github.com/octocat.png?size=96")
        XCTAssertNil(AvatarSource.noReplyAvatarURL(email: "octocat@example.com"))
        XCTAssertNil(AvatarSource.noReplyAvatarURL(email: "a/b@users.noreply.github.com"))
    }

    func testGitHubSlugFromRemoteURLs() {
        for url in ["https://github.com/octo/repo", "https://github.com/octo/repo.git",
                    "git@github.com:octo/repo.git", "ssh://git@github.com/octo/repo.git"] {
            XCTAssertEqual(AvatarSource.gitHubSlug(remoteURL: url), "octo/repo", url)
        }
        for url in ["https://gitlab.com/octo/repo.git", "git@example.com:octo/repo", "/tmp/repo",
                    "https://github.com/octo", "git@github.com:octo/../x", "file://github.com/octo/repo"] {
            XCTAssertNil(AvatarSource.gitHubSlug(remoteURL: url), url)
        }
    }

    func testOriginIsPreferred() {
        let remotes = [GitRemote(name: "fork", fetchURL: "git@github.com:me/repo.git", pushURL: ""),
                       GitRemote(name: "origin", fetchURL: "https://github.com/octo/repo.git", pushURL: "")]
        XCTAssertEqual(AvatarSource.gitHubSlug(remotes: remotes), "octo/repo")
    }

    func testGravatarHashesTheNormalizedEmail() {
        let url = AvatarSource.gravatarURL(email: "  Test@Example.com ")?.absoluteString
        XCTAssertEqual(url, "https://www.gravatar.com/avatar/973dfe463ec85785f5f95af5ba3906eedb2d931c24e69824a89ea65dba4e813b?s=96&d=404")
    }

    func testAPIAvatarURLIsResizedAndRestrictedToGitHub() {
        XCTAssertEqual(AvatarSource.sizedAvatarURL("https://avatars.githubusercontent.com/u/1?v=4\n")?.absoluteString,
                       "https://avatars.githubusercontent.com/u/1?v=4&s=96")
        XCTAssertNil(AvatarSource.sizedAvatarURL(""))
        XCTAssertNil(AvatarSource.sizedAvatarURL("https://example.com/a.png"))
    }

    func testPrepareRegistrationMergesCaseVariantsOfSameAuthorEmail() {
        let now = Date()
        let commits = [
            Commit(id: "3333333333333333333333333333333333333333", parents: [], authorName: "A", authorEmail: "Alice@Example.com", date: now, subject: "newest", body: ""),
            Commit(id: "2222222222222222222222222222222222222222", parents: [], authorName: "A", authorEmail: "alice@example.com", date: now, subject: "mid", body: ""),
            Commit(id: "1111111111111111111111111111111111111111", parents: [], authorName: "A", authorEmail: "  ALICE@example.com ", date: now, subject: "oldest", body: ""),
        ]
        let remotes = [GitRemote(name: "origin", fetchURL: "https://github.com/octo/repo.git", pushURL: "")]
        let batch = AvatarStore.prepareRegistration(commits: commits, remotes: remotes)
        XCTAssertEqual(batch?.slug, "octo/repo")
        XCTAssertEqual(batch?.entries.count, 1)
        XCTAssertEqual(batch?.entries.first?.key, "alice@example.com")
        XCTAssertEqual(
            batch?.entries.first?.hint.shas,
            ["1111111111111111111111111111111111111111", "3333333333333333333333333333333333333333"]
        )
    }

    @MainActor
    func testAvatarStoreDeduplicatesLoadsCachesImagesAndEvictsLRU() async throws {
        // Minimal valid 1x1 PNG
        let pngBase64 = "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII="
        let pngData = try XCTUnwrap(Data(base64Encoded: pngBase64))

        actor Counter {
            var calls: [String: Int] = [:]
            func record(_ email: String) -> Int {
                let next = (calls[email] ?? 0) + 1
                calls[email] = next
                return next
            }
            func count(for email: String) -> Int { calls[email] ?? 0 }
        }
        let counter = Counter()

        let store = AvatarStore(
            maxCachedImages: 2,
            maxCachedHints: 2,
            isEnabled: { true },
            allowLoadsInTests: true
        ) { email, _ in
            _ = await counter.record(email)
            if email.hasPrefix("miss") { return .missing }
            return .found(pngData)
        }

        // Duplicate requests while in-flight must coalesce into a single loader invocation.
        XCTAssertNil(store.image(for: "User1@Example.com"))
        XCTAssertNil(store.image(for: "user1@example.com"))
        for _ in 0..<100 where store.cachedImageCount < 1 {
            try await Task.sleep(for: .milliseconds(20))
        }
        XCTAssertNotNil(store.image(for: "user1@example.com"))
        let user1Calls = await counter.count(for: "user1@example.com")
        XCTAssertEqual(user1Calls, 1)

        // Definite miss must not re-query on subsequent calls.
        XCTAssertNil(store.image(for: "miss@example.com"))
        for _ in 0..<40 {
            let c = await counter.count(for: "miss@example.com")
            if c >= 1 { break }
            try await Task.sleep(for: .milliseconds(20))
        }
        try await Task.sleep(for: .milliseconds(50))
        XCTAssertNil(store.image(for: "miss@example.com"))
        try await Task.sleep(for: .milliseconds(50))
        let missCalls = await counter.count(for: "miss@example.com")
        XCTAssertEqual(missCalls, 1)

        // Load user2 and user3 -> maxCachedImages == 2 evicts least-recently-used user1.
        _ = store.image(for: "user2@example.com")
        for _ in 0..<100 where store.cachedImageCount < 2 {
            try await Task.sleep(for: .milliseconds(20))
        }
        // Touch user2 so user1 is oldest, then load user3.
        _ = store.image(for: "user2@example.com")
        _ = store.image(for: "user3@example.com")
        for _ in 0..<100 {
            let c3 = await counter.count(for: "user3@example.com")
            if c3 >= 1 && store.image(for: "user3@example.com") != nil { break }
            try await Task.sleep(for: .milliseconds(20))
        }
        XCTAssertEqual(store.cachedImageCount, 2)
        XCTAssertNotNil(store.image(for: "user2@example.com"))
    }

    @MainActor
    func testHintCapKeepsAuthorsFromNewestCommits() {
        let store = AvatarStore(maxCachedHints: 2)
        let now = Date()
        let commits = (1...3).map {
            Commit(id: String(repeating: "\($0)", count: 40), parents: [], authorName: "U\($0)",
                   authorEmail: "h\($0)@example.com", date: now.addingTimeInterval(-Double($0)), subject: "s", body: "")
        }
        store.register(commits: commits, remotes: [GitRemote(name: "origin", fetchURL: "https://github.com/o/r.git", pushURL: "")])
        XCTAssertEqual(store.cachedHintCount, 2)
        XCTAssertNotNil(store.hint(for: "h1@example.com"))
        XCTAssertNotNil(store.hint(for: "h2@example.com"))
        XCTAssertNil(store.hint(for: "h3@example.com"))
    }

    func testPruneExpiredCacheDeletesOnlyStaleAvatarFiles() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("graph-avatar-cache-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let staleImg = dir.appendingPathComponent("old.img")
        let staleMiss = dir.appendingPathComponent("old.miss")
        let freshImg = dir.appendingPathComponent("fresh.img")
        let keepOther = dir.appendingPathComponent("notes.txt")
        for u in [staleImg, staleMiss, freshImg, keepOther] {
            try Data("x".utf8).write(to: u)
        }
        let now = Date()
        let twentyDaysAgo = now.addingTimeInterval(-20 * 24 * 3600)
        try FileManager.default.setAttributes([.modificationDate: twentyDaysAgo], ofItemAtPath: staleImg.path)
        try FileManager.default.setAttributes([.modificationDate: twentyDaysAgo], ofItemAtPath: staleMiss.path)
        try FileManager.default.setAttributes([.modificationDate: twentyDaysAgo], ofItemAtPath: keepOther.path)

        AvatarLoader.pruneExpiredCache(in: dir, maxAge: 14 * 24 * 3600, now: now)
        XCTAssertFalse(FileManager.default.fileExists(atPath: staleImg.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: staleMiss.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: freshImg.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: keepOther.path))
    }

    func testGraphCLIEnclosingAppBundleResolutionFollowsSymlinks() {
        let resolved = GraphCLIParser.enclosingAppBundleURL(
            executablePath: "/usr/local/bin/graph",
            currentDirectory: "/Users/me"
        ) { path in
            path == "/usr/local/bin/graph" ? "/Applications/Graph.app/Contents/SharedSupport/graph" : nil
        }
        XCTAssertEqual(resolved?.path, "/Applications/Graph.app")

        let nested = GraphCLIParser.enclosingAppBundleURL(
            executablePath: "./bin/graph",
            currentDirectory: "/tmp/tools"
        ) { path in
            path == "/tmp/tools/bin/graph" ? "/Users/me/Applications/Dev/Graph.app/Contents/MacOS/Helpers/graph" : nil
        }
        XCTAssertEqual(nested?.path, "/Users/me/Applications/Dev/Graph.app")

        let nonBundle = GraphCLIParser.enclosingAppBundleURL(
            executablePath: "/usr/local/bin/graph",
            realpathResolver: { _ in "/usr/local/Cellar/graph/1.0/bin/graph" }
        )
        XCTAssertNil(nonBundle)
    }
}
