"""Reconcile Lemonade Halogen state, bootstrap images, and inject runtime tuning."""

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
from collections.abc import Callable, Mapping, Sequence
from dataclasses import dataclass, field
from pathlib import Path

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
HALOGEN_IMAGE_PREFIX = "ghcr.io/peonist-ai/halogen-flash-server"
IMAGE_PROBE_TIMEOUT_SECONDS = 15

# Global Podman options that consume a separate argument token before the subcommand.
GLOBAL_VALUE_FLAGS = frozenset(
    {
        "-c",
        "--cgroup-manager",
        "--conmon",
        "--connection",
        "--events-backend",
        "--hooks-dir",
        "--identity",
        "--log-level",
        "--module",
        "--network-cmd-path",
        "--network-config-dir",
        "--root",
        "--runroot",
        "--runtime",
        "--runtime-flag",
        "--storage-driver",
        "--storage-opt",
        "--tmpdir",
        "--url",
        "--volumepath",
    }
)

# `podman run` options that consume a separate argument token before the image operand.
RUN_VALUE_FLAGS = frozenset(
    {
        "-a",
        "--attach",
        "--add-host",
        "--annotation",
        "--arch",
        "--authfile",
        "--blkio-weight",
        "--cap-add",
        "--cap-drop",
        "--cgroup-conf",
        "--cgroup-parent",
        "--cgroupns",
        "--cgroups",
        "--cidfile",
        "--cpu-period",
        "--cpu-quota",
        "--cpu-rt-period",
        "--cpu-rt-runtime",
        "-c",
        "--cpu-shares",
        "--cpus",
        "--cpuset-cpus",
        "--cpuset-mems",
        "--device",
        "--device-cgroup-rule",
        "--device-read-bps",
        "--device-read-iops",
        "--device-write-bps",
        "--device-write-iops",
        "--dns",
        "--dns-option",
        "--dns-search",
        "--entrypoint",
        "-e",
        "--env",
        "--env-file",
        "--expose",
        "--gidmap",
        "--group-add",
        "--health-cmd",
        "--health-interval",
        "--health-on-failure",
        "--health-retries",
        "--health-start-period",
        "--health-startup-cmd",
        "--health-timeout",
        "-h",
        "--hostname",
        "--init-path",
        "--ip",
        "--ip6",
        "--ipc",
        "-l",
        "--label",
        "--label-file",
        "--log-driver",
        "--log-opt",
        "--mac-address",
        "-m",
        "--memory",
        "--memory-reservation",
        "--memory-swap",
        "--memory-swappiness",
        "--mount",
        "--name",
        "--network",
        "--network-alias",
        "--oom-score-adj",
        "--os",
        "--pid",
        "--pids-limit",
        "--platform",
        "--pod",
        "-p",
        "--publish",
        "--pull",
        "--restart",
        "--runtime",
        "--secret",
        "--security-opt",
        "--shm-size",
        "--stop-signal",
        "--stop-timeout",
        "--subgidname",
        "--subuidname",
        "--sysctl",
        "--timeout",
        "--tmpfs",
        "--tz",
        "--uidmap",
        "--ulimit",
        "-u",
        "--user",
        "--userns",
        "--uts",
        "--variant",
        "-v",
        "--volume",
        "--volumes-from",
        "-w",
        "--workdir",
    }
)


@dataclass(frozen=True)
class PodmanRewriteConfig:
    """Declarative runtime overrides injected into Lemonade's Halogen containers."""

    image_ref: str | None = None
    cache_dir_host: str | None = None
    extra_env: Mapping[str, str] = field(default_factory=dict)
    stop_timeout_seconds: int = 30

    @classmethod
    def from_json_file(cls, path: Path) -> PodmanRewriteConfig:
        raw = load_json_object(path)
        image_ref = raw.get("image_ref")
        cache_dir_host = raw.get("cache_dir_host")
        raw_env = raw.get("extra_env", {})
        stop_timeout = raw.get("stop_timeout_seconds", 30)
        if image_ref is not None and not isinstance(image_ref, str):
            raise TypeError(f"{path}: image_ref must be a string or null")
        if cache_dir_host is not None and not isinstance(cache_dir_host, str):
            raise TypeError(f"{path}: cache_dir_host must be a string or null")
        if not isinstance(raw_env, dict) or not all(
            isinstance(key, str) and isinstance(value, str)
            for key, value in raw_env.items()
        ):
            raise TypeError(f"{path}: extra_env must be a string-to-string mapping")
        if isinstance(stop_timeout, bool) or not isinstance(stop_timeout, int):
            raise TypeError(f"{path}: stop_timeout_seconds must be an integer")
        return cls(
            image_ref=image_ref,
            cache_dir_host=cache_dir_host,
            extra_env=dict(raw_env),
            stop_timeout_seconds=stop_timeout,
        )


