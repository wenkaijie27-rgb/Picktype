import os
import tempfile
import unittest
from pathlib import Path

import pymupdf

from searchable_pdf_builder import (
    build_lossless_searchable_pdf,
    classify_page_text_layers,
    plan_pdf_ocr_pages,
)


ODYSSEY_PDF = Path("/Users/wenkaijie/Downloads/John_Scully_Odyssey_1987.pdf")


class SearchablePDFBuilderTests(unittest.TestCase):
    @unittest.skipUnless(ODYSSEY_PDF.is_file(), "Odyssey sample PDF not present")
    def test_odyssey_20_page_slice_lossless_zero_duplication(self) -> None:
        with tempfile.TemporaryDirectory(prefix="pt_spdf_odyssey_") as tmp:
            tmp_dir = Path(tmp)
            slice_in = tmp_dir / "odyssey_20.pdf"
            slice_out = tmp_dir / "odyssey_20_ocr.pdf"

            src = pymupdf.open(str(ODYSSEY_PDF))
            sub = pymupdf.open()
            sub.insert_pdf(src, from_page=27, to_page=46)  # includes page 37 (index 9 in slice)
            sub.save(str(slice_in), garbage=4, deflate=True, use_objstms=True)
            sub.close()
            src.close()

            # Build OCR payload containing clean replacement text for each page (replacing old dirty Acrobat layer)
            doc_in = pymupdf.open(str(slice_in))
            pages_payload = []
            expected_p37_lines = []
            for idx in range(doc_in.page_count):
                pg = doc_in[idx]
                raw_lines = [ln.strip() for ln in pg.get_text("text").splitlines() if ln.strip()]
                cleaned_lines = []
                for li, ln in enumerate(raw_lines):
                    rep = (
                        ln.replace("tl1e", "the")
                        .replace("lTT.", "ITT.")
                        .replace("m ~Lrket", "market")
                        .replace("Andrali Pearson", "Andrall Pearson")
                    )
                    y0 = min(940.0, 40.0 + li * 28.0)
                    y1 = min(970.0, y0 + 18.0)
                    cleaned_lines.append({"text": rep, "bbox": [y0, 60.0, y1, 920.0]})
                    if idx == 9:
                        expected_p37_lines.append(rep)
                pages_payload.append({
                    "page": idx + 1,
                    "width": int(pg.rect.width),
                    "height": int(pg.rect.height),
                    "lines": cleaned_lines,
                })
            img_before = doc_in[9].get_images(full=True)
            doc_in.close()

            stats = build_lossless_searchable_pdf(
                source_path=slice_in,
                doc_payload={"pages": pages_payload},
                output_path=slice_out,
                replace_existing_ocr=True,
                skip_visible_native=True,
            )

            self.assertEqual(stats["pages_stripped_old_ocr"], 20)
            self.assertEqual(stats["pages_updated"], 20)
            self.assertLessEqual(stats["output_bytes"], int(stats["source_bytes"] * 1.02))

            chk = pymupdf.open(str(slice_out))
            p37 = chk[9]
            after_lines = [ln.strip() for ln in p37.get_text("text").splitlines() if ln.strip()]
            self.assertEqual(len(after_lines), len(expected_p37_lines))
            joined = "\n".join(after_lines)
            self.assertNotIn("tl1e", joined)
            self.assertNotIn("lTT.", joined)
            self.assertIn("Within Pepsi", joined)
            img_after = p37.get_images(full=True)
            self.assertEqual(len(img_after), len(img_before))
            self.assertEqual((img_after[0][2], img_after[0][3], img_after[0][8]), (img_before[0][2], img_before[0][3], img_before[0][8]))
            chk.close()

    def test_hybrid_page_preserves_visible_native_and_replaces_invisible_ocr(self) -> None:
        with tempfile.TemporaryDirectory(prefix="pt_spdf_hybrid_") as tmp:
            src_pdf = Path(tmp) / "hybrid.pdf"
            out_pdf = Path(tmp) / "hybrid_out.pdf"
            doc = pymupdf.open()
            pg = doc.new_page(width=595, height=842)
            # Visible native text at top
            pg.insert_text((60, 80), "Native Vector Header Must Stay", fontname="helv", fontsize=14, render_mode=0)
            # Old invisible OCR text lower on the page
            pg.insert_text((60, 300), "Dirty Old Invisible OCR Text", fontname="helv", fontsize=12, render_mode=3)
            doc.save(str(src_pdf))
            doc.close()

            chk_pre = pymupdf.open(str(src_pdf))
            self.assertEqual(classify_page_text_layers(chk_pre[0])["kind"], "hybrid")
            chk_pre.close()

            payload = {
                "pages": [{
                    "page": 1,
                    "width": 595,
                    "height": 842,
                    "lines": [
                        {"text": "Clean New Invisible OCR Text", "bbox": [340.0, 100.0, 370.0, 700.0]},
                    ],
                }]
            }
            stats = build_lossless_searchable_pdf(src_pdf, payload, out_pdf, replace_existing_ocr=True, skip_visible_native=True)
            self.assertEqual(stats["pages_stripped_old_ocr"], 1)
            self.assertEqual(stats["pages_updated"], 1)

            chk = pymupdf.open(str(out_pdf))
            text = chk[0].get_text("text")
            self.assertIn("Native Vector Header Must Stay", text)
            self.assertNotIn("Dirty Old Invisible OCR Text", text)
            self.assertIn("Clean New Invisible OCR Text", text)
            chk.close()

    def test_native_only_page_skipped_by_default(self) -> None:
        with tempfile.TemporaryDirectory(prefix="pt_spdf_native_") as tmp:
            src_pdf = Path(tmp) / "native.pdf"
            out_pdf = Path(tmp) / "native_out.pdf"
            doc = pymupdf.open()
            pg = doc.new_page(width=595, height=842)
            pg.insert_text((60, 100), "Digital native paragraph with crisp vector glyphs.", fontname="helv", fontsize=12, render_mode=0)
            doc.save(str(src_pdf))
            doc.close()

            payload = {
                "pages": [{
                    "page": 1,
                    "width": 595,
                    "height": 842,
                    "lines": [{"text": "Duplicate OCR Overlay", "bbox": [100.0, 100.0, 130.0, 700.0]}],
                }]
            }
            stats = build_lossless_searchable_pdf(src_pdf, payload, out_pdf, replace_existing_ocr=True, skip_visible_native=True)
            self.assertEqual(stats["pages_skipped_native"], 1)
            self.assertEqual(stats["pages_updated"], 0)

            chk = pymupdf.open(str(out_pdf))
            txt = chk[0].get_text("text")
            self.assertIn("Digital native paragraph", txt)
            self.assertNotIn("Duplicate OCR Overlay", txt)
            chk.close()

    def test_cjk_zero_bloat_and_toc_preservation(self) -> None:
        with tempfile.TemporaryDirectory(prefix="pt_spdf_cjk_") as tmp:
            src_pdf = Path(tmp) / "cjk_src.pdf"
            out_pdf = Path(tmp) / "cjk_out.pdf"
            doc = pymupdf.open()
            for _ in range(3):
                doc.new_page(width=595, height=842)
            toc = [[1, "第一章 概述", 1], [1, "第二章 细节", 2], [2, "2.1 日本語と한국어", 3]]
            doc.set_toc(toc)
            doc.save(str(src_pdf))
            doc.close()

            payload = {
                "pages": [
                    {"page": 1, "lines": [{"text": "第一章 简体中文与繁體中文測試 1987", "bbox": [100, 80, 135, 900]}]},
                    {"page": 2, "lines": [{"text": "日本語テストの段落です。", "bbox": [100, 80, 135, 900]}]},
                    {"page": 3, "lines": [{"text": "한국어 테스트 문장입니다.", "bbox": [100, 80, 135, 900]}]},
                ]
            }
            stats = build_lossless_searchable_pdf(src_pdf, payload, out_pdf)
            self.assertEqual(stats["pages_updated"], 3)
            self.assertLess(stats["output_bytes"], 25_000)

            chk = pymupdf.open(str(out_pdf))
            self.assertEqual(chk.get_toc(), toc)
            self.assertIn("简体中文", chk[0].get_text("text"))
            self.assertIn("日本語テスト", chk[1].get_text("text"))
            self.assertIn("한국어 테스트", chk[2].get_text("text"))
            chk.close()

    def test_single_image_to_searchable_pdf(self) -> None:
        with tempfile.TemporaryDirectory(prefix="pt_spdf_img_") as tmp:
            img_path = Path(tmp) / "scan.png"
            out_pdf = Path(tmp) / "scan_ocr.pdf"
            pix = pymupdf.Pixmap(pymupdf.csRGB, pymupdf.IRect(0, 0, 800, 400), False)
            pix.clear_with(245)
            pix.save(str(img_path))

            payload = {
                "pages": [{
                    "page": 1,
                    "width": 800,
                    "height": 400,
                    "lines": [{"text": "Hello from scanned image", "bbox": [200, 100, 300, 800]}],
                }]
            }
            stats = build_lossless_searchable_pdf(img_path, payload, out_pdf)
            self.assertEqual(stats["pages_updated"], 1)
            self.assertEqual(stats["lines_written"], 1)
            chk = pymupdf.open(str(out_pdf))
            self.assertEqual(chk.page_count, 1)
            self.assertIn("Hello from scanned image", chk[0].get_text("text"))
            chk.close()

    def test_plan_pdf_ocr_pages_policies(self) -> None:
        with tempfile.TemporaryDirectory(prefix="pt_spdf_plan_") as tmp:
            pdf_path = Path(tmp) / "mixed.pdf"
            doc = pymupdf.open()
            # Page 1: visible native digital text
            p1 = doc.new_page(width=595, height=842)
            p1.insert_text((50, 100), "This is a clean native vector page with real digital text.", fontname="helv", fontsize=11, render_mode=0)
            # Page 2: empty scanned page (no text)
            doc.new_page(width=595, height=842)
            # Page 3: clean invisible OCR page
            p3 = doc.new_page(width=595, height=842)
            clean_prose = "Within Pepsi we were a band of obsessive misfits working together every single day to challenge the market leader in America."
            for row in range(6):
                p3.insert_text((50, 100 + row * 22), clean_prose, fontname="helv", fontsize=10, render_mode=3)
            # Page 4: dirty invisible OCR page with heavy Acrobat digit/symbol noise
            p4 = doc.new_page(width=595, height=842)
            dirty_line = "Th1s 0ld ~can d1rty OCR l1ne h@s m~ny br0ken w0rds l1ke tl1e lTT m~rket"
            for row in range(6):
                p4.insert_text((50, 100 + row * 22), dirty_line, fontname="helv", fontsize=10, render_mode=3)
            doc.save(str(pdf_path))
            doc.close()

            smart = plan_pdf_ocr_pages(pdf_path, policy="smart_incremental")
            self.assertIn(1, smart["native_vector_pages"])
            self.assertNotIn(1, smart["target_pages"])
            self.assertIn(2, smart["target_pages"])
            self.assertTrue(smart["replace_existing_ocr"])
            self.assertIn(1, smart["existing_page_texts"])
            self.assertIn("native vector", smart["existing_page_texts"][1])

            repl = plan_pdf_ocr_pages(pdf_path, policy="replace_all_ocr")
            self.assertEqual(repl["target_pages"], [2, 3, 4])
            self.assertTrue(repl["replace_existing_ocr"])

            missing = plan_pdf_ocr_pages(pdf_path, policy="missing_only")
            self.assertEqual(missing["target_pages"], [2])
            self.assertFalse(missing["replace_existing_ocr"])

            explicit = plan_pdf_ocr_pages(pdf_path, policy="smart_incremental", explicit_pages=[1, 3, 4])
            self.assertEqual(explicit["target_pages"], [3, 4])

    def test_mlx_engine_prefers_regions_over_stray_vision_lines(self) -> None:
        with tempfile.TemporaryDirectory(prefix="pt_spdf_mlx_") as tmp:
            src_pdf = Path(tmp) / "mlx_src.pdf"
            out_pdf = Path(tmp) / "mlx_out.pdf"
            doc = pymupdf.open()
            doc.new_page(width=595, height=842)
            doc.save(str(src_pdf))
            doc.close()

            payload = {
                "pages": [{
                    "page": 1,
                    "width": 595,
                    "height": 842,
                    "engine": "mlx",
                    "lines": [
                        {"text": "XHANI UPSIDE DOWN GARBAGE", "bbox": [100, 100, 140, 800]},
                    ],
                    "regions": [
                        {"label": "text", "bbox": [100, 100, 200, 850], "text": "INDEX Murray Mike 85 Apple Computer 120"},
                    ],
                }]
            }
            stats = build_lossless_searchable_pdf(src_pdf, payload, out_pdf)
            self.assertEqual(stats["pages_updated"], 1)

            chk = pymupdf.open(str(out_pdf))
            txt = chk[0].get_text("text")
            self.assertIn("INDEX Murray Mike", txt)
            self.assertNotIn("XHANI UPSIDE DOWN GARBAGE", txt)
            chk.close()

    def test_regression_guard_keeps_old_ocr_when_new_drops_severely(self) -> None:
        with tempfile.TemporaryDirectory(prefix="pt_spdf_guard_") as tmp:
            src_pdf = Path(tmp) / "guard_src.pdf"
            out_pdf = Path(tmp) / "guard_out.pdf"
            doc = pymupdf.open()
            pg = doc.new_page(width=595, height=842)
            good_line = "Within Pepsi we were a band of obsessive misfits thrown together by luck and circumstance."
            for row in range(8):
                pg.insert_text((50, 100 + row * 24), good_line, fontname="helv", fontsize=10, render_mode=3)
            doc.save(str(src_pdf))
            doc.close()

            payload = {
                "pages": [{
                    "page": 1,
                    "width": 595,
                    "height": 842,
                    "lines": [
                        {"text": "XHANI 9E-5Z 1PAO", "bbox": [100, 100, 140, 500]},
                    ],
                }]
            }
            stats = build_lossless_searchable_pdf(src_pdf, payload, out_pdf, replace_existing_ocr=True, guard_regression=True)
            self.assertEqual(stats["pages_guarded_kept_old"], [1])
            self.assertEqual(stats["pages_updated"], 0)
            self.assertEqual(stats["pages_stripped_old_ocr"], 0)

            chk = pymupdf.open(str(out_pdf))
            txt = chk[0].get_text("text")
            self.assertIn("Within Pepsi", txt)
            self.assertNotIn("XHANI", txt)
            chk.close()

    def test_producer_metadata_updated_while_preserving_title_and_toc(self) -> None:
        with tempfile.TemporaryDirectory(prefix="pt_spdf_meta_") as tmp:
            src_pdf = Path(tmp) / "meta_src.pdf"
            out_pdf = Path(tmp) / "meta_out.pdf"
            doc = pymupdf.open()
            doc.new_page(width=595, height=842)
            doc.set_metadata({
                "title": "Odyssey Test Book",
                "author": "John Sculley",
                "producer": "Acrobat 11.0.23 Paper Capture Plug-in",
            })
            toc = [[1, "Chapter One", 1]]
            doc.set_toc(toc)
            doc.save(str(src_pdf))
            doc.close()

            payload = {
                "pages": [{
                    "page": 1,
                    "lines": [{"text": "Clean OCR replacement text line", "bbox": [100, 80, 140, 700]}],
                }]
            }
            stats = build_lossless_searchable_pdf(src_pdf, payload, out_pdf)
            self.assertEqual(stats["pages_updated"], 1)

            chk = pymupdf.open(str(out_pdf))
            meta = chk.metadata or {}
            self.assertEqual(meta.get("producer"), "Picktype Lossless OCR")
            self.assertEqual(meta.get("title"), "Odyssey Test Book")
            self.assertEqual(meta.get("author"), "John Sculley")
            self.assertEqual(chk.get_toc(), toc)
            chk.close()

    def test_winansi_smart_quotes_dashes_use_helvetica_not_cjk(self) -> None:
        from searchable_pdf_builder import _compute_uniform_line_font_sizes, pick_font_for_text

        # Full-width noisy-height body line must snap back to uniform body_sy
        rects = [
            pymupdf.Rect(40, 100 + i * 16, 380, 112 + i * 16) for i in range(6)
        ] + [
            pymupdf.Rect(40, 220, 380, 236.5),  # 16.5pt tall (1.375x body_h) full-width body line!
            pymupdf.Rect(40, 260, 200, 276.5),  # 16.5pt tall short heading line (< 88% body_w)
        ]
        texts = [
            "Normal body text line spanning across the whole page width." for _ in range(6)
        ] + [
            "On May 3, there was a private event to which few insiders came",
            "The Awesome Mac",
        ]
        sizes = _compute_uniform_line_font_sizes(rects, texts)
        self.assertEqual(sizes[6], sizes[0], "Full-width noisy-height body line must snap to body_sy")
        self.assertGreater(sizes[7], sizes[0], "Short tall heading should remain larger than body_sy")

        sample = '5. “The Guy from Corporate America” — it’s $10.'
        fname, ffile = pick_font_for_text(sample)
        self.assertEqual(fname, "helv")
        self.assertIsNone(ffile)

        with tempfile.TemporaryDirectory(prefix="pt_spdf_winansi_") as tmp:
            src_pdf = Path(tmp) / "src.pdf"
            out_pdf = Path(tmp) / "out.pdf"
            doc = pymupdf.open()
            doc.new_page(width=420, height=660)
            doc.save(str(src_pdf))
            doc.close()

            payload = {
                "pages": [{
                    "page": 1,
                    "lines": [
                        {
                            "text": sample,
                            "bbox": [120, 80, 142, 860],
                        }
                    ],
                }]
            }
            build_lossless_searchable_pdf(src_pdf, payload, out_pdf)

            chk = pymupdf.open(str(out_pdf))
            txt = chk[0].get_text("text")
            self.assertIn("“The Guy from Corporate America”", txt)
            self.assertIn("—", txt)
            self.assertIn("it’s $10.", txt)
            self.assertNotIn("·", txt)
            fonts = chk[0].get_fonts()
            base_fonts = [f[3] for f in fonts]
            self.assertTrue(any("Helvetica" in bf for bf in base_fonts), f"Expected Helvetica, got {base_fonts}")
            self.assertFalse(any("STSong" in bf or "Heiti" in bf for bf in base_fonts), f"Unexpected CJK font in {base_fonts}")
            chk.close()

    def test_uniform_body_font_size_and_full_width_selection_with_and_without_words(self) -> None:
        with tempfile.TemporaryDirectory(prefix="pt_spdf_uniform_") as tmp:
            src_pdf = Path(tmp) / "src.pdf"
            out_pdf = Path(tmp) / "out.pdf"
            doc = pymupdf.open()
            doc.new_page(width=420, height=660)
            doc.save(str(src_pdf))
            doc.close()

            # Realistic tight word bboxes spanning the full line width (~7px word spacing on 420pt page)
            line1_words = [
                {"text": "Hello", "bbox": [100, 80, 118, 145]},
                {"text": "world", "bbox": [100, 152, 118, 222]},
                {"text": "today", "bbox": [100, 229, 118, 302]},
                {"text": "the", "bbox": [100, 309, 118, 355]},
                {"text": "company", "bbox": [100, 362, 118, 495]},
                {"text": "was", "bbox": [100, 502, 118, 560]},
                {"text": "spending", "bbox": [100, 567, 118, 695]},
                {"text": "nearly", "bbox": [100, 702, 118, 795]},
                {"text": "$10", "bbox": [100, 802, 118, 860]},
            ]
            payload = {
                "pages": [{
                    "page": 1,
                    "lines": [
                        {
                            "text": "Hello world today the company was spending nearly $10",
                            "bbox": [100, 80, 118, 860],
                            "words": line1_words,
                        },
                        {
                            "text": "Second line of body text without word boxes right here.",
                            "bbox": [140, 80, 161, 860],  # taller jitter
                        },
                        {
                            "text": "Third line of body text slightly shorter bbox right here.",
                            "bbox": [180, 80, 195, 860],  # shorter jitter
                        },
                        {
                            "text": "Fourth line of body text matching normal prose width here.",
                            "bbox": [220, 80, 238, 860],
                        },
                    ],
                }]
            }
            build_lossless_searchable_pdf(src_pdf, payload, out_pdf)

            chk = pymupdf.open(str(out_pdf))
            raw_stream = chk[0].read_contents().decode("latin1")
            import re as _re
            tf_sizes = set(_re.findall(r"/PtHelv\s+([0-9.]+)\s+Tf", raw_stream))
            self.assertEqual(len(tf_sizes), 1, f"Expected single uniform /PtHelv Tf size, got {tf_sizes}")

            target_x1 = 420.0 * 0.86
            target_x0 = 420.0 * 0.08
            target_w = target_x1 - target_x0
            seen_sizes = set()
            by_y = {}
            for b in chk[0].get_text("dict")["blocks"]:
                for ln in b.get("lines", []):
                    spans = ln.get("spans", [])
                    if not spans:
                        continue
                    row_key = round(min(s["bbox"][1] for s in spans) / 3.0)
                    for s in spans:
                        seen_sizes.add(round(s["size"], 2))
                    by_y.setdefault(row_key, []).extend(spans)
            lines_out = []
            for row_key in sorted(by_y):
                spans = sorted(by_y[row_key], key=lambda s: s["bbox"][0])
                x0 = min(s["bbox"][0] for s in spans)
                x1 = max(s["bbox"][2] for s in spans)
                lines_out.append((x0, x1, "".join(s["text"] for s in spans)))
            chk.close()

            self.assertLessEqual(max(seen_sizes) - min(seen_sizes), 1.5, f"Font size jitter too high: {seen_sizes}")
            self.assertEqual(len(lines_out), 4)
            for x0, x1, txt in lines_out:
                coverage = (x1 - x0) / target_w
                self.assertGreaterEqual(coverage, 0.94, f"Line width coverage too narrow ({coverage:.2%}) for {txt!r}")

    def test_four_rotations_with_nonzero_cropbox_align_cleanly(self) -> None:
        with tempfile.TemporaryDirectory(prefix="pt_spdf_rot_") as tmp:
            for rot in (0, 90, 180, 270):
                src_pdf = Path(tmp) / f"rot_{rot}.pdf"
                out_pdf = Path(tmp) / f"rot_{rot}_ocr.pdf"
                d = pymupdf.open()
                pg = d.new_page(width=400, height=600)
                pg.set_cropbox(pymupdf.Rect(10, 20, 390, 580))
                pg.set_rotation(rot)
                d.save(str(src_pdf))
                d.close()

                payload = {
                    "pages": [{
                        "page": 1,
                        "lines": [
                            {"text": f"ROTATED {rot} TEXT LINE", "bbox": [200, 150, 240, 750]}
                        ],
                    }]
                }
                build_lossless_searchable_pdf(src_pdf, payload, out_pdf)

                chk = pymupdf.open(str(out_pdf))
                p = chk[0]
                txt = p.get_text("text")
                self.assertIn(f"ROTATED {rot} TEXT LINE", txt)
                spans = [s for b in p.get_text("dict")["blocks"] for l in b.get("lines", []) for s in l.get("spans", [])]
                self.assertTrue(spans, f"No spans extracted for rot={rot}")
                chk.close()


if __name__ == "__main__":
    unittest.main()
