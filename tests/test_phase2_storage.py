import os
import tempfile
import unittest
from pathlib import Path
from unittest import mock

import download_model
import ocr_server


class Phase2StorageTests(unittest.TestCase):
    def test_resolve_snapshot_root_handles_nested_files(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            snap = Path(tmp) / "hub" / "models--org--pkg" / "snapshots" / "deadbeef"
            nested = snap / "LaMa.mlpackage" / "Data" / "com.apple.CoreML" / "weights" / "weight.bin"
            nested.parent.mkdir(parents=True, exist_ok=True)
            nested.write_bytes(b"abc")
            got = download_model.resolve_snapshot_root(
                nested,
                "LaMa.mlpackage/Data/com.apple.CoreML/weights/weight.bin",
            )
            self.assertEqual(got, snap)

    def test_scan_local_models_excludes_previous_and_staging(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            models_dir = Path(tmp)
            for name in ("previous", ".staging"):
                folder = models_dir / name / "fake-model"
                folder.mkdir(parents=True, exist_ok=True)
                (folder / "config.json").write_text("{}", encoding="utf-8")
                (folder / "model.safetensors").write_bytes(b"x")
            res = ocr_server.scan_local_models(models_dir)
            all_ids = [
                m["id"]
                for k in ("vlm_models", "layout_models", "translation_models", "comic_vision_models")
                for m in res[k]
            ]
            self.assertEqual(all_ids, [])

    def test_list_models_merges_extra_dirs(self) -> None:
        with tempfile.TemporaryDirectory() as tmp1, tempfile.TemporaryDirectory() as tmp2:
            s1 = Path(tmp1) / "hub" / "models--mlx-community--One-OCR" / "snapshots" / "a"
            s2 = Path(tmp2) / "hub" / "models--mlx-community--Two-OCR" / "snapshots" / "b"
            for s in (s1, s2):
                s.mkdir(parents=True, exist_ok=True)
                (s / "config.json").write_text("{}", encoding="utf-8")
                (s / "model.safetensors").write_bytes(b"x")
            with mock.patch.dict(os.environ, {"HF_HOME": tmp1, "LOCALOCR_EXTRA_MODEL_DIRS": tmp2}):
                res = ocr_server.list_models()
            ids = {m["id"] for m in res["vlm_models"]}
            self.assertIn("mlx-community/One-OCR", ids)
            self.assertIn("mlx-community/Two-OCR", ids)


if __name__ == "__main__":
    unittest.main()
