"""Build and assemble the signed release manifest.

The manifest binds a source commit to the SHA-256 of every executable file
under Src/. The installer (which carries the public key) verifies the signature
and then installs exactly that commit, so a later push to the branch cannot
change what an existing installer downloads.

    build    -> payload.json   (deterministic, ASCII-only JSON text)
    (sign payload.json externally, e.g. openssl dgst -sha256 -sign key.pem)
    assemble -> release/manifest.json  ({"payload": "<text>", "signature": "<b64>"})
"""

import argparse
import base64
import hashlib
import json
from pathlib import Path
import re
import sys

EXECUTABLE_SUFFIXES = {".ps1", ".psm1", ".psd1", ".vbs", ".exe", ".dll", ".bat", ".cmd", ".js", ".wsf"}
SCAN_DIR = "Src"
MANIFEST_VERSION = 1


def collect_files(root: Path) -> dict:
    base = root / SCAN_DIR
    files = {}
    for path in sorted(base.rglob("*")):
        if path.is_file() and path.suffix.lower() in EXECUTABLE_SUFFIXES:
            rel = path.relative_to(root).as_posix()
            files[rel] = hashlib.sha256(path.read_bytes()).hexdigest()
    if not files:
        raise ValueError("No executable files found under Src/")
    return files


def build_payload(root: Path, commit: str) -> str:
    if not re.fullmatch(r"[0-9a-f]{40}", commit):
        raise ValueError("commit must be a full 40-character lowercase SHA")
    payload = {"version": MANIFEST_VERSION, "source_commit": commit, "files": collect_files(root)}
    # ASCII-only and key-sorted: the exact text is what gets signed.
    return json.dumps(payload, sort_keys=True, separators=(",", ":"), ensure_ascii=True)


def assemble(payload_text: str, signature: bytes) -> str:
    return json.dumps(
        {"payload": payload_text, "signature": base64.b64encode(signature).decode("ascii")},
        indent=2,
    ) + "\n"


def main(argv=None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    sub = parser.add_subparsers(dest="command", required=True)

    build = sub.add_parser("build")
    build.add_argument("--root", default=".")
    build.add_argument("--commit", required=True)
    build.add_argument("--out", required=True)

    asm = sub.add_parser("assemble")
    asm.add_argument("--payload", required=True)
    asm.add_argument("--sig", required=True)
    asm.add_argument("--out", required=True)

    args = parser.parse_args(argv)
    if args.command == "build":
        text = build_payload(Path(args.root), args.commit)
        Path(args.out).write_bytes(text.encode("ascii"))
    else:
        payload_text = Path(args.payload).read_bytes().decode("ascii")
        out = Path(args.out)
        out.parent.mkdir(parents=True, exist_ok=True)
        out.write_text(assemble(payload_text, Path(args.sig).read_bytes()), encoding="utf-8", newline="\n")
    return 0


if __name__ == "__main__":
    sys.exit(main())
