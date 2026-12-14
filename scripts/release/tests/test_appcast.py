"""Unit tests for scripts/release/appcast.py.

Run: python3 -I -m unittest discover scripts/release/tests
"""

import base64
import contextlib
import importlib.util
import io
import os
import plistlib
import shutil
import subprocess
import tempfile
import unittest
import xml.etree.ElementTree as ET

HERE = os.path.dirname(os.path.abspath(__file__))
SCRIPT = os.path.normpath(os.path.join(HERE, "..", "appcast.py"))
LIB_SH = os.path.normpath(os.path.join(HERE, "..", "lib.sh"))
REPO_APPCAST = os.path.normpath(os.path.join(HERE, "..", "..", "..", "appcast.xml"))

_spec = importlib.util.spec_from_file_location("graph_appcast", SCRIPT)
appcast = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(appcast)

BASE = "https://updates.example.com"
SIG = base64.b64encode(bytes(range(64))).decode()
SIG2 = base64.b64encode(bytes(reversed(range(64)))).decode()
NS = {"sparkle": appcast.SPARKLE_NS}

EMPTY_FEED = """<?xml version="1.0" encoding="utf-8"?>
<rss xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle" version="2.0">
  <channel>
    <title>Graph</title>
    <link>https://updates.example.com/appcast.xml</link>
    <description>Updates for Graph</description>
    <language>en</language>
  </channel>
</rss>
"""


def run(*argv):
    """Run main() capturing stdout/stderr; returns (code, stdout, stderr)."""
    out, err = io.StringIO(), io.StringIO()
    with contextlib.redirect_stdout(out), contextlib.redirect_stderr(err):
        code = appcast.main(list(argv))
    return code, out.getvalue(), err.getvalue()


