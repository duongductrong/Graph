"""Unit tests for scripts/release/ai_notes.py, with a stand-in for the opencode executable."""

import contextlib
import io
import os
import shutil
import subprocess
import sys
import tempfile
import unittest
from unittest import mock

sys.path.insert(0, os.path.normpath(os.path.join(os.path.dirname(os.path.abspath(__file__)), "..")))
import ai_notes  # noqa: E402


class AINotesTestCase(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.mkdtemp(prefix="graph-ai-notes-test-")
        self.repo = os.path.join(self.tmp, "repo")
        self.out = os.path.join(self.repo, "release-notes", "1.0.0.md")
        os.makedirs(self.repo)
        self.git("init", "-q")
        self.commit("Graph/a.swift", "feat: Add blame\n\nCo-Authored-By: A <a@example.com>")
        self.commit("www/page.tsx", "feat: Add pricing page")

    def tearDown(self):
        shutil.rmtree(self.tmp, ignore_errors=True)

    def git(self, *args):
        subprocess.run(["git", "-C", self.repo, "-c", "user.name=t", "-c", "user.email=t@example.com",
                        "-c", "commit.gpgsign=false", *args], check=True, capture_output=True)

    def commit(self, path, message):
        full = os.path.join(self.repo, path)
        os.makedirs(os.path.dirname(full), exist_ok=True)
        with open(full, "a", encoding="utf-8") as fh:
            fh.write("x\n")
        self.git("add", "-A")
        self.git("commit", "-q", "-m", message)

    def run_main(self, reply):
        fake = os.path.join(self.tmp, "opencode")
        with open(fake, "w", encoding="utf-8") as fh:
            fh.write(f"#!/bin/sh\ncat <<'EOF'\n{reply}\nEOF\n")
        os.chmod(fake, 0o755)
        err = io.StringIO()
        with mock.patch.dict(os.environ, {"GRAPH_NOTES_COMMAND": fake}), contextlib.redirect_stderr(err):
            code = ai_notes.main(["--version", "1.0.0", "--repo", self.repo, "--out", self.out])
        return code, err.getvalue()

    def test_only_app_commits_are_sent_without_trailers(self):
        messages, prev = ai_notes.commits(self.repo, "1.0.0")
        self.assertIsNone(prev)
        self.assertEqual(messages, ["* feat: Add blame"])

    def test_writes_only_headings_and_bullets(self):
        code, err = self.run_main("Sure!\n```markdown\n### New\n* Blame view\n### Internal\n- secret\n```\nBye")
        self.assertEqual(code, 0, err)
        with open(self.out, encoding="utf-8") as fh:
            self.assertEqual(fh.read(), "### New\n\n- Blame view\n")

    def test_unusable_reply_writes_nothing(self):
        code, _ = self.run_main("I cannot help with that.")
        self.assertEqual(code, 1)
        self.assertFalse(os.path.exists(self.out))

    def test_never_overwrites_existing_notes(self):
        os.makedirs(os.path.dirname(self.out))
        with open(self.out, "w", encoding="utf-8") as fh:
            fh.write("mine\n")
        code, _ = self.run_main("### New\n- Other")
        self.assertEqual(code, 1)
        with open(self.out, encoding="utf-8") as fh:
            self.assertEqual(fh.read(), "mine\n")


if __name__ == "__main__":
    unittest.main()
