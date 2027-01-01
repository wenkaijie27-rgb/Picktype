"""Phase 5 backend concurrency, deadlock, privacy, and Web UI hardening tests."""

from __future__ import annotations

import ast
import inspect
import os
import sys
import threading
import unittest
from pathlib import Path
from unittest import mock

import numpy as np

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT))
os.environ.setdefault("LOCALOCR_BACKEND_TOKEN", "a" * 64)

import comic_translator  # noqa: E402
import mlx_memory  # noqa: E402
import ocr_server  # noqa: E402
import onnx_inpaint  # noqa: E402
import translator  # noqa: E402


class Phase5BackendTests(unittest.TestCase):
    def test_comic_translator_build_cache_key_passes_seven_args(self) -> None:
        source = (ROOT / "comic_translator.py").read_text(encoding="utf-8")
        tree = ast.parse(source)
        sig = inspect.signature(translator._build_cache_key)
        expected_argc = len(sig.parameters)
        calls = [
            node for node in ast.walk(tree)
            if isinstance(node, ast.Call)
            and isinstance(node.func, ast.Name)
            and node.func.id == "_build_cache_key"
        ]
        self.assertGreater(len(calls), 0)
        for call in calls:
            self.assertEqual(len(call.args) + len(call.keywords), expected_argc)

    def test_mlx_prompt_leakage_never_falls_back_to_google(self) -> None:
        with mock.patch.object(translator, "_get_mlx_mt", return_value=(object(), object())), \
             mock.patch.object(translator, "_mlx_generate_cached", return_value="You are a professional translator."), \
             mock.patch.object(translator, "_is_prompt_leakage", return_value=True), \
             mock.patch.object(translator, "translate_google") as google_mock:
            with self.assertRaises(RuntimeError) as ctx:
                translator._translate_mlx_single(
                    "秘密内部文档",
                    target_lang="en",
                    model_id="mock-model",
                    glossary="SecretTerm=秘密",
                )
            self.assertIn("未回退到在线翻译", str(ctx.exception))
            google_mock.assert_not_called()

    def test_get_http_client_force_refresh_defers_close(self) -> None:
        old_client = mock.MagicMock()
        new_client = mock.MagicMock()
        orig_client = translator._http_client
        orig_proxy = translator._http_client_proxy
        try:
            translator._http_client = old_client
            with mock.patch.object(translator, "_detect_system_proxy", return_value=orig_proxy), \
                 mock.patch.object(translator, "_build_http_client", return_value=new_client), \
                 mock.patch.object(translator.threading, "Timer") as timer_cls:
                timer_inst = mock.MagicMock()
                timer_cls.return_value = timer_inst
                returned = translator._get_http_client(force_refresh=True)
                self.assertIs(returned, new_client)
                old_client.close.assert_not_called()
                timer_cls.assert_called_once()
                self.assertTrue(timer_inst.daemon)
                timer_inst.start.assert_called_once()
        finally:
            translator._http_client = orig_client
            translator._http_client_proxy = orig_proxy

    def test_resident_budget_evicts_outside_lock(self) -> None:
        GB = 1024 ** 3
        budget = mlx_memory.ResidentModelBudget(
            lambda: {"memory_size": 16 * GB, "max_recommended_working_set_size": 10 * GB}
        )
        lock_blocked = []

        def victim_unload() -> None:
            # Verify another thread can acquire budget._lock while victim_unload executes.
            can_acquire = []

            def probe() -> None:
                got = budget._lock.acquire(blocking=False)
                if got:
                    budget._lock.release()
                can_acquire.append(got)

            t = threading.Thread(target=probe)
            t.start()
            t.join(timeout=2)
            lock_blocked.append(not (can_acquire and can_acquire[0]))

        with mock.patch.object(budget, "apply_wired_limit", return_value=None):
            budget.register("a", 4 * GB, victim_unload)
            budget.register("b", 4 * GB, lambda: None)
        self.assertEqual(lock_blocked, [False])

    def test_onnx_inpaint_pm1_range_handles_all_nonnegative_output(self) -> None:
        class _FakeInput:
            def __init__(self, name: str, shape: list, itype: str = "tensor(float)") -> None:
                self.name = name
                self.shape = shape
                self.type = itype

        class _FakeSession:
            def get_inputs(self):
                return [
                    _FakeInput("image", [1, 3, 16, 16]),
                    _FakeInput("mask", [1, 1, 16, 16]),
                ]

            def run(self, _outputs, _feed):
                # All zeros in [-1, 1] space must map to ~128 (mid-gray), NOT 0 (black).
                return [np.zeros((1, 3, 16, 16), dtype=np.float32)]

        inp = onnx_inpaint.OnnxInpainter(Path("/tmp/fake.onnx"), session=_FakeSession(), calibrate=False)
        conv = {"range": "pm1", "hole": 1, "premask": False}
        img = np.full((16, 16, 3), 200, dtype=np.uint8)
        hole = np.zeros((16, 16), dtype=bool)
        hole[4:12, 4:12] = True
        out = inp._run(img, hole, conv)
        self.assertGreaterEqual(int(out.mean()), 126)
        self.assertLessEqual(int(out.mean()), 129)

    def test_prune_finished_jobs_keeps_running_and_drops_expired_and_excess(self) -> None:
        now = 10_000.0
        jobs = {
            "running": {"status": "running", "created_at": now - 99999},
            "queued": {"status": "queued", "created_at": now - 99999},
            "expired": {"status": "completed", "finished_at": now - 4000},
            "old1": {"status": "error", "finished_at": now - 100},
            "old2": {"status": "cancelled", "finished_at": now - 50},
            "fresh": {"status": "completed", "finished_at": now - 5},
        }
        removed = ocr_server._prune_finished_jobs(jobs, max_entries=4, ttl_sec=3600.0, now=now)
        self.assertEqual(removed, 2)
        self.assertIn("running", jobs)
        self.assertIn("queued", jobs)
        self.assertNotIn("expired", jobs)
        self.assertNotIn("old1", jobs)
        self.assertIn("old2", jobs)
        self.assertIn("fresh", jobs)

    def test_web_ui_clipboard_fallback_sub_model_and_poll_guards(self) -> None:
        html = (ROOT / "web_ui.html").read_text(encoding="utf-8")
        self.assertIn("execCommand('copy')", html)
        self.assertIn('id="subTrModel"', html)
        self.assertIn("translate_model: subTrModel.value", html)
        self.assertIn("res.status === 401", html)
        self.assertIn("location.reload()", html)
        self.assertIn("pollErrorCount >= 6", html)
        self.assertIn("subPollErrorCount >= 6", html)


if __name__ == "__main__":
    unittest.main()