class AppcastTestCase(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.mkdtemp(prefix="graph-appcast-test-")
        self.feed = os.path.join(self.tmp, "appcast.xml")
        with open(self.feed, "w", encoding="utf-8") as fh:
            fh.write(EMPTY_FEED)
        self.notes = os.path.join(self.tmp, "notes.html")
        with open(self.notes, "w", encoding="utf-8") as fh:
            fh.write(appcast.STYLE_BLOCK + "<ul><li>Faster scans</li></ul>")
        self.app = os.path.join(self.tmp, "Graph.app")
        os.makedirs(os.path.join(self.app, "Contents"))
        with open(os.path.join(self.app, "Contents", "Info.plist"), "wb") as fh:
            plistlib.dump({"LSMinimumSystemVersion": "26.4", "SUPublicEDKey": ""}, fh)

    def tearDown(self):
        shutil.rmtree(self.tmp, ignore_errors=True)

    def add(self, version, build, channel="stable", sig=SIG, **extra):
        argv = ["--appcast", self.feed, "add",
                "--version", version, "--build", str(build),
                "--url", f"{BASE}/releases/Graph-{version}.dmg",
                "--length", str(extra.pop("length", 1234)),
                "--ed-signature", sig, "--channel", channel,
                "--app", self.app, "--notes-html", self.notes,
                "--pub-date", "Sun, 29 Nov 2026 10:00:00 +0000",
                "--base-url", BASE]
        for k, v in extra.items():
            argv += [f"--{k.replace('_', '-')}", v]
        return run(*argv)

    def items(self):
        return ET.parse(self.feed).getroot().find("channel").findall("item")


class TestRepoFeed(AppcastTestCase):
    def test_repo_appcast_is_valid(self):
        base, feed = subprocess.check_output(
            ["bash", "-c", 'source "$1" && printf "%s\\n" "$GRAPH_DOWNLOAD_BASE_URL" "$GRAPH_FEED_URL"',
             "_", LIB_SH],
            text=True,
        ).splitlines()
        code, _, err = run("--appcast", REPO_APPCAST, "validate", "--base-url", base, "--feed-url", feed)
        self.assertEqual(code, 0, err)
        self.assertNotIn("warning:", err)

    def test_roundtrip_is_byte_identical(self):
        tree = appcast.load(self.feed)
        self.assertEqual(appcast.serialize(tree), EMPTY_FEED)


class TestAdd(AppcastTestCase):
    def test_add_stable_item(self):
        code, _, err = self.add("1.0.1", 2)
        self.assertEqual(code, 0, err)
        (item,) = self.items()
        self.assertEqual(item.find("title").text, "Version 1.0.1")
        self.assertIsNone(item.find("sparkle:channel", NS))
        self.assertEqual(item.find("sparkle:version", NS).text, "2")
        self.assertEqual(item.find("sparkle:shortVersionString", NS).text, "1.0.1")
        self.assertEqual(item.find("sparkle:minimumSystemVersion", NS).text, "26.4")
        self.assertEqual(item.find("pubDate").text, "Sun, 29 Nov 2026 10:00:00 +0000")
        enc = item.find("enclosure")
        self.assertEqual(enc.get("url"), f"{BASE}/releases/Graph-1.0.1.dmg")
        self.assertEqual(enc.get("length"), "1234")
        self.assertEqual(enc.get("{%s}edSignature" % appcast.SPARKLE_NS), SIG)
        self.assertIn("<li>Faster scans</li>", item.find("description").text)

    def test_add_beta_item_is_tagged_and_newest_first(self):
        self.assertEqual(self.add("1.0.1", 2)[0], 0)
        code, _, err = self.add("1.1.0-beta.1", 3, channel="beta", sig=SIG2)
        self.assertEqual(code, 0, err)
        first, second = self.items()
        self.assertEqual(first.find("sparkle:channel", NS).text, "beta")
        self.assertEqual(first.find("sparkle:version", NS).text, "3")
        self.assertEqual(second.find("sparkle:version", NS).text, "2")

    def test_output_keeps_namespace_and_cdata(self):
        self.add("1.0.1", 2)
        with open(self.feed, encoding="utf-8") as fh:
            text = fh.read()
        self.assertIn('xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle"', text)
        self.assertIn("<description><![CDATA[<style>", text)
        self.assertEqual(text.count("xmlns:sparkle="), 1)

    def test_refuses_duplicate_build(self):
        self.add("1.0.1", 2)
        code, _, err = self.add("1.0.2", 2)
        self.assertEqual(code, 1)
        self.assertIn("already in the appcast", err)

    def test_refuses_duplicate_version(self):
        self.add("1.0.1", 2)
        code, _, err = self.add("1.0.1", 5)
        self.assertEqual(code, 1)
        self.assertIn("already in the appcast", err)

    def test_refuses_build_not_greater_than_max(self):
        self.add("1.0.1", 5)
        code, _, err = self.add("1.0.2", 4)
        self.assertEqual(code, 1)
        self.assertIn("greater than the current max", err)

    def test_refuses_empty_or_bad_signature(self):
        code, _, err = self.add("1.0.1", 2, sig=" ")
        self.assertEqual(code, 1)
        self.assertIn("empty", err)
        code, _, err = self.add("1.0.1", 2, sig="bm90LTY0LWJ5dGVz")
        self.assertEqual(code, 1)
        self.assertIn("64 bytes", err)
        self.assertEqual(self.items(), [])

    def test_refuses_channel_version_mismatch(self):
        code, _, err = self.add("1.1.0-beta.1", 2, channel="stable")
        self.assertEqual(code, 1)
        code, _, err = self.add("1.1.0", 2, channel="beta")
        self.assertEqual(code, 1)

    def test_refuses_url_outside_base(self):
        code, _, err = run("--appcast", self.feed, "add", "--version", "1.0.1", "--build", "2",
                           "--url", "https://evil.example.net/Graph-1.0.1.dmg", "--length", "1",
                           "--ed-signature", SIG, "--channel", "stable", "--app", self.app,
                           "--base-url", BASE)
        self.assertEqual(code, 1)
        self.assertIn("not under", err)

    def test_localhost_http_only_with_localhost_base(self):
        argv = ["--appcast", self.feed, "add", "--version", "1.0.1", "--build", "2",
                "--url", "http://localhost:8000/releases/Graph-1.0.1.dmg", "--length", "1",
                "--ed-signature", SIG, "--channel", "stable", "--app", self.app]
        self.assertEqual(run(*argv, "--base-url", BASE)[0], 1)
        code, _, err = run(*argv, "--base-url", "http://localhost:8000")
        self.assertEqual(code, 0, err)
        self.assertEqual(run("--appcast", self.feed, "validate", "--base-url", "http://localhost:8000")[0], 0)
        self.assertEqual(run("--appcast", self.feed, "validate", "--base-url", BASE)[0], 1)

    def test_min_system_version_override(self):
        code, _, err = self.add("1.0.1", 2, min_system_version="26.5")
        self.assertEqual(code, 0, err)
        self.assertEqual(self.items()[0].find("sparkle:minimumSystemVersion", NS).text, "26.5")

    def test_failed_add_leaves_file_untouched(self):
        with open(self.feed, encoding="utf-8") as fh:
            before = fh.read()
        self.add("1.0.1", 2, sig="")
        with open(self.feed, encoding="utf-8") as fh:
            self.assertEqual(fh.read(), before)


class FeedHelpers(AppcastTestCase):
    def write(self, text):
        with open(self.feed, "w", encoding="utf-8") as fh:
            fh.write(text)

    def item_xml(self, build, version, channel="", sig=SIG, url=None, length="10"):
        url = url or f"{BASE}/releases/Graph-{version}.dmg"
        ch = f"<sparkle:channel>{channel}</sparkle:channel>" if channel else ""
        sig_attr = f' sparkle:edSignature="{sig}"' if sig is not None else ""
        return (f"<item><title>Version {version}</title>{ch}"
                f"<pubDate>Sun, 29 Nov 2026 10:00:00 +0000</pubDate>"
                f"<sparkle:version>{build}</sparkle:version>"
                f"<sparkle:shortVersionString>{version}</sparkle:shortVersionString>"
                f"<sparkle:minimumSystemVersion>26.4</sparkle:minimumSystemVersion>"
                f'<enclosure url="{url}" length="{length}" type="application/octet-stream"{sig_attr}/>'
                f"</item>")

    def feed_with(self, *item_xml):
        return EMPTY_FEED.replace("<language>en</language>", "<language>en</language>" + "".join(item_xml))

    def validate(self):
        return run("--appcast", self.feed, "validate", "--base-url", BASE)


class TestValidate(FeedHelpers):
    def test_valid_two_channel_feed(self):
        self.write(self.feed_with(self.item_xml(3, "1.1.0-beta.1", "beta"), self.item_xml(2, "1.0.1")))
        code, _, err = self.validate()
        self.assertEqual(code, 0, err)

    def test_malformed_xml(self):
        self.write("<rss><channel>")
        code, _, err = self.validate()
        self.assertEqual(code, 1)
        self.assertIn("not well-formed", err)

    def test_missing_namespace(self):
        self.write(EMPTY_FEED.replace(' xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle"', ""))
        code, _, err = self.validate()
        self.assertEqual(code, 1)
        self.assertIn("xmlns:sparkle", err)

    def test_duplicate_build(self):
        self.write(self.feed_with(self.item_xml(2, "1.0.2"), self.item_xml(2, "1.0.1")))
        code, _, err = self.validate()
        self.assertEqual(code, 1)
        self.assertIn("duplicate sparkle:version", err)

    def test_missing_signature(self):
        self.write(self.feed_with(self.item_xml(2, "1.0.1", sig=None)))
        code, _, err = self.validate()
        self.assertEqual(code, 1)
        self.assertIn("no sparkle:edSignature", err)

    def test_missing_length(self):
        self.write(self.feed_with(self.item_xml(2, "1.0.1", length="")))
        code, _, err = self.validate()
        self.assertEqual(code, 1)
        self.assertIn("length", err)

    def test_url_not_under_base(self):
        self.write(self.feed_with(self.item_xml(2, "1.0.1", url="https://elsewhere.example.org/x.dmg")))
        code, _, err = self.validate()
        self.assertEqual(code, 1)
        self.assertIn("is not under", err)

    def test_wrong_order(self):
        self.write(self.feed_with(self.item_xml(2, "1.0.1"), self.item_xml(3, "1.0.2")))
        code, _, err = self.validate()
        self.assertEqual(code, 1)
        self.assertIn("newest first", err)

    def test_beta_version_without_channel(self):
        self.write(self.feed_with(self.item_xml(2, "1.1.0-beta.1")))
        code, _, err = self.validate()
        self.assertEqual(code, 1)
        self.assertIn("missing <sparkle:channel>beta", err)

    def test_max_build_and_latest(self):
        self.write(self.feed_with(self.item_xml(4, "1.1.0-beta.2", "beta"),
                                  self.item_xml(3, "1.0.2"), self.item_xml(2, "1.0.1")))
        self.assertEqual(run("--appcast", self.feed, "max-build")[1].strip(), "4")
        out = run("--appcast", self.feed, "latest")[1].splitlines()
        self.assertEqual(out[0].split("\t")[:3], ["stable", "1.0.2", "3"])
        self.assertEqual(out[1].split("\t")[:3], ["beta", "1.1.0-beta.2", "4"])


class TestMerge(FeedHelpers):
    def test_merge_unions_and_sorts(self):
        other = os.path.join(self.tmp, "other.xml")
        self.write(self.feed_with(self.item_xml(2, "1.0.1")))
        with open(other, "w", encoding="utf-8") as fh:
            fh.write(self.feed_with(self.item_xml(3, "1.1.0-beta.1", "beta"), self.item_xml(2, "1.0.1")))
        self.assertEqual(run("--appcast", self.feed, "merge", "--check", other)[0], 3)
        code, _, err = run("--appcast", self.feed, "merge", other)
        self.assertEqual(code, 0, err)
        builds = [i.find("sparkle:version", NS).text for i in self.items()]
        self.assertEqual(builds, ["3", "2"])
        self.assertEqual(self.validate()[0], 0)
        self.assertEqual(run("--appcast", self.feed, "merge", "--check", other)[0], 0)

    def test_merge_conflict(self):
        other = os.path.join(self.tmp, "other.xml")
        self.write(self.feed_with(self.item_xml(2, "1.0.1")))
        with open(other, "w", encoding="utf-8") as fh:
            fh.write(self.feed_with(self.item_xml(2, "1.0.1", sig=SIG2)))
        code, _, err = run("--appcast", self.feed, "merge", other)
        self.assertEqual(code, 1)
        self.assertIn("differs", err)


class TestNotes(unittest.TestCase):
    def test_markdown(self):
        md = (
            "# Graph 1.2.0\n\n"
            "Some *intro* text with `code_value` and a [link](https://example.com/a?b=1&c=2).\n\n"
            "## Fixes\n"
            "- Fixed **crash** on `<launch>`\n"
            "* Second bullet\n"
            "  continued here\n\n"
            "1. first\n"
            "2. second\n"
            "[bad](javascript:alert(1))\n"
        )
        out = appcast.markdown_to_html(md)
        self.assertIn("<h2>Graph 1.2.0</h2>", out)
        self.assertIn("<h3>Fixes</h3>", out)
        self.assertIn("<em>intro</em>", out)
        self.assertIn("<code>code_value</code>", out)
        self.assertIn('<a href="https://example.com/a?b=1&amp;c=2">link</a>', out)
        self.assertIn("<li>Fixed <strong>crash</strong> on <code>&lt;launch&gt;</code></li>", out)
        self.assertIn("<li>Second bullet continued here</li>", out)
        self.assertIn("<ol>\n<li>first</li>\n<li>second</li>\n</ol>", out)
        self.assertNotIn("javascript:", out)

    def test_snake_case_is_not_emphasised(self):
        self.assertEqual(appcast.inline_md("use some_long_name here"), "use some_long_name here")

    def test_notes_file_and_git_fallback(self):
        tmp = tempfile.mkdtemp(prefix="graph-notes-test-")
        try:
            env = dict(os.environ, GIT_AUTHOR_NAME="t", GIT_AUTHOR_EMAIL="t@example.com",
                       GIT_COMMITTER_NAME="t", GIT_COMMITTER_EMAIL="t@example.com")

            def git(*a):
                subprocess.run(["git", "-C", tmp, *a], check=True, capture_output=True, env=env)

            git("init", "-q")
            git("commit", "-q", "--allow-empty", "-m", "feat: old feature")
            git("tag", "v1.0.0")
            git("commit", "-q", "--allow-empty", "-m", "feat: beta feature")
            git("commit", "-q", "--allow-empty", "-m", "chore(release): v1.1.0-beta.1")
            git("tag", "v1.1.0-beta.1")
            git("commit", "-q", "--allow-empty", "-m", "fix(scan): handle <empty> folders")
            git("commit", "-q", "--allow-empty", "-m", "Refine copy")

            out_file = os.path.join(tmp, "out.html")
            code, _, err = run("notes", "--version", "1.1.0", "--repo", tmp, "--out", out_file)
            self.assertEqual(code, 0, err)
            with open(out_file, encoding="utf-8") as fh:
                html_out = fh.read()
            self.assertTrue(html_out.startswith("<style>"))
            # stable diffs against the last *stable* tag: includes the beta feature
            self.assertIn("<li>Beta feature</li>", html_out)
            self.assertIn("<li>Handle &lt;empty&gt; folders</li>", html_out)
            self.assertIn("<li>Refine copy</li>", html_out)
            self.assertNotIn("chore(release)", html_out)
            self.assertNotIn("Old feature", html_out)

            # a beta diffs against the nearest tag
            _, out, _ = run("notes", "--version", "1.1.0-beta.2", "--repo", tmp)
            self.assertNotIn("Beta feature", out)
            self.assertIn("Refine copy", out)

            os.makedirs(os.path.join(tmp, "release-notes"))
            with open(os.path.join(tmp, "release-notes", "1.1.0.md"), "w", encoding="utf-8") as fh:
                fh.write("## Highlights\n- Hand-written note\n")
            _, out, err = run("notes", "--version", "1.1.0", "--repo", tmp)
            self.assertIn("<h3>Highlights</h3>", out)
            self.assertIn("<li>Hand-written note</li>", out)
            self.assertNotIn("Refine copy", out)
        finally:
            shutil.rmtree(tmp, ignore_errors=True)


class TestMarkdownNotesAndChangelog(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.mkdtemp(prefix="graph-mdnotes-test-")
        env = dict(os.environ, GIT_AUTHOR_NAME="t", GIT_AUTHOR_EMAIL="t@example.com",
                   GIT_COMMITTER_NAME="t", GIT_COMMITTER_EMAIL="t@example.com")

        def git(*a):
            return subprocess.run(["git", "-C", self.tmp, *a], check=True, capture_output=True,
                                  env=env, text=True).stdout.strip()

        self.git = git
        git("init", "-q")
        git("commit", "-q", "--allow-empty", "-m", "feat: old feature")
        git("tag", "v1.0.0")
        git("commit", "-q", "--allow-empty", "-m", "feat(scan): faster scans")
        git("commit", "-q", "--allow-empty", "-m", "fix: crash on empty folder")
        git("commit", "-q", "--allow-empty", "-m", "refactor: tidy scanner")
        git("commit", "-q", "--allow-empty", "-m", "feat!: new settings format")
        git("commit", "-q", "--allow-empty", "-m", "docs: release notes 1.1.0")
        git("commit", "-q", "--allow-empty", "-m", "Plain subject")

    def tearDown(self):
        shutil.rmtree(self.tmp, ignore_errors=True)

    def test_generated_sections_like_snapzy(self):
        code, out, err = run("notes-md", "--version", "1.1.0", "--repo", self.tmp)
        self.assertEqual(code, 0, err)
        self.assertIn("notes-md: from git log", err)
        self.assertRegex(out, r"### Breaking Changes\n- New settings format \([0-9a-f]+\)")
        self.assertRegex(out, r"### Features\n- Faster scans \([0-9a-f]+\)")
        self.assertRegex(out, r"### Bug Fixes\n- Crash on empty folder \([0-9a-f]+\)")
        self.assertRegex(out, r"### Chore\n- refactor: tidy scanner \([0-9a-f]+\)")
        self.assertIn("### Other Changes\n- Plain subject", out)
        self.assertNotIn("Old feature", out)
        self.assertNotIn("release notes", out)
        self.assertLess(out.index("Breaking"), out.index("### Features"))

    def test_notes_after_the_tag_exists_use_the_previous_tag(self):
        self.git("commit", "-q", "--allow-empty", "-m", "chore(release): v1.1.0")
        self.git("tag", "v1.1.0")
        _, out, _ = run("notes-md", "--version", "1.1.0", "--repo", self.tmp, "--ref", "v1.1.0")
        self.assertIn("Faster scans", out)
        self.assertNotIn("chore(release)", out)

    def test_hand_written_file_wins(self):
        os.makedirs(os.path.join(self.tmp, "release-notes"))
        with open(os.path.join(self.tmp, "release-notes", "1.1.0.md"), "w", encoding="utf-8") as fh:
            fh.write("### New\n- Hand-written\n")
        _, out, _ = run("notes-md", "--version", "1.1.0", "--repo", self.tmp)
        self.assertEqual(out, "### New\n- Hand-written\n")

    def test_changelog_insert_extract_and_duplicates(self):
        log = os.path.join(self.tmp, "CHANGELOG.md")
        notes = os.path.join(self.tmp, "n.md")
        with open(notes, "w", encoding="utf-8") as fh:
            fh.write("## Features\n- One\n")
        code, _, err = run("changelog", "--file", log, "--version", "1.0.0", "--notes", notes,
                           "--date", "2026-01-01")
        self.assertEqual(code, 0, err)
        with open(notes, "w", encoding="utf-8") as fh:
            fh.write("### Features\n- Two\n")
        run("changelog", "--file", log, "--version", "1.1.0", "--notes", notes, "--date", "2026-02-01")
        with open(log, encoding="utf-8") as fh:
            text = fh.read()
        self.assertTrue(text.startswith("# Changelog\n"))
        # newest first; level-2 headings in the body are demoted so entries stay parseable
        self.assertLess(text.index("## [1.1.0] - 2026-02-01"), text.index("## [1.0.0] - 2026-01-01"))
        self.assertIn("### Features\n- One", text)
        _, out, _ = run("changelog", "--file", log, "--version", "1.0.0", "--extract")
        self.assertEqual(out, "### Features\n- One\n")
        code, _, err = run("changelog", "--file", log, "--version", "1.1.0", "--notes", notes)
        self.assertEqual(code, 1)
        self.assertIn("already has an entry", err)
        code, _, _ = run("changelog", "--file", log, "--version", "9.9.9", "--extract")
        self.assertEqual(code, 1)


class TestEd25519(unittest.TestCase):
    # RFC 8032 section 7.1, TEST 1 and TEST 2
    VECTORS = [
        ("9d61b19deffd5a60ba844af492ec2cc44449c5697b326919703bac031cae7f60",
         "d75a980182b10ab7d54bfed3c964073a0ee172f3daa62325af021a68f707511a",
         "",
         "e5564300c360ac729086e2cc806e828a84877f1eb8e5d974d873e065224901555fb8821590a33bacc61e39701cf9b46bd25bf5f0595bbe24655141438e7a100b"),
        ("4ccd089b28ff96da9db6c346ec114e0f5b8a319f35aba624da8cf6ed4fb8a6fb",
         "3d4017c3e843895a92b70aa74d1b7ebc9c982ccf2ec4968cc0cd55f12af4660c",
         "72",
         "92a009a9f0d4cab8720e820b5f642540a2b27b5416503f8fb3762223ebdb69da085ac1e43e15996e458f3613d0f11d8c387b2eaeb4302aeeb00d291612bb0c00"),
    ]

    def test_rfc8032_vectors(self):
        for seed, pub, msg, sig in self.VECTORS:
            self.assertEqual(appcast.ed25519_public_from_seed(bytes.fromhex(seed)).hex(), pub)
            self.assertTrue(appcast.ed25519_verify_stream(bytes.fromhex(pub), bytes.fromhex(sig), [bytes.fromhex(msg)]))
            self.assertFalse(appcast.ed25519_verify_stream(bytes.fromhex(pub), bytes.fromhex(sig), [b"x"]))

    def test_public_key_from_key_file(self):
        seed, pub, _, _ = self.VECTORS[0]
        tmp = tempfile.mkdtemp(prefix="graph-key-test-")
        try:
            key = os.path.join(tmp, "k")
            with open(key, "w") as fh:
                fh.write(base64.b64encode(bytes.fromhex(seed)).decode() + "\n")
            code, out, _ = run("public-key", "--key-file", key)
            self.assertEqual(code, 0)
            self.assertEqual(base64.b64decode(out.strip()).hex(), pub)
            with open(key, "w") as fh:  # legacy 96-byte layout: private(64) + public(32)
                fh.write(base64.b64encode(b"\x01" * 64 + bytes.fromhex(pub)).decode())
            self.assertEqual(base64.b64decode(run("public-key", "--key-file", key)[1].strip()).hex(), pub)
            with open(key, "w") as fh:
                fh.write(base64.b64encode(b"short").decode())
            self.assertEqual(run("public-key", "--key-file", key)[0], 1)
        finally:
            shutil.rmtree(tmp, ignore_errors=True)

    def test_verify_signature_command_uses_app_key(self):
        seed, pub, msg, sig = self.VECTORS[1]
        tmp = tempfile.mkdtemp(prefix="graph-ed-test-")
        try:
            f = os.path.join(tmp, "Graph.dmg")
            with open(f, "wb") as fh:
                fh.write(bytes.fromhex(msg))
            app = os.path.join(tmp, "Graph.app")
            os.makedirs(os.path.join(app, "Contents"))
            with open(os.path.join(app, "Contents", "Info.plist"), "wb") as fh:
                plistlib.dump({"SUPublicEDKey": base64.b64encode(bytes.fromhex(pub)).decode()}, fh)
            sig_b64 = base64.b64encode(bytes.fromhex(sig)).decode()
            self.assertEqual(run("verify-signature", "--file", f, "--signature", sig_b64, "--app", app)[0], 0)
            with open(f, "ab") as fh:
                fh.write(b"tampered")
            self.assertEqual(run("verify-signature", "--file", f, "--signature", sig_b64, "--app", app)[0], 1)
            with open(os.path.join(app, "Contents", "Info.plist"), "wb") as fh:
                plistlib.dump({"SUPublicEDKey": ""}, fh)
            code, _, err = run("verify-signature", "--file", f, "--signature", sig_b64, "--app", app)
            self.assertEqual(code, 1)
            self.assertIn("no SUPublicEDKey", err)
        finally:
            shutil.rmtree(tmp, ignore_errors=True)


class SplitHostingTests(AppcastTestCase):
    """DMGs are GitHub release assets; the feed is a file in the same repository, on another host."""

    def test_link_is_the_feed_url_not_under_the_download_base(self):
        base = "https://github.com/o/r/releases/download"
        feed = "https://raw.githubusercontent.com/o/r/main/appcast.xml"
        code, _, err = run(
            "--appcast", self.feed, "add", "--version", "1.0.0", "--build", "2",
            "--url", f"{base}/v1.0.0/Graph-1.0.0.dmg", "--length", "1", "--ed-signature", SIG,
            "--channel", "stable", "--app", self.app, "--notes-html", self.notes,
            "--base-url", base, "--feed-url", feed)
        self.assertEqual(code, 0, err)
        self.assertEqual(ET.parse(self.feed).getroot().findtext("channel/link"), feed)
        code, _, err = run("--appcast", self.feed, "validate", "--base-url", base, "--feed-url", feed)
        self.assertEqual(code, 0, err)
        self.assertNotIn("warning", err)

if __name__ == "__main__":
    unittest.main()
