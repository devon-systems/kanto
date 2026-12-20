"""Unit tests for Kanto's Halogen reconciliation."""

import importlib.util
import json
import os
import stat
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


if __name__ == "__main__":
    unittest.main()
