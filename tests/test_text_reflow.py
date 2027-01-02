import os
import unittest

from fastapi.testclient import TestClient

import ocr_server
from text_reflow import (
    classify_ambiguous_line_breaks_with_llm,
    reflow_ocr_lines_to_markdown,
    reflow_plain_text,
    rejoin_hyphenated_pair,
    select_ambiguous_line_breaks,
)


class TextReflowTests(unittest.TestCase):
    def test_rejoin_hyphenated_word_breaks_vs_compounds(self) -> None:
        self.assertEqual(rejoin_hyphenated_pair("sold in a supermar-", "ket nationwide."), "sold in a supermarket nationwide.")
        self.assertEqual(rejoin_hyphenated_pair("the com-", "pany grew fast."), "the company grew fast.")
        self.assertEqual(rejoin_hyphenated_pair("six very different in-", "dividuals"), "six very different individuals")
        # Real compound words retain their hyphen
        self.assertEqual(rejoin_hyphenated_pair("thirty-", "eight years old"), "thirty-eight years old")
        self.assertEqual(rejoin_hyphenated_pair("a full-", "year victory."), "a full-year victory.")
        self.assertEqual(rejoin_hyphenated_pair("a real-", "life drama"), "a real-life drama")
        # Em-dash / double dash must never be stripped
        self.assertIsNone(rejoin_hyphenated_pair("wait--", "what?"))
        self.assertIsNone(rejoin_hyphenated_pair("wait—", "what?"))

    def test_reflow_english_paragraphs_by_indent_and_short_end(self) -> None:
        lines = [
            # Paragraph 1 (indented first line)
            {"text": "First line of the opening para-", "bbox": [100, 140, 120, 880]},
            {"text": "graph continues right here on the", "bbox": [126, 100, 146, 882]},
            {"text": "next line and ends cleanly.", "bbox": [152, 100, 172, 560]},
            # Paragraph 2 (indented first line + short end)
            {"text": "Today there was a subtle differ-", "bbox": [178, 140, 198, 880]},
            {"text": "ence across the whole room.", "bbox": [204, 100, 224, 880]},
            # Paragraph 3 (separated by vertical gap)
            {"text": "After a big gap a new block starts", "bbox": [260, 100, 280, 875]},
            {"text": "with thirty-", "bbox": [286, 100, 306, 880]},
            {"text": "eight members seated.", "bbox": [312, 100, 332, 520]},
        ]
        md = reflow_ocr_lines_to_markdown(lines, is_vertical=False)
        paras = [p for p in md.split("\n\n") if p.strip()]
        self.assertEqual(len(paras), 3)
        self.assertEqual(
            paras[0],
            "First line of the opening paragraph continues right here on the next line and ends cleanly.",
        )
        self.assertEqual(
            paras[1],
            "Today there was a subtle difference across the whole room.",
        )
        self.assertEqual(
            paras[2],
            "After a big gap a new block starts with thirty-eight members seated.",
        )

    def test_reflow_chinese_joins_without_spaces_and_preserves_lists(self) -> None:
        lines = [
            {"text": "这是第一段的第一行文字，", "bbox": [100, 140, 122, 890]},
            {"text": "接着无缝拼接到第二行末尾。", "bbox": [130, 100, 152, 520]},
            {"text": "1. 列表第一项不应并入上一段", "bbox": [160, 100, 182, 650]},
            {"text": "2. 列表第二项独立成段", "bbox": [190, 100, 212, 620]},
        ]
        md = reflow_ocr_lines_to_markdown(lines, is_vertical=False)
        self.assertEqual(
            md,
            "这是第一段的第一行文字，接着无缝拼接到第二行末尾。\n\n"
            "1. 列表第一项不应并入上一段\n\n"
            "2. 列表第二项独立成段",
        )

    def test_reflow_plain_text_preserves_tables_and_code(self) -> None:
        raw = (
            "This is a soft-\n"
            "wrapped paragraph\n"
            "that should flow.\n\n"
            "## Section Heading\n\n"
            "| A | B |\n"
            "| - | - |\n"
            "| 1 | 2 |\n\n"
            "```python\n"
            "x = 1\n"
            "y = 2\n"
            "```\n"
        )
        out = reflow_plain_text(raw)
        self.assertIn("This is a soft-wrapped paragraph that should flow.", out)
        self.assertIn("## Section Heading", out)
        self.assertIn("| A | B |\n| - | - |\n| 1 | 2 |", out)
        self.assertIn("```python\nx = 1\ny = 2\n```", out)

    def test_ambiguous_break_classifier_and_api_guard(self) -> None:
        lines = [
            "The conference room was unusually quiet on Monday morning and everybody knew it well",
            "Today was different from every meeting we had held inside it.",  # ratio ~0.80 (ambiguous)
            "Another paragraph begins after the sentence above and runs smoothly across the page.",
            "Short tail line ending right here.",
            "Final paragraph starts fresh after the clear short tail line above with many words.",
        ]
        amb = select_ambiguous_line_breaks(lines)
        self.assertTrue(any(item["id"] == 1 for item in amb), f"Expected ambiguous id 1 in {amb}")

        # Specialist MT model must be rejected with ValueError
        with self.assertRaises(ValueError):
            classify_ambiguous_line_breaks_with_llm(amb, model_id="mlx-community/HY-MT2-1.8B-4bit")

        # Mocked general LLM 1-bit classification
        res = classify_ambiguous_line_breaks_with_llm(
            [{"id": 0, "prev_tail": "everybody knew.", "next_head": "Today was different", "prev_len_ratio": 0.85}],
            model_id="mlx-community/Qwen3-0.6B-4bit",
            llm_caller=lambda _s, _u, _m: '[{"id": 0, "decision": "BREAK"}]',
        )
        self.assertTrue(res["used_llm"])
        self.assertEqual(res["decisions"], {"0": "BREAK"})

        # Verify break_overrides respected in reflow_plain_text
        merged_override = reflow_plain_text(lines[0] + "\n" + lines[1], break_overrides={0: "MERGE"})
        broken_override = reflow_plain_text(lines[0] + "\n" + lines[1], break_overrides={0: "BREAK"})
        self.assertNotIn("\n\n", merged_override)
        self.assertIn("\n\n", broken_override)

        # Endpoint must not be LAN-public and must reject specialist MT models with 400
        self.assertFalse(ocr_server.is_lan_public_route("POST", "/api/classify_line_breaks"))
        token = os.environ.get("LOCALOCR_BACKEND_TOKEN", "")
        headers = {"X-LocalOCR-Token": token} if token else {}
        client = TestClient(ocr_server.app)
        resp = client.post(
            "/api/classify_line_breaks",
            json={"pairs": [{"id": 0, "prev_tail": "a.", "next_head": "B"}], "model_id": "mlx-community/HY-MT1.5-1.8B-4bit"},
            headers=headers,
        )
        self.assertEqual(resp.status_code, 400)


if __name__ == "__main__":
    unittest.main()
