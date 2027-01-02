#!/usr/bin/env python3
"""Lossless object-level dual-layer searchable PDF builder (PyMuPDF).

Replaces Quartz PDFContext page redrawing so that:
- Original image streams (DCTDecode / JBIG2 / CCITT / JPXDecode) pass through bit-for-bit.
- Old invisible OCR text layers (PDF render mode 3 Tr) are cleanly stripped before writing new text.
- Visible native vector text pages are untouched by default (zero duplicate copy-paste text).
- Built-in Base-14 / CID CJK fonts (helv / china-s / japan / korea) add ~0 bytes of font bloat.
- Original bookmarks/TOC, hyperlinks, page rotation, and metadata remain 100% intact.
"""

from __future__ import annotations

import argparse
import json
import os
import re
import sys
import uuid
from pathlib import Path
from typing import Any, Dict, List, Optional, Sequence, Set, Tuple

try:
    import pymupdf as fitz
except ImportError:  # pragma: no cover
    import fitz  # type: ignore[no-redef]


_UNICODE_FONT_CANDIDATES = (
    "/System/Library/Fonts/Supplemental/Arial Unicode.ttf",
    "/System/Library/Fonts/SFNS.ttf",
    "/Library/Fonts/Arial Unicode.ttf",
)

_SHARED_FONT_NAME = "pt_uni"


def _resolve_shared_unicode_font() -> Optional[str]:
    for cand in _UNICODE_FONT_CANDIDATES:
        if os.path.isfile(cand):
            return cand
    return None


def _clean_text_for_pdf(raw: str) -> str:
    text = (raw or "").strip()
    if not text or text == "<!-- image -->":
        return ""
    lines_out: List[str] = []
    for line in text.splitlines():
        trimmed = line.strip()
        if not trimmed:
            continue
        if trimmed.startswith("|") and trimmed.endswith("|"):
            stripped = trimmed.strip("| ")
            only_dashes = stripped.replace("|", "").replace(":", "").replace("-", "").strip()
            if not only_dashes:
                continue
            cells = [c.strip() for c in trimmed.strip("|").split("|")]
            lines_out.append("  ".join(cells))
        else:
            lines_out.append(trimmed)
    joined = "\n".join(lines_out)
    if "<table" in joined or "<td" in joined or "<tr" in joined:
        joined = re.sub(r"<[^>]+>", " ", joined)
        joined = re.sub(r"\s+", " ", joined).strip()
    return joined


def _bbox_to_rect(bbox: Optional[Sequence[float]], page_rect: fitz.Rect) -> fitz.Rect:
    vals = list(bbox) if bbox else [0.0, 0.0, 1000.0, 1000.0]
    y0 = max(0.0, min(1000.0, float(vals[0]))) if len(vals) > 0 else 0.0
    x0 = max(0.0, min(1000.0, float(vals[1]))) if len(vals) > 1 else 0.0
    y1 = max(0.0, min(1000.0, float(vals[2]))) if len(vals) > 2 else 1000.0
    x1 = max(0.0, min(1000.0, float(vals[3]))) if len(vals) > 3 else 1000.0

    left = page_rect.x0 + (x0 / 1000.0) * page_rect.width
    right = page_rect.x0 + (x1 / 1000.0) * page_rect.width
    top = page_rect.y0 + (y0 / 1000.0) * page_rect.height
    bottom = page_rect.y0 + (y1 / 1000.0) * page_rect.height

    if right - left < 4.0:
        right = left + 4.0
    if bottom - top < 4.0:
        bottom = top + 4.0
    return fitz.Rect(left, top, right, bottom)


def _merge_rects(rects: List[fitz.Rect], pad: float = 0.0) -> List[fitz.Rect]:
    if not rects:
        return []
    expanded = [fitz.Rect(r.x0 - pad, r.y0 - pad, r.x1 + pad, r.y1 + pad) for r in rects]
    merged: List[fitz.Rect] = []
    for r in sorted(expanded, key=lambda item: (item.y0, item.x0)):
        placed = False
        for idx, existing in enumerate(merged):
            if existing.intersects(r):
                merged[idx] = existing | r
                placed = True
                break
        if not placed:
            merged.append(r)
    return merged


def classify_page_text_layers(page: fitz.Page) -> Dict[str, Any]:
    """Classifies a PDF page's existing text layer using exact PDF rendering mode (Tr)."""
    visible_chars = 0
    invisible_chars = 0
    invisible_bboxes: List[fitz.Rect] = []
    visible_bboxes: List[fitz.Rect] = []

    try:
        traces = page.get_texttrace()
    except Exception:
        traces = []

    for item in traces:
        render_type = int(item.get("type", 0))
        chars = item.get("chars") or []
        char_count = sum(1 for c in chars if not chr(c[0]).isspace()) if chars else 0
        if char_count <= 0:
            continue
        raw_bbox = item.get("bbox")
        rect = fitz.Rect(raw_bbox) if raw_bbox and len(raw_bbox) == 4 else None
        if render_type == 3:
            invisible_chars += char_count
            if rect is not None and rect.width > 0 and rect.height > 0:
                invisible_bboxes.append(rect)
        else:
            visible_chars += char_count
            if rect is not None and rect.width > 0 and rect.height > 0:
                visible_bboxes.append(rect)

    if visible_chars < 5 and invisible_chars < 5:
        kind = "empty"
    elif invisible_chars >= 5 and visible_chars < 15:
        kind = "invisible_ocr_only"
    elif visible_chars >= 15 and invisible_chars < 5:
        kind = "visible_native_only"
    elif visible_chars >= 15 and invisible_chars >= 5:
        kind = "hybrid"
    elif invisible_chars > visible_chars:
        kind = "invisible_ocr_only"
    else:
        kind = "visible_native_only"

    return {
        "kind": kind,
        "visible_chars": visible_chars,
        "invisible_chars": invisible_chars,
        "invisible_bboxes": invisible_bboxes,
        "visible_bboxes": visible_bboxes,
    }


