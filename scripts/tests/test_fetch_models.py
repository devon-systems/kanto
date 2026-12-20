"""Unit tests for ComfyUI model fetching."""

import hashlib
import importlib.util
import json
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

MODULE_PATH = (
    Path(__file__).resolve().parents[2] / "nix/modules/comfyui/_fetch-models.py"
)
spec = importlib.util.spec_from_file_location("comfyui_fetch_models", MODULE_PATH)
assert spec is not None and spec.loader is not None
fetcher = importlib.util.module_from_spec(spec)
spec.loader.exec_module(fetcher)


class FetchModelsTests(unittest.TestCase):
    def test_migrates_valid_symlink_without_downloading(self) -> None:
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            store = root / "store-model.safetensors"
            payload = b"model weights"
            store.write_bytes(payload)
            digest = hashlib.sha256(payload).hexdigest()

            models_dir = root / "models"
            dest = models_dir / "checkpoints/demo.safetensors"
            dest.parent.mkdir(parents=True)
            dest.symlink_to(store)

            manifest = root / "manifest.json"
            manifest.write_text(
                json.dumps(
                    [
                        {
                            "directory": "checkpoints",
                            "name": "demo.safetensors",
                            "url": "https://example.invalid/demo.safetensors",
                            "sha256": digest,
                        }
                    ]
                )
            )
            with patch.object(
                fetcher,
                "download_file",
                side_effect=AssertionError("should not download"),
            ):
                fetcher.sync_manifest(manifest, models_dir)

            self.assertFalse(dest.is_symlink())
            self.assertEqual(dest.read_bytes(), payload)

    def test_retries_fresh_when_resumed_partial_has_bad_checksum(self) -> None:
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            models_dir = root / "models"
            payload = b"fresh verified weights"
            digest = hashlib.sha256(payload).hexdigest()

            partial = models_dir / "unet/model.bin.part"
            partial.parent.mkdir(parents=True)
            partial.write_bytes(b"corrupt stale partial")

            calls: list[bool] = []

            def fake_download(_url: str, path: Path, *, resume: bool) -> None:
                calls.append(resume)
                if resume:
                    path.write_bytes(b"still corrupt")
                else:
                    path.write_bytes(payload)

            with patch.object(fetcher, "download_file", side_effect=fake_download):
                fetcher.fetch_model(
                    models_dir,
                    {
                        "directory": "unet",
                        "name": "model.bin",
                        "url": "https://example.invalid/model.bin",
                        "sha256": digest,
                    },
                )

            self.assertEqual(calls, [True, False])
            self.assertEqual((models_dir / "unet/model.bin").read_bytes(), payload)
            self.assertFalse(partial.exists())

    def test_rejects_path_traversal(self) -> None:
        with (
            tempfile.TemporaryDirectory() as directory,
            self.assertRaisesRegex(ValueError, "escapes"),
        ):
            fetcher.fetch_model(
                Path(directory),
                {
                    "directory": "../outside",
                    "name": "evil.bin",
                    "url": "https://example.invalid/evil.bin",
                    "sha256": "0" * 64,
                },
            )


if __name__ == "__main__":
    unittest.main()
