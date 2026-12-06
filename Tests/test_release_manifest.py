"""Tests for the signed release manifest generator."""

import base64
import json
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import unittest

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "scripts"))
from release_manifest import assemble, build_payload  # noqa: E402

COMMIT = "a" * 40


class ManifestTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name)
        (self.root / "Src" / "Modules").mkdir(parents=True)
        (self.root / "Src" / "daily_run.ps1").write_text("run", encoding="utf-8")
        (self.root / "Src" / "Modules" / "A.psm1").write_text("mod", encoding="utf-8")
        (self.root / "Src" / "config.json").write_text("{}", encoding="utf-8")
        (self.root / "Src" / "icons").mkdir()
        (self.root / "Src" / "icons" / "x.ico").write_bytes(b"ico")
        (self.root / "Tests").mkdir()
        (self.root / "Tests" / "t.ps1").write_text("test", encoding="utf-8")

    def test_only_src_executables_are_listed(self):
        payload = json.loads(build_payload(self.root, COMMIT))
        self.assertEqual(sorted(payload["files"]), ["Src/Modules/A.psm1", "Src/daily_run.ps1"])
        self.assertEqual(payload["source_commit"], COMMIT)
        self.assertEqual(payload["version"], 1)

    def test_payload_is_deterministic_ascii(self):
        first = build_payload(self.root, COMMIT)
        self.assertEqual(first, build_payload(self.root, COMMIT))
        first.encode("ascii")

    def test_rejects_short_commit(self):
        with self.assertRaises(ValueError):
            build_payload(self.root, "abc123")

    @unittest.skipUnless(shutil.which("openssl"), "openssl not available")
    def test_signature_round_trip_with_openssl(self):
        key = self.root / "k.pem"
        pub = self.root / "pub.pem"
        subprocess.run(["openssl", "genpkey", "-algorithm", "RSA", "-pkeyopt", "rsa_keygen_bits:2048", "-out", str(key)], check=True, capture_output=True)
        subprocess.run(["openssl", "pkey", "-in", str(key), "-pubout", "-out", str(pub)], check=True, capture_output=True)
        payload_file = self.root / "payload.json"
        payload_text = build_payload(self.root, COMMIT)
        payload_file.write_bytes(payload_text.encode("ascii"))
        sig_file = self.root / "sig.bin"
        subprocess.run(["openssl", "dgst", "-sha256", "-sign", str(key), "-out", str(sig_file), str(payload_file)], check=True)

        manifest = json.loads(assemble(payload_text, sig_file.read_bytes()))
        restored = self.root / "restored.json"
        restored.write_bytes(manifest["payload"].encode("utf-8"))
        sig_restored = self.root / "sig2.bin"
        sig_restored.write_bytes(base64.b64decode(manifest["signature"]))
        ok = subprocess.run(["openssl", "dgst", "-sha256", "-verify", str(pub), "-signature", str(sig_restored), str(restored)], capture_output=True)
        self.assertEqual(ok.returncode, 0)

        restored.write_bytes(manifest["payload"].replace("Src/", "Src2/").encode("utf-8"))
        bad = subprocess.run(["openssl", "dgst", "-sha256", "-verify", str(pub), "-signature", str(sig_restored), str(restored)], capture_output=True)
        self.assertNotEqual(bad.returncode, 0)


if __name__ == "__main__":
    unittest.main()
