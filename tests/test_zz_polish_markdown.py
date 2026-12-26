"""Tests for /api/polish_markdown specialist-MT gating & LAN isolation."""

import os
import unittest
from unittest.mock import MagicMock, patch

from fastapi.testclient import TestClient

import ocr_server
import translator


class PolishMarkdownTests(unittest.TestCase):
    def test_specialist_mt_detection(self):
        for model in (
            "mlx-community/HY-MT1.5-1.8B-4bit",
            "mlx-community/HY-MT2-1.8B-4bit",
            "google/translategemma-4b-it",
            "facebook/nllb-200-distilled-600M",
            "Helsinki-NLP/opus-mt-en-zh",
            "facebook/seamless-m4t-v2-large",
        ):
            self.assertTrue(translator._is_specialist_mt_model(model), model)

        for model in (
            "mlx-community/Qwen3-4B-4bit",
            "mlx-community/Qwen2.5-7B-Instruct-4bit",
            "mlx-community/gemma-3-4b-it-4bit",
        ):
            self.assertFalse(translator._is_specialist_mt_model(model), model)

    def test_polish_markdown_rejects_specialist_mt_model(self):
        with self.assertRaises(ValueError):
            translator.polish_markdown_chunk(
                "第一章 赴任",
                "Fix line breaks only.",
                model_id="mlx-community/HY-MT2-1.8B-4bit",
            )

    def test_api_polish_markdown_rejects_specialist_and_allows_general_llm(self):
        token = os.environ.get("LOCALOCR_BACKEND_TOKEN", "")
        headers = {"X-LocalOCR-Token": token} if token else {}
        client = TestClient(ocr_server.app)

        # Specialist MT model returns 400
        resp_bad = client.post(
            "/api/polish_markdown",
            json={
                "text": "第一段内容",
                "system_prompt": "Fix wraps only.",
                "model_id": "mlx-community/HY-MT2-1.8B-4bit",
            },
            headers=headers,
        )
        self.assertEqual(resp_bad.status_code, 400)

        # General LLM succeeds when mocked
        fake_tok = MagicMock()
        fake_tok.apply_chat_template.return_value = "PROMPT"
        with (
            patch.object(translator, "_get_mlx_mt", return_value=(MagicMock(), fake_tok)),
            patch.object(translator, "_mlx_generate_cached", return_value="<think>ok</think># 第一章\n\n第一段内容"),
        ):
            resp_ok = client.post(
                "/api/polish_markdown",
                json={
                    "text": "第一章\n第一段内容",
                    "system_prompt": "Fix wraps only.",
                    "model_id": "mlx-community/Qwen3-4B-4bit",
                },
                headers=headers,
            )
        self.assertEqual(resp_ok.status_code, 200)
        data = resp_ok.json()
        self.assertEqual(data["polished_text"], "# 第一章\n\n第一段内容")
        self.assertEqual(data["model"], "mlx-community/Qwen3-4B-4bit")

    def test_polish_markdown_not_lan_public(self):
        self.assertFalse(ocr_server.is_lan_public_route("POST", "/api/polish_markdown"))


if __name__ == "__main__":
    unittest.main()
