"""Unit tests for pdf_converter.py (PyMuPDF health inspector & coordinate extractor)."""

from __future__ import annotations

import json
import sys
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
if str(ROOT) not in sys.path:
    sys.path.insert(0, str(ROOT))

import pymupdf  # type: ignore
import pdf_converter


ODYSSEY_PDF = Path("/Users/wenkaijie/Downloads/John_Scully_Odyssey_1987.pdf")


class PDFConverterTests(unittest.TestCase):
    def _make_clean_native_pdf(self, path: Path) -> None:
        doc = pymupdf.open()
        toc = []
        for page_num in range(1, 5):
            page = doc.new_page(width=595, height=842)
            # Repeating header & footer in top/bottom 10%
            page.insert_text((240, 32), "CLEAN BOOK TITLE", fontsize=9)
            page.insert_text((290, 818), str(page_num), fontsize=9)
            if page_num == 1:
                page.insert_text((72, 120), "Chapter 1 Introduction", fontsize=20)
                toc.append([1, "Chapter 1 Introduction", 1])
                y = 165
            else:
                y = 120
            # Two paragraphs separated by vertical gap & first-line indent
            p1_lines = [
                "The modern computer industry grew out of small workshops and bold ideas",
                "that challenged established giants across America during the late twentieth",
                "century with remarkable persistence.",
            ]
            for ln in p1_lines:
                page.insert_text((72, y), ln, fontsize=11)
                y += 14
            y += 10
            page.insert_text((92, y), "Second paragraph begins with a clear first-line indent and flows", fontsize=11)
            y += 14
            page.insert_text((72, y), "smoothly onto the next line without artificial breaks.", fontsize=11)
        doc.set_toc(toc)
        doc.save(str(path))
        doc.close()

    def _make_scanned_pdf(self, path: Path, pages: int = 4, text_pages: int = 0) -> None:
        doc = pymupdf.open()
        # Tiny solid-color PNG bytes via PyMuPDF Pixmap
        pix = pymupdf.Pixmap(pymupdf.csRGB, pymupdf.IRect(0, 0, 200, 260), False)
        pix.clear_with(240)
        img_bytes = pix.tobytes("png")
        for idx in range(1, pages + 1):
            page = doc.new_page(width=595, height=842)
            page.insert_image(page.rect, stream=img_bytes)
            if idx <= text_pages:
                page.insert_text(
                    (72, 120),
                    "This page already contains a clean embedded text layer with enough words to pass the threshold clearly.",
                    fontsize=12,
                )
        doc.save(str(path))
        doc.close()

    def _make_dirty_ocr_pdf(self, path: Path) -> None:
        doc = pymupdf.open()
        headers = ["BOOT C A ~1 P", "BOOT CAM P", "BOOT CA~1 P", "BOOT CAMP", "BOOT CAM P"]
        page_nums = ["IO", "! I", "l2", "13", "14"]
        for i in range(5):
            page = doc.new_page(width=595, height=842)
            page.insert_text((240, 32), headers[i], fontsize=10)
            page.insert_text((520, 32), page_nums[i], fontsize=10)
            body = [
                f"Page {i+1} w hich had a majo r impact 01· eve r p ut cam e into view",
                "with cryi11g sens1t1ve colleagues d1at lhc APPt.E team watched closely",
                "throughout the difficult quarter as sales shifted across regions.",
            ]
            y = 140
            for ln in body:
                page.insert_text((72, y), ln, fontsize=11)
                y += 14
        doc.set_metadata({"creator": "ScanSnap Manager", "producer": "Acrobat Paper Capture Plug-in"})
        doc.save(str(path))
        doc.close()

    def test_inspect_and_extract_clean_native_pdf(self) -> None:
        with tempfile.TemporaryDirectory() as td:
            pdf = Path(td) / "clean.pdf"
            out_md = Path(td) / "clean.md"
            self._make_clean_native_pdf(pdf)

            report = pdf_converter.inspect_pdf(str(pdf))
            self.assertEqual(report["verdict"], "nativeClean")
            self.assertGreaterEqual(report["health_score"], 85)
            self.assertEqual(report["outline_count"], 1)
            self.assertEqual(report["empty_pages"], [])

            stats = pdf_converter.extract_pdf_to_markdown(str(pdf), str(out_md), skip_headers_footers=True)
            md = out_md.read_text(encoding="utf-8")
            self.assertNotIn("CLEAN BOOK TITLE", md)
            self.assertIn("# Chapter 1 Introduction", md)
            self.assertGreaterEqual(stats["headers_removed"], 4)
            # Indented second paragraph should remain separate
            self.assertIn("\n\nSecond paragraph begins", md)

    def test_inspect_scanned_and_partial_ocr_pdf(self) -> None:
        with tempfile.TemporaryDirectory() as td:
            scanned = Path(td) / "scan.pdf"
            self._make_scanned_pdf(scanned, pages=4, text_pages=0)
            rep_scan = pdf_converter.inspect_pdf(str(scanned))
            self.assertEqual(rep_scan["verdict"], "scannedUnOCRd")
            self.assertEqual(rep_scan["empty_pages"], [1, 2, 3, 4])

            partial = Path(td) / "partial.pdf"
            self._make_scanned_pdf(partial, pages=6, text_pages=3)
            rep_partial = pdf_converter.inspect_pdf(str(partial))
            self.assertEqual(rep_partial["verdict"], "partialOCR")
            self.assertEqual(rep_partial["empty_pages"], [4, 5, 6])

    def test_inspect_and_extract_dirty_ocr_pdf_removes_jittery_headers(self) -> None:
        with tempfile.TemporaryDirectory() as td:
            dirty = Path(td) / "dirty.pdf"
            out_md = Path(td) / "dirty.md"
            self._make_dirty_ocr_pdf(dirty)

            report = pdf_converter.inspect_pdf(str(dirty))
            self.assertEqual(report["verdict"], "dirtyOCR")
            self.assertGreaterEqual(len(report["dirty_pages"]), 4)

            stats = pdf_converter.extract_pdf_to_markdown(str(dirty), str(out_md), skip_headers_footers=True)
            md = out_md.read_text(encoding="utf-8")
            self.assertNotIn("BOOT C A ~1 P", md)
            self.assertNotIn("BOOT CAM P", md)
            self.assertNotIn("BOOT CAMP", md)
            self.assertGreaterEqual(stats["headers_removed"], 5)

    def test_extract_ocr_override_json_replaces_only_targeted_page(self) -> None:
        with tempfile.TemporaryDirectory() as td:
            pdf = Path(td) / "clean.pdf"
            out_md = Path(td) / "out.md"
            ov = Path(td) / "override.json"
            self._make_clean_native_pdf(pdf)
            ov.write_text(json.dumps({"2": "REPLACED PAGE TWO CONTENT."}), encoding="utf-8")

            pdf_converter.extract_pdf_to_markdown(str(pdf), str(out_md), skip_headers_footers=True, ocr_override_json=str(ov))
            md = out_md.read_text(encoding="utf-8")
            self.assertIn("REPLACED PAGE TWO CONTENT.", md)
            self.assertIn("# Chapter 1 Introduction", md)

    @unittest.skipUnless(ODYSSEY_PDF.is_file(), "Read-only Odyssey sample PDF not present")
    def test_odyssey_sample_inspection_and_header_removal(self) -> None:
        report = pdf_converter.inspect_pdf(str(ODYSSEY_PDF))
        self.assertEqual(report["verdict"], "dirtyOCR")
        self.assertEqual(report["page_count"], 477)
        self.assertGreaterEqual(len(report["dirty_pages"]), 10)
        self.assertGreaterEqual(len(report["photo_plate_pages"]), 5)

        with tempfile.TemporaryDirectory() as td:
            out_md = Path(td) / "sample.md"
            stats = pdf_converter.extract_pdf_to_markdown(
                str(ODYSSEY_PDF),
                str(out_md),
                skip_headers_footers=True,
                start_page=100,
                end_page=135,
            )
            md = out_md.read_text(encoding="utf-8")
            self.assertNotIn("FI SH ON A HOOK", md)
            self.assertGreater(stats["headers_removed"], 5)

    def test_initials_and_bullets_not_misclassified_as_dirty(self) -> None:
        with tempfile.TemporaryDirectory() as td:
            pdf = Path(td) / "bib.pdf"
            doc = pymupdf.open()
            page = doc.new_page(width=595, height=842)
            lines = [
                "BIBLIOGRAPHY",
                "BUZAN, TONY: Use Both Sides of Your Brain (E. P. Dutton).",
                "CHRISTOPHER, ROBERT C.: The Japanese Mind (Linden Press).",
                "CLARKE, ARTHUR C.: Profiles of the Future (Warner Books).",
                "COHEN, J. BERNARD: Revolution in Science (Harvard Press).",
                "PETERS, THOMAS J., and ROBERT H. WATERMAN, JR.: In Search of Excellence.",
                "PORTER, MICHAEL E.: Competitive Advantage (Free Press).",
                "· Structure",
                "· People",
                "· Process",
                "· Myths",
                "· Rituals",
            ]
            y = 90
            for ln in lines:
                page.insert_text((72, y), ln, fontsize=11)
                y += 18
            doc.save(str(pdf))
            doc.close()

            report = pdf_converter.inspect_pdf(str(pdf))
            self.assertEqual(report["dirty_pages"], [])
            self.assertEqual(report["verdict"], "nativeClean")
            self.assertGreaterEqual(report["health_score"], 95)

    def test_picktype_producer_clears_scanner_penalty_and_raises_score(self) -> None:
        with tempfile.TemporaryDirectory() as td:
            dirty = Path(td) / "dirty.pdf"
            repaired = Path(td) / "repaired.pdf"
            self._make_dirty_ocr_pdf(dirty)
            before = pdf_converter.inspect_pdf(str(dirty))

            doc = pymupdf.open()
            for i in range(5):
                page = doc.new_page(width=595, height=842)
                page.insert_text((72, 140), f"Page {i+1} clean paragraph restored accurately with normal English spelling.", fontsize=11)
                page.insert_text((72, 158), "No split letters, no weird symbols, and no digit confusion anywhere.", fontsize=11)
            doc.set_metadata({"creator": "ScanSnap Manager", "producer": "Picktype Lossless OCR"})
            doc.save(str(repaired))
            doc.close()

            after = pdf_converter.inspect_pdf(str(repaired))
            self.assertEqual(before["verdict"], "dirtyOCR")
            self.assertEqual(after["verdict"], "nativeClean")
            self.assertGreater(after["health_score"], before["health_score"])
            self.assertGreaterEqual(after["health_score"], 95)

    def test_existing_pdf_toc_suppresses_noisy_heuristics_and_photo_plate_gap_bridging(self) -> None:
        with tempfile.TemporaryDirectory() as td:
            pdf = Path(td) / "embedded_toc.pdf"
            out_md = Path(td) / "out.md"
            doc = pymupdf.open()
            for i in range(6):
                pg = doc.new_page(width=420, height=660)
                if i == 0:
                    pg.insert_text((50, 120), "Prologue", fontsize=18)
                    pg.insert_text((50, 160), "Opening body paragraph text right here.", fontsize=10)
                else:
                    pg.insert_text((50, 120), f"Chapter {i}", fontsize=18)
                    pg.insert_text((50, 160), "Big False Noise Line", fontsize=16)
            doc.set_toc([
                [1, "Prologue", 1],
                [1, "Chapter 1", 2],
                [1, "Chapter 2", 3],
                [1, "Chapter 3", 4],
                [1, "Chapter 4", 5],
                [1, "Chapter 5", 6],
            ])
            doc.save(str(pdf))
            doc.close()

            res = pdf_converter.extract_pdf_to_markdown(str(pdf), str(out_md), skip_headers_footers=True)
            md = out_md.read_text(encoding="utf-8")
            self.assertNotIn("# Big False Noise Line", md)
            self.assertNotIn("## Big False Noise Line", md)
            self.assertEqual(res["toc_headings_used"], 6)

            # Photo plate gap bridging: cover page between plates gets bridged when cov>=0.80 & no HF header
            covs = [0.1, 0.99, 0.99, 0.99, 0.1]
            fake_lines = [[], [], [], [], []]
            refined = pdf_converter._refine_photo_plate_set({2, 4}, covs, fake_lines, [], set())
            self.assertEqual(refined, {2, 3, 4})


if __name__ == "__main__":
    unittest.main()
