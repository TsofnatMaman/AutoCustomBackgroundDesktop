"""Point Src/config.json and Src/install.ps1 at the repository and branch being built.

Run by .github/workflows/auto-update-config.yml, so a fork installs from itself. The
branch name is untrusted text, so it is written as a literal and never as code.
"""

import json
import os
import re
from pathlib import Path


def powershell_literal(value: str) -> str:
    """A single-quoted PowerShell string, which PowerShell does not expand."""
    return "'" + value.replace("'", "''") + "'"


def sync_metadata(root: Path, repository: str, branch: str) -> tuple[bool, bool]:
    """Updates both files; returns whether each one changed."""
    owner, _, name = repository.partition("/")
    if not owner or not name or "/" in name:
        raise ValueError("The repository must look like owner/name")
    if not branch or "\n" in branch or "\r" in branch:
        raise ValueError("The branch name must be a single non-empty line")

    config_path = root / "Src" / "config.json"
    config = json.loads(config_path.read_text(encoding="utf-8-sig"))
    wanted = {"username": owner, "repository": name, "branch": branch}
    config_changed = any(config["github"].get(key) != value for key, value in wanted.items())
    if config_changed:
        config["github"].update(wanted)
        config_path.write_text(json.dumps(config, ensure_ascii=False, indent=2) + "\n", encoding="utf-8-sig")

    install_path = root / "Src" / "install.ps1"
    before = install_path.read_text(encoding="utf-8-sig")
    after = before
    for variable, value in (("$githubUsername", owner), ("$githubRepoName", name), ("$githubBranchName", branch)):
        line = re.compile(r"^" + re.escape(variable) + r" *=.*$", re.MULTILINE)
        after, count = line.subn(lambda _: f"{variable} = {powershell_literal(value)}", after)
        if count != 1:
            raise ValueError(f"Expected one {variable} line in install.ps1, found {count}")
    if after != before:
        install_path.write_text(after, encoding="utf-8-sig")

    return config_changed, after != before


if __name__ == "__main__":
    repository, branch = os.environ["GITHUB_REPOSITORY"], os.environ["GITHUB_REF_NAME"]
    config_changed, install_changed = sync_metadata(Path("."), repository, branch)
    print(f"{repository} @ {branch}: config.json changed: {config_changed}, install.ps1 changed: {install_changed}")
