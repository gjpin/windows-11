#!/usr/bin/env python3
"""Update pinned dependency versions and SHA-256 checksums across repo scripts."""

from __future__ import annotations

import argparse
import hashlib
import json
import os
import re
import sys
import urllib.parse
import urllib.request
from pathlib import Path

SHA256_RE = re.compile(r"^[0-9a-f]{64}$")
COMMIT_RE = re.compile(r"^[0-9a-f]{40}$")
REPO_ROOT = Path(__file__).resolve().parent.parent


def fetch_bytes(url: str) -> bytes:
    headers = {"User-Agent": "windows-11-update-pins"}
    host = urllib.parse.urlparse(url).hostname
    if host == "api.github.com":
        token = os.environ.get("GITHUB_TOKEN") or os.environ.get("GH_TOKEN")
        if token:
            headers["Authorization"] = f"Bearer {token}"
        headers["Accept"] = "application/vnd.github+json"
    req = urllib.request.Request(url, headers=headers)
    with urllib.request.urlopen(req, timeout=60) as resp:
        return resp.read()


def fetch_json(url: str) -> dict:
    return json.loads(fetch_bytes(url).decode("utf-8"))


def validate_sha256(value: str, label: str) -> str:
    value = value.lower()
    if not SHA256_RE.match(value):
        raise RuntimeError(f"Invalid SHA-256 for {label}: {value!r}")
    return value


def get_release_asset_sha256(release: dict, asset_name: str) -> str:
    for asset in release.get("assets", []):
        if asset.get("name") == asset_name:
            digest = asset.get("digest") or ""
            if digest.startswith("sha256:"):
                return validate_sha256(digest.removeprefix("sha256:"), asset_name)
            data = fetch_bytes(asset["browser_download_url"])
            return validate_sha256(hashlib.sha256(data).hexdigest(), asset_name)
    raise RuntimeError(f"Asset {asset_name!r} not found in release {release.get('tag_name')!r}")


def replace_once(text: str, pattern: str, new_value: str, label: str) -> tuple[str, str]:
    regex = re.compile(pattern)
    matches = list(regex.finditer(text))
    if len(matches) != 1:
        raise RuntimeError(f"Expected exactly 1 match for {label}, found {len(matches)}")
    match = matches[0]
    old_value = match.group(2)
    replacement = match.group(1) + new_value + match.group(3)
    updated = regex.sub(lambda _: replacement, text, count=1)
    return updated, old_value


def update_nerd_fonts(setup_text: str) -> tuple[str, str | None]:
    release = fetch_json("https://api.github.com/repos/ryanoasis/nerd-fonts/releases/latest")
    tag = release["tag_name"]
    sha256 = get_release_asset_sha256(release, "CascadiaMono.zip")

    setup_text, old_tag = replace_once(
        setup_text,
        r"(\$nerdFontVersion = ')([^']+)(')",
        tag,
        "setup.ps1 $nerdFontVersion",
    )
    setup_text, old_sha = replace_once(
        setup_text,
        r"(\$nerdFontSha256 = ')([0-9a-fA-F]{64})(')",
        sha256,
        "setup.ps1 $nerdFontSha256",
    )
    if tag != old_tag or sha256 != old_sha.lower():
        return setup_text, f"- **Nerd Fonts (`CascadiaMono.zip`)**: `{old_tag}` → `{tag}` (`setup.ps1`)"
    return setup_text, None


def update_windows_display_manager(setup_text: str) -> tuple[str, str | None]:
    commit_data = fetch_json("https://api.github.com/repos/gjpin/WindowsDisplayManager/commits/main")
    commit = commit_data["sha"].lower()
    if not COMMIT_RE.match(commit):
        raise RuntimeError(f"Invalid commit SHA for WindowsDisplayManager: {commit!r}")
    archive_url = f"https://github.com/gjpin/WindowsDisplayManager/archive/{commit}.zip"
    sha256 = validate_sha256(hashlib.sha256(fetch_bytes(archive_url)).hexdigest(), "WindowsDisplayManager")

    setup_text, old_commit = replace_once(
        setup_text,
        r"(\$wdmCommit = ')([0-9a-fA-F]{40})(')",
        commit,
        "setup.ps1 $wdmCommit",
    )
    setup_text, old_sha = replace_once(
        setup_text,
        r"(\$wdmSha256 = ')([0-9a-fA-F]{64})(')",
        sha256,
        "setup.ps1 $wdmSha256",
    )
    if commit != old_commit.lower() or sha256 != old_sha.lower():
        return (
            setup_text,
            f"- **WindowsDisplayManager**: `{old_commit[:12]}` → `{commit[:12]}` (`setup.ps1`)",
        )
    return setup_text, None


