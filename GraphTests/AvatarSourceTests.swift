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
}