def atomic_write_json(path: Path, data: object, *, preserve_mode: bool = True) -> None:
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
        temp_path.replace(path)
    finally:
        temp_path.unlink(missing_ok=True)


def load_json_object(path: Path) -> dict[str, object]:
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
    aliases: dict[str, object] = (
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


def probe_podman_image(real_podman: str, image_ref: str) -> bool:
    """Return whether image_ref exists in local Podman storage."""
    try:
        probe = subprocess.run(
            [real_podman, "image", "exists", image_ref],
            stdout=subprocess.DEVNULL,
            stderr=subprocess.PIPE,
            text=True,
            timeout=IMAGE_PROBE_TIMEOUT_SECONDS,
            check=False,
        )
    except subprocess.TimeoutExpired:
        print(
            f"halogen-podman: timed out probing {image_ref}; keeping caller image",
            file=sys.stderr,
        )
        return False
    if probe.returncode == 0:
        return True
    if probe.returncode != 1:
        detail = probe.stderr.strip() or f"exit {probe.returncode}"
        print(
            f"halogen-podman: image probe failed for {image_ref} ({detail}); "
            "keeping caller image",
            file=sys.stderr,
        )
    return False


def ensure_podman_image(image_ref: str, *, podman_bin: str = "podman") -> None:
    """Pull image_ref into rootless Podman storage if it is not already present."""
    if not probe_podman_image(podman_bin, image_ref):
        subprocess.run([podman_bin, "pull", image_ref], check=True)


def bootstrap_halogen(
    *,
    port: int,
    model: str = DEFAULT_MODEL,
    image_ref: str | None = None,
    podman_bin: str = "podman",
    max_attempts: int = 60,
    poll_interval_seconds: float = 2.0,
) -> None:
    """Pull the pinned image, wait for lemond, install halogen:rocm, and pull model."""
    # Pull the pinned override before registering the backend or fetching the
    # 119 GB checkpoint so any first load immediately finds the pinned digest.
    if image_ref:
        ensure_podman_image(image_ref, podman_bin=podman_bin)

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


def _find_subcommand_index(args: Sequence[str]) -> int | None:
    """Return the index of the Podman subcommand, skipping leading global flags."""
    index = 0
    while index < len(args):
        token = args[index]
        if token == "--":
            return None
        if not token.startswith("-"):
            return index
        if token in GLOBAL_VALUE_FLAGS:
            index += 2
            continue
        index += 1
    return None


def _is_halogen_image_ref(token: str) -> bool:
    """Match the exact Halogen repository with optional tag or digest."""
    if token == HALOGEN_IMAGE_PREFIX:
        return True
    return token.startswith((f"{HALOGEN_IMAGE_PREFIX}:", f"{HALOGEN_IMAGE_PREFIX}@"))


def _find_run_image_operand(tail: Sequence[str]) -> tuple[int, int] | None:
    """Return (insert_offset, image_offset) in `podman run` tail if it runs Halogen."""
    index = 0
    while index < len(tail):
        token = tail[index]
        if token == "--":
            if index + 1 < len(tail) and _is_halogen_image_ref(tail[index + 1]):
                return (index, index + 1)
            return None
        if not token.startswith("-"):
            return (index, index) if _is_halogen_image_ref(token) else None
        if token in RUN_VALUE_FLAGS:
            index += 2
            continue
        index += 1
    return None


def _collect_existing_run_env_keys(args: Sequence[str]) -> set[str]:
    """Return environment variable names already passed to `podman run`."""
    keys: set[str] = set()
    index = 0
    while index < len(args):
        token = args[index]
        if token in ("-e", "--env") and index + 1 < len(args):
            keys.add(args[index + 1].split("=", 1)[0])
            index += 2
            continue
        if token.startswith("--env="):
            keys.add(token.removeprefix("--env=").split("=", 1)[0])
        elif token.startswith("-e="):
            keys.add(token.removeprefix("-e=").split("=", 1)[0])
        elif token.startswith("-e") and len(token) > 2:
            keys.add(token[2:].split("=", 1)[0])
        index += 1
    return keys


def _has_flag(args: Sequence[str], names: Sequence[str]) -> bool:
    for token in args:
        if token in names:
            return True
        if any(token.startswith(f"{name}=") for name in names):
            return True
    return False


def _has_memlock_ulimit(args: Sequence[str]) -> bool:
    for index, token in enumerate(args):
        if token == "--ulimit" and index + 1 < len(args):
            if args[index + 1].startswith("memlock="):
                return True
        elif token.startswith("--ulimit=memlock="):
            return True
    return False


def _mount_targets_cache(spec: str) -> bool:
    for field_entry in spec.split(","):
        key, sep, value = field_entry.partition("=")
        if sep and key in ("target", "dst", "destination") and value == "/cache":
            return True
    return False


def _volume_targets_cache(spec: str) -> bool:
    parts = spec.split(":")
    return len(parts) >= 2 and parts[1] == "/cache"


def _has_cache_mount(args: Sequence[str]) -> bool:
    for index, token in enumerate(args):
        if token in ("-v", "--volume") and index + 1 < len(args):
            if _volume_targets_cache(args[index + 1]):
                return True
        elif token.startswith("--volume=") and _volume_targets_cache(
            token.removeprefix("--volume=")
        ):
            return True
        elif token == "--mount" and index + 1 < len(args):
            if _mount_targets_cache(args[index + 1]):
                return True
        elif token.startswith("--mount=") and _mount_targets_cache(
            token.removeprefix("--mount=")
        ):
            return True
    return False


def _is_halogen_stop(subcommand_args: Sequence[str]) -> bool:
    return any(
        token.startswith("lemonade-") and "halogen" in token
        for token in subcommand_args
    )


def _rewrite_podman_stop(
    rewritten: list[str],
    subcommand_index: int,
    config: PodmanRewriteConfig,
) -> list[str]:
    tail = rewritten[subcommand_index + 1 :]
    if config.stop_timeout_seconds <= 0 or not _is_halogen_stop(tail):
        return rewritten

    updated_tail = list(tail)
    timeout_flags = ("-t", "--time", "--timeout")
    for index, token in enumerate(updated_tail):
        if token in timeout_flags and index + 1 < len(updated_tail):
            try:
                existing = int(updated_tail[index + 1])
            except ValueError:
                return rewritten
            if existing < config.stop_timeout_seconds:
                updated_tail[index + 1] = str(config.stop_timeout_seconds)
            return [*rewritten[: subcommand_index + 1], *updated_tail]
        for flag in timeout_flags:
            prefix = f"{flag}="
            if token.startswith(prefix):
                try:
                    existing = int(token.removeprefix(prefix))
                except ValueError:
                    return rewritten
                if existing < config.stop_timeout_seconds:
                    updated_tail[index] = f"{prefix}{config.stop_timeout_seconds}"
                return [*rewritten[: subcommand_index + 1], *updated_tail]

    return [
        *rewritten[: subcommand_index + 1],
        "-t",
        str(config.stop_timeout_seconds),
        *updated_tail,
    ]


def _rewrite_podman_run(
    rewritten: list[str],
    subcommand_index: int,
    config: PodmanRewriteConfig,
    *,
    image_exists: Callable[[str], bool],
    on_fallback: Callable[[str, str], None] | None = None,
) -> list[str]:
    tail = rewritten[subcommand_index + 1 :]
    operand = _find_run_image_operand(tail)
    if operand is None:
        return rewritten

    insert_offset, image_offset = operand
    insert_index = subcommand_index + 1 + insert_offset
    image_index = subcommand_index + 1 + image_offset
    run_flags = rewritten[subcommand_index + 1 : insert_index]
    injected: list[str] = []

    if not _has_flag(run_flags, ("--ipc",)):
        injected.append("--ipc=host")
    if not _has_memlock_ulimit(run_flags):
        injected.extend(["--ulimit", "memlock=-1:-1"])
    if config.cache_dir_host and not _has_cache_mount(run_flags):
        injected.extend(["-v", f"{config.cache_dir_host}:/cache:z"])

    existing_env_keys = _collect_existing_run_env_keys(run_flags)
    for key, value in config.extra_env.items():
        if key not in existing_env_keys:
            injected.extend(["--env", f"{key}={value}"])

    target_image = rewritten[image_index]
    # Keep Lemonade's own image if the pinned override has not been pulled yet so
    # `--pull=never` never blocks startup during a cold boot race.
    if config.image_ref:
        if image_exists(config.image_ref):
            target_image = config.image_ref
        elif on_fallback is not None:
            on_fallback(config.image_ref, target_image)

    return [
        *rewritten[:insert_index],
        *injected,
        *rewritten[insert_index:image_index],
        target_image,
        *rewritten[image_index + 1 :],
    ]


def rewrite_podman_args(
    args: Sequence[str],
    config: PodmanRewriteConfig,
    *,
    image_exists: Callable[[str], bool],
    on_fallback: Callable[[str, str], None] | None = None,
) -> list[str]:
    """Inject runtime flags and pinned image into Lemonade's Halogen Podman calls."""
    rewritten = list(args)
    subcommand_index = _find_subcommand_index(rewritten)
    if subcommand_index is None:
        return rewritten

    subcommand = rewritten[subcommand_index]
    if subcommand == "stop":
        return _rewrite_podman_stop(rewritten, subcommand_index, config)
    if subcommand == "run":
        return _rewrite_podman_run(
            rewritten,
            subcommand_index,
            config,
            image_exists=image_exists,
            on_fallback=on_fallback,
        )
    return rewritten


def _log_image_fallback(pinned: str, fallback: str) -> None:
    print(
        f"halogen-podman: pinned image {pinned} is not present locally; "
        f"starting {fallback} instead",
        file=sys.stderr,
    )


def run_podman_wrapper(argv: Sequence[str]) -> int:
    """Rewrite Halogen Podman invocations and exec the real podman binary."""
    parser = argparse.ArgumentParser(prog="halogen-podman", add_help=False)
    parser.add_argument("--real-podman", required=True)
    parser.add_argument("--config", type=Path, required=True)

    if "--" in argv:
        split_at = argv.index("--")
        wrapper_args = argv[:split_at]
        podman_args = argv[split_at + 1 :]
    else:
        wrapper_args = argv
        podman_args = []

    parsed = parser.parse_args(wrapper_args)
    config = PodmanRewriteConfig.from_json_file(parsed.config)
    rewritten = rewrite_podman_args(
        podman_args,
        config,
        image_exists=lambda ref: probe_podman_image(parsed.real_podman, ref),
        on_fallback=_log_image_fallback,
    )
    os.execv(parsed.real_podman, [parsed.real_podman, *rewritten])


def main(argv: list[str] | None = None) -> int:
    """CLI entrypoint for reconcile, bootstrap, and the Halogen Podman wrapper."""
    raw_argv = sys.argv[1:] if argv is None else argv
    if raw_argv and raw_argv[0] == "podman":
        try:
            return run_podman_wrapper(raw_argv[1:])
        except (OSError, TypeError, ValueError, json.JSONDecodeError) as err:
            print(f"halogen-podman: {err}", file=sys.stderr)
            return 1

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
    bootstrap_parser.add_argument("--image", default=None)
    bootstrap_parser.add_argument("--podman-bin", default="podman")

    args = parser.parse_args(raw_argv)
    try:
        if args.command == "reconcile":
            reconcile_state(args.default_cache_dir)
            return 0
        if args.command == "bootstrap":
            bootstrap_halogen(
                port=args.port,
                model=args.model,
                image_ref=args.image,
                podman_bin=args.podman_bin,
            )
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
