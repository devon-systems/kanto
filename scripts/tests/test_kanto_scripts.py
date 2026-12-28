"""Unit tests for Kanto's Halogen reconciliation and Podman wrapper."""

import importlib.util
import json
import os
import stat
import sys
import tempfile
import unittest
from pathlib import Path
from types import ModuleType
from unittest.mock import patch

ROOT = Path(__file__).resolve().parents[2]


def load_module(name: str, path: Path) -> ModuleType:
    spec = importlib.util.spec_from_file_location(name, path)
    assert spec is not None and spec.loader is not None
    module = importlib.util.module_from_spec(spec)
    sys.modules[name] = module
    spec.loader.exec_module(module)
    return module


halogen = load_module("kanto_halogen", ROOT / "nix/modules/halogen/_halogen.py")


class HalogenUnitTests(unittest.TestCase):
    def test_reconcile_state_is_atomic_and_preserves_mode(self) -> None:
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            config_dir = root / "config/lemonade"
            cache_dir = root / "cache"
            config_dir.mkdir(parents=True)
            cache_dir.mkdir()

            settings = config_dir / "config.json"
            models = config_dir / "user_models.json"
            aliases = cache_dir / "aliases.json"
            settings.write_text(
                json.dumps(
                    {
                        "halogen": {"rocm_bin": "/etc/lemonade/backends/halogen-rocm"},
                        "max_loaded_models": 1,
                    }
                )
            )
            models.write_text(
                json.dumps(
                    {
                        "Qwen3.8-Flash-Next-Strata": {"recipe": "strata"},
                        "Qwen3.8-Flash-Next-Strata-Fallback": {"recipe": "strata"},
                        "roommate-model": {"recipe": "llamacpp"},
                    }
                )
            )
            aliases.write_text(json.dumps({"roommate": "roommate-model"}))
            models.chmod(0o600)
            aliases.chmod(0o600)

            with patch.dict(
                os.environ,
                {
                    "XDG_CONFIG_HOME": str(root / "config"),
                    "LEMONADE_CACHE_DIR": str(cache_dir),
                },
            ):
                halogen.reconcile_state(cache_dir)

            self.assertEqual(
                json.loads(settings.read_text()),
                {"halogen": {}, "max_loaded_models": 1},
            )
            self.assertEqual(
                json.loads(models.read_text()),
                {"roommate-model": {"recipe": "llamacpp"}},
            )
            self.assertEqual(
                json.loads(aliases.read_text())["Qwen3.8-Flash-Next-Strata"],
                "Qwen3.8-Flash-Next-Halogen",
            )
            self.assertEqual(stat.S_IMODE(models.stat().st_mode), 0o600)
            self.assertEqual(stat.S_IMODE(aliases.stat().st_mode), 0o600)

    def test_rewrite_podman_run_injects_flags_and_is_idempotent(self) -> None:
        pinned = "ghcr.io/peonist-ai/halogen-flash-server:0.25.0@sha256:abc123"
        config = halogen.PodmanRewriteConfig(
            image_ref=pinned,
            cache_dir_host="/var/lib/lemonade/halogen-cache",
            extra_env={
                "HALOGEN_CTX": "131072",
                "HALOGEN_KV_SLOTS": "8",
                "HALOGEN_WEIGHTS_LOCK": "1",
            },
            stop_timeout_seconds=30,
        )
        lemonade_argv = [
            "run",
            "--rm",
            "--init",
            "--name",
            "lemonade-13305-halogen-rocm-Qwen3.8-Flash-Next-Halogen",
            "--label",
            "ai.lemonade.recipe=halogen",
            "--cap-drop=all",
            "--security-opt=no-new-privileges",
            "--pull=never",
            "--network=lemonade-13305-halogen-rocm-Qwen3.8-Flash-Next-Halogen",
            "--device",
            "/dev/dri",
            "-v",
            "/var/lib/lemonade/models/v2.hgn:/mnt/models/v2.hgn:ro,z",
            "--env",
            "HOME=/tmp",
            "--env",
            "HALOGEN_CTX=262144",
            "-p",
            "127.0.0.1:8001:8001",
            "ghcr.io/peonist-ai/halogen-flash-server@sha256:old",
            "all",
        ]

        rewritten = halogen.rewrite_podman_args(
            lemonade_argv, config, image_exists=lambda ref: ref == pinned
        )
        self.assertEqual(rewritten[-2:], [pinned, "all"])
        self.assertIn("--ipc=host", rewritten)
        self.assertIn("memlock=-1:-1", rewritten)
        self.assertIn("/var/lib/lemonade/halogen-cache:/cache:z", rewritten)
        self.assertIn("HALOGEN_KV_SLOTS=8", rewritten)
        self.assertIn("HALOGEN_WEIGHTS_LOCK=1", rewritten)
        # Lemonade's own HALOGEN_CTX must not be overridden.
        self.assertIn("HALOGEN_CTX=262144", rewritten)
        self.assertNotIn("HALOGEN_CTX=131072", rewritten)

        # Re-applying the rewrite produces the exact same argv.
        self.assertEqual(
            halogen.rewrite_podman_args(
                rewritten, config, image_exists=lambda ref: ref == pinned
            ),
            rewritten,
        )

    def test_rewrite_podman_run_handles_separator_and_non_image_refs(self) -> None:
        pinned = "ghcr.io/peonist-ai/halogen-flash-server:0.25.0@sha256:abc123"
        config = halogen.PodmanRewriteConfig(
            image_ref=pinned,
            cache_dir_host="/var/lib/lemonade/halogen-cache",
            extra_env={"HALOGEN_KV_SLOTS": "8"},
        )

        # Non-Halogen container passing the Halogen repo string as a command arg
        # or flag value must pass through untouched.
        for passthrough in (
            [
                "run",
                "--rm",
                "busybox",
                "echo",
                "ghcr.io/peonist-ai/halogen-flash-server",
            ],
            [
                "run",
                "--entrypoint",
                "ghcr.io/peonist-ai/halogen-flash-server",
                "busybox",
            ],
            [
                "run",
                "ghcr.io/peonist-ai/halogen-flash-server-extra:latest",
            ],
        ):
            self.assertEqual(
                halogen.rewrite_podman_args(
                    passthrough, config, image_exists=lambda _ref: True
                ),
                passthrough,
            )

        # Injected flags must land before `--`, not after it.
        with_sep = [
            "run",
            "--rm",
            "--",
            "ghcr.io/peonist-ai/halogen-flash-server@sha256:old",
            "all",
        ]
        rewritten = halogen.rewrite_podman_args(
            with_sep, config, image_exists=lambda ref: ref == pinned
        )
        sep_index = rewritten.index("--")
        self.assertLess(rewritten.index("--ipc=host"), sep_index)
        self.assertEqual(rewritten[sep_index + 1 :], [pinned, "all"])

    def test_rewrite_podman_run_cache_mount_detection_is_exact(self) -> None:
        config = halogen.PodmanRewriteConfig(
            cache_dir_host="/var/lib/lemonade/halogen-cache",
        )
        image = "ghcr.io/peonist-ai/halogen-flash-server@sha256:old"

        # A prefix match like /cache-backup must NOT suppress the /cache bind.
        backup_mount = ["run", "-v", "/data:/cache-backup:ro", image]
        rewritten_backup = halogen.rewrite_podman_args(
            backup_mount, config, image_exists=lambda _ref: False
        )
        self.assertIn("/var/lib/lemonade/halogen-cache:/cache:z", rewritten_backup)

        # An explicit --mount targeting /cache MUST suppress a duplicate bind.
        explicit_mount = [
            "run",
            "--mount",
            "type=bind,source=/custom,target=/cache",
            image,
        ]
        rewritten_mount = halogen.rewrite_podman_args(
            explicit_mount, config, image_exists=lambda _ref: False
        )
        self.assertNotIn("/var/lib/lemonade/halogen-cache:/cache:z", rewritten_mount)

    def test_rewrite_podman_run_falls_back_with_notice_when_image_missing(self) -> None:
        original = "ghcr.io/peonist-ai/halogen-flash-server@sha256:old"
        pinned = "ghcr.io/peonist-ai/halogen-flash-server:0.25.0@sha256:new"
        config = halogen.PodmanRewriteConfig(
            image_ref=pinned,
            extra_env={"HALOGEN_KV_SLOTS": "8"},
        )
        notices: list[tuple[str, str]] = []
        rewritten = halogen.rewrite_podman_args(
            ["run", "--pull=never", original],
            config,
            image_exists=lambda _ref: False,
            on_fallback=lambda want, got: notices.append((want, got)),
        )
        self.assertEqual(rewritten[-1], original)
        self.assertIn("HALOGEN_KV_SLOTS=8", rewritten)
        self.assertEqual(notices, [(pinned, original)])

    def test_rewrite_podman_stop_raises_short_timeout_for_halogen(self) -> None:
        config = halogen.PodmanRewriteConfig(stop_timeout_seconds=30)
        container = "lemonade-13305-halogen-rocm-Qwen3.8-Flash-Next-Halogen"

        # Adds -t when omitted.
        self.assertEqual(
            halogen.rewrite_podman_args(
                ["stop", container], config, image_exists=lambda _ref: True
            ),
            ["stop", "-t", "30", container],
        )
        # Raises Lemonade's explicit `--time 10` and `--time=10` to 30.
        self.assertEqual(
            halogen.rewrite_podman_args(
                ["stop", "--time", "10", container],
                config,
                image_exists=lambda _ref: True,
            ),
            ["stop", "--time", "30", container],
        )
        self.assertEqual(
            halogen.rewrite_podman_args(
                ["stop", "--time=10", container],
                config,
                image_exists=lambda _ref: True,
            ),
            ["stop", "--time=30", container],
        )
        # Preserves an explicit timeout already at or above the floor.
        longer = ["stop", "--time", "45", container]
        self.assertEqual(
            halogen.rewrite_podman_args(longer, config, image_exists=lambda _ref: True),
            longer,
        )
        # Leaves non-Halogen containers and other subcommands untouched.
        for passthrough in (
            ["stop", "--time", "10", "unrelated-container"],
            ["ps", "--format", "{{.ID}}"],
        ):
            self.assertEqual(
                halogen.rewrite_podman_args(
                    passthrough, config, image_exists=lambda _ref: True
                ),
                passthrough,
            )

    def test_run_podman_wrapper_execs_real_binary(self) -> None:
        with tempfile.TemporaryDirectory() as directory:
            cfg_path = Path(directory) / "cfg.json"
            cfg_path.write_text(json.dumps({"stop_timeout_seconds": 30}))
            called: list[tuple[str, list[str]]] = []

            def fake_execv(path: str, args: list[str]) -> None:
                called.append((path, args))

            with patch.object(halogen.os, "execv", side_effect=fake_execv):
                halogen.run_podman_wrapper(
                    [
                        "--real-podman",
                        "/bin/real-podman",
                        "--config",
                        str(cfg_path),
                        "--",
                        "stop",
                        "--time",
                        "10",
                        "lemonade-13305-halogen-rocm-Qwen3.8-Flash-Next-Halogen",
                    ]
                )

            self.assertEqual(
                called,
                [
                    (
                        "/bin/real-podman",
                        [
                            "/bin/real-podman",
                            "stop",
                            "--time",
                            "30",
                            "lemonade-13305-halogen-rocm-Qwen3.8-Flash-Next-Halogen",
                        ],
                    )
                ],
            )

    def test_bootstrap_pulls_pinned_image_before_backend_and_model(self) -> None:
        calls: list[list[str]] = []

        def fake_run(cmd: list[str], **_kwargs: object) -> object:
            calls.append(list(cmd))

            class Result:
                returncode = 0
                stderr = ""

            if cmd[:3] == ["/bin/podman", "image", "exists"]:
                Result.returncode = 1
            return Result()

        with (
            patch.object(halogen.subprocess, "run", side_effect=fake_run),
            patch.object(halogen, "is_model_downloaded", return_value=False),
        ):
            halogen.bootstrap_halogen(
                port=13305,
                model="Qwen3.8-Flash-Next-Halogen",
                image_ref="ghcr.io/peonist-ai/halogen-flash-server:0.25.0@sha256:abc",
                podman_bin="/bin/podman",
            )

        self.assertEqual(
            calls,
            [
                [
                    "/bin/podman",
                    "image",
                    "exists",
                    "ghcr.io/peonist-ai/halogen-flash-server:0.25.0@sha256:abc",
                ],
                [
                    "/bin/podman",
                    "pull",
                    "ghcr.io/peonist-ai/halogen-flash-server:0.25.0@sha256:abc",
                ],
                ["lemonade", "status"],
                ["lemonade", "backends", "install", "halogen:rocm"],
                ["lemonade", "pull", "Qwen3.8-Flash-Next-Halogen"],
            ],
        )

    def test_rewrite_config_from_json_validates_schema(self) -> None:
        with tempfile.TemporaryDirectory() as directory:
            valid = Path(directory) / "valid.json"
            valid.write_text(
                json.dumps(
                    {
                        "image_ref": "ghcr.io/peonist-ai/halogen-flash-server:0.25.0",
                        "cache_dir_host": "/var/lib/lemonade/halogen-cache",
                        "extra_env": {"HALOGEN_KV_SLOTS": "8"},
                        "stop_timeout_seconds": 30,
                    }
                )
            )
            parsed = halogen.PodmanRewriteConfig.from_json_file(valid)
            self.assertEqual(parsed.stop_timeout_seconds, 30)
            self.assertEqual(parsed.extra_env["HALOGEN_KV_SLOTS"], "8")

            invalid = Path(directory) / "invalid.json"
            invalid.write_text(json.dumps({"stop_timeout_seconds": True}))
            with self.assertRaises(TypeError):
                halogen.PodmanRewriteConfig.from_json_file(invalid)


if __name__ == "__main__":
    unittest.main()
