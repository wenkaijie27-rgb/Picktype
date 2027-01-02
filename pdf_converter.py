#!/usr/bin/env python3
"""PyMuPDF (fitz) PDF health inspector & coordinate-based Markdown extractor.

Used by Picktype Full's Document Converter v2.6.0. Zero heavy AI models.
"""

from __future__ import annotations

import argparse
import difflib
import json
import re
import statistics
import sys
import time
from dataclasses import dataclass
from pathlib import Path
from typing import Any, Dict, List, Optional, Sequence, Tuple

try:
    import pymupdf as fitz  # type: ignore
except ImportError:  # pragma: no cover - fallback for older PyMuPDF
    try:
        import fitz  # type: ignore
    except ImportError:
        fitz = None  # type: ignore


SCANNER_KEYWORDS = (
    "scansnap",
    "paper capture",
    "abbyy",
    "tesseract",
    "omnipage",
    "clearscan",
    "adobe capture",
    "kofax",
    "iris",
    "finereader",
)

ROMAN_NUMERAL_RE = re.compile(r"^[ivxlcdm]{1,7}$", re.IGNORECASE)
PAGE_NUM_PATTERNS = [
    re.compile(r"^\d{1,5}$"),
    re.compile(r"^[-–—]\s*\d{1,5}\s*[-–—]$"),
    re.compile(r"^\d{1,5}\s*/\s*\d{1,5}$"),
    re.compile(r"^第\s*\d{1,5}\s*页(?:\s*/\s*共\s*\d{1,5}\s*页)?$"),
    re.compile(r"^page\s+\d{1,5}(?:\s+of\s+\d{1,5})?$", re.IGNORECASE),
]
# OCR-garbled short page numbers often seen in scanned books (e.g. "IO", "! I", "l2", "1O", "| 1").
OCR_PAGE_NUM_RE = re.compile(r"^[!|lI1iOo0\s\-–—.]{1,5}$")
TOKEN_RE = re.compile(r"[^\s]+")
INITIAL_TOKEN_RE = re.compile(r"^[\(\[\"'“‘]*[A-Z]\.[\)\],:;\"'”’]*$")
STANDALONE_BULLET_RE = re.compile(r"^[·•‣◦▪▫]+$")
ALPHA_WORD_RE = re.compile(r"^[A-Za-z]+$")
DIGIT_ALPHA_CONFUSE_RE = re.compile(r"[A-Za-z][01|!~·\\]+[A-Za-z]|[A-Za-z]+[01|!~·\\]+[A-Za-z]+|\d[A-Za-z]{2,}")
PROTECTED_MODEL_TOKEN_RE = re.compile(
    r"^(?:M[1-9]\w*|A\d{1,2}\w*|H26[45]|AV1|VP9|MP[34]|UTF-?8|UTF-?16|SHA\d*|MD5|PDF|EPUB|X\d{2}|"
    r"v?\d+(?:\.\d+)+[a-z]?|\d+(?:st|nd|rd|th|px|pt|mm|cm|km|kg|mg|ms|sec|min|hr|KB|MB|GB|TB|kHz|MHz|GHz|dpi|fps|bit|B|K|M|G)|"
    r"#[0-9A-Fa-f]{3,8}|[0-9]{2,4}s|COVID-?19|3D|2D|4K|8K|1080p|720p|2160p|B2B|B2C|O2O|K8s|i18n|l10n)$",
    re.IGNORECASE,
)
WEIRD_OCR_SYMBOL_RE = re.compile(r"[~·|\\`]")
SENTENCE_END_CHARS = tuple("。！？.!?:;：；”」』\"")


def _normalize_hf_key(text: str) -> str:
    """Normalize a header/footer candidate for fuzzy clustering."""
    cleaned = re.sub(r"[\d~·!|\\.,;:'\"()\[\]{}\-–—_/\s]+", "", text)
    return cleaned.upper()


def _is_page_number_like(text: str) -> bool:
    t = text.strip()
    if not t or len(t) > 28:
        return False
    for pat in PAGE_NUM_PATTERNS:
        if pat.match(t):
            return True
    if ROMAN_NUMERAL_RE.match(t) and len(t) <= 6:
        return True
    if OCR_PAGE_NUM_RE.match(t) and any(ch in t for ch in "01!|lI"):
        compact = re.sub(r"\s+", "", t)
        if len(compact) <= 4 and compact.lower() not in {"i", "a"}:
            return True
        if compact.upper() == "IO" or compact == "!I" or compact == "|I":
            return True
    return False


def _compute_page_text_metrics(text: str) -> Tuple[int, int, float, float]:
    """Return (non_ws_chars, word_count, noise_score, split_ratio)."""
    non_ws = re.sub(r"\s+", "", text)
    char_count = len(non_ws)
    if char_count == 0:
        return 0, 0, 0.0, 0.0

    tokens = TOKEN_RE.findall(text)
    word_count = len(tokens)
    if word_count == 0:
        return char_count, 0, 0.0, 0.0

    noisy_tokens = 0
    single_letter_tokens = 0
    alpha_tokens = 0
    weird_chars = 0

    for tok in tokens:
        if STANDALONE_BULLET_RE.match(tok):
            continue
        if INITIAL_TOKEN_RE.match(tok):
            alpha_tokens += 1
            continue
        stripped = tok.strip(".,;:!?\"'()[]{}“”‘’—–-")
        if not stripped or STANDALONE_BULLET_RE.match(stripped):
            continue
        if ALPHA_WORD_RE.match(stripped):
            alpha_tokens += 1
            if len(stripped) == 1 and stripped not in ("a", "A", "I"):
                single_letter_tokens += 1
            continue
        if PROTECTED_MODEL_TOKEN_RE.match(stripped):
            continue
        stripped_for_weird = stripped.lstrip("·•‣◦▪▫")
        weird_in_tok = len(WEIRD_OCR_SYMBOL_RE.findall(stripped_for_weird))
        if weird_in_tok > 0:
            weird_chars += weird_in_tok
            noisy_tokens += 1
            continue
        if DIGIT_ALPHA_CONFUSE_RE.search(stripped):
            noisy_tokens += 1
            continue
        # Punctuation-stuck tokens such as "APPt.E", "A;ourneyof", "01·"
        if len(stripped) >= 4 and re.search(r"[A-Za-z][;:,][A-Za-z]|[A-Z]{2,}[a-z]\.[A-Z]", stripped):
            noisy_tokens += 1
            continue
        # Pure garbage symbol runs (e.g. "1111111", "\\", "'''")
        if re.match(r"^[1lI!|\\/'\".,;:~·]{4,}$", stripped):
            noisy_tokens += 1

    noise_score = (noisy_tokens + (weird_chars * 0.5)) / max(1, word_count)
    # Only count split single-letter tokens meaningfully when page has Latin text
    if alpha_tokens >= 12:
        split_ratio = single_letter_tokens / max(1, alpha_tokens)
    else:
        split_ratio = 0.0
    return char_count, word_count, round(min(1.0, noise_score), 4), round(min(1.0, split_ratio), 4)


def _page_max_image_coverage(page: "fitz.Page") -> float:
    rect = page.rect
    page_area = max(1.0, rect.width * rect.height)
    max_cov = 0.0
    try:
        images = page.get_images(full=True)
    except Exception:
        return 0.0
    for img in images:
        xref = img[0]
        try:
            rects = page.get_image_rects(xref)
        except Exception:
            continue
        for r in rects:
            inter = r & rect
            if inter.is_empty:
                continue
            cov = (inter.width * inter.height) / page_area
            if cov > max_cov:
                max_cov = cov
    return round(min(1.0, max_cov), 4)


