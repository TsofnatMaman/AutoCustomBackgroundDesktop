import contextlib
import io
import json
import os
import runpy
import tempfile
import unittest
from pathlib import Path
from unittest import mock

SCRIPT = str(Path(__file__).resolve().parents[1] / "scripts" / "sync_repo_metadata.py")
script = runpy.run_path(SCRIPT)
powershell_literal, sync_metadata = script["powershell_literal"], script["sync_metadata"]


class SyncRepoMetadataTests(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.root = Path(temp.name)
        (self.root / "Src").mkdir()
        self.config_path = self.root / "Src" / "config.json"
        self.install_path = self.root / "Src" / "install.ps1"
        self.config_path.write_text(
            '{"github": {"username": "old", "repository": "old", "branch": "main", "imageDir": "backgrounds"}}\n',
            encoding="utf-8-sig",
        )
        self.install_path.write_text(
            "$githubUsername = 'old'\n$githubRepoName = 'old'\n$githubBranchName = 'main'\nWrite-Output 'unchanged'\n",
            encoding="utf-8-sig",
        )

    def config(self):
        return json.loads(self.config_path.read_text(encoding="utf-8-sig"))

    def test_points_both_files_at_the_fork_and_branch(self):
        self.assertEqual(sync_metadata(self.root, "Owner/fork", "feat/event"), (True, True))
        self.assertEqual(self.config()["github"], {
            "username": "Owner", "repository": "fork", "branch": "feat/event", "imageDir": "backgrounds",
        })
        install = self.install_path.read_text(encoding="utf-8-sig")
        self.assertIn("$githubBranchName = 'feat/event'\n", install)
        self.assertIn("Write-Output 'unchanged'", install)
        self.assertEqual(sync_metadata(self.root, "Owner/fork", "feat/event"), (False, False))

    def test_branch_name_stays_a_literal(self):
        branch = "feat/a';$(Write-Output INJECTED);#\""
        sync_metadata(self.root, "Owner/fork", branch)
        install = self.install_path.read_text(encoding="utf-8-sig")
        self.assertIn("$githubBranchName = " + powershell_literal(branch) + "\n", install)
        self.assertEqual(install.count("$githubBranchName"), 1)
        self.assertEqual(self.config()["github"]["branch"], branch)

    def test_keeps_the_utf8_bom(self):
        sync_metadata(self.root, "A/B", "x")
        for path in (self.config_path, self.install_path):
            self.assertTrue(path.read_bytes().startswith(b"\xef\xbb\xbf"))

    def test_rejects_a_bad_repository_without_changes(self):
        original = self.config_path.read_bytes()
        with self.assertRaises(ValueError):
            sync_metadata(self.root, "no-slash", "main")
        self.assertEqual(self.config_path.read_bytes(), original)

    def test_rejects_a_bad_branch(self):
        for branch in ("", "a\nb", "a\rb"):
            with self.assertRaises(ValueError):
                sync_metadata(self.root, "A/B", branch)

    def test_rejects_an_install_script_without_the_lines_to_change(self):
        self.install_path.write_text("Write-Output 'unchanged'\n", encoding="utf-8-sig")
        with self.assertRaisesRegex(ValueError, "githubUsername"):
            sync_metadata(self.root, "A/B", "x")

    def test_runs_as_the_workflow_runs_it(self):
        self.addCleanup(os.chdir, os.getcwd())
        os.chdir(self.root)
        output = io.StringIO()
        with mock.patch.dict(os.environ, GITHUB_REPOSITORY="A/B", GITHUB_REF_NAME="x"), contextlib.redirect_stdout(output):
            runpy.run_path(SCRIPT, run_name="__main__")
        self.assertEqual(self.config()["github"]["branch"], "x")
        self.assertIn("A/B @ x: config.json changed: True, install.ps1 changed: True", output.getvalue())
