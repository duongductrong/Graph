"""Notarization credential selection, without contacting Apple or reading real keys."""
import os
from pathlib import Path
import subprocess
import tempfile
import textwrap
import unittest

ROOT = Path(__file__).resolve().parents[3]
APPLE = {'APPLE_ID': 'dummy@example.invalid', 'APPLE_TEAM_ID': 'TESTTEAM00',
         'APPLE_APP_SPECIFIC_PASSWORD': 'dummy-app-password'}

class NotaryAuthTests(unittest.TestCase):
    def run_auth(self, values, ci=True):
        env = {'PATH': os.environ['PATH'], 'CI': 'true' if ci else 'false', **values}
        return subprocess.run(['bash', '-c',
            'source "$1"; configure_notary_auth; printf "%s\\n" "${notary_auth[@]}"',
            'test', str(ROOT / 'scripts/release/lib.sh')], env=env,
            capture_output=True, text=True)

    def test_ci_accepts_apple_id_without_asc(self):
        result = self.run_auth(APPLE)
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(result.stdout.splitlines(), ['--apple-id', APPLE['APPLE_ID'],
            '--team-id', APPLE['APPLE_TEAM_ID'], '--password', APPLE['APPLE_APP_SPECIFIC_PASSWORD']])
        self.assertEqual(result.stderr, '')

    def test_partial_apple_credentials_fail_without_leaking_password(self):
        result = self.run_auth({'APPLE_APP_SPECIFIC_PASSWORD': APPLE['APPLE_APP_SPECIFIC_PASSWORD']})
        self.assertNotEqual(result.returncode, 0)
        self.assertNotIn(APPLE['APPLE_APP_SPECIFIC_PASSWORD'], result.stdout + result.stderr)

    def test_apple_credentials_take_precedence_over_old_asc_configuration(self):
        result = self.run_auth({**APPLE, 'ASC_API_KEY_ID': 'old-partial-config'})
        self.assertEqual(result.returncode, 0)
        self.assertIn('--apple-id', result.stdout)

    def test_ci_accepts_existing_asc_key(self):
        with tempfile.NamedTemporaryFile() as key:
            key.write(b'dummy-key'); key.flush()
            result = self.run_auth({'ASC_API_KEY_PATH': key.name,
                'ASC_API_KEY_ID': 'test-key-id', 'ASC_API_ISSUER_ID': 'test-issuer'})
            self.assertEqual(result.returncode, 0, result.stderr)
            self.assertEqual(result.stdout.splitlines(), ['--key', key.name,
                '--key-id', 'test-key-id', '--issuer', 'test-issuer'])

    def test_missing_asc_key_file_fails(self):
        result = self.run_auth({'ASC_API_KEY_PATH': '/nonexistent/graph-test-key.p8',
            'ASC_API_KEY_ID': 'test-key-id', 'ASC_API_ISSUER_ID': 'test-issuer'})
        self.assertNotEqual(result.returncode, 0)

    def test_ci_cannot_fall_back_to_a_workstation_profile(self):
        self.assertNotEqual(self.run_auth({}).returncode, 0)

    def test_local_release_keeps_keychain_profile(self):
        result = self.run_auth({'GRAPH_NOTARY_PROFILE': 'dummy-profile'}, ci=False)
        self.assertEqual(result.returncode, 0)
        self.assertEqual(result.stdout.splitlines(), ['--keychain-profile', 'dummy-profile'])

    def check_workflow(self, extra):
        workflow = (ROOT / '.github/workflows/release.yml').read_text()
        step = workflow.split('      - name: Check secrets and variables\n', 1)[1].split('      - name: Checkout\n', 1)[0]
        script = textwrap.dedent(step.split('        run: |\n', 1)[1])
        env = {'PATH': os.environ['PATH'], 'DEVELOPER_ID_P12': 'dummy-cert',
            'DEVELOPER_ID_P12_PASSWORD': 'dummy-cert-password', 'SPARKLE_PRIVATE_KEY': 'dummy-sparkle',
            **dict.fromkeys(['APPLE_ID', 'APPLE_TEAM_ID', 'APPLE_APP_SPECIFIC_PASSWORD',
                            'ASC_API_KEY_P8', 'ASC_API_KEY_ID', 'ASC_API_ISSUER_ID'], ''), **extra}
        return subprocess.run(['bash', '-c', script], env=env, capture_output=True, text=True)

    def test_workflow_accepts_apple_without_asc(self):
        self.assertEqual(self.check_workflow(APPLE).returncode, 0)

    def test_workflow_rejects_partial_apple_credentials(self):
        result = self.check_workflow({'APPLE_APP_SPECIFIC_PASSWORD': 'dummy-sensitive'})
        self.assertNotEqual(result.returncode, 0)
        self.assertNotIn('dummy-sensitive', result.stdout + result.stderr)

    def test_workflow_still_accepts_asc(self):
        self.assertEqual(self.check_workflow({'ASC_API_KEY_P8': 'dummy-p8',
            'ASC_API_KEY_ID': 'dummy-id', 'ASC_API_ISSUER_ID': 'dummy-issuer'}).returncode, 0)