def update_oh_my_posh(arch_text: str) -> tuple[str, str | None]:
    release = fetch_json("https://api.github.com/repos/JanDeDobbeleer/oh-my-posh/releases/latest")
    tag = release["tag_name"]
    amd64_sha = get_release_asset_sha256(release, "posh-linux-amd64")
    arm64_sha = get_release_asset_sha256(release, "posh-linux-arm64")
    theme_url = (
        f"https://raw.githubusercontent.com/JanDeDobbeleer/oh-my-posh/{tag}/themes/powerlevel10k_lean.omp.json"
    )
    theme_sha = validate_sha256(hashlib.sha256(fetch_bytes(theme_url)).hexdigest(), "powerlevel10k_lean.omp.json")

    arch_text, old_tag = replace_once(
        arch_text,
        r'(omp_version=")([^"]+)(")',
        tag,
        "wsl-arch-linux.sh omp_version",
    )
    arch_text, old_amd64 = replace_once(
        arch_text,
        r'(omp_asset="posh-linux-amd64"\r?\n\s*omp_sha256=")([0-9a-fA-F]{64})(")',
        amd64_sha,
        "wsl-arch-linux.sh omp_sha256 (amd64)",
    )
    arch_text, old_arm64 = replace_once(
        arch_text,
        r'(omp_asset="posh-linux-arm64"\r?\n\s*omp_sha256=")([0-9a-fA-F]{64})(")',
        arm64_sha,
        "wsl-arch-linux.sh omp_sha256 (arm64)",
    )
    arch_text, old_theme = replace_once(
        arch_text,
        r'(omp_theme_sha256=")([0-9a-fA-F]{64})(")',
        theme_sha,
        "wsl-arch-linux.sh omp_theme_sha256",
    )
    changed = (
        tag != old_tag
        or amd64_sha != old_amd64.lower()
        or arm64_sha != old_arm64.lower()
        or theme_sha != old_theme.lower()
    )
    if changed:
        return arch_text, f"- **oh-my-posh**: `{old_tag}` → `{tag}` (`wsl/wsl-arch-linux.sh`)"
    return arch_text, None


def update_fnm(ubuntu_text: str) -> tuple[str, str | None]:
    release = fetch_json("https://api.github.com/repos/Schniz/fnm/releases/latest")
    tag = release["tag_name"]
    amd64_sha = get_release_asset_sha256(release, "fnm-linux.zip")
    arm64_sha = get_release_asset_sha256(release, "fnm-arm64.zip")

    ubuntu_text, old_tag = replace_once(
        ubuntu_text,
        r'(fnm_version=")([^"]+)(")',
        tag,
        "wsl-ubuntu.sh fnm_version",
    )
    ubuntu_text, old_amd64 = replace_once(
        ubuntu_text,
        r'(fnm_asset="fnm-linux\.zip"\r?\n\s*fnm_sha256=")([0-9a-fA-F]{64})(")',
        amd64_sha,
        "wsl-ubuntu.sh fnm_sha256 (amd64)",
    )
    ubuntu_text, old_arm64 = replace_once(
        ubuntu_text,
        r'(fnm_asset="fnm-arm64\.zip"\r?\n\s*fnm_sha256=")([0-9a-fA-F]{64})(")',
        arm64_sha,
        "wsl-ubuntu.sh fnm_sha256 (arm64)",
    )
    changed = tag != old_tag or amd64_sha != old_amd64.lower() or arm64_sha != old_arm64.lower()
    if changed:
        return ubuntu_text, f"- **fnm**: `{old_tag}` → `{tag}` (`wsl/wsl-ubuntu.sh`)"
    return ubuntu_text, None


def main() -> int:
    parser = argparse.ArgumentParser(description="Update pinned dependency versions and SHA-256 hashes.")
    parser.add_argument("--summary-file", help="Optional path to write the Markdown update summary.")
    args = parser.parse_args()

    setup_path = REPO_ROOT / "setup.ps1"
    arch_path = REPO_ROOT / "wsl" / "wsl-arch-linux.sh"
    ubuntu_path = REPO_ROOT / "wsl" / "wsl-ubuntu.sh"

    with setup_path.open("r", encoding="utf-8", newline="") as f:
        setup_orig = f.read()
    with arch_path.open("r", encoding="utf-8", newline="") as f:
        arch_orig = f.read()
    with ubuntu_path.open("r", encoding="utf-8", newline="") as f:
        ubuntu_orig = f.read()

    notes: list[str] = []

    setup_new, note = update_nerd_fonts(setup_orig)
    if note:
        notes.append(note)
    setup_new, note = update_windows_display_manager(setup_new)
    if note:
        notes.append(note)

    arch_new, note = update_oh_my_posh(arch_orig)
    if note:
        notes.append(note)

    ubuntu_new, note = update_fnm(ubuntu_orig)
    if note:
        notes.append(note)

    if setup_new != setup_orig:
        with setup_path.open("w", encoding="utf-8", newline="") as f:
            f.write(setup_new)
    if arch_new != arch_orig:
        with arch_path.open("w", encoding="utf-8", newline="") as f:
            f.write(arch_new)
    if ubuntu_new != ubuntu_orig:
        with ubuntu_path.open("w", encoding="utf-8", newline="") as f:
            f.write(ubuntu_new)

    summary = "\n".join(notes) if notes else "All pinned dependencies are up to date."
    print(summary)
    if args.summary_file:
        Path(args.summary_file).write_text(summary + "\n", encoding="utf-8")
    return 0


if __name__ == "__main__":
    sys.exit(main())
