"""Reconcile Lemonade Halogen state files and ensure the Halogen backend/model are installed."""

from __future__ import annotations

import argparse
import json
import os
import stat
import subprocess
import sys
import tempfile
import time
import urllib.error
import urllib.request
from pathlib import Path
from typing import Any

OBSOLETE_MODELS = (
    "Qwen3.8-Flash-Next-Strata",
    "user.Qwen3.8-Flash-Next-Strata",
    "Qwen3.8-Flash-Next-Strata-Fallback",
    "user.Qwen3.8-Flash-Next-Strata-Fallback",
    "Qwen3.8-Flash-Next-Halogen",
    "user.Qwen3.8-Flash-Next-Halogen",
)

HALOGEN_ALIASES = {
    "Qwen3.8-Flash-Next-Strata": "Qwen3.8-Flash-Next-Halogen",
    "user.Qwen3.8-Flash-Next-Strata": "Qwen3.8-Flash-Next-Halogen",
}

DEFAULT_MODEL = "Qwen3.8-Flash-Next-Halogen"


def atomic_write_json(path: Path, data: Any, *, preserve_mode: bool = True) -> None:
    """Atomically write JSON to path, preserving existing permissions when present."""
    path.parent.mkdir(parents=True, exist_ok=True)
    mode = 0o644
    if preserve_mode and path.exists():
        mode = stat.S_IMODE(path.stat().st_mode)

    descriptor, temporary = tempfile.mkstemp(
        dir=path.parent, prefix=f".{path.name}.", suffix=".tmp"
    )
    temp_path = Path(temporary)
    try:
        os.fchmod(descriptor, mode)
        with os.fdopen(descriptor, "w", encoding="utf-8") as handle:
            json.dump(data, handle, indent=2)
            handle.write("\n")
            handle.flush()
            os.fsync(handle.fileno())
        os.replace(temp_path, path)
    finally:
        temp_path.unlink(missing_ok=True)


def load_json_object(path: Path) -> dict[str, Any]:
    """Read a JSON object from path."""
    parsed = json.loads(path.read_text(encoding="utf-8"))
    if not isinstance(parsed, dict):
        raise TypeError(f"{path}: expected JSON object")
    return parsed


def reconcile_state(default_cache_dir: Path) -> None:
    """Clean obsolete model/backend entries and enforce the Strata -> Halogen alias."""
    xdg_config = Path(os.environ.get("XDG_CONFIG_HOME") or (Path.home() / ".config"))
    config_dir = xdg_config / "lemonade"

    config_path = config_dir / "config.json"
    if config_path.is_file():
        config = load_json_object(config_path)
        halogen = config.get("halogen")
        if (
            isinstance(halogen, dict)
            and halogen.get("rocm_bin") == "/etc/lemonade/backends/halogen-rocm"
        ):
            del halogen["rocm_bin"]
        atomic_write_json(config_path, config)

    models_path = config_dir / "user_models.json"
    if models_path.is_file():
        models = load_json_object(models_path)
        for obsolete in OBSOLETE_MODELS:
            models.pop(obsolete, None)
        atomic_write_json(models_path, models)

    cache_dir = Path(os.environ.get("LEMONADE_CACHE_DIR") or default_cache_dir)
    aliases_path = cache_dir / "aliases.json"
    aliases: dict[str, Any] = (
        load_json_object(aliases_path) if aliases_path.is_file() else {}
    )
    aliases.update(HALOGEN_ALIASES)
    atomic_write_json(aliases_path, aliases)


def is_model_downloaded(port: int, model: str) -> bool:
    """Return whether Lemonade reports model as downloaded."""
    url = f"http://127.0.0.1:{port}/api/v1/models/{model}"
    try:
        with urllib.request.urlopen(url, timeout=10) as response:
            payload = json.loads(response.read().decode("utf-8"))
    except (urllib.error.URLError, json.JSONDecodeError):
        return False
    return isinstance(payload, dict) and bool(payload.get("downloaded"))


def bootstrap_halogen(
    *,
    port: int,
    model: str = DEFAULT_MODEL,
    max_attempts: int = 60,
    poll_interval_seconds: float = 2.0,
) -> None:
    """Wait for lemond, install the halogen:rocm backend, and pull the model if absent."""
    ready = False
    for attempt in range(max_attempts):
        probe = subprocess.run(
            ["lemonade", "status"],
            stdout=subprocess.DEVNULL,
            stderr=subprocess.DEVNULL,
            check=False,
        )
        if probe.returncode == 0:
            ready = True
            break
        if attempt + 1 < max_attempts:
            time.sleep(poll_interval_seconds)

    if not ready:
        subprocess.run(["lemonade", "status"], stdout=subprocess.DEVNULL, check=True)

    # The built-in model stays hidden until its guest backend is installed.
    subprocess.run(["lemonade", "backends", "install", "halogen:rocm"], check=True)
    if not is_model_downloaded(port, model):
        subprocess.run(["lemonade", "pull", model], check=True)


def main(argv: list[str] | None = None) -> int:
    """CLI entrypoint for halogen-reconcile-alias and lemond-halogen."""
    parser = argparse.ArgumentParser(description=__doc__)
    subparsers = parser.add_subparsers(dest="command", required=True)

    reconcile_parser = subparsers.add_parser("reconcile")
    reconcile_parser.add_argument("--default-cache-dir", type=Path, required=True)

    bootstrap_parser = subparsers.add_parser("bootstrap")
    bootstrap_parser.add_argument(
        "--port",
        type=int,
        default=int(os.environ.get("LEMONADE_PORT", "13305")),
    )
    bootstrap_parser.add_argument("--model", default=DEFAULT_MODEL)

    args = parser.parse_args(argv)
    try:
        if args.command == "reconcile":
            reconcile_state(args.default_cache_dir)
            return 0
        if args.command == "bootstrap":
            bootstrap_halogen(port=args.port, model=args.model)
            return 0
    except (
        OSError,
        TypeError,
        ValueError,
        json.JSONDecodeError,
        subprocess.SubprocessError,
    ) as err:
        print(f"halogen: {err}", file=sys.stderr)
        return 1
    return 1


if __name__ == "__main__":
    sys.exit(main())
