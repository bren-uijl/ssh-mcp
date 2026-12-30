import os
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path


ROOT = Path(__file__).resolve().parents[1]


class VerifyTests(unittest.TestCase):
    def run_verify(self, extra_env=None):
        with tempfile.TemporaryDirectory() as directory:
            config = Path(directory) / "config.toml"
            config.write_text("# test double ignores this file\n")
            env = os.environ.copy()
            if extra_env:
                env.update(extra_env)
            return subprocess.run(
                [
                    sys.executable,
                    str(ROOT / "verify.py"),
                    "--server",
                    f"{sys.executable} {ROOT / 'test' / 'mock_ssh_mcp.py'}",
                    "--config",
                    str(config),
                    "--timeout",
                    "5",
                ],
                capture_output=True,
                text=True,
                timeout=10,
                env=env,
            )

    def test_handshake_root_and_write_probe_succeed(self):
        result = self.run_verify()
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn("OK: MCP initialize", result.stdout)
        self.assertIn("OK: tools/list", result.stdout)
        self.assertIn("SSH-doel is root", result.stdout)
        self.assertIn("geschreven, teruggelezen en opgeruimd", result.stdout)

    def test_tool_error_is_not_reported_as_success(self):
        result = self.run_verify({"MOCK_SSH_MCP_FAIL": "1"})
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("FOUT:", result.stderr)

    def test_non_root_target_is_refused(self):
        result = self.run_verify({"MOCK_SSH_MCP_UID": "1000"})
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("SSH-doel is niet root", result.stderr)

    def test_unexpected_approval_is_declined(self):
        result = self.run_verify({"MOCK_SSH_MCP_ROGUE": "1"})
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("Onverwachte goedkeuringsvraag geweigerd", result.stderr)

    def test_missing_cleanup_confirmation_is_refused(self):
        result = self.run_verify({"MOCK_SSH_MCP_NO_CLEANUP": "1"})
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("opruimproef", result.stderr)


if __name__ == "__main__":
    unittest.main()
