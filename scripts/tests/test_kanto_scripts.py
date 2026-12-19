"""Unit tests for Kanto's Halogen reconciliation and CI ROCm cache guard."""

import importlib.util
import json
import os
import stat
import subprocess
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

ROOT = Path(__file__).resolve().parents[2]


def load_module(name: str, path: Path):
    spec = importlib.util.spec_from_file_location(name, path)
    assert spec is not None and spec.loader is not None
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


halogen = load_module("kanto_halogen", ROOT / "nix/modules/_halogen.py")
ci_plan = load_module("kanto_ci_plan", ROOT / "scripts/ci-plan.py")
ci_paths = load_module("kanto_ci_paths", ROOT / "scripts/ci-paths.py")


class HalogenUnitTests(unittest.TestCase):
    def test_reconcile_state_is_atomic_and_preserves_mode(self):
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


class RocmCacheGuardTests(unittest.TestCase):
    def test_detects_uncached_rocm_outputs(self):
        drv_json = {
            "derivations": {
                "/nix/store/aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa-aotriton-0.13b.drv": {
                    "outputs": {
                        "out": {
                            "path": "/nix/store/bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb-aotriton-0.13b"
                        }
                    }
                },
                "/nix/store/cccccccccccccccccccccccccccccccc-python3.13-torch-2.8.drv": {
                    "outputs": {
                        "out": {
                            "path": "/nix/store/dddddddddddddddddddddddddddddddd-python3.13-torch-2.8"
                        }
                    }
                },
            }
        }

        def fake_run(cmd: list[str], **_kwargs):
            if cmd[:2] == ["nix", "eval"]:
                return subprocess.CompletedProcess(
                    cmd,
                    0,
                    stdout="/nix/store/00000000000000000000000000000000-vermilion.drv\n",
                )
            if cmd[:2] == ["nix-store", "--query"]:
                return subprocess.CompletedProcess(
                    cmd,
                    0,
                    stdout=(
                        "/nix/store/11111111111111111111111111111111-hello-1.0.drv\n"
                        "/nix/store/aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa-aotriton-0.13b.drv\n"
                        "/nix/store/cccccccccccccccccccccccccccccccc-python3.13-torch-2.8.drv\n"
                    ),
                )
            if cmd[:3] == ["nix", "derivation", "show"]:
                return subprocess.CompletedProcess(cmd, 0, stdout=json.dumps(drv_json))
            raise AssertionError(f"Unexpected command: {cmd}")

        with (
            patch.object(ci_plan.subprocess, "run", side_effect=fake_run),
            patch.object(
                ci_plan,
                "find_cache",
                side_effect=lambda p: None if "aotriton" in p else "cache.nixos.org",
            ),
        ):
            uncached = ci_plan.find_uncached_rocm_outputs("vermilion")

        self.assertEqual(
            uncached,
            ["/nix/store/bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb-aotriton-0.13b"],
        )


class CiPathsTests(unittest.TestCase):
    def test_skips_when_no_relevant_paths_changed(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            gh_output = root / "output.txt"
            gh_summary = root / "summary.txt"
            env = {
                "EVENT_NAME": "pull_request",
                "PR_BASE": "1" * 40,
                "GITHUB_OUTPUT": str(gh_output),
                "GITHUB_STEP_SUMMARY": str(gh_summary),
            }
            with (
                patch.dict(os.environ, env, clear=True),
                patch.object(ci_paths, "ensure_commit_present", return_value=True),
                patch.object(ci_paths, "changed_paths", return_value=[]),
            ):
                rc = ci_paths.main(
                    [
                        "--output-key",
                        "eval",
                        "--label",
                        "Nix build planning",
                        "--skip-reason",
                        "no Nix changes",
                        "--",
                        "flake.nix",
                    ]
                )
            self.assertEqual(rc, 0)
            self.assertEqual(gh_output.read_text(), "eval=false\n")
            self.assertIn("Skipped Nix build planning", gh_summary.read_text())

    def test_runs_and_lists_changed_paths_on_push(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            gh_output = root / "output.txt"
            gh_summary = root / "summary.txt"
            env = {
                "EVENT_NAME": "push",
                "PUSH_BEFORE": "2" * 40,
                "GITHUB_OUTPUT": str(gh_output),
                "GITHUB_STEP_SUMMARY": str(gh_summary),
            }
            with (
                patch.dict(os.environ, env, clear=True),
                patch.object(ci_paths, "ensure_commit_present", return_value=True),
                patch.object(ci_paths, "changed_paths", return_value=["k8s/app.yaml"]),
            ):
                rc = ci_paths.main(
                    [
                        "--label",
                        "check-k8s",
                        "--skip-reason",
                        "no k8s changes",
                        "--check-push",
                        "--list-changed",
                        "--",
                        "k8s/",
                    ]
                )
            self.assertEqual(rc, 0)
            self.assertEqual(gh_output.read_text(), "run=true\n")
            self.assertIn("- `k8s/app.yaml`", gh_summary.read_text())


if __name__ == "__main__":
    unittest.main()
