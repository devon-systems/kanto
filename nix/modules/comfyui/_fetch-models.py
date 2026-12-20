"""Download and verify ComfyUI model weights from a JSON manifest."""

from __future__ import annotations

import argparse
import hashlib
import json
import os
import re
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

SHA256_PATTERN = re.compile(r"^[0-9a-fA-F]{64}$")


def sha256_file(path: Path) -> str:
    """Compute the lowercase hex SHA-256 digest of a file."""
    with path.open("rb") as handle:
        return hashlib.file_digest(handle, "sha256").hexdigest()


def resolve_destination(models_dir: Path, directory: str, name: str) -> Path:
    """Resolve a model path while preventing traversal outside models_dir."""
    if "/" in name or "\\" in name or name in {"", ".", ".."}:
        raise ValueError(f"Invalid model filename: {name!r}")
    root = models_dir.resolve()
    parent = Path(os.path.normpath(root / directory))
    if not parent.is_relative_to(root):
        raise ValueError(f"Model path escapes {models_dir}: {directory}/{name}")
    return parent / name


def migrate_symlink(destination: Path, expected_sha256: str) -> bool:
    """Materialize a Nix-store symlink as a verified regular file."""
    descriptor, temporary = tempfile.mkstemp(
        dir=destination.parent, prefix=f".{destination.name}.", suffix=".part"
    )
    os.close(descriptor)
    temp_path = Path(temporary)
    try:
        shutil.copyfile(destination, temp_path)
        temp_path.chmod(0o644)
        if sha256_file(temp_path).lower() != expected_sha256.lower():
            return False
        temp_path.replace(destination)
        return True
    finally:
        temp_path.unlink(missing_ok=True)


def download_file(url: str, partial: Path, *, resume: bool) -> None:
    """Download url to partial via curl, optionally resuming an existing partial."""
    command = [
        "curl",
        "--fail",
        "--location",
        "--silent",
        "--show-error",
        "--retry",
        "5",
        "--retry-delay",
        "5",
    ]
    if resume:
        command.extend(["--continue-at", "-"])
    command.extend(["--output", str(partial), url])
    subprocess.run(command, check=True)


def parse_manifest_entry(entry: dict[str, object]) -> tuple[str, str, str, str]:
    """Validate and extract (directory, name, url, sha256) from a manifest entry."""
    directory = entry.get("directory")
    name = entry.get("name")
    url = entry.get("url")
    expected_sha = entry.get("sha256")
    if (
        not isinstance(directory, str)
        or not isinstance(name, str)
        or not isinstance(url, str)
        or not isinstance(expected_sha, str)
        or not SHA256_PATTERN.fullmatch(expected_sha)
    ):
        raise ValueError(f"Invalid model manifest entry: {entry!r}")
    return directory, name, url, expected_sha


def _has_valid_existing_model(destination: Path, name: str, expected_sha: str) -> bool:
    """Return True if destination already exists and matches expected_sha."""
    if destination.is_symlink():
        if migrate_symlink(destination, expected_sha):
            return True
        print(
            f"Migrated symlink checksum mismatch for {name}; re-downloading",
            file=sys.stderr,
        )
        destination.unlink(missing_ok=True)
    elif destination.is_file():
        if sha256_file(destination).lower() == expected_sha.lower():
            return True
        print(
            f"Existing file checksum mismatch for {name}; re-downloading",
            file=sys.stderr,
        )
    return False


def fetch_model(models_dir: Path, entry: dict[str, object]) -> None:
    """Ensure a single manifest model is present and matches its SHA-256."""
    directory, name, url, expected_sha = parse_manifest_entry(entry)

    destination = resolve_destination(models_dir, directory, name)
    destination.parent.mkdir(parents=True, exist_ok=True)
    if _has_valid_existing_model(destination, name, expected_sha):
        return

    partial = destination.with_name(destination.name + ".part")
    had_partial = partial.is_file()
    print(f"Downloading {name}", flush=True)
    try:
        download_file(url, partial, resume=had_partial)
    except subprocess.CalledProcessError:
        if not had_partial:
            partial.unlink(missing_ok=True)
            raise
        # Recover cleanly if a stale partial caused HTTP 416 or resume failure.
        partial.unlink(missing_ok=True)
        download_file(url, partial, resume=False)
        had_partial = False

    if sha256_file(partial).lower() != expected_sha.lower():
        partial.unlink(missing_ok=True)
        if had_partial:
            print(
                f"Resumed download checksum mismatch for {name}; retrying fresh",
                file=sys.stderr,
            )
            download_file(url, partial, resume=False)
            if sha256_file(partial).lower() == expected_sha.lower():
                partial.replace(destination)
                return
            partial.unlink(missing_ok=True)
        raise ValueError(f"Checksum mismatch: {name}")

    partial.replace(destination)


def sync_manifest(manifest_path: Path, models_dir: Path) -> None:
    """Load manifest_path and ensure every declared model exists and verifies."""
    entries = json.loads(manifest_path.read_text(encoding="utf-8"))
    if not isinstance(entries, list):
        raise TypeError("Model manifest must be a JSON array")
    for entry in entries:
        if not isinstance(entry, dict):
            raise TypeError(f"Model manifest entry must be an object: {entry!r}")
        fetch_model(models_dir, entry)


def main(argv: list[str] | None = None) -> int:
    """CLI entrypoint for systemd comfyui-models.service."""
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("manifest", type=Path)
    parser.add_argument("models_directory", type=Path)
    args = parser.parse_args(argv)
    try:
        sync_manifest(args.manifest, args.models_directory)
    except (
        OSError,
        TypeError,
        ValueError,
        json.JSONDecodeError,
        subprocess.SubprocessError,
    ) as err:
        print(f"comfyui-fetch-models: {err}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