def inspect_pdf(pdf_path: str) -> Dict[str, object]:
    """Inspect PDF quality, text coverage, dirty OCR pages, photo plates, and embedded images."""
    if fitz is None:
        raise ImportError("PyMuPDF (fitz) is not installed.")
    target = Path(pdf_path).expanduser()
    if not target.is_file():
        raise FileNotFoundError(f"File not found: {target}")

    doc = fitz.open(str(target))
    try:
        page_count = doc.page_count
        meta = doc.metadata or {}
        creator = str(meta.get("creator") or "")
        producer = str(meta.get("producer") or "")
        outline_count = len(doc.get_toc(simple=True))

        per_page = []
        unique_non_tiny_images = set()
        non_fullpage_images = set()

        for idx in range(page_count):
            page = doc[idx]
            text = page.get_text("text") or ""
            char_count, word_count, noise_score, split_ratio = _compute_page_text_metrics(text)
            page_rect = page.rect
            page_area = max(1.0, page_rect.width * page_rect.height)
            max_cov = 0.0

            try:
                imgs = page.get_images(full=True)
            except Exception:
                imgs = []

            for img in imgs:
                xref, _, w, h = img[0], img[1], img[2], img[3]
                if w >= 64 and h >= 64:
                    unique_non_tiny_images.add(xref)

            need_geom_info = (page_count <= 40) or (char_count < 1000) or (len(imgs) > 1)
            if not need_geom_info and len(imgs) == 1:
                _, _, w, h = imgs[0][0], imgs[0][1], imgs[0][2], imgs[0][3]
                if w >= 300 and h >= 300:
                    max_cov = 1.0
                else:
                    need_geom_info = True

            if need_geom_info and imgs:
                try:
                    infos = page.get_image_info(xrefs=True)
                except Exception:
                    infos = []
                for info in infos:
                    xref = info.get("xref", 0)
                    w = int(info.get("width") or 0)
                    h = int(info.get("height") or 0)
                    bbox = info.get("bbox")
                    if not bbox or len(bbox) != 4:
                        continue
                    inter = fitz.Rect(bbox) & page_rect
                    if inter.is_empty:
                        continue
                    cov = (inter.width * inter.height) / page_area
                    if cov > max_cov:
                        max_cov = cov
                    if xref and w >= 64 and h >= 64 and 0.02 <= cov < 0.85:
                        non_fullpage_images.add(xref)

            max_cov = round(min(1.0, max_cov), 4)

            per_page.append(
                {
                    "page": idx + 1,
                    "char_count": char_count,
                    "word_count": word_count,
                    "noise_score": noise_score,
                    "split_ratio": split_ratio,
                    "max_img_coverage": max_cov,
                }
            )

        substantial_text_pages = sum(1 for p in per_page if p["char_count"] >= 100)
        has_overall_text_layer = substantial_text_pages >= max(1, int(page_count * 0.2)) if page_count > 0 else False
        substantial_char_counts = [int(p["char_count"]) for p in per_page if int(p["char_count"]) >= 100]
        median_text_chars = float(statistics.median(substantial_char_counts)) if substantial_char_counts else 0.0
        photo_char_cap = max(160.0, min(550.0, median_text_chars * 0.32)) if median_text_chars >= 600.0 else 160.0

        empty_pages: List[int] = []
        dirty_pages: List[int] = []
        photo_plate_pages: List[int] = []

        for p in per_page:
            pg = int(p["page"])
            cc = int(p["char_count"])
            ns = float(p["noise_score"])
            sr = float(p["split_ratio"])
            cov = float(p["max_img_coverage"])

            if cc < 30:
                if has_overall_text_layer and cov >= 0.55:
                    photo_plate_pages.append(pg)
                else:
                    empty_pages.append(pg)
            elif has_overall_text_layer and cov >= 0.60 and (cc < photo_char_cap or (cc < median_text_chars * 0.50 and ns >= 0.10)):
                photo_plate_pages.append(pg)
            elif ns >= 0.045 or sr >= 0.030:
                dirty_pages.append(pg)

        if has_overall_text_layer and photo_plate_pages:
            try:
                from toc_engine import parse_printed_contents

                sample_lines: List[List[_LineBox]] = []
                # Extract lines only for frontmatter (<=25) + candidate plates + ±2 neighbor pages for fast inspection
                cand_set: set[int] = set(range(min(25, page_count)))
                for p1 in photo_plate_pages:
                    for d in (-2, -1, 0, 1, 2):
                        idx_n = (p1 - 1) + d
                        if 0 <= idx_n < page_count:
                            cand_set.add(idx_n)
                # Also sample evenly spaced pages across the book so HF cluster detection works reliably
                step = max(1, page_count // 12)
                for idx_s in range(0, page_count, step):
                    cand_set.add(idx_s)
                lines_by_idx: Dict[int, List[_LineBox]] = {}
                for idx_c in sorted(cand_set):
                    lines_by_idx[idx_c] = _extract_page_lines(doc[idx_c], idx_c)
                front_lines = [lines_by_idx.get(i, []) for i in range(min(25, page_count))]
                _, inspect_contents_idx = parse_printed_contents(front_lines)
                sample_lines = [lines_by_idx.get(i, []) for i in range(page_count)]
                cluster_input = [ln for idx_c, ln in sorted(lines_by_idx.items())]
                inspect_hf = _find_fuzzy_hf_clusters(cluster_input)
                cov_list = [float(p["max_img_coverage"]) for p in per_page]
                refined_plates = _refine_photo_plate_set(
                    set(photo_plate_pages),
                    cov_list,
                    sample_lines,
                    inspect_hf,
                    inspect_contents_idx,
                )
                photo_plate_pages = sorted(refined_plates)
            except Exception:
                pass

        total_chars = sum(int(p["char_count"]) for p in per_page)
        avg_chars = (total_chars / page_count) if page_count > 0 else 0.0
        non_empty_chars = [int(p["char_count"]) for p in per_page if int(p["char_count"]) > 0]
        avg_non_empty = (sum(non_empty_chars) / len(non_empty_chars)) if non_empty_chars else 0.0

        empty_ratio = len(empty_pages) / max(1, page_count)
        dirty_ratio = len(dirty_pages) / max(1, page_count)
        is_picktype_repaired = "picktype" in producer.lower()
        is_scanner_producer = (not is_picktype_repaired) and any(k in f"{creator} {producer}".lower() for k in SCANNER_KEYWORDS)

        if page_count == 0 or empty_ratio >= 0.65 or (avg_non_empty < 30 and len(empty_pages) > 0):
            verdict = "scannedUnOCRd"
        elif empty_ratio >= 0.10 or len(empty_pages) >= 3:
            verdict = "partialOCR"
        elif (
            dirty_ratio >= 0.06
            or (len(dirty_pages) >= 5 and dirty_ratio >= 0.015)
            or (is_scanner_producer and len(dirty_pages) >= 5 and dirty_ratio >= 0.012)
        ):
            verdict = "dirtyOCR"
        else:
            verdict = "nativeClean"

        text_pages = [p for p in per_page if int(p["char_count"]) >= 30]
        avg_noise = (
            sum(float(p["noise_score"]) for p in text_pages)
            / max(1, len(text_pages))
        )
        avg_split = (
            sum(float(p["split_ratio"]) for p in text_pages)
            / max(1, len(text_pages))
        )
        corruption_rate = round(min(1.0, max(avg_noise + avg_split * 0.5, dirty_ratio * 0.7)), 4)

        penalty = 0.0
        penalty += empty_ratio * 70.0
        penalty += min(22.0, dirty_ratio * 80.0 + len(dirty_pages) * 0.8)
        penalty += min(35.0, corruption_rate * 260.0)
        if is_scanner_producer and dirty_pages:
            penalty += 6.0
        raw_score = int(round(100.0 - penalty))
        if verdict == "scannedUnOCRd":
            health_score = max(0, min(25, raw_score))
        elif verdict == "partialOCR":
            health_score = max(15, min(75, raw_score))
        elif verdict == "dirtyOCR":
            health_score = max(20, min(82, raw_score))
        else:
            health_score = max(83, min(100, raw_score))

        embedded_image_count = (
            len(non_fullpage_images)
            if (non_fullpage_images or not has_overall_text_layer)
            else len(photo_plate_pages)
        )
        if has_overall_text_layer and embedded_image_count == 0 and len(photo_plate_pages) > 0:
            embedded_image_count = len(photo_plate_pages)

        return {
            "page_count": page_count,
            "outline_count": outline_count,
            "creator": creator,
            "producer": producer,
            "verdict": verdict,
            "health_score": health_score,
            "avg_chars_per_page": round(avg_chars, 2),
            "empty_pages": empty_pages,
            "dirty_pages": dirty_pages,
            "photo_plate_pages": photo_plate_pages,
            "embedded_image_count": embedded_image_count,
            "estimated_corruption_rate": corruption_rate,
        }
    finally:
        doc.close()


@dataclass
class _LineBox:
    page_idx: int  # 0-based
    page_height: float
    page_width: float
    x0: float
    y0: float
    x1: float
    y1: float
    font_size: float
    is_bold: bool
    text: str

    @property
    def y_mid(self) -> float:
        return 0.5 * (self.y0 + self.y1)

    @property
    def x_mid(self) -> float:
        return 0.5 * (self.x0 + self.x1)


def _extract_page_lines(page: "fitz.Page", page_idx: int) -> List[_LineBox]:
    pw = max(1.0, float(page.rect.width))
    ph = max(1.0, float(page.rect.height))
    d = page.get_text("dict")
    lines: List[_LineBox] = []
    for block in d.get("blocks", []):
        if block.get("type") != 0:
            continue
        for ln in block.get("lines", []):
            spans = ln.get("spans", [])
            if not spans:
                continue
            parts: List[str] = []
            sizes: List[float] = []
            bold_chars = 0
            total_chars = 0
            for sp in spans:
                s_txt = str(sp.get("text") or "")
                if not s_txt:
                    continue
                parts.append(s_txt)
                sz = float(sp.get("size") or 0.0)
                if sz > 0 and s_txt.strip():
                    sizes.append(sz)
                flags = int(sp.get("flags") or 0)
                n = len(s_txt.strip())
                total_chars += n
                if flags & (1 << 4):  # fitz bold bit
                    bold_chars += n
            text = re.sub(r"[ \t]+", " ", "".join(parts)).strip()
            if not text:
                continue
            bbox = ln.get("bbox") or (0.0, 0.0, pw, 0.0)
            avg_sz = statistics.median(sizes) if sizes else 0.0
            is_bold = total_chars > 0 and (bold_chars / total_chars) >= 0.65
            lines.append(
                _LineBox(
                    page_idx=page_idx,
                    page_height=ph,
                    page_width=pw,
                    x0=float(bbox[0]),
                    y0=float(bbox[1]),
                    x1=float(bbox[2]),
                    y1=float(bbox[3]),
                    font_size=avg_sz,
                    is_bold=is_bold,
                    text=text,
                )
            )
    return _order_lines_for_reading(lines, pw)


def _order_lines_for_reading(lines: List[_LineBox], page_width: float) -> List[_LineBox]:
    """Detect simple 2-column layouts and sort left column then right column."""
    if len(lines) < 8:
        return sorted(lines, key=lambda ln: (round(ln.y0, 1), ln.x0))

    mid = page_width * 0.5
    left = [ln for ln in lines if ln.x1 < mid * 1.04 and (ln.x1 - ln.x0) < page_width * 0.52]
    right = [ln for ln in lines if ln.x0 > mid * 0.96 and (ln.x1 - ln.x0) < page_width * 0.52]
    spanning = [ln for ln in lines if ln not in left and ln not in right]

    if len(left) >= 4 and len(right) >= 4:
        # Check vertical overlap confirms side-by-side columns rather than alternating ragged lines.
        left_span = (min(ln.y0 for ln in left), max(ln.y1 for ln in left))
        right_span = (min(ln.y0 for ln in right), max(ln.y1 for ln in right))
        overlap = min(left_span[1], right_span[1]) - max(left_span[0], right_span[0])
        if overlap > 80.0:
            spanning_sorted = sorted(spanning, key=lambda ln: (ln.y0, ln.x0))
            col_top = min(left_span[0], right_span[0])
            col_bot = max(left_span[1], right_span[1])
            header_lines = [ln for ln in spanning_sorted if ln.y_mid < col_top]
            footer_lines = [ln for ln in spanning_sorted if ln.y_mid > col_bot]
            middle_span = [ln for ln in spanning_sorted if col_top <= ln.y_mid <= col_bot]
            left.sort(key=lambda ln: (round(ln.y0, 1), ln.x0))
            right.sort(key=lambda ln: (round(ln.y0, 1), ln.x0))
            return header_lines + left + right + middle_span + footer_lines

    return sorted(lines, key=lambda ln: (round(ln.y0, 1), ln.x0))


def _find_fuzzy_hf_clusters(
    pages_lines: Sequence[Sequence[_LineBox]],
) -> List[str]:
    """Find normalized header/footer templates in top/bottom 10% bands via fuzzy clustering."""
    total_pages = len(pages_lines)
    if total_pages < 2:
        return []
    min_pages = 3 if total_pages > 5 else 2

    # Map normalized key -> set of page indices where it appeared in top/bottom 10%
    key_pages: Dict[str, set] = {}
    for p_idx, lines in enumerate(pages_lines):
        if not lines:
            continue
        for ln in lines:
            frac = ln.y_mid / max(1.0, ln.page_height)
            if not (frac <= 0.10 or frac >= 0.90):
                continue
            if len(ln.text) > 90:
                continue
            if _is_page_number_like(ln.text):
                continue
            norm = _normalize_hf_key(ln.text)
            if len(norm) < 3 or len(norm) > 60:
                continue
            # Merge into an existing cluster if SequenceMatcher ratio >= 0.62
            matched_rep: Optional[str] = None
            for rep in key_pages:
                if abs(len(rep) - len(norm)) > max(4, int(max(len(rep), len(norm)) * 0.45)):
                    continue
                if difflib.SequenceMatcher(None, rep, norm).ratio() >= 0.62:
                    matched_rep = rep
                    break
            if matched_rep is not None:
                key_pages[matched_rep].add(p_idx)
            else:
                key_pages[norm] = {p_idx}

    return [rep for rep, pages in key_pages.items() if len(pages) >= min_pages]


def _matches_hf_cluster(text: str, clusters: Sequence[str]) -> bool:
    norm = _normalize_hf_key(text)
    if len(norm) < 3 or len(norm) > 60:
        return False
    for rep in clusters:
        if abs(len(rep) - len(norm)) > max(4, int(max(len(rep), len(norm)) * 0.45)):
            continue
        if difflib.SequenceMatcher(None, rep, norm).ratio() >= 0.62:
            return True
    return False


def _is_list_marker(text: str) -> bool:
    return bool(re.match(r"^(?:[-*•]\s+|\d+[.)、]\s+)", text))


def _ends_sentence(text: str) -> bool:
    t = text.rstrip()
    if not t:
        return True
    return t.endswith(SENTENCE_END_CHARS)


def _should_insert_space(lhs: str, rhs: str) -> bool:
    if not lhs or not rhs:
        return False
    a, b = ord(lhs[-1]), ord(rhs[0])
    cjk_a = (0x4E00 <= a <= 0x9FFF) or (0x3400 <= a <= 0x4DBF) or (0x3000 <= a <= 0x303F)
    cjk_b = (0x4E00 <= b <= 0x9FFF) or (0x3400 <= b <= 0x4DBF) or (0x3000 <= b <= 0x303F)
    return not (cjk_a or cjk_b)


def _join_wrapped_lines(lhs: str, rhs: str) -> str:
    try:
        from text_reflow import rejoin_hyphenated_pair

        rejoined = rejoin_hyphenated_pair(lhs, rhs)
        if rejoined is not None:
            return rejoined
    except Exception:
        pass
    if len(lhs) >= 2 and lhs.endswith("-") and lhs[-2].isascii() and lhs[-2].isalpha() and rhs and rhs[0].isascii() and rhs[0].islower():
        return lhs[:-1] + rhs
    return lhs + (" " if _should_insert_space(lhs, rhs) else "") + rhs


CAPTION_PREFIX_RE = re.compile(
    r"^(?:fig(?:ure)?\.?|photo|plate|illustration|chart|table|image|图|表|插图)\s*[\dA-Za-z\-.:]*",
    re.IGNORECASE,
)


def _save_jpeg_capped(
    pix: "fitz.Pixmap",
    out_path: Path,
    max_edge: int = 1600,
    quality: int = 88,
) -> None:
    """Save a PyMuPDF Pixmap as an RGB JPEG with its longest edge capped at max_edge."""
    out_path.parent.mkdir(parents=True, exist_ok=True)
    # Convert alpha / CMYK / grayscale cleanly to RGB
    if pix.alpha or (pix.colorspace is not None and pix.colorspace.n != 3):
        rgb = fitz.Pixmap(fitz.csRGB, pix)
    else:
        rgb = pix
    try:
        from PIL import Image  # type: ignore

        img = Image.frombytes("RGB", (rgb.width, rgb.height), rgb.samples)
        longest = max(img.width, img.height)
        if max_edge > 0 and longest > max_edge:
            scale = max_edge / float(longest)
            img = img.resize(
                (max(1, int(round(img.width * scale))), max(1, int(round(img.height * scale)))),
                Image.Resampling.LANCZOS,
            )
        img.save(out_path, format="JPEG", quality=quality, optimize=True)
    except Exception:
        rgb.save(str(out_path))


def _clean_md_caption(text: str) -> str:
    cleaned = re.sub(r"\s+", " ", (text or "")).strip()
    return cleaned.replace("[", "\\[").replace("]", "\\]")


def _is_garbage_ocr_line(text: str) -> bool:
    """Detect pure photo-plate OCR noise lines like `\\\\ 1111111 u,111 J .'1 11`."""
    t = text.strip()
    if not t:
        return True
    alpha_digits = re.findall(r"[A-Za-z0-9]", t)
    if len(alpha_digits) < 3:
        return True
    real_words = re.findall(r"[A-Za-z]{3,}", t)
    if not real_words and len(t) >= 8:
        return True
    weird = len(WEIRD_OCR_SYMBOL_RE.findall(t))
    if weird >= 2 and (weird / max(1, len(t))) >= 0.08:
        return True
    return False


@dataclass
class _ExtractedFigure:
    y0: float
    x0: float
    y1: float
    x1: float
    rel_path: str
    caption: str = ""
    is_photo_plate: bool = False


def _extract_native_page_images(
    doc: "fitz.Document",
    page: "fitz.Page",
    page_1: int,
    xref_page_counts: Dict[int, int],
    has_text_layer: bool,
    media_dir: Path,
    media_prefix: str,
    max_edge: int = 1600,
) -> List[_ExtractedFigure]:
    """Extract non-watermark, non-icon, non-fullpage-scan embedded images from a PDF page."""
    rect = page.rect
    page_area = max(1.0, rect.width * rect.height)
    figures: List[_ExtractedFigure] = []
    seen_rects: List[Tuple[float, float, float, float]] = []
    img_counter = 0

    try:
        raw_images = page.get_images(full=True)
    except Exception:
        return figures

    for img in raw_images:
        xref = int(img[0])
        img_w, img_h = int(img[2]), int(img[3])
        if img_w < 96 or img_h < 96:
            continue
        # Skip repeated watermarks / running logos appearing across 3+ pages
        if doc.page_count >= 3 and xref_page_counts.get(xref, 0) >= 3:
            continue
        try:
            rects = page.get_image_rects(xref)
        except Exception:
            continue
        for r in rects:
            inter = r & rect
            if inter.is_empty:
                continue
            cov = (inter.width * inter.height) / page_area
            if cov < 0.015:
                continue
            if has_text_layer and cov >= 0.85:
                continue
            # Deduplicate identical placement rects
            key = (round(inter.x0, 1), round(inter.y0, 1), round(inter.x1, 1), round(inter.y1, 1))
            if key in seen_rects:
                continue
            seen_rects.append(key)

            try:
                pix = fitz.Pixmap(doc, xref)
            except Exception:
                continue
            img_counter += 1
            fname = f"p{page_1:04d}_img{img_counter:02d}.jpg"
            _save_jpeg_capped(pix, media_dir / fname, max_edge=max_edge, quality=88)
            prefix = media_prefix.rstrip("/")
            rel = f"{prefix}/{fname}" if prefix else fname
            figures.append(
                _ExtractedFigure(
                    y0=float(inter.y0),
                    x0=float(inter.x0),
                    y1=float(inter.y1),
                    x1=float(inter.x1),
                    rel_path=rel,
                )
            )
    return figures


def _bind_page_captions(
    figures: List[_ExtractedFigure],
    lines: List[_LineBox],
    median_font_size: float,
) -> Tuple[set[int], int]:
    """Bind nearby caption lines to extracted figures; returns (consumed_line_indices, captions_bound)."""
    if not figures or not lines:
        return set(), 0
    consumed: set[int] = set()
    bound_count = 0
    for fig in figures:
        if fig.is_photo_plate:
            continue
        fw = max(1.0, fig.x1 - fig.x0)
        page_h = max(1.0, lines[0].page_height)
        best_idx: Optional[int] = None
        best_score = float("inf")
        for idx, ln in enumerate(lines):
            if idx in consumed:
                continue
            txt = ln.text.strip()
            if not txt or len(txt) > 180:
                continue
            lw = max(1.0, ln.x1 - ln.x0)
            overlap_x = min(fig.x1, ln.x1) - max(fig.x0, ln.x0)
            if overlap_x <= 0 or (overlap_x / min(fw, lw)) < 0.25:
                continue
            is_below = ln.y0 >= fig.y1 - 8.0 and (ln.y0 - fig.y1) <= 0.08 * page_h
            is_above = fig.y0 >= ln.y1 - 8.0 and (fig.y0 - ln.y1) <= 0.05 * page_h
            if not (is_below or is_above):
                continue
            v_dist = max(0.0, (ln.y0 - fig.y1) if is_below else (fig.y0 - ln.y1))
            has_cap_prefix = bool(CAPTION_PREFIX_RE.match(txt))
            is_smaller = ln.font_size > 0 and ln.font_size <= median_font_size * 0.96
            is_short = len(txt) <= 100
            if not (has_cap_prefix or is_smaller or (is_short and not _ends_sentence(txt)) or (is_short and is_below and v_dist <= 0.035 * page_h)):
                continue
            score = v_dist + (0.0 if is_below else 20.0) - (18.0 if has_cap_prefix else 0.0)
            if score < best_score:
                best_score = score
                best_idx = idx
        if best_idx is not None:
            consumed.add(best_idx)
            fig.caption = _clean_md_caption(lines[best_idx].text)
            bound_count += 1
    return consumed, bound_count


def _refine_photo_plate_set(
    initial_plates: set[int],
    page_covs: Sequence[float],
    page_lines: Sequence[Sequence[_LineBox]],
    hf_clusters: Sequence[str],
    contents_page_indices: set[int],
) -> set[int]:
    """Refines photo-plate candidates: protects Contents & short chapter ends, bridges insert gaps."""
    total_pages = len(page_covs)
    if total_pages == 0:
        return set()

    def _has_top_hf_match(p_idx: int) -> bool:
        if not hf_clusters or p_idx >= len(page_lines):
            return False
        lines = page_lines[p_idx]
        sizes = [ln.font_size for ln in lines if ln.font_size > 0]
        med_fs = float(statistics.median(sizes)) if sizes else 11.0
        for ln in lines:
            frac = ln.y_mid / max(1.0, ln.page_height)
            # Ignore huge cover/magazine display headlines (e.g. `APPLE'S` on BusinessWeek cover)
            if ln.font_size > med_fs * 1.35:
                continue
            if frac <= 0.11 and 4 <= len(ln.text.strip()) <= 90 and _matches_hf_cluster(ln.text, hf_clusters):
                return True
        return False

    refined: set[int] = set()
    for p1 in initial_plates:
        p_idx = p1 - 1
        if p_idx in contents_page_indices:
            continue
        if p_idx < len(page_lines):
            prose_lines = sum(1 for ln in page_lines[p_idx] if len(ln.text.strip()) >= 45)
            if _has_top_hf_match(p_idx) and prose_lines >= 2:
                continue
        refined.add(p1)

    # Bridge gaps inside contiguous mid-book photo inserts (e.g. magazine covers p.198-200, 202)
    for _pass in range(2):
        snapshot = set(refined)
        added_any = False
        for p_idx in range(total_pages):
            p1 = p_idx + 1
            if p1 in snapshot or p_idx in contents_page_indices:
                continue
            if page_covs[p_idx] < 0.80:
                continue
            if _has_top_hf_match(p_idx):
                continue
            left_plate = any((p1 - d) in snapshot for d in (1, 2, 3))
            right_plate = any((p1 + d) in snapshot for d in (1, 2, 3))
            if left_plate and right_plate:
                refined.add(p1)
                added_any = True
                continue
            nearby_plates = sum(1 for d in (-2, -1, 1, 2) if (p1 + d) in snapshot)
            if nearby_plates >= 2 and p_idx < len(page_lines):
                lines = page_lines[p_idx]
                if lines:
                    short_lines = sum(1 for ln in lines if len(ln.text.strip()) < 36)
                    if short_lines / max(1, len(lines)) >= 0.55:
                        refined.add(p1)
                        added_any = True
        if not added_any:
            break
    return refined


def extract_pdf_to_markdown(
    pdf_path: str,
    out_path: str,
    skip_headers_footers: bool = True,
    ocr_override_json: Optional[str] = None,
    start_page: Optional[int] = None,
    end_page: Optional[int] = None,
    media_dir: Optional[str] = None,
    embed_photo_plates: bool = False,
    media_prefix: str = "media",
    image_max_edge: int = 1600,
    mark_ambiguous_breaks: bool = False,
) -> Dict[str, object]:
    """Extract PDF into clean Markdown using PyMuPDF coordinates, fuzzy header removal, images & captions."""
    if fitz is None:
        raise ImportError("PyMuPDF (fitz) is not installed.")
    t0 = time.perf_counter()
    target = Path(pdf_path).expanduser()
    if not target.is_file():
        raise FileNotFoundError(f"File not found: {target}")

    media_path = Path(media_dir).expanduser() if media_dir else None
    if media_path is not None:
        media_path.mkdir(parents=True, exist_ok=True)

    overrides: Dict[int, str] = {}
    if ocr_override_json:
        ov_path = Path(ocr_override_json).expanduser()
        if ov_path.is_file():
            raw_ov = json.loads(ov_path.read_text(encoding="utf-8"))
            if isinstance(raw_ov, dict):
                for k, v in raw_ov.items():
                    try:
                        overrides[int(k)] = str(v)
                    except (TypeError, ValueError):
                        pass

    doc = fitz.open(str(target))
    try:
        total_pages = doc.page_count
        p_start = max(0, (start_page - 1) if start_page else 0)
        p_end = min(total_pages, end_page if end_page else total_pages)

        # Always pre-scan pages for photo-plate detection (so magazine headlines never leak into EPUB TOC
        # even when media extraction is disabled). Collect xref page counts only when extracting media.
        xref_pages: Dict[int, set] = {}
        page_char_counts: List[int] = []
        page_covs: List[float] = []
        page_noises: List[float] = []
        collect_xrefs = media_path is not None or embed_photo_plates
        for idx in range(total_pages):
            pg = doc[idx]
            txt = pg.get_text("text") or ""
            cc, _, ns, _ = _compute_page_text_metrics(txt)
            page_char_counts.append(cc)
            page_noises.append(ns)
            page_covs.append(_page_max_image_coverage(pg))
            if collect_xrefs:
                try:
                    for im in pg.get_images(full=True):
                        xref_pages.setdefault(int(im[0]), set()).add(idx)
                except Exception:
                    pass
        xref_page_counts = {x: len(s) for x, s in xref_pages.items()}
        substantial_ccs = [c for c in page_char_counts if c >= 100]
        has_overall_text_layer = len(substantial_ccs) >= max(1, int(total_pages * 0.2)) if total_pages > 0 else False
        median_text_chars = float(statistics.median(substantial_ccs)) if substantial_ccs else 0.0
        photo_char_cap = max(160.0, min(550.0, median_text_chars * 0.32)) if median_text_chars >= 600.0 else 160.0
        photo_plate_set: set[int] = set()
        if page_char_counts:
            for idx in range(total_pages):
                cc, ns, cov = page_char_counts[idx], page_noises[idx], page_covs[idx]
                if cc < 30 and has_overall_text_layer and cov >= 0.55:
                    photo_plate_set.add(idx + 1)
                elif has_overall_text_layer and cov >= 0.60 and (cc < photo_char_cap or (cc < median_text_chars * 0.50 and ns >= 0.10)):
                    photo_plate_set.add(idx + 1)

        from toc_engine import (
            clean_heading_artifacts,
            is_latin_dominant_document,
            is_standalone_chapter_number,
            is_valid_heading_candidate,
            match_printed_contents_to_pages,
            merge_heading_texts,
            parse_printed_contents,
            validate_pdf_toc,
        )

        # Extract raw coordinate lines first so header clusters, Contents & photo plates agree.
        raw_pages: List[List[_LineBox]] = []
        for idx in range(p_start, p_end):
            page_1 = idx + 1
            if page_1 in overrides:
                raw_pages.append([])
            else:
                raw_pages.append(_extract_page_lines(doc[idx], idx))

        hf_clusters = _find_fuzzy_hf_clusters(raw_pages) if skip_headers_footers else []
        hf_clusters_for_plates = hf_clusters if hf_clusters else _find_fuzzy_hf_clusters(raw_pages)

        # Always detect printed Contents pages on full-book scans so they are protected from photo-plate tagging.
        contents_page_indices: set[int] = set()
        printed_entries: List[Dict[str, Any]] = []
        if p_start == 0 and p_end == total_pages:
            printed_entries, contents_page_indices = parse_printed_contents(raw_pages)
            photo_plate_set = _refine_photo_plate_set(
                photo_plate_set,
                page_covs,
                raw_pages,
                hf_clusters_for_plates,
                contents_page_indices,
            )

        # Build TOC lookup: 0-based page -> list of (level, normalized_title, raw_title)
        toc_by_page: Dict[int, List[Tuple[int, str, str]]] = {}
        resolved_toc_entries: List[List[Any]] = []
        existing_toc_raw: List[List[Any]] = []
        toc_used = 0
        has_existing_pdf_toc = False
        for level, title, page_num in doc.get_toc(simple=True):
            p_idx = int(page_num) - 1
            if p_start <= p_idx < p_end:
                t_clean = clean_heading_artifacts(str(title))
                if t_clean:
                    has_existing_pdf_toc = True
                    existing_toc_raw.append([max(1, min(3, int(level))), t_clean, int(page_num)])
                    toc_by_page.setdefault(p_idx, []).append((max(1, min(3, int(level))), _normalize_hf_key(t_clean), t_clean))

        if p_start == 0 and p_end == total_pages:
            use_printed = False
            if not has_existing_pdf_toc and printed_entries:
                use_printed = True
            elif has_existing_pdf_toc and printed_entries and not validate_pdf_toc(
                existing_toc_raw, raw_pages, contents_page_indices, photo_plate_set
            ):
                use_printed = True
            if use_printed:
                p_toc_map, p_resolved = match_printed_contents_to_pages(
                    printed_entries,
                    raw_pages,
                    contents_page_indices,
                    photo_plate_set,
                )
                if not has_existing_pdf_toc or len(p_resolved) >= 6:
                    toc_by_page = p_toc_map
                    resolved_toc_entries = p_resolved
                    has_existing_pdf_toc = False

        total_toc_count = sum(len(v) for v in toc_by_page.values())
        is_latin_dominant = is_latin_dominant_document(raw_pages)
        headings_merged = 0
        headings_rejected = 0

        headers_removed = 0
        images_extracted = 0
        captions_bound = 0
        photo_plates_embedded = 0
        skipped_photo_plates = 0

        # Estimate global body font size, line gap, left/right margins from non-edge lines.
        all_sizes: List[float] = []
        all_gaps: List[float] = []
        all_x0: List[float] = []
        all_x1: List[float] = []

        filtered_pages: List[Tuple[int, List[_LineBox]]] = []
        for offset, lines in enumerate(raw_pages):
            p_idx = p_start + offset
            kept: List[_LineBox] = []
            for ln in lines:
                frac = ln.y_mid / max(1.0, ln.page_height)
                if skip_headers_footers and (frac <= 0.11 or frac >= 0.89):
                    if _is_page_number_like(ln.text):
                        headers_removed += 1
                        continue
                    if hf_clusters and len(ln.text) <= 90 and _matches_hf_cluster(ln.text, hf_clusters):
                        headers_removed += 1
                        continue
                kept.append(ln)

            if kept:
                prev_ln: Optional[_LineBox] = None
                for ln in kept:
                    if ln.font_size > 0:
                        all_sizes.append(ln.font_size)
                    if len(ln.text) >= 18:
                        all_x0.append(ln.x0)
                        all_x1.append(ln.x1)
                    if prev_ln is not None and abs(ln.x0 - prev_ln.x0) < 40.0 and ln.y0 > prev_ln.y0:
                        gap = ln.y0 - prev_ln.y0
                        if 4.0 <= gap <= 48.0:
                            all_gaps.append(gap)
                    prev_ln = ln
            filtered_pages.append((p_idx, kept))

        median_font_size = statistics.median(all_sizes) if all_sizes else 11.0
        median_line_gap = statistics.median(all_gaps) if all_gaps else (median_font_size * 1.25)
        if all_x0:
            sorted_x0 = sorted(all_x0)
            body_left_x = sorted_x0[int(len(sorted_x0) * 0.15)]
        else:
            body_left_x = 0.0
        if all_x1:
            sorted_x1 = sorted(all_x1)
            body_right_x = sorted_x1[int(len(sorted_x1) * 0.90)]
        else:
            body_right_x = 500.0
        body_width = max(120.0, body_right_x - body_left_x)
        heading_font_thresh = median_font_size * 1.25
        indent_thresh = max(8.0, 0.75 * median_font_size)

        blocks: List[str] = []
        block_is_heading: List[bool] = []
        seen_first_heading = False

        for p_idx, kept in filtered_pages:
            page_1 = p_idx + 1
            if page_1 in overrides:
                ov_txt = overrides[page_1].strip()
                if ov_txt:
                    blocks.append(ov_txt)
                    block_is_heading.append(ov_txt.startswith("#"))
                continue

            is_plate = page_1 in photo_plate_set
            if is_plate:
                clean_plate_lines = [ln.text.strip() for ln in kept if not _is_garbage_ocr_line(ln.text)]
                if embed_photo_plates and media_path is not None:
                    pg = doc[p_idx]
                    scale = 180.0 / 72.0
                    pix = pg.get_pixmap(matrix=fitz.Matrix(scale, scale), alpha=False)
                    fname = f"p{page_1:04d}_plate.jpg"
                    _save_jpeg_capped(pix, media_path / fname, max_edge=image_max_edge, quality=88)
                    prefix = media_prefix.rstrip("/")
                    rel = f"{prefix}/{fname}" if prefix else fname
                    cap = _clean_md_caption(" ".join(clean_plate_lines)[:200]) if clean_plate_lines else ""
                    blocks.append(f"![{cap}]({rel})")
                    block_is_heading.append(True)
                    photo_plates_embedded += 1
                    images_extracted += 1
                    if cap:
                        captions_bound += 1
                else:
                    skipped_photo_plates += 1
                    if clean_plate_lines:
                        blocks.append(" ".join(clean_plate_lines))
                        block_is_heading.append(False)
                continue

            # Extract native non-fullpage embedded figures & bind captions
            page_figs: List[_ExtractedFigure] = []
            consumed_caption_indices: set[int] = set()
            if media_path is not None:
                page_figs = _extract_native_page_images(
                    doc=doc,
                    page=doc[p_idx],
                    page_1=page_1,
                    xref_page_counts=xref_page_counts,
                    has_text_layer=has_overall_text_layer,
                    media_dir=media_path,
                    media_prefix=media_prefix,
                    max_edge=image_max_edge,
                )
                images_extracted += len(page_figs)
                if page_figs and kept:
                    consumed_caption_indices, bound = _bind_page_captions(page_figs, kept, median_font_size)
                    captions_bound += bound
                page_figs.sort(key=lambda f: f.y0)

            if not kept and not page_figs:
                continue

            # Compute per-page left margin if available (odd/even pages often shift horizontally in scanned books!).
            page_x0s = sorted(ln.x0 for ln in kept if len(ln.text) >= 18)
            page_x1s = sorted(ln.x1 for ln in kept if len(ln.text) >= 18)
            page_left_x = page_x0s[int(len(page_x0s) * 0.15)] if len(page_x0s) >= 4 else body_left_x
            page_right_x = page_x1s[int(len(page_x1s) * 0.90)] if len(page_x1s) >= 4 else body_right_x
            page_body_width = max(120.0, page_right_x - page_left_x)

            toc_entries = list(toc_by_page.get(p_idx, []))
            used_toc_keys_on_page: set[int] = set()
            is_contents_page = p_idx in contents_page_indices
            prev_ln: Optional[_LineBox] = None
            fig_cursor = 0
            page_block_start = len(blocks)

            def _emit_figs_before(y_limit: float) -> None:
                nonlocal fig_cursor, prev_ln
                while fig_cursor < len(page_figs) and page_figs[fig_cursor].y0 <= y_limit:
                    fig = page_figs[fig_cursor]
                    blocks.append(f"![{fig.caption}]({fig.rel_path})")
                    block_is_heading.append(True)
                    prev_ln = None
                    fig_cursor += 1

            # For anchored pages without explicit title match (e.g. heavily degraded chapter opener),
            # emit the anchor heading once at top when none of the lines matched later.
            matched_toc_any_on_page = False
            if is_contents_page and kept:
                # Keep printed Contents page flat (do not promote every chapter row as a split heading)
                if p_idx == min(contents_page_indices):
                    blocks.append("# Contents")
                    block_is_heading.append(True)
                content_rows = []
                for ln in kept:
                    cleaned = clean_heading_artifacts(ln.text)
                    if cleaned and cleaned.lower().replace(" ", "") not in ("contents", "tableofcontents", "目录", "目錄", "目次"):
                        content_rows.append(cleaned)
                if content_rows:
                    blocks.append("\n".join(content_rows))
                    block_is_heading.append(False)
                continue

            idx_in_page = 0
            while idx_in_page < len(kept):
                if idx_in_page in consumed_caption_indices:
                    idx_in_page += 1
                    continue
                ln = kept[idx_in_page]
                _emit_figs_before(ln.y0)
                txt = clean_heading_artifacts(ln.text)
                if not txt:
                    idx_in_page += 1
                    continue

                # 1) Check TOC anchor match first (single line or merged 2-3 consecutive large lines)
                matched_toc_level: Optional[int] = None
                matched_toc_title: Optional[str] = None
                matched_advance = 1
                if toc_entries and len(txt) <= 100:
                    # Build up to 3 candidate lookahead spans for split headings like `8` + `A Company in Trouble`
                    span_cands: List[Tuple[str, int]] = [(txt, 1)]
                    comb = txt
                    for step in range(1, 3):
                        nxt_i = idx_in_page + step
                        if nxt_i >= len(kept) or nxt_i in consumed_caption_indices:
                            break
                        nxt_ln = kept[nxt_i]
                        if (nxt_ln.y0 - kept[nxt_i - 1].y0) > max(ln.font_size, nxt_ln.font_size, 12.0) * 2.5:
                            break
                        if nxt_ln.font_size >= median_font_size * 1.15 or is_standalone_chapter_number(comb) is not None:
                            comb = merge_heading_texts(comb, clean_heading_artifacts(nxt_ln.text))
                            span_cands.append((comb, step + 1))
                        else:
                            break

                    for t_idx, (lvl, norm_t, raw_t) in enumerate(toc_entries):
                        if t_idx in used_toc_keys_on_page or not norm_t:
                            continue
                        norm_raw = _normalize_hf_key(raw_t)
                        for cand_str, adv in reversed(span_cands):
                            norm_c = _normalize_hf_key(cand_str)
                            if not norm_c:
                                continue
                            norm_c_no_num = re.sub(r"^\d+", "", norm_c)
                            if (
                                norm_c == norm_t
                                or norm_c == norm_raw
                                or (norm_c_no_num and norm_c_no_num == norm_t)
                                or difflib.SequenceMatcher(None, norm_c, norm_t).ratio() >= 0.78
                                or (norm_c_no_num and difflib.SequenceMatcher(None, norm_c_no_num, norm_t).ratio() >= 0.78)
                            ):
                                matched_toc_level = lvl
                                matched_toc_title = raw_t
                                matched_advance = adv
                                used_toc_keys_on_page.add(t_idx)
                                toc_used += 1
                                matched_toc_any_on_page = True
                                if adv > 1:
                                    headings_merged += 1
                                break
                        if matched_toc_level is not None:
                            break

                if matched_toc_level is not None and matched_toc_title:
                    seen_first_heading = True
                    blocks.append(f"{'#' * matched_toc_level} {matched_toc_title}")
                    block_is_heading.append(True)
                    prev_ln = kept[idx_in_page + matched_advance - 1]
                    idx_in_page += matched_advance
                    continue

                # 2) Non-TOC heuristic headings: strict gating + multi-line merge
                v_gap_here = (ln.y0 - prev_ln.y0) if prev_ln is not None else 999.0
                # If a trusted printed or embedded PDF TOC already exists (>= 6 entries), suppress noisy heuristics.
                allow_heuristic = total_toc_count < 6
                is_large_heading = (
                    allow_heuristic
                    and ln.font_size >= heading_font_thresh
                    and is_valid_heading_candidate(
                        txt,
                        font_size=ln.font_size,
                        median_font_size=median_font_size,
                        x0=ln.x0,
                        page_left_x=page_left_x,
                        vertical_gap=v_gap_here,
                        median_line_gap=median_line_gap,
                        is_latin_dominant=is_latin_dominant,
                    )
                )
                if not is_large_heading and allow_heuristic and ln.font_size >= heading_font_thresh:
                    headings_rejected += 1

                if is_large_heading:
                    merged_heading = txt
                    adv = 1
                    # Look ahead up to 2 consecutive large heading lines to merge split chapter numbers/titles
                    while idx_in_page + adv < len(kept) and adv <= 2:
                        nxt_i = idx_in_page + adv
                        if nxt_i in consumed_caption_indices:
                            break
                        nxt_ln = kept[nxt_i]
                        nxt_txt = clean_heading_artifacts(nxt_ln.text)
                        if not nxt_txt:
                            break
                        gap_to_nxt = nxt_ln.y0 - kept[nxt_i - 1].y0
                        if (
                            gap_to_nxt <= max(ln.font_size, nxt_ln.font_size) * 2.4
                            and nxt_ln.font_size >= heading_font_thresh * 0.92
                            and is_valid_heading_candidate(
                                nxt_txt,
                                font_size=nxt_ln.font_size,
                                median_font_size=median_font_size,
                                x0=nxt_ln.x0,
                                page_left_x=page_left_x,
                                vertical_gap=999.0,
                                median_line_gap=median_line_gap,
                                is_latin_dominant=is_latin_dominant,
                            )
                        ):
                            merged_heading = merge_heading_texts(merged_heading, nxt_txt)
                            headings_merged += 1
                            adv += 1
                        else:
                            break

                    # Reject isolated standalone numbers (`8`) that did not merge with any title line
                    if is_standalone_chapter_number(merged_heading) is not None and not re.match(
                        r"^(?:Chapter|Part|Section|Appendix|第)", merged_heading, re.IGNORECASE
                    ):
                        headings_rejected += 1
                    else:
                        lvl = 1 if not seen_first_heading else 2
                        seen_first_heading = True
                        blocks.append(f"{'#' * lvl} {merged_heading}")
                        block_is_heading.append(True)
                        if not has_existing_pdf_toc:
                            resolved_toc_entries.append([lvl, merged_heading, page_1])
                        prev_ln = kept[idx_in_page + adv - 1]
                        idx_in_page += adv
                        continue

                is_indented = (ln.x0 - page_left_x) > indent_thresh
                is_list = _is_list_marker(txt)

                # Cross-page continuation merge
                if idx_in_page == 0 and blocks and not block_is_heading[-1]:
                    if not is_indented and not is_list and not _ends_sentence(blocks[-1]):
                        blocks[-1] = _join_wrapped_lines(blocks[-1], txt)
                        prev_ln = ln
                        idx_in_page += 1
                        continue
                    blocks.append(txt)
                    block_is_heading.append(False)
                    prev_ln = ln
                    idx_in_page += 1
                    continue

                if prev_ln is not None and blocks and not block_is_heading[-1]:
                    vertical_gap = ln.y0 - prev_ln.y0
                    large_gap = vertical_gap > (1.38 * median_line_gap)
                    prev_short = prev_ln.x1 < (page_right_x - 0.16 * page_body_width)
                    last_line_text = blocks[-1].splitlines()[-1] if blocks[-1] else ""
                    prev_ended = _ends_sentence(last_line_text)
                    prev_colon = last_line_text.rstrip().endswith((":", "："))

                    if large_gap or is_indented or is_list or _is_list_marker(last_line_text):
                        blocks.append(txt)
                        block_is_heading.append(False)
                    elif prev_short and prev_ended:
                        if mark_ambiguous_breaks:
                            blocks[-1] = blocks[-1] + "\n" + txt
                        else:
                            blocks.append(txt)
                            block_is_heading.append(False)
                    elif mark_ambiguous_breaks and ((prev_ended and not is_indented) or (prev_short and not prev_ended) or prev_colon):
                        blocks[-1] = blocks[-1] + "\n" + txt
                    else:
                        blocks[-1] = _join_wrapped_lines(blocks[-1], txt)
                else:
                    blocks.append(txt)
                    block_is_heading.append(False)

                prev_ln = ln
                idx_in_page += 1

            # Emit anchored TOC headings that didn't match an OCR line on the target page
            if toc_entries and not has_existing_pdf_toc:
                missing_anchors = [toc_entries[i] for i in range(len(toc_entries)) if i not in used_toc_keys_on_page]
                if missing_anchors and not matched_toc_any_on_page:
                    lvl, _nt, raw_t = missing_anchors[0]
                    insert_pos = min(page_block_start, len(blocks))
                    blocks.insert(insert_pos, f"{'#' * lvl} {raw_t}")
                    block_is_heading.insert(insert_pos, True)
                    toc_used += 1

            _emit_figs_before(float("inf"))

        markdown = "\n\n".join(blocks).strip()
        out = Path(out_path).expanduser()
        out.parent.mkdir(parents=True, exist_ok=True)
        out.write_text(markdown, encoding="utf-8")

        return {
            "page_count": p_end - p_start,
            "total_pages": total_pages,
            "char_count": len(markdown),
            "headers_removed": headers_removed,
            "paragraphs_count": len(blocks),
            "toc_headings_used": toc_used,
            "toc_entries": resolved_toc_entries,
            "printed_contents_pages": sorted(p + 1 for p in contents_page_indices),
            "headings_merged": headings_merged,
            "headings_rejected": headings_rejected,
            "images_extracted": images_extracted,
            "captions_bound": captions_bound,
            "photo_plates_embedded": photo_plates_embedded,
            "skipped_photo_plates": skipped_photo_plates,
            "elapsed_sec": round(time.perf_counter() - t0, 3),
            "output_path": str(out),
        }
    finally:
        doc.close()


def main(argv: Optional[List[str]] = None) -> int:
    parser = argparse.ArgumentParser(description="Picktype PyMuPDF inspector & coordinate extractor")
    group = parser.add_mutually_exclusive_group(required=True)
    group.add_argument("--inspect", dest="inspect_path", help="Inspect PDF quality and output JSON report")
    group.add_argument("--extract", dest="extract_path", help="Extract PDF to structured Markdown")
    parser.add_argument("--out", dest="out_path", help="Output Markdown path for --extract")
    parser.add_argument("--skip-headers-footers", action="store_true", help="Remove fuzzy-clustered headers & footers")
    parser.add_argument("--ocr-override-json", dest="ocr_override_json", help="JSON map {page_1based: text}")
    parser.add_argument("--start-page", type=int, default=None, help="Optional 1-based start page")
    parser.add_argument("--end-page", type=int, default=None, help="Optional 1-based end page")
    parser.add_argument("--media-dir", dest="media_dir", default=None, help="Extract embedded images to this folder")
    parser.add_argument("--media-prefix", dest="media_prefix", default="media", help="Markdown relative media prefix")
    parser.add_argument("--embed-photo-plates", action="store_true", help="Embed full-page photo plates as HD images")
    parser.add_argument("--mark-ambiguous-breaks", action="store_true", help="Keep uncertain line breaks as single newlines for CoreML reflow")
    parser.add_argument("--write-pdf-toc", dest="write_pdf_toc", default=None, help="Optionally write cleaned TOC bookmarks into target PDF")
    args = parser.parse_args(argv)

    try:
        if args.inspect_path:
            res = inspect_pdf(args.inspect_path)
            print(json.dumps(res, ensure_ascii=False))
            return 0
        if not args.out_path:
            parser.error("--out is required with --extract")
        res = extract_pdf_to_markdown(
            args.extract_path,
            args.out_path,
            skip_headers_footers=args.skip_headers_footers,
            ocr_override_json=args.ocr_override_json,
            start_page=args.start_page,
            end_page=args.end_page,
            media_dir=args.media_dir,
            embed_photo_plates=args.embed_photo_plates,
            media_prefix=args.media_prefix,
            mark_ambiguous_breaks=args.mark_ambiguous_breaks,
        )
        if args.write_pdf_toc and fitz is not None:
            toc_list = res.get("toc_entries") or []
            if isinstance(toc_list, list) and toc_list:
                target_pdf = Path(args.write_pdf_toc).expanduser()
                if target_pdf.is_file():
                    d = fitz.open(str(target_pdf))
                    try:
                        if not d.get_toc(simple=True):
                            d.set_toc(toc_list)
                            tmp_pdf = target_pdf.parent / f".{target_pdf.name}.toc.tmp"
                            d.save(str(tmp_pdf), garbage=3, deflate=True)
                            d.close()
                            tmp_pdf.replace(target_pdf)
                    finally:
                        if not d.is_closed:
                            d.close()
        print(json.dumps(res, ensure_ascii=False))
        return 0
    except FileNotFoundError as exc:
        print(str(exc), file=sys.stderr)
        return 2
    except ImportError as exc:
        print(str(exc), file=sys.stderr)
        return 3
    except Exception as exc:  # pragma: no cover
        print(f"{type(exc).__name__}: {exc}", file=sys.stderr)
        return 1


if __name__ == "__main__":
    raise SystemExit(main())
