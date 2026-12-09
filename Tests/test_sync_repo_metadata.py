import json
import sys
import tempfile
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "scripts"))
from sync_repo_metadata import powershell_literal, sync_metadata  # noqa: E402


class SyncRepoMetadataTests(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.root = Path(temp.name)
        (self.root / "Src").mkdir()
        self.config_path = self.root / "Src" / "config.json"
        self.install_path = self.root / "Src" / "install.ps1"
        self.config_path.write_text(
            '{"github": {"username": "old", "repository": "old", "branch": "main", "imagePath": "backgrounds/1.jpg"}}\n',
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
            "username": "Owner", "repository": "fork", "branch": "feat/event", "imagePath": "backgrounds/1.jpg",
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


if __name__ == "__main__":
    unittest.main()