def _rect_overlaps_any_significant(target: fitz.Rect, others: Sequence[fitz.Rect], threshold: float = 0.2) -> bool:
    t_area = max(1e-3, target.width * target.height)
    for o in others:
        inter = target & o
        if inter.is_empty or inter.width <= 0 or inter.height <= 0:
            continue
        o_area = max(1e-3, o.width * o.height)
        if (inter.width * inter.height) / min(t_area, o_area) >= threshold:
            return True
    return False


def strip_invisible_ocr_layer(page: fitz.Page, classification: Optional[Dict[str, Any]] = None) -> bool:
    """Strips only invisible OCR text (3 Tr) without touching images, vector graphics, or visible text."""
    cls = classification if classification is not None else classify_page_text_layers(page)
    kind = cls["kind"]
    if kind == "invisible_ocr_only":
        page.add_redact_annot(page.rect)
        page.apply_redactions(
            images=fitz.PDF_REDACT_IMAGE_NONE,
            graphics=fitz.PDF_REDACT_LINE_ART_NONE,
            text=fitz.PDF_REDACT_TEXT_REMOVE,
        )
        return True

    if kind == "hybrid":
        inv_rects = list(cls.get("invisible_bboxes") or [])
        vis_rects = list(cls.get("visible_bboxes") or [])
        if not inv_rects:
            return False
        safe_targets: List[fitz.Rect] = []
        for r in inv_rects:
            # Inset slightly vertically so neighboring visible vector lines are never clipped
            inset_y = min(0.5, max(0.0, r.height * 0.08))
            shrunk = fitz.Rect(r.x0, r.y0 + inset_y, r.x1, r.y1 - inset_y)
            if shrunk.is_empty or shrunk.height <= 0 or shrunk.width <= 0:
                continue
            if _rect_overlaps_any_significant(shrunk, vis_rects, threshold=0.25):
                continue
            safe_targets.append(shrunk)
        if not safe_targets:
            return False
        for mr in _merge_rects(safe_targets, pad=0.0):
            page.add_redact_annot(mr)
        page.apply_redactions(
            images=fitz.PDF_REDACT_IMAGE_NONE,
            graphics=fitz.PDF_REDACT_LINE_ART_NONE,
            text=fitz.PDF_REDACT_TEXT_REMOVE,
        )
        return True

    return False


_WINANSI_MEASURE_TRANS = str.maketrans({
    "\u2018": "'",
    "\u2019": "'",
    "\u201c": '"',
    "\u201d": '"',
    "\u2013": "n",
    "\u2014": "M",
    "\u2026": "...",
    "\u2022": "*",
    "\u00a0": " ",
})

_WINANSI_FONT_NAME = "PtHelv"


def _is_winansi_compatible(text: str) -> bool:
    """Returns True when text encodes cleanly to WinAnsi (cp1252) without CJK or missing glyphs."""
    if not text:
        return True
    try:
        text.encode("cp1252")
    except UnicodeEncodeError:
        return False
    return True


def pick_font_for_text(text: str, shared_unicode_font: Optional[str] = None) -> Tuple[str, Optional[str]]:
    """Chooses a zero-byte built-in PDF font whenever possible, falling back to one shared Unicode TTF."""
    if _is_winansi_compatible(text):
        return ("helv", None)

    has_hangul = False
    has_kana = False
    has_cjk = False
    has_other_unicode = False

    for ch in text:
        cp = ord(ch)
        if cp <= 0xFF:
            continue
        if (0xAC00 <= cp <= 0xD7AF) or (0x1100 <= cp <= 0x11FF) or (0x3130 <= cp <= 0x318F):
            has_hangul = True
        elif 0x3040 <= cp <= 0x30FF:
            has_kana = True
        elif (
            (0x2E80 <= cp <= 0x2FFF)
            or (0x3000 <= cp <= 0x303F)
            or (0x3400 <= cp <= 0x4DBF)
            or (0x4E00 <= cp <= 0x9FFF)
            or (0xF900 <= cp <= 0xFAFF)
            or (0xFF00 <= cp <= 0xFFEF)
        ):
            has_cjk = True
        elif cp not in (0x2013, 0x2014, 0x2018, 0x2019, 0x201C, 0x201D, 0x2022, 0x2026, 0x20AC, 0x2122):
            has_other_unicode = True

    if has_hangul:
        return ("korea", None)
    if has_kana:
        return ("japan", None)
    if has_cjk and not has_other_unicode:
        return ("china-s", None)
    uni = shared_unicode_font if shared_unicode_font is not None else _resolve_shared_unicode_font()
    if uni:
        return (_SHARED_FONT_NAME, uni)
    if has_cjk:
        return ("china-s", None)
    return ("helv", None)


def _measure_helv_width(text: str, fontsize: float) -> float:
    """Measures natural Helvetica advance width for a WinAnsi string (preserving smart-quote metrics)."""
    if not text:
        return 0.0
    mapped = text.translate(_WINANSI_MEASURE_TRANS)
    try:
        return float(fitz.get_text_length(mapped, fontname="helv", fontsize=fontsize))
    except Exception:
        return len(mapped) * 0.52 * fontsize


