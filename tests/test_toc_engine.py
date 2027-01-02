import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

import pymupdf
from fastapi.testclient import TestClient

import ocr_server
from searchable_pdf_builder import build_lossless_searchable_pdf
from toc_engine import (
    apply_toc_decisions,
    clean_heading_artifacts,
    is_valid_heading_candidate,
    match_printed_contents_to_pages,
    merge_heading_texts,
    parse_printed_contents,
    review_toc_entries_with_llm,
)


class _FakeLine:
    def __init__(self, text, y0, x0=50.0, y1=None, x1=300.0, font_size=11.0, page_height=660.0, page_width=420.0):
        self.text = text
        self.y0 = y0
        self.y1 = y1 if y1 is not None else y0 + font_size * 1.15
        self.x0 = x0
        self.x1 = x1
        self.font_size = font_size
        self.page_height = page_height
        self.page_width = page_width
        self.y_mid = (self.y0 + self.y1) * 0.5


class TOCEngineTests(unittest.TestCase):
    def test_clean_heading_artifacts_strips_latex_and_footnote_stars(self) -> None:
        self.assertEqual(clean_heading_artifacts(r"Paradigms\(^{*}\)"), "Paradigms")
        self.assertEqual(clean_heading_artifacts("Paradigms(^{*})"), "Paradigms")
        self.assertEqual(clean_heading_artifacts("Epilogue*"), "Epilogue")
        self.assertEqual(clean_heading_artifacts("Chapter 3 $^{2}$  Overview"), "Chapter 3 Overview")

    def test_valid_heading_candidate_gates_body_fragments_and_cjk_ornaments(self) -> None:
        self.assertFalse(is_valid_heading_candidate("my priority:", font_size=13.5, median_font_size=10.5))
        self.assertFalse(is_valid_heading_candidate("rated ritual.", font_size=15.0, median_font_size=10.5))
        self.assertFalse(is_valid_heading_candidate("可心", font_size=15.0, median_font_size=10.5, is_latin_dominant=True))
        self.assertFalse(is_valid_heading_candidate("向心", font_size=18.0, median_font_size=10.5, is_latin_dominant=True))
        # Slight flush-left body font jitter
        self.assertFalse(
            is_valid_heading_candidate(
                "Some Ordinary Body Line",
                font_size=13.2,
                median_font_size=10.5,
                x0=50.0,
                page_left_x=50.0,
                vertical_gap=14.0,
                median_line_gap=14.0,
            )
        )
        # Valid headings pass
        self.assertTrue(is_valid_heading_candidate("A Company in Trouble", font_size=26.0, median_font_size=10.5))
        self.assertTrue(is_valid_heading_candidate("Epilogue:", font_size=22.0, median_font_size=10.5))
        self.assertTrue(is_valid_heading_candidate("第一章 概论", font_size=18.0, median_font_size=11.0, is_latin_dominant=False))
        self.assertTrue(is_valid_heading_candidate("iOS 设计规范", font_size=18.0, median_font_size=11.0, is_latin_dominant=False))

    def test_merge_heading_texts(self) -> None:
        self.assertEqual(merge_heading_texts("8", "A Company in Trouble"), "8. A Company in Trouble")
        self.assertEqual(merge_heading_texts("10.", "A Real-Life Dynasty"), "10. A Real-Life Dynasty")
        self.assertEqual(merge_heading_texts("Epilogue:", "The Next Decade"), "Epilogue: The Next Decade")
        self.assertEqual(merge_heading_texts("第一章", "总论"), "第一章总论")

    def test_parse_printed_contents_and_anchor_with_ocr_typos(self) -> None:
        p0 = [_FakeLine("Odyssey", 150, font_size=24)]
        p1 = [
            _FakeLine("Contents", 90, x0=150, font_size=24),
            _FakeLine("1.", 200, x0=40, x1=52), _FakeLine("Boot Camp", 200, x0=62, x1=150), _FakeLine("3", 200, x0=360, x1=380),
            _FakeLine("4.", 225, x0=40, x1=52), _FakeLine("Fish on a Hook", 225, x0=62, x1=160), _FakeLine("80", 225, x0=360, x1=380),
            _FakeLine("s.", 250, x0=40, x1=52), _FakeLine("The Guy from Corporate America", 250, x0=62, x1=260), _FakeLine("110", 250, x0=360, x1=380),
            _FakeLine("6.", 275, x0=40, x1=52), _FakeLine("Managing CreativilJ1", 275, x0=62, x1=190), _FakeLine("140", 275, x0=360, x1=380),
        ]
        # Printed Contents continuation with spaced header `CONTE NTS`
        p2 = [
            _FakeLine("CONTE NTS", 40, x0=180, font_size=12),
            _FakeLine("8.", 100, x0=40, x1=52), _FakeLine("A Company in Trouble", 100, x0=62, x1=200), _FakeLine("243", 100, x0=360, x1=380),
            _FakeLine("Epilogue", 130, x0=62, x1=130), _FakeLine("260", 130, x0=360, x1=380),
        ]
        # Build synthetic body pages with offset +10 (printed page + 10 = PDF page 1-based)
        pages = [p0, p1, p2]
        for p1b in range(4, 275):
            if p1b == 13:
                pages.append([_FakeLine("1", 70, font_size=26), _FakeLine("Boot Camp", 110, font_size=26)])
            elif p1b == 90:
                pages.append([_FakeLine("4", 70, font_size=26), _FakeLine("Fish on a Hook", 110, font_size=26)])
            elif p1b == 120:
                pages.append([_FakeLine("5", 70, font_size=26), _FakeLine("The Guy from Corporate America", 110, font_size=24)])
            elif p1b == 150:
                pages.append([_FakeLine("6", 70, font_size=26), _FakeLine("Managing Creativity", 110, font_size=24)])
            elif p1b == 253:
                pages.append([_FakeLine("8", 70, font_size=26), _FakeLine("A Company in Trouble", 110, font_size=26)])
            elif p1b == 270:
                pages.append([_FakeLine("Epilogue", 90, font_size=24)])
            else:
                pages.append([_FakeLine("Body line filling the page content nicely.", 120, font_size=10.5)])

        entries, c_pages = parse_printed_contents(pages)
        self.assertEqual(c_pages, {1, 2})
        self.assertEqual(len(entries), 6)
        # OCR `s.` sandwiched between 4 and 6 repaired to `5.`
        self.assertEqual(entries[2]["chapter_num"], 5)
        self.assertEqual(entries[2]["raw_title"], "5. The Guy from Corporate America")
        self.assertIn("Creativity", entries[3]["raw_title"])

        toc_by_page, resolved = match_printed_contents_to_pages(entries, pages, c_pages, set())
        self.assertIn(12, toc_by_page)  # PDF p.13 (0-based 12)
        self.assertIn(252, toc_by_page)  # PDF p.253 (0-based 252)
        self.assertEqual(resolved[4][1], "8. A Company in Trouble")
        self.assertEqual(resolved[4][2], 253)

    def test_review_toc_api_guard_and_llm_decisions(self) -> None:
        self.assertFalse(ocr_server.is_lan_public_route("POST", "/api/review_toc"))

        with self.assertRaises(ValueError):
            review_toc_entries_with_llm(
                [{"id": 0, "level": 1, "text": "Intro"}],
                model_id="mlx-community/HY-MT2-1.8B-4bit",
            )

        entries = [
            {"id": 0, "page": 10, "level": 1, "text": "8"},
            {"id": 1, "page": 10, "level": 1, "text": "A Company in Trouble"},
            {"id": 2, "page": 15, "level": 2, "text": "可心"},
            {"id": 3, "page": 20, "level": 1, "text": "my priority:"},
            {"id": 4, "page": 30, "level": 1, "text": "Epilogue"},
        ]
        mock_reply = (
            '```json\n'
            '[{"id":0,"action":"merge_with_next","level":1,"title":"8. A Company in Trouble"},'
            '{"id":2,"action":"drop","level":2,"title":"可心"},'
            '{"id":3,"action":"drop","level":1,"title":"my priority:"},'
            '{"id":4,"action":"keep","level":1,"title":"Epilogue"}]\n```'
        )
        res = review_toc_entries_with_llm(
            entries,
            model_id="mlx-community/Qwen3-0.6B-4bit",
            llm_caller=lambda _s, _u, _m: mock_reply,
        )
        self.assertTrue(res["used_llm"])
        self.assertEqual([e["text"] for e in res["entries"]], ["8. A Company in Trouble", "Epilogue"])

        import os
        token = os.environ.get("LOCALOCR_BACKEND_TOKEN", "")
        headers = {"X-LocalOCR-Token": token} if token else {}
        client = TestClient(ocr_server.app)
        resp_bad = client.post(
            "/api/review_toc",
            json={"entries": entries, "model_id": "mlx-community/HY-MT1.5-1.8B-4bit"},
            headers=headers,
        )
        self.assertEqual(resp_bad.status_code, 400)

        with patch("toc_engine.review_toc_entries_with_llm", return_value={"entries": res["entries"], "used_llm": True, "model": "mock"}):
            resp_ok = client.post(
                "/api/review_toc",
                json={"entries": entries, "model_id": "mlx-community/Qwen3-0.6B-4bit"},
                headers=headers,
            )
            self.assertEqual(resp_ok.status_code, 200)
            self.assertTrue(resp_ok.json()["used_llm"])

    def test_searchable_pdf_builder_writes_bookmarks_without_overwriting_existing(self) -> None:
        with tempfile.TemporaryDirectory(prefix="pt_toc_spdf_") as tmp:
            src_no_toc = Path(tmp) / "no_toc.pdf"
            out_no_toc = Path(tmp) / "no_toc_ocr.pdf"
            d = pymupdf.open()
            for _ in range(5):
                d.new_page(width=420, height=660)
            d.save(str(src_no_toc))
            d.close()

            payload = {
                "pages": [{
                    "page": 2,
                    "lines": [{"text": "Chapter One", "bbox": [100, 100, 160, 600]}],
                }]
            }
            custom_toc = [[1, "1. Opening Chapter", 2], [1, "2. Next Chapter", 4]]
            stats = build_lossless_searchable_pdf(src_no_toc, payload, out_no_toc, toc_entries=custom_toc)
            self.assertEqual(stats["toc_bookmarks_written"], 2)
            chk = pymupdf.open(str(out_no_toc))
            self.assertEqual(chk.get_toc(simple=True), custom_toc)
            chk.close()

            # Existing TOC must NEVER be overwritten
            src_with_toc = Path(tmp) / "with_toc.pdf"
            out_with_toc = Path(tmp) / "with_toc_ocr.pdf"
            d2 = pymupdf.open()
            for _ in range(5):
                d2.new_page(width=420, height=660)
            orig_toc = [[1, "Original Bookmark", 1]]
            d2.set_toc(orig_toc)
            d2.save(str(src_with_toc))
            d2.close()
            stats2 = build_lossless_searchable_pdf(src_with_toc, payload, out_with_toc, toc_entries=custom_toc)
            self.assertEqual(stats2["toc_bookmarks_written"], 0)
            chk2 = pymupdf.open(str(out_with_toc))
            self.assertEqual(chk2.get_toc(simple=True), orig_toc)
            chk2.close()

    def test_v291_heading_gates_quote_balance_and_validate_toc(self) -> None:
        from toc_engine import (
            _balance_title_quotes,
            is_valid_heading_candidate,
            match_printed_contents_to_pages,
            validate_pdf_toc,
        )

        # Quote balancing
        self.assertEqual(
            _balance_title_quotes('5. The Guy from Corporate America"', is_numbered=True),
            '5. \u201cThe Guy from Corporate America\u201d',
        )
        self.assertEqual(
            _balance_title_quotes('Laying Claim to \u201cShare of Mind', is_numbered=False),
            'Laying Claim to \u201cShare of Mind\u201d',
        )

        # Strengthened heading gates
        for bad in [
            "I'll find some-",
            '\u201cWhat if this doesn\u2019t work out?\u201d I asked. \u201cWhat are my chances',
            'Steve made every decision, from whether the computer should',
            'None of Steve\u2019s behavior alarmed me, maybe because I so',
            'Organization Hierarchy Network Output Market Share Market Creation Focus Institution Individual',
        ]:
            self.assertFalse(is_valid_heading_candidate(bad, font_size=13.0, median_font_size=9.5), f"Should reject: {bad}")

        for good in [
            '1. Boot Camp',
            '5. \u201cThe Guy from Corporate America\u201d',
            'The Awesome Mac',
            'Epilogue: A Twenty-first Century Renaissance',
        ]:
            self.assertTrue(is_valid_heading_candidate(good, font_size=18.0, median_font_size=9.5), f"Should accept: {good}")

        # Piecewise offset across mid-book photo insert (+10 -> +20) & running header stripping
        def mk_line(text: str, y0: float, fs: float = 10.0) -> dict:
            return {"text": text, "x0": 50.0, "y0": y0, "y1": y0 + fs, "font_size": fs, "page_height": 660.0, "page_width": 420.0}

        pages = [[mk_line("ODYSSEY", 30, 9.5), mk_line("Regular body text line.", 120, 9.5)] for _ in range(80)]
        # Contents on p.2 (idx 1)
        pages[1] = [mk_line("Contents", 80, 16.0)]
        # Chapter 1 printed p.1 -> PDF p.11 (idx 10, offset +10)
        pages[10] = [mk_line("BOOT CAMP", 30, 9.5), mk_line("1", 100, 18.0), mk_line("Boot Camp", 125, 18.0)]
        # Distractor running header `BOOT CAMP` on PDF p.25 (idx 24) must be ignored!
        pages[24] = [mk_line("BOOT CAMP", 30, 9.5), mk_line("Middle paragraph of chapter one.", 120, 9.5)]
        # Chapter 2 printed p.20 -> PDF p.30 (idx 29, offset +10)
        pages[29] = [mk_line("THE COLA WARS", 30, 9.5), mk_line("2", 100, 18.0), mk_line("The Cola Wars", 125, 18.0)]
        # Mid-book insert shifts offset to +20 after printed p.40
        pages[59] = [mk_line("3", 100, 18.0), mk_line("The Dynamic Duo", 125, 18.0)]

        entries = [
            {"chapter_num": 1, "is_numbered": True, "body_title": "Boot Camp", "raw_title": "1. Boot Camp", "printed_page": 1, "level": 1},
            {"chapter_num": 2, "is_numbered": True, "body_title": "The Cola Wars", "raw_title": "2. The Cola Wars", "printed_page": 20, "level": 1},
            {"chapter_num": 3, "is_numbered": True, "body_title": "The Dynamic Duo", "raw_title": "3. The Dynamic Duo", "printed_page": 40, "level": 1},
        ]
        _, resolved = match_printed_contents_to_pages(entries, pages, {1}, set())
        self.assertEqual([r[2] for r in resolved], [11, 30, 60])

        # validate_pdf_toc catches stale shifted TOC
        bad_toc = [[1, "1. Boot Camp", 25], [1, "2. The Cola Wars", 44], [1, "3. The Dynamic Duo", 72]]
        self.assertFalse(validate_pdf_toc(bad_toc, pages, {1}, set()))
        self.assertTrue(validate_pdf_toc(resolved, pages, {1}, set()))


if __name__ == "__main__":
    unittest.main()
