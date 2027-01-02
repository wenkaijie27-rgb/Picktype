"""Unit tests for Phase 3 image extraction, caption binding, photo plates, and VLM crops."""

from __future__ import annotations

import sys
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

from PIL import Image

ROOT = Path(__file__).resolve().parent.parent
if str(ROOT) not in sys.path:
    sys.path.insert(0, str(ROOT))

import pymupdf  # type: ignore
import ocr_mlx
import ocr_server
import pdf_converter


def _png_bytes(width: int, height: int, color: tuple[int, int, int]) -> bytes:
    pix = pymupdf.Pixmap(pymupdf.csRGB, pymupdf.IRect(0, 0, width, height), False)
    packed = color[0] << 16 | color[1] << 8 | color[2]
    # set_rect takes normalized or byte fill via PIL for arbitrary RGB
    import io
    buf = io.BytesIO()
    Image.new("RGB", (width, height), color).save(buf, format="PNG")
    return buf.getvalue()


class Phase3PDFMediaAndVLMTests(unittest.TestCase):
    def test_extract_native_images_filters_icons_watermarks_and_binds_caption(self) -> None:
        with tempfile.TemporaryDirectory() as td:
            pdf_path = Path(td) / "with_fig.pdf"
            out_md = Path(td) / "out.md"
            media_dir = Path(td) / "media"

            doc = pymupdf.open()
            logo_bytes = _png_bytes(140, 140, (200, 40, 40))   # repeated on 3 pages -> watermark
            icon_bytes = _png_bytes(48, 48, (40, 200, 40))     # < 96px -> tiny icon
            fig_bytes = _png_bytes(600, 360, (40, 80, 220))    # unique real figure

            for p_idx in range(3):
                page = doc.new_page(width=595, height=842)
                # Repeated logo on every page (watermark)
                page.insert_image(pymupdf.Rect(40, 30, 140, 130), stream=logo_bytes)
                # Tiny icon
                page.insert_image(pymupdf.Rect(40, 150, 72, 182), stream=icon_bytes)
                # Prose
                page.insert_text(
                    (72, 220),
                    f"Page {p_idx + 1} prose paragraph discussing architecture and system design in detail.",
                    fontsize=11,
                )
                if p_idx == 1:
                    page.insert_image(pymupdf.Rect(100, 280, 490, 500), stream=fig_bytes)
                    page.insert_text((150, 520), "Figure 1: System Architecture", fontsize=9)
            doc.save(str(pdf_path))
            doc.close()

            stats = pdf_converter.extract_pdf_to_markdown(
                str(pdf_path),
                str(out_md),
                skip_headers_footers=True,
                media_dir=str(media_dir),
            )
            md = out_md.read_text(encoding="utf-8")
            self.assertEqual(stats["images_extracted"], 1)
            self.assertEqual(stats["captions_bound"], 1)
            self.assertIn("![Figure 1: System Architecture](media/p0002_img01.jpg)", md)
            # Caption must not be duplicated as a standalone paragraph
            self.assertEqual(md.count("Figure 1: System Architecture"), 1)
            saved_files = list(media_dir.glob("*.jpg"))
            self.assertEqual(len(saved_files), 1)

    def test_photo_plate_default_skipped_and_optional_embed(self) -> None:
        with tempfile.TemporaryDirectory() as td:
            pdf_path = Path(td) / "plates.pdf"
            doc = pymupdf.open()
            plate_bytes = _png_bytes(800, 1100, (120, 120, 120))
            for i in range(4):
                page = doc.new_page(width=595, height=842)
                if i == 2:
                    # Photo plate page: full-page image + short caption + OCR noise line
                    page.insert_image(page.rect, stream=plate_bytes)
                    page.insert_text((72, 780), "Launch team photo 1984", fontsize=10)
                else:
                    # Normal text page
                    y = 120
                    for j in range(18):
                        page.insert_text(
                            (72, y),
                            f"Normal book prose line {j + 1} with plenty of clean readable English words here.",
                            fontsize=11,
                        )
                        y += 18
            doc.save(str(pdf_path))
            doc.close()

            # Default: embed_photo_plates=False -> skips embedding plate image, keeps text
            md_skip = Path(td) / "skip.md"
            media_skip = Path(td) / "media_skip"
            stats_skip = pdf_converter.extract_pdf_to_markdown(
                str(pdf_path), str(md_skip), media_dir=str(media_skip), embed_photo_plates=False
            )
            self.assertEqual(stats_skip["photo_plates_embedded"], 0)
            self.assertEqual(stats_skip["skipped_photo_plates"], 1)
            self.assertIn("Launch team photo 1984", md_skip.read_text(encoding="utf-8"))
            self.assertNotIn("p0003_plate.jpg", md_skip.read_text(encoding="utf-8"))

            # Enabled: embed_photo_plates=True -> renders HD plate JPEG and binds caption
            md_emb = Path(td) / "emb.md"
            media_emb = Path(td) / "media_emb"
            stats_emb = pdf_converter.extract_pdf_to_markdown(
                str(pdf_path), str(md_emb), media_dir=str(media_emb), embed_photo_plates=True
            )
            self.assertEqual(stats_emb["photo_plates_embedded"], 1)
            emb_text = md_emb.read_text(encoding="utf-8")
            self.assertIn("![Launch team photo 1984](media/p0003_plate.jpg)", emb_text)
            self.assertTrue((media_emb / "p0003_plate.jpg").is_file())

    def test_ocr_mlx_saves_crops_and_binds_figure_title(self) -> None:
        with tempfile.TemporaryDirectory() as td:
            media_dir = Path(td) / "media"
            engine = ocr_mlx.OcrEngine(model_id="mock-vlm", layout_model_id="mock-layout", mode="layout")
            fake_regions = [
                {"label": "text", "reading_order": 1, "bbox": [50, 80, 150, 920], "score": 0.99},
                {"label": "image", "reading_order": 2, "bbox": [200, 150, 600, 850], "score": 0.97},
                {"label": "figure_title", "reading_order": 3, "bbox": [615, 200, 665, 800], "score": 0.95},
            ]

            class _FakeLayout:
                def detect(self, img, conf=0.3):
                    return fake_regions

            engine._layout_model = _FakeLayout()
            engine._vlm_model = object()
            engine._processor = object()

            sample_img = Image.new("RGB", (1000, 1400), (245, 245, 245))
            with patch.object(engine, "ensure_loaded", return_value=None), patch.object(
                engine, "_run_vlm_batch", return_value=["Intro body paragraph.", "Fig. 2: Apple Lisa prototype"]
            ):
                # With media_dir -> real JPEG crop + caption bound & not duplicated
                res_media = engine.process_image(sample_img, page_num=3, media_dir=media_dir)
                self.assertIn("![Fig. 2: Apple Lisa prototype](media/p0003_fig01.jpg)", res_media.markdown)
                self.assertEqual(res_media.markdown.count("Fig. 2: Apple Lisa prototype"), 1)
                self.assertTrue((media_dir / "p0003_fig01.jpg").is_file())

                # Without media_dir -> backwards compatible HTML comment placeholder
                res_plain = engine.process_image(sample_img, page_num=3, media_dir=None)
                self.assertIn("<!-- image -->", res_plain.markdown)

    def test_server_parse_page_ranges(self) -> None:
        self.assertEqual(ocr_server._parse_page_ranges("1,3,191-193"), [1, 3, 191, 192, 193])
        self.assertEqual(ocr_server._parse_page_ranges("5-3, 3, 1"), [1, 3, 4, 5])
        self.assertIsNone(ocr_server._parse_page_ranges(""))
        self.assertIsNone(ocr_server._parse_page_ranges(None))


if __name__ == "__main__":
    unittest.main()