def _pdf_escape_cp1252(text: str) -> bytes:
    """Encodes text to WinAnsi (cp1252) and escapes bytes for a PDF literal string `(...)`."""
    raw = text.encode("cp1252", errors="replace")
    out = bytearray()
    for b in raw:
        if b in (40, 41, 92):  # '(', ')', '\'
            out.append(92)
            out.append(b)
        elif 32 <= b <= 126:
            out.append(b)
        else:
            out.extend(f"\\{b:03o}".encode("ascii"))
    return bytes(out)


def _ensure_winansi_helv_font(
    doc: fitz.Document,
    page: fitz.Page,
    font_xref_cache: Dict[int, int],
) -> str:
    """Registers a single zero-byte WinAnsi Helvetica Type1 font per doc and attaches it to page Resources."""
    doc_key = id(doc)
    font_xref = font_xref_cache.get(doc_key)
    if font_xref is None:
        font_xref = doc.get_new_xref()
        doc.update_object(
            font_xref,
            "<</Type/Font/Subtype/Type1/BaseFont/Helvetica/Encoding/WinAnsiEncoding>>",
        )
        font_xref_cache[doc_key] = font_xref

    res_kind, res_val = doc.xref_get_key(page.xref, "Resources")
    if res_kind == "xref":
        res_xref = int(res_val.split()[0])
    elif res_kind == "dict":
        res_xref = page.xref
    else:
        res_xref = doc.get_new_xref()
        doc.update_object(res_xref, "<</Font<<>>>>")
        doc.xref_set_key(page.xref, "Resources", f"{res_xref} 0 R")

    if res_xref == page.xref:
        fk, fv = doc.xref_get_key(page.xref, "Resources/Font")
        if fk == "xref":
            doc.xref_set_key(int(fv.split()[0]), _WINANSI_FONT_NAME, f"{font_xref} 0 R")
        else:
            doc.xref_set_key(page.xref, f"Resources/Font/{_WINANSI_FONT_NAME}", f"{font_xref} 0 R")
    else:
        fk, fv = doc.xref_get_key(res_xref, "Font")
        if fk == "xref":
            doc.xref_set_key(int(fv.split()[0]), _WINANSI_FONT_NAME, f"{font_xref} 0 R")
        else:
            doc.xref_set_key(res_xref, f"Font/{_WINANSI_FONT_NAME}", f"{font_xref} 0 R")
    return _WINANSI_FONT_NAME


def _append_page_content_stream(doc: fitz.Document, page: fitz.Page, stream_bytes: bytes) -> None:
    """Safely appends a raw PDF content stream to `page` while isolating existing graphics state."""
    if not stream_bytes:
        return
    try:
        page.wrap_contents()
    except Exception:
        pass
    c_xref = doc.get_new_xref()
    doc.update_object(c_xref, "<<>>")
    doc.update_stream(c_xref, stream_bytes)
    ck, cv = doc.xref_get_key(page.xref, "Contents")
    if ck == "xref":
        doc.xref_set_key(page.xref, "Contents", f"[{cv} {c_xref} 0 R]")
    elif ck == "array":
        inner = cv.strip()[1:-1].strip()
        if inner:
            doc.xref_set_key(page.xref, "Contents", f"[{inner} {c_xref} 0 R]")
        else:
            doc.xref_set_key(page.xref, "Contents", f"[{c_xref} 0 R]")
    else:
        doc.xref_set_key(page.xref, "Contents", f"[{c_xref} 0 R]")


def _page_visual_to_pdf_basis(page: fitz.Page) -> Tuple[int, float, float, float, float, float, float]:
    """Returns `(rot, pdf_x0, pdf_y0, W, H, vis_W, vis_H)` mapping visual top-left coords to PDF user space."""
    rot = ((int(page.rotation or 0) % 360) + 360) % 360
    mb = page.mediabox
    cb = page.cropbox
    pdf_x0 = float(cb.x0)
    pdf_x1 = float(cb.x1)
    pdf_y1 = float(mb.y1 - cb.y0)
    pdf_y0 = float(mb.y1 - cb.y1)
    W = max(1e-3, pdf_x1 - pdf_x0)
    H = max(1e-3, pdf_y1 - pdf_y0)
    vis_W = max(1e-3, float(page.rect.width))
    vis_H = max(1e-3, float(page.rect.height))
    return (rot, pdf_x0, pdf_y0, W, H, vis_W, vis_H)


def _visual_to_pdf_tm(
    vx: float,
    vy: float,
    basis: Tuple[int, float, float, float, float, float, float],
) -> Tuple[float, float, int, int, int, int]:
    """Maps visual `(vx, vy)` (top-left origin on `page.rect`) to PDF `(px, py, ux, uy, vx_, vy_)`."""
    rot, pdf_x0, pdf_y0, W, H, vis_W, vis_H = basis
    nx = vx / vis_W
    ny = vy / vis_H
    if rot == 90:
        return (pdf_x0 + ny * W, pdf_y0 + nx * H, 0, 1, -1, 0)
    if rot == 180:
        return ((pdf_x0 + W) - nx * W, pdf_y0 + ny * H, -1, 0, 0, -1)
    if rot == 270:
        return ((pdf_x0 + W) - ny * W, (pdf_y0 + H) - nx * H, 0, -1, 1, 0)
    return (pdf_x0 + nx * W, (pdf_y0 + H) - ny * H, 1, 0, 0, 1)


