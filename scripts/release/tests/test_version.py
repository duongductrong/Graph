"""Tests for scripts/release/version.sh and the project-setting helpers in lib.sh.

Run: python3 -I -m unittest discover scripts/release/tests
"""

import os
import shutil
import subprocess
import tempfile
import unittest

HERE = os.path.dirname(os.path.abspath(__file__))
RELEASE_DIR = os.path.normpath(os.path.join(HERE, ".."))
VERSION_SH = os.path.join(RELEASE_DIR, "version.sh")
LIB_SH = os.path.join(RELEASE_DIR, "lib.sh")

YML = """name: Graph
settings:
  base:
    MARKETING_VERSION: "{version}"
    CURRENT_PROJECT_VERSION: "{build}"
targets:
  Graph:
    settings:
      base:
        GRAPH_UPDATE_FEED_URL: "https://updates.example.com/appcast.xml"
        SPARKLE_PUBLIC_ED_KEY: ""
"""

PBXPROJ = """\t\t\tbuildSettings = {{
\t\t\t\tCURRENT_PROJECT_VERSION = {build};
\t\t\t\tMARKETING_VERSION = {version};
\t\t\t\tGRAPH_UPDATE_FEED_URL = "https://updates.example.com/appcast.xml";
\t\t\t\tSPARKLE_PUBLIC_ED_KEY = "";
\t\t\t}};
"""


def quoted(value):
    return f'"{value}"' if "-" in value else value


class ProjectCase(unittest.TestCase):
    def setUp(self):
        self.repo = tempfile.mkdtemp(prefix="graph-version-test-")
        self.yml = os.path.join(self.repo, "project.yml")
        self.pbx = os.path.join(self.repo, "project.pbxproj")
        self.git("init", "--quiet")
        self.git("config", "user.email", "test@example.com")
        self.git("config", "user.name", "Test")
        self.write("1.0.0", 1)

    def tearDown(self):
        shutil.rmtree(self.repo, ignore_errors=True)

    def git(self, *args):
        subprocess.run(["git", "-C", self.repo, *args], check=True, capture_output=True)

    def write(self, version, build):
        with open(self.yml, "w") as fh:
            fh.write(YML.format(version=version, build=build))
        with open(self.pbx, "w") as fh:
            fh.write(PBXPROJ.format(version=quoted(version), build=build))

    def tag(self, name):
        self.git("add", "-A")
        self.git("commit", "--quiet", "--allow-empty", "-m", name)
        self.git("tag", name)

    def version(self, *args):
        result = subprocess.run(
            [VERSION_SH, "--project-yml", self.yml, "--pbxproj", self.pbx, "--repo", self.repo,
             "--appcast", os.path.join(self.repo, "missing.xml"), *args],
            capture_output=True, text=True, env={**os.environ, "CI": ""})
        values = dict(line.split("=", 1) for line in result.stdout.splitlines() if "=" in line)
        return result.returncode, values, result.stderr

    def read(self, path):
        with open(path) as fh:
            return fh.read()


class TestNextVersion(ProjectCase):
    def check(self, current, expected, *args):
        self.write(current, 1)
        code, values, err = self.version(*args)
        self.assertEqual(code, 0, err)
        self.assertEqual(values["version"], expected)

    def test_bumps(self):
        self.check("1.0.0", "1.0.1", "--bump", "patch", "--channel", "stable")
        self.check("1.0.1", "1.1.0", "--bump", "minor", "--channel", "stable")
        self.check("1.1.0", "2.0.0", "--bump", "major", "--channel", "stable")

    def test_beta_starts_and_continues(self):
        self.check("1.0.0", "1.1.0-beta.1", "--bump", "minor", "--channel", "beta")
        self.check("1.1.0-beta.1", "1.1.0-beta.2", "--bump", "patch", "--channel", "beta")

    def test_beta_promotes_to_stable(self):
        self.check("1.1.0-beta.2", "1.1.0", "--bump", "patch", "--channel", "stable")

    def test_exact_version_for_the_first_release(self):
        self.check("1.0.0", "1.0.0", "--version", "1.0.0", "--channel", "stable")
        self.check("1.0.0", "1.0.0-beta.1", "--version", "1.0.0", "--channel", "beta")

    def test_released_tag_is_refused(self):
        self.tag("v1.0.0")
        code, _, err = self.version("--version", "1.0.0", "--channel", "stable")
        self.assertNotEqual(code, 0)
        self.assertIn("already", err)

    def test_going_backwards_is_refused(self):
        self.tag("v2.0.0")
        code, _, err = self.version("--version", "1.5.0", "--channel", "stable")
        self.assertNotEqual(code, 0)
        self.assertIn("lower", err)

    def test_build_number_never_drops_below_a_tagged_one(self):
        self.write("1.0.0", 40)
        self.tag("v1.0.0")
        self.write("1.0.0", 3)
        code, values, err = self.version("--bump", "patch", "--channel", "stable")
        self.assertEqual(code, 0, err)
        self.assertEqual(values["build_number"], "41")


class TestWrite(ProjectCase):
    def test_writes_both_files_quoted_like_xcodegen(self):
        code, _, err = self.version("--bump", "minor", "--channel", "beta", "--write")
        self.assertEqual(code, 0, err)
        self.assertEqual(self.read(self.yml), YML.format(version="1.1.0-beta.1", build=2))
        self.assertEqual(self.read(self.pbx), PBXPROJ.format(version='"1.1.0-beta.1"', build=2))
        code, _, err = self.version("--bump", "patch", "--channel", "stable", "--write")
        self.assertEqual(code, 0, err)
        self.assertEqual(self.read(self.pbx), PBXPROJ.format(version="1.1.0", build=3))

    def test_setting_values_with_slashes_and_base64_characters(self):
        key = "ab+/CD//ef=" + "A" * 32 + "="
        for name, value in [("GRAPH_UPDATE_FEED_URL", "https://u.example.org/a/appcast.xml"),
                            ("SPARKLE_PUBLIC_ED_KEY", key)]:
            script = 'source "$1"; set_project_setting "$2" "$3" "$4" "$5"; yml_value "$2" "$4"; pbxproj_values "$2" "$5"'
            result = subprocess.run(["bash", "-c", script, "_", LIB_SH, name, value, self.yml, self.pbx],
                                    capture_output=True, text=True)
            self.assertEqual(result.returncode, 0, result.stderr)
            self.assertEqual(result.stdout.split(), [value, value])
            self.assertIn(f'{name}: "{value}"', self.read(self.yml))
            self.assertIn(f'{name} = "{value}";', self.read(self.pbx))


if __name__ == "__main__":
    unittest.main()