def _compute_uniform_line_font_sizes(rects: Sequence[fitz.Rect], texts: Sequence[str]) -> List[float]:
    """Computes quantized uniform vertical font sizes so body text never jitters into false bold headings."""
    if not rects:
        return []
    body_pairs = [
        (float(r.height), float(r.width))
        for r, t in zip(rects, texts)
        if len(t.strip()) >= 12 and float(r.height) >= 4.0
    ]
    if len(body_pairs) < 3:
        body_pairs = [(float(r.height), float(r.width)) for r in rects if float(r.height) >= 4.0]
    if not body_pairs:
        return [10.0] * len(rects)

    body_heights = sorted(p[0] for p in body_pairs)
    body_widths = sorted(p[1] for p in body_pairs)
    body_h = body_heights[len(body_heights) // 2]
    body_w = body_widths[len(body_widths) // 2]
    body_sy = round(max(6.5, min(16.0, body_h * 0.82)) * 2.0) / 2.0

    sizes: List[float] = []
    for r, t in zip(rects, texts):
        h = float(r.height)
        w = float(r.width)
        t_len = len(t.strip())
        is_heading_geom = h >= body_h * 1.55 or (
            h >= body_h * 1.32 and t_len < 55 and w < body_w * 0.88
        )
        if is_heading_geom:
            sy = round(max(body_sy * 1.18, min(42.0, h * 0.82)) * 2.0) / 2.0
        elif h <= body_h * 0.72:
            sy = round(max(5.0, min(body_sy * 0.85, h * 0.82)) * 2.0) / 2.0
        else:
            sy = body_sy
        sizes.append(sy)
    return sizes


def _measure_text_width(text: str, fontname: str, fontfile: Optional[str], fontsize: float) -> float:
    if fontfile:
        # Rough conservative width estimate when using an external TTF so we never inflate bbox overflow
        est = 0.0
        for ch in text:
            est += 1.0 if ord(ch) > 0x7F else 0.56
        return est * fontsize
    try:
        return float(fitz.get_text_length(text, fontname=fontname, fontsize=fontsize))
    except Exception:
        est = sum(1.0 if ord(ch) > 0x7F else 0.56 for ch in text)
        return est * fontsize


def _sanitize_for_builtin_font(text: str, fontname: str) -> str:
    if fontname != "helv":
        return text
    # Replace common typographic punctuation outside Latin-1 with ASCII equivalents so helv never emits '?'
    return (
        text.replace("\u2018", "'")
        .replace("\u2019", "'")
        .replace("\u201c", '"')
        .replace("\u201d", '"')
        .replace("\u2013", "-")
        .replace("\u2014", "--")
        .replace("\u2026", "...")
        .replace("\u2022", "*")
        .replace("\u00a0", " ")
    )


def _split_region_into_lines(text: str, box_w: float, box_h: float) -> List[str]:
    raw_lines = [ln.strip() for ln in text.splitlines() if ln.strip()]
    if not raw_lines:
        return []
    out: List[str] = []
    # Conservative wrap estimate when OCR only returned block-level regions without line bboxes
    est_font = max(5.0, min(14.0, box_h / max(1.0, len(raw_lines) * 1.45)))
    for ln in raw_lines:
        has_cjk = any(ord(ch) > 0x2000 for ch in ln)
        avg_char_w = est_font * (1.0 if has_cjk else 0.52)
        max_chars = max(8, int(box_w / max(2.0, avg_char_w)))
        if len(ln) <= max_chars:
            out.append(ln)
            continue
        if has_cjk:
            for i in range(0, len(ln), max_chars):
                out.append(ln[i : i + max_chars])
        else:
            words = ln.split()
            cur = ""
            for w in words:
                cand = f"{cur} {w}".strip()
                if cur and len(cand) > max_chars:
                    out.append(cur)
                    cur = w
                else:
                    cur = cand
            if cur:
                out.append(cur)
    return out


def _extract_candidate_text(page_data: Dict[str, Any]) -> Tuple[str, str]:
    """Determines whether to write `lines` or `regions` and returns `(source_kind, combined_text)`.

    When `engine == "mlx"` and `regions` carries non-empty text, `regions` always wins so that
    low-confidence or upside-down Vision `lines` can never overwrite MLX VLM output.
    """
    lines_data = page_data.get("lines") or []
    regions_data = page_data.get("regions") or []
    engine = str(page_data.get("engine") or "").strip().lower()

    lines_texts = [str(item.get("text") or "").strip() for item in lines_data]
    lines_texts = [t for t in lines_texts if t]

    region_texts = [_clean_text_for_pdf(str(reg.get("text") or "")) for reg in regions_data]
    region_texts = [t for t in region_texts if t]

    if engine == "mlx" and region_texts:
        return ("regions", "\n".join(region_texts))
    if lines_texts:
        return ("lines", "\n".join(lines_texts))
    if region_texts:
        return ("regions", "\n".join(region_texts))
    return ("none", "")


def _quick_text_quality(text: str) -> Tuple[int, float]:
    """Returns `(non_ws_chars, bad_rate)` using `pdf_converter` metrics when available."""
    if not text or not text.strip():
        return (0, 0.0)
    try:
        from pdf_converter import _compute_page_text_metrics

        cc, _wc, ns, sr = _compute_page_text_metrics(text)
        return (int(cc), float(ns) + float(sr))
    except Exception:
        non_ws = len(re.sub(r"\s+", "", text))
        return (non_ws, 0.0)


def draw_invisible_page_overlay(
    page: fitz.Page,
    page_data: Dict[str, Any],
    shared_unicode_font: Optional[str] = None,
    _font_xref_cache: Optional[Dict[int, int]] = None,
) -> Tuple[int, bool]:
    """Writes one clean invisible OCR text layer (`render_mode=3`) aligned to page coordinates.

    Features:
    - Uniform body font size (`sy`) per page to prevent random bold heading artifacts when pasting.
    - WinAnsi `/PtHelv` zero-byte font for English/Western text with real curly quotes & dashes.
    - Word-level exact placement + `Tc`/`Tw` horizontal fit (`100 Tz` default) for 100% Preview selection.
    - Exact ISO 32000-1 coordinate mapping across 0/90/180/270 rotations and non-zero CropBox.

    Returns `(lines_written, used_external_unicode_font)`.
    """
    page_rect = page.rect
    lines_data = page_data.get("lines") or []
    regions_data = page_data.get("regions") or []
    source_kind, _ = _extract_candidate_text(page_data)
    lines_written = 0
    used_external = False
    registered_external = False

    entries: List[Tuple[str, fitz.Rect, Optional[List[Dict[str, Any]]]]] = []
    if source_kind == "lines":
        for item in lines_data:
            raw = str(item.get("text") or "").strip()
            if not raw:
                continue
            rect = _bbox_to_rect(item.get("bbox"), page_rect)
            raw_words = item.get("words")
            words_list = raw_words if isinstance(raw_words, list) and raw_words else None
            entries.append((raw, rect, words_list))
    elif source_kind == "regions":
        for region in regions_data:
            cleaned = _clean_text_for_pdf(str(region.get("text") or ""))
            if not cleaned:
                continue
            rect = _bbox_to_rect(region.get("bbox"), page_rect)
            wrapped = _split_region_into_lines(cleaned, rect.width, rect.height)
            if not wrapped:
                continue
            step_h = rect.height / max(1, len(wrapped))
            for idx, ln in enumerate(wrapped):
                ln_rect = fitz.Rect(
                    rect.x0,
                    rect.y0 + idx * step_h,
                    rect.x1,
                    rect.y0 + (idx + 1) * step_h,
                )
                entries.append((ln, ln_rect, None))

    if not entries:
        return 0, False

    entries.sort(key=lambda e: (e[1].y0, e[1].x0))
    uniform_sizes = _compute_uniform_line_font_sizes([e[1] for e in entries], [e[0] for e in entries])

    doc = page.parent
    basis = _page_visual_to_pdf_basis(page)
    rot = basis[0]
    stream_ops: List[bytes] = []
    active_sy: Optional[float] = None
    active_tz: int = 100
    cache = _font_xref_cache if _font_xref_cache is not None else {}

    def _emit_winansi_line(text: str, rect: fitz.Rect, line_sy: float, words_list: Optional[List[Dict[str, Any]]]) -> bool:
        nonlocal active_sy, active_tz
        baseline_y = min(page_rect.y1 - 1.0, max(page_rect.y0 + 4.0, rect.y1 - rect.height * 0.16))
        if active_sy != line_sy:
            stream_ops.append(f"/{_WINANSI_FONT_NAME} {line_sy:.2f} Tf\n".encode("ascii"))
            active_sy = line_sy

        if words_list:
            valid_words: List[Tuple[str, fitz.Rect]] = []
            for w in words_list:
                if not isinstance(w, dict):
                    continue
                wt = str(w.get("text") or "").strip()
                wb = w.get("bbox")
                if not wt or not wb or len(wb) < 4:
                    continue
                if not _is_winansi_compatible(wt):
                    return False
                wr = _bbox_to_rect(wb, page_rect)
                if wr.width >= 1.5:
                    valid_words.append((wt, wr))
            if valid_words:
                n_w = len(valid_words)
                for i, (wt, wr) in enumerate(valid_words):
                    is_last = i == n_w - 1
                    tok = wt + ("" if is_last else " ")
                    esc = _pdf_escape_cp1252(tok)
                    w_nat = _measure_helv_width(wt, line_sy)
                    target_w = float(wr.width)
                    tz_val = 100
                    tc_val = 0.0
                    if len(wt) >= 2 and w_nat > 1.0:
                        raw_tc = (target_w - w_nat) / float(len(wt))
                        tc_val = max(-0.09 * line_sy, min(0.09 * line_sy, raw_tc))
                        after_tc = w_nat + tc_val * float(len(wt))
                        if is_last and after_tc < target_w * 0.88:
                            tz_val = max(100, min(130, int(round(100.0 * target_w / max(1.0, after_tc)))))
                            tc_val = tc_val / (tz_val / 100.0)
                        elif not is_last and after_tc > float(valid_words[i + 1][1].x0 - wr.x0) + 2.0:
                            # Only shrink Tz when word would collide with the next word's origin
                            avail_w = max(2.0, float(valid_words[i + 1][1].x0 - wr.x0) - 1.0)
                            tz_val = max(72, min(100, int(round(100.0 * avail_w / max(1.0, w_nat)))))
                            tc_val = 0.0
                    elif is_last and w_nat > 1.0 and target_w < w_nat * 0.80:
                        tz_val = max(72, min(100, int(round(100.0 * target_w / w_nat))))
                    if tz_val != active_tz:
                        stream_ops.append(f"{tz_val} Tz ".encode("ascii"))
                        active_tz = tz_val
                    px, py, ux, uy, vx_, vy_ = _visual_to_pdf_tm(float(wr.x0), baseline_y, basis)
                    stream_ops.append(
                        f"{tc_val:.4f} Tc 0 Tw {ux} {uy} {vx_} {vy_} {px:.3f} {py:.3f} Tm (".encode("ascii")
                        + esc
                        + b") Tj\n"
                    )
                if active_tz != 100:
                    stream_ops.append(b"100 Tz ")
                    active_tz = 100
                return True

        # Fallback: whole-line exact width fill via safe Tc -> Tw -> Tz (compensating Tc/Tw by Tz!)
        w_nat = _measure_helv_width(text, line_sy)
        target_w = float(rect.width)
        delta = target_w - w_nat
        tc_val = 0.0
        tw_val = 0.0
        tz_val = 100
        n_spaces = text.count(" ")
        n_chars = max(1, len(text) - 1)
        if delta >= 0.0:
            if n_spaces > 0:
                tw_val = min(0.42 * line_sy, (delta * 0.55) / float(n_spaces))
                rem = max(0.0, delta - tw_val * n_spaces)
            else:
                rem = delta
            if len(text) >= 2 and rem > 0.0:
                tc_val = min(0.09 * line_sy, rem / float(n_chars))
                rem = max(0.0, rem - tc_val * n_chars)
            if rem > 0.0 and n_spaces > 0 and tw_val < 0.42 * line_sy:
                extra_tw = min(0.42 * line_sy - tw_val, rem / float(n_spaces))
                tw_val += extra_tw
                rem = max(0.0, rem - extra_tw * n_spaces)
            after_sp = w_nat + tc_val * n_chars + tw_val * n_spaces
            if after_sp > 1.0 and rem > target_w * 0.03:
                tz_val = max(100, min(165, int(round(100.0 * target_w / after_sp))))
                # In PDF spec, Tz scales (glyph_advance + Tc + Tw). Divide back so effective gaps never split words/lines.
                scale = tz_val / 100.0
                tc_val = min(0.09 * line_sy, tc_val) / scale
                tw_val = min(0.42 * line_sy, tw_val) / scale
        else:
            if len(text) >= 2:
                raw_tc = delta / float(n_chars)
                tc_val = max(-0.09 * line_sy, raw_tc)
                after_tc = w_nat + tc_val * n_chars
            else:
                after_tc = w_nat
            if after_tc > target_w * 1.04 and after_tc > 1.0:
                tz_val = max(72, min(100, int(round(100.0 * target_w / after_tc))))
        if tz_val != active_tz:
            stream_ops.append(f"{tz_val} Tz ".encode("ascii"))
            active_tz = tz_val
        px, py, ux, uy, vx_, vy_ = _visual_to_pdf_tm(float(rect.x0), baseline_y, basis)
        esc = _pdf_escape_cp1252(text)
        stream_ops.append(
            f"{tc_val:.4f} Tc {tw_val:.4f} Tw {ux} {uy} {vx_} {vy_} {px:.3f} {py:.3f} Tm (".encode("ascii")
            + esc
            + b") Tj\n"
        )
        if active_tz != 100:
            stream_ops.append(b"100 Tz ")
            active_tz = 100
        return True

    for (raw_text, rect, words_list), line_sy in zip(entries, uniform_sizes):
        text = raw_text.strip()
        if not text:
            continue
        fontname, fontfile = pick_font_for_text(text, shared_unicode_font=shared_unicode_font)
        if fontname == "helv" and fontfile is None and doc is not None and _is_winansi_compatible(text):
            if _emit_winansi_line(text, rect, line_sy, words_list):
                lines_written += 1
                continue

        if fontfile:
            used_external = True
            if not registered_external:
                try:
                    page.insert_font(fontname=fontname, fontfile=fontfile)
                    registered_external = True
                except Exception:
                    fontname, fontfile = ("helv", None)
        if fontname == "helv":
            text = _sanitize_for_builtin_font(text, fontname)

        fontsize = line_sy
        measured = _measure_text_width(text, fontname, fontfile, fontsize)
        scale_x = 1.0
        if measured > 1.0 and rect.width > 2.0:
            scale_x = max(0.78, min(1.40, float(rect.width) / measured))

        baseline_y = min(page_rect.y1 - 1.0, max(page_rect.y0 + 4.0, rect.y1 - rect.height * 0.16))
        pt = fitz.Point(rect.x0, baseline_y)
        morph = (pt, fitz.Matrix(scale_x, 0, 0, 1.0, 0, 0)) if abs(scale_x - 1.0) >= 0.03 else None
        page.insert_text(
            pt,
            text,
            fontname=fontname,
            fontsize=fontsize,
            render_mode=3,
            rotate=rot if rot in (90, 180, 270) else 0,
            morph=morph,
        )
        lines_written += 1

    if stream_ops and doc is not None:
        _ensure_winansi_helv_font(doc, page, cache)
        full_stream = b"q\nBT\n3 Tr\n100 Tz\n" + b"".join(stream_ops) + b"0 Tc 0 Tw 100 Tz\nET\nQ\n"
        _append_page_content_stream(doc, page, full_stream)

    return lines_written, used_external


def build_lossless_searchable_pdf(
    source_path: str | Path,
    doc_payload: Dict[str, Any],
    output_path: str | Path,
    replace_existing_ocr: bool = True,
    target_pages: Optional[Set[int]] = None,
    skip_visible_native: bool = True,
    guard_regression: bool = True,
    toc_entries: Optional[List[List[Any]]] = None,
    auto_generate_toc: bool = True,
) -> Dict[str, Any]:
    """Builds a lossless dual-layer searchable PDF without re-encoding images or stacking OCR layers."""
    src = Path(source_path)
    out = Path(output_path)
    out.parent.mkdir(parents=True, exist_ok=True)

    is_pdf = src.suffix.lower() == ".pdf"
    source_bytes = src.stat().st_size if src.is_file() else 0
    pages_by_num: Dict[int, Dict[str, Any]] = {}
    for p in doc_payload.get("pages") or []:
        try:
            pages_by_num[int(p.get("page", 0))] = p
        except Exception:
            continue

    shared_uni = _resolve_shared_unicode_font()
    font_xref_cache: Dict[int, int] = {}
    used_external_font = False
    pages_updated = 0
    pages_stripped_old_ocr = 0
    pages_skipped_native = 0
    pages_guarded_kept_old: List[int] = []
    lines_written = 0
    toc_bookmarks_written = 0

    tmp_out = out.parent / f".picktype_ocr_{uuid.uuid4().hex}.tmp"
    try:
        if is_pdf:
            doc = fitz.open(str(src))
            total_pages = doc.page_count
            for page_idx in range(total_pages):
                page_num = page_idx + 1
                if target_pages is not None and page_num not in target_pages:
                    continue
                page_data = pages_by_num.get(page_num)
                if page_data is None:
                    continue
                page = doc[page_idx]
                cls = classify_page_text_layers(page)
                if skip_visible_native and cls["kind"] == "visible_native_only":
                    pages_skipped_native += 1
                    continue
                if replace_existing_ocr and cls["kind"] in ("invisible_ocr_only", "hybrid"):
                    if guard_regression:
                        existing_text = page.get_text("text") or ""
                        _, candidate_text = _extract_candidate_text(page_data)
                        old_chars, old_bad = _quick_text_quality(existing_text)
                        new_chars, new_bad = _quick_text_quality(candidate_text)
                        if old_chars >= 200 and (new_chars < 30 or (new_chars < old_chars * 0.50 and new_bad >= old_bad)):
                            pages_guarded_kept_old.append(page_num)
                            print(
                                f"[SearchablePDF] Guard kept old OCR layer on page {page_num} "
                                f"(old={old_chars} chars, new={new_chars} chars, old_bad={old_bad:.3f}, new_bad={new_bad:.3f})",
                                file=sys.stderr,
                            )
                            continue
                    if strip_invisible_ocr_layer(page, cls):
                        pages_stripped_old_ocr += 1
                written, ext_used = draw_invisible_page_overlay(
                    page,
                    page_data,
                    shared_unicode_font=shared_uni,
                    _font_xref_cache=font_xref_cache,
                )
                if ext_used:
                    used_external_font = True
                lines_written += written
                pages_updated += 1
        else:
            # Image input -> single-page lossless searchable PDF
            doc = fitz.open()
            pix = fitz.Pixmap(str(src))
            w = float(pix.width)
            h = float(pix.height)
            scale = 0.5 if w > 1200.0 else 1.0
            page = doc.new_page(width=max(1.0, w * scale), height=max(1.0, h * scale))
            page.insert_image(page.rect, filename=str(src))
            total_pages = 1
            first_page = pages_by_num.get(1)
            if first_page is None and (doc_payload.get("pages") or []):
                first_page = doc_payload["pages"][0]
            if first_page is not None:
                written, ext_used = draw_invisible_page_overlay(
                    page,
                    first_page,
                    shared_unicode_font=shared_uni,
                    _font_xref_cache=font_xref_cache,
                )
                if ext_used:
                    used_external_font = True
                lines_written += written
                pages_updated = 1

        if used_external_font:
            try:
                doc.subset_fonts()
            except Exception:
                pass

        if pages_updated > 0 or not is_pdf:
            meta = dict(doc.metadata or {})
            meta["producer"] = "Picktype Lossless OCR"
            doc.set_metadata(meta)

        if is_pdf:
            try:
                has_existing_toc = bool(doc.get_toc(simple=True))
            except Exception:
                has_existing_toc = False
            if not has_existing_toc:
                candidate_toc: List[List[Any]] = []
                if toc_entries:
                    candidate_toc = toc_entries
                elif auto_generate_toc and pages_updated > 0 and total_pages >= 4:
                    try:
                        from toc_engine import extract_toc_from_fitz_doc

                        candidate_toc = extract_toc_from_fitz_doc(doc)
                    except Exception:
                        candidate_toc = []
                if candidate_toc:
                    try:
                        doc.set_toc(candidate_toc)
                        toc_bookmarks_written = len(candidate_toc)
                    except Exception:
                        pass

        doc.save(str(tmp_out), garbage=4, deflate=True, use_objstms=True)
        doc.close()
        os.replace(str(tmp_out), str(out))
    except Exception:
        if tmp_out.exists():
            try:
                tmp_out.unlink()
            except OSError:
                pass
        raise

    output_bytes = out.stat().st_size if out.is_file() else 0
    size_ratio = round(output_bytes / max(1, source_bytes), 4) if source_bytes > 0 else 1.0
    return {
        "source_bytes": source_bytes,
        "output_bytes": output_bytes,
        "size_ratio": size_ratio,
        "total_pages": total_pages,
        "pages_updated": pages_updated,
        "pages_stripped_old_ocr": pages_stripped_old_ocr,
        "pages_skipped_native": pages_skipped_native,
        "pages_guarded_kept_old": pages_guarded_kept_old,
        "lines_written": lines_written,
        "toc_bookmarks_written": toc_bookmarks_written,
    }


def plan_pdf_ocr_pages(
    pdf_path: str | Path,
    policy: str = "smart_incremental",
    explicit_pages: Optional[Sequence[int]] = None,
) -> Dict[str, Any]:
    """Plans which PDF pages need OCR vs can be skipped cleanly under the chosen text-layer policy.

    Policies:
      - `smart_incremental` (default): skip visible native vector pages & clean OCR pages;
        run OCR on missing (`empty_pages`) + noisy (`dirty_pages`) and strip old `3 Tr` before replacing.
      - `replace_all_ocr`: run OCR on all non-native pages and strip old `3 Tr` layers.
      - `missing_only`: run OCR only on empty pages; never strip existing OCR layers.
    """
    src = Path(pdf_path)
    norm_policy = (policy or "smart_incremental").strip().lower()
    if norm_policy not in {"smart_incremental", "replace_all_ocr", "missing_only"}:
        norm_policy = "smart_incremental"

    inspection: Dict[str, Any] = {}
    try:
        from pdf_converter import inspect_pdf

        inspection = inspect_pdf(str(src))
    except Exception:
        inspection = {}

    doc = fitz.open(str(src))
    total_pages = doc.page_count
    all_pages_set = set(range(1, total_pages + 1))

    native_pages: List[int] = []
    ocr_only_pages: List[int] = []
    hybrid_pages: List[int] = []
    empty_from_trace: List[int] = []
    existing_page_texts: Dict[int, str] = {}

    for idx in range(total_pages):
        pnum = idx + 1
        page = doc[idx]
        cls = classify_page_text_layers(page)
        kind = cls["kind"]
        if kind == "visible_native_only":
            native_pages.append(pnum)
        elif kind == "invisible_ocr_only":
            ocr_only_pages.append(pnum)
        elif kind == "hybrid":
            hybrid_pages.append(pnum)
        else:
            empty_from_trace.append(pnum)
        if kind != "empty":
            try:
                existing_page_texts[pnum] = page.get_text("text").strip()
            except Exception:
                existing_page_texts[pnum] = ""

    doc.close()

    native_set = set(native_pages)
    empty_set = set(inspection.get("empty_pages") or empty_from_trace) & all_pages_set
    dirty_set = set(inspection.get("dirty_pages") or []) & all_pages_set
    clean_ocr_set = (set(ocr_only_pages) | set(hybrid_pages)) - empty_set - dirty_set

    if explicit_pages:
        valid_explicit = {int(p) for p in explicit_pages if 1 <= int(p) <= total_pages}
        target_pages = sorted(valid_explicit - native_set)
        replace_existing = True
    elif norm_policy == "replace_all_ocr":
        target_pages = sorted(all_pages_set - native_set)
        replace_existing = True
    elif norm_policy == "missing_only":
        target_pages = sorted(empty_set - native_set)
        replace_existing = False
    else:  # smart_incremental
        target_pages = sorted((empty_set | dirty_set) - native_set)
        replace_existing = True

    skipped_clean = sorted((all_pages_set - set(target_pages) - native_set))
    return {
        "policy": norm_policy,
        "total_pages": total_pages,
        "target_pages": target_pages,
        "replace_existing_ocr": replace_existing,
        "native_vector_pages": native_pages,
        "empty_pages": sorted(empty_set),
        "dirty_pages": sorted(dirty_set),
        "clean_ocr_pages": sorted(clean_ocr_set),
        "skipped_clean_pages": skipped_clean,
        "verdict": inspection.get("verdict"),
        "health_score": inspection.get("health_score"),
        "existing_page_texts": existing_page_texts,
    }


def _parse_page_list(raw: Optional[str]) -> Optional[Set[int]]:
    if not raw:
        return None
    pages: Set[int] = set()
    for part in raw.split(","):
        p = part.strip()
        if not p:
            continue
        if "-" in p:
            a_s, b_s = p.split("-", 1)
            a, b = int(a_s), int(b_s)
            for n in range(min(a, b), max(a, b) + 1):
                if n >= 1:
                    pages.add(n)
        else:
            n = int(p)
            if n >= 1:
                pages.add(n)
    return pages or None


def main(argv: Optional[Sequence[str]] = None) -> int:
    parser = argparse.ArgumentParser(description="Build a lossless dual-layer searchable PDF via PyMuPDF.")
    parser.add_argument("--source", required=True, help="Source PDF or image path")
    parser.add_argument("--json", required=True, help="OCR DocumentResult JSON path")
    parser.add_argument("--out", required=True, help="Destination searchable PDF path")
    parser.add_argument("--pages", default=None, help="Optional 1-based page list (e.g. 1,5,12-15)")
    parser.add_argument("--no-replace-existing", action="store_true", help="Do not strip old 3 Tr OCR layers")
    parser.add_argument("--include-native", action="store_true", help="Do not skip visible native text pages")
    args = parser.parse_args(argv)

    with open(args.json, "r", encoding="utf-8") as f:
        payload = json.load(f)

    stats = build_lossless_searchable_pdf(
        source_path=args.source,
        doc_payload=payload,
        output_path=args.out,
        replace_existing_ocr=not args.no_replace_existing,
        target_pages=_parse_page_list(args.pages),
        skip_visible_native=not args.include_native,
    )
    print(json.dumps(stats, ensure_ascii=False))
    return 0


if __name__ == "__main__":
    sys.exit(main())
