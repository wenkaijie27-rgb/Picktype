#!/usr/bin/env python3
"""Industrial-grade TOC & heading engine (stdlib + optional PyMuPDF / MLX / BYOK).

Handles:
- VLM LaTeX/footnote artifact stripping (`Paradigms(^{*})` -> `Paradigms`)
- Multi-line heading merging (`8` + `A Company in Trouble` -> `8. A Company in Trouble`)
- Strict grammar/geometry/script heading gating (drops `my priority:`, stray CJK ornaments, jittered body lines)
- Printed Contents / 目录 page parsing with OCR-typo tolerance & median page-offset anchoring
- Optional 1-pass general-LLM TOC review (`review_toc_entries_with_llm`, never uses specialist MT models)
"""

from __future__ import annotations

import difflib
import json
import re
import statistics
import urllib.error
import urllib.request
from typing import Any, Callable, Dict, List, Optional, Sequence, Set, Tuple


_LATEX_PAREN_SUPER_RE = re.compile(r"\(\s*\\?\^?\{?\s*[*†‡\d]{1,4}\s*\}?\s*\)")
_LATEX_CARET_GROUP_RE = re.compile(r"\\?\^\{[^}]{1,8}\}")
_LATEX_DOLLAR_SUPER_RE = re.compile(r"\$\s*\^?\{?[*†‡\d]{1,6}\}?\s*\$")
_ESCAPED_LATEX_PAREN_RE = re.compile(r"\\\(\s*\^?\{?[^)]{1,8}\}?\s*\\\)")
_TRAILING_FOOTNOTE_MARK_RE = re.compile(r"(?<=[A-Za-z0-9\u4e00-\u9fff])[†‡*]+$")

_PURE_NUMBER_RE = re.compile(r"^(\d{1,3})\.?$")
_ROMAN_NUMBER_RE = re.compile(r"^([IVXLCDM]{1,5})\.?$")
_EXPLICIT_CHAPTER_PREFIX_RE = re.compile(
    r"^(?:(?:Chapter|CHAPTER|Part|PART|Section|SECTION|Appendix|APPENDIX|Book|BOOK)\s+[\dIVXLCDM]+:?|"
    r"第[一二三四五六七八九十百千万\d]+[章节篇部卷回][:：]?)$"
)
_NUMBERED_HEADING_RE = re.compile(r"^(\d{1,3})\.\s+([A-Z\u4e00-\u9fff].*)$")
_FRONT_BACK_MATTER_KEYS = (
    "prologue", "anotetothereader", "notetothereader", "epilogue", "preface",
    "foreword", "introduction", "appendix", "aboutthebook", "wheretheyarenow",
    "bibliography", "index", "acknowledgements", "acknowledgments", "notes",
    "afterword", "glossary", "chronology", "conclusion",
    "序言", "前言", "引言", "自序", "导言", "后记", "跋", "附录", "参考文献", "索引", "致谢", "结语", "尾声",
)
_CONTENTS_HEADER_KEYS = ("contents", "tableofcontents", "目录", "目錄", "目次")
_SENTENCE_BAD_END_CHARS = (".", "。", ",", "，", ";", "；", "?", "？", "!", "！")


def clean_heading_artifacts(text: str) -> str:
    """Strips raw VLM LaTeX superscripts, footnote stars, and redundant whitespace from heading text."""
    s = (text or "").strip()
    if not s:
        return ""
    # Unescape markdown/latex escaped parens around footnote markers
    s = _ESCAPED_LATEX_PAREN_RE.sub("", s)
    s = _LATEX_PAREN_SUPER_RE.sub("", s)
    s = _LATEX_DOLLAR_SUPER_RE.sub("", s)
    s = _LATEX_CARET_GROUP_RE.sub("", s)
    # Collapse residual empty parens left by stripped markers
    s = re.sub(r"\(\s*\)", "", s)
    s = re.sub(r"\s+", " ", s).strip()
    s = _TRAILING_FOOTNOTE_MARK_RE.sub("", s).strip()
    # Clean stray trailing backslashes
    s = s.rstrip("\\").strip()
    return s


def _norm_key(text: str) -> str:
    return re.sub(r"[^a-z0-9\u4e00-\u9fff]+", "", clean_heading_artifacts(text).lower())


def _is_cjk_char(ch: str) -> bool:
    cp = ord(ch)
    return (
        (0x3040 <= cp <= 0x30FF)
        or (0x31F0 <= cp <= 0x31FF)
        or (0x3400 <= cp <= 0x4DBF)
        or (0x4E00 <= cp <= 0x9FFF)
        or (0xF900 <= cp <= 0xFAFF)
    )


def _line_text(ln: Any) -> str:
    return str(getattr(ln, "text", ln.get("text", "") if isinstance(ln, dict) else ""))


def _line_attr(ln: Any, key: str, default: float = 0.0) -> float:
    if isinstance(ln, dict):
        return float(ln.get(key, default))
    return float(getattr(ln, key, default))


def is_latin_dominant_document(pages_lines: Sequence[Sequence[Any]]) -> bool:
    """Returns True when a document is overwhelmingly Latin-script (guards against CJK ornament hallucinations)."""
    latin = 0
    cjk = 0
    for page in pages_lines:
        for ln in page:
            for ch in _line_text(ln):
                cp = ord(ch)
                if (0x41 <= cp <= 0x5A) or (0x61 <= cp <= 0x7A):
                    latin += 1
                elif _is_cjk_char(ch):
                    cjk += 1
    total = max(1, latin + cjk)
    return latin >= 300 and (cjk / float(total)) < 0.02


def is_standalone_chapter_number(text: str) -> Optional[str]:
    """Detects isolated chapter-number/prefix lines like `8`, `10.`, `IV`, `Chapter 3`, `第3章`."""
    t = clean_heading_artifacts(text)
    if not t or len(t) > 40:
        return None
    m_num = _PURE_NUMBER_RE.match(t)
    if m_num:
        return m_num.group(1)
    m_rom = _ROMAN_NUMBER_RE.match(t)
    if m_rom and len(m_rom.group(1)) <= 5:
        return m_rom.group(1)
    if _EXPLICIT_CHAPTER_PREFIX_RE.match(t):
        return t
    return None


def merge_heading_texts(first: str, second: str) -> str:
    """Merges consecutive heading lines (`8` + `A Company in Trouble` -> `8. A Company in Trouble`)."""
    a = clean_heading_artifacts(first)
    b = clean_heading_artifacts(second)
    if not a:
        return b
    if not b:
        return a
    if _PURE_NUMBER_RE.match(a) or (_ROMAN_NUMBER_RE.match(a) and len(a.rstrip(".")) <= 5):
        return f"{a.rstrip('.')}. {b}"
    if a.endswith(":") or a.endswith("："):
        return f"{a} {b}"
    if _EXPLICIT_CHAPTER_PREFIX_RE.match(a):
        sep = "" if (_is_cjk_char(a[-1]) and _is_cjk_char(b[0])) else " "
        return f"{a}{sep}{b}"
    if _is_cjk_char(a[-1]) or _is_cjk_char(b[0]):
        return f"{a}{b}"
    return f"{a} {b}"


def _is_pure_cjk_fragment(text: str) -> bool:
    t = re.sub(r"\s+", "", text)
    if not t or len(t) > 3:
        return False
    return all(_is_cjk_char(ch) for ch in t)


def _balance_title_quotes(title: str, is_numbered: bool = False) -> str:
    """Balances unmatched straight/curly double quotes in Contents/chapter titles."""
    t = title.strip()
    if not t:
        return t
    # Separate optional numeric prefix like `5. `
    prefix = ""
    core = t
    m = re.match(r"^(\d{1,3}\.\s+)(.+)$", t)
    if m:
        prefix = m.group(1)
        core = m.group(2).strip()
    open_cnt = core.count("\u201c")
    close_cnt = core.count("\u201d")
    straight_cnt = core.count('"')

    if straight_cnt == 1 and open_cnt == 0 and close_cnt == 0:
        if core.endswith('"') and not core.startswith('"'):
            if is_numbered or bool(prefix):
                core = "\u201c" + core[:-1].rstrip() + "\u201d"
            else:
                core = core[:-1].rstrip()
        elif core.startswith('"') and not core.endswith('"'):
            core = core[1:].lstrip()
    elif open_cnt == 0 and close_cnt == 1 and straight_cnt == 0:
        if core.endswith("\u201d"):
            if is_numbered or bool(prefix):
                core = "\u201c" + core
            else:
                core = core[:-1].rstrip()
    elif open_cnt == 1 and close_cnt == 0 and straight_cnt == 0:
        if core.startswith("\u201c"):
            core = core[1:].lstrip()
        else:
            core = core.rstrip() + "\u201d"
    return f"{prefix}{core}".strip()


_DIALOGUE_VERB_RE = re.compile(
    r"\b(?:asked|said|snapped|replied|explained|told|whispered|shouted|continued|added)\b",
    re.IGNORECASE,
)
_INTERNAL_SENTENCE_SPLIT_RE = re.compile(r"[.!?][\"”’'\)]?\s+[A-Za-z\"“‘]")
_ABBREV_END_RE = re.compile(
    r"(?:\b(?:Mr|Mrs|Ms|Dr|St|Jr|Sr|vs|No|Ch|Pt|Vol|Inc|Co|Ltd)|\bU\.S|\bU\.K|\b[A-Z])\.$",
    re.IGNORECASE,
)


def _has_internal_sentence_boundary(text: str) -> bool:
    """Returns True if text contains a genuine mid-heading sentence boundary (`. ` / `? ` / `! `)."""
    # Ignore leading numbered chapter prefix (`5. Title`)
    body = re.sub(r"^\d{1,3}\.\s+", "", text)
    for m in _INTERNAL_SENTENCE_SPLIT_RE.finditer(body):
        prefix = body[: m.start() + 1]
        if _ABBREV_END_RE.search(prefix):
            continue
        return True
    return False


def _is_table_dump_row(text: str) -> bool:
    """Detects multi-column table rows flattened into one line (e.g. `Organization Hierarchy Network Output`)."""
    words = [w.strip(".,;:!?\"'“”‘’()[]/") for w in text.split()]
    words = [w for w in words if w and any(ch.isalpha() for ch in w)]
    if len(words) < 10:
        return False
    title_case = sum(1 for w in words if w[0].isascii() and w[0].isupper() and len(w) >= 2)
    short_cols = sum(1 for w in words if len(w) <= 12)
    if title_case >= 6 and short_cols / max(1, len(words)) >= 0.75:
        stop_words = {"the", "of", "and", "in", "to", "a", "for", "on", "with", "at", "by", "from", "as", "vs"}
        stops = sum(1 for w in words if w.lower() in stop_words)
        if stops <= 1:
            return True
    return False


def is_valid_heading_candidate(
    text: str,
    *,
    font_size: float = 0.0,
    median_font_size: float = 11.0,
    x0: float = 0.0,
    page_left_x: float = 0.0,
    vertical_gap: float = 999.0,
    median_line_gap: float = 14.0,
    is_latin_dominant: bool = False,
) -> bool:
    """Strict grammar/geometry/script gate rejecting body fragments, CJK ornaments, and font jitter."""
    t = clean_heading_artifacts(text)
    if not t or len(t) > 90:
        return False
    if not re.search(r"[A-Za-z0-9\u4e00-\u9fff]", t):
        return False
    # Reject standalone 4-digit years (e.g. `1987`)
    if re.fullmatch(r"(?:1[5-9]|20)\d{2}", t):
        return False
    # Reject broken hyphenated prose endings (e.g. `I'll find some-`)
    if t.endswith("-") or t.endswith("\u2013"):
        return False
    # Reject trailing sentence punctuation
    if t.endswith(_SENTENCE_BAD_END_CHARS):
        return False
    # Allow trailing colon ONLY for capitalized / uppercase / CJK short headings (reject `my priority:`)
    if t.endswith(":") or t.endswith("："):
        core = t[:-1].strip()
        if not core or len(core) > 48:
            return False
        first_ch = core[0]
        if first_ch.isascii() and first_ch.islower():
            return False
    # Reject lowercase Latin body fragments (allow camelCase brand names like `iOS`, `macOS`, `eBay`)
    if t[0].isascii() and t[0].islower():
        if not (len(t) >= 2 and t[1].isascii() and t[1].isupper()):
            return False
    # Reject internal sentence breaks (e.g. `"What if..." I asked. "What are...`)
    if _has_internal_sentence_boundary(t):
        return False
    # Reject quoted dialogue containing reporting verbs
    if ('"' in t or "\u201c" in t or "\u201d" in t) and _DIALOGUE_VERB_RE.search(t):
        return False
    # Reject lowercase prose sentences (>= 9 Latin words with >= 55% lowercase after word 0)
    latin_words = [w for w in t.split() if re.search(r"[A-Za-z]", w)]
    if len(latin_words) >= 9:
        lower_after = sum(
            1 for w in latin_words[1:]
            if re.sub(r"^[\"'“‘(\[]+", "", w)[:1].islower()
        )
        if lower_after / max(1, len(latin_words) - 1) >= 0.55:
            return False
    # Reject flattened multi-column table rows
    if _is_table_dump_row(t):
        return False
    # Reject isolated 1-3 char pure CJK ornament hallucinations inside Latin-dominant books
    if is_latin_dominant and _is_pure_cjk_fragment(t):
        return False
    # Reject flush-left body lines that only slightly jittered above heading threshold
    has_explicit_prefix = bool(
        _EXPLICIT_CHAPTER_PREFIX_RE.match(t)
        or _NUMBERED_HEADING_RE.match(t)
        or is_standalone_chapter_number(t) is not None
    )
    if (
        not has_explicit_prefix
        and median_font_size > 0
        and font_size > 0
        and font_size < median_font_size * 1.45
        and abs(x0 - page_left_x) <= 6.0
        and vertical_gap < median_line_gap * 1.35
    ):
        return False
    return True


def _is_contents_header_line(text: str) -> bool:
    key = re.sub(r"[^a-z\u4e00-\u9fff]+", "", text.lower())
    if not key or len(key) > 20:
        return False
    if key in _CONTENTS_HEADER_KEYS:
        return True
    if key.isascii() and 6 <= len(key) <= 12:
        if difflib.SequenceMatcher(None, key, "contents").ratio() >= 0.80:
            return True
    return False


def _is_front_back_matter(title: str) -> bool:
    k = _norm_key(title)
    if not k:
        return False
    return any(k == m or k.startswith(m) for m in _FRONT_BACK_MATTER_KEYS)


def _group_lines_into_rows(lines: Sequence[Any]) -> List[List[Any]]:
    if not lines:
        return []
    ordered = sorted(lines, key=lambda ln: (_line_attr(ln, "y0"), _line_attr(ln, "x0")))
    rows: List[List[Any]] = []
    for ln in ordered:
        y0 = _line_attr(ln, "y0")
        y1 = _line_attr(ln, "y1", y0 + max(8.0, _line_attr(ln, "font_size", 10.0)))
        h = max(6.0, y1 - y0)
        if rows:
            anchor = rows[-1][0]
            ay0 = _line_attr(anchor, "y0")
            ay1 = _line_attr(anchor, "y1", ay0 + max(8.0, _line_attr(anchor, "font_size", 10.0)))
            tol = max(5.5, min(h, max(6.0, ay1 - ay0)) * 0.60)
            if abs(y0 - ay0) <= tol:
                rows[-1].append(ln)
                continue
        rows.append([ln])
    for r in rows:
        r.sort(key=lambda ln: _line_attr(ln, "x0"))
    return rows


def _is_roman_page_num(tok: str) -> bool:
    t = tok.strip().lower()
    return bool(t) and len(t) <= 6 and bool(re.fullmatch(r"x{0,2}(?:ix|iv|v?i{0,3})", t))


def _extract_row_page_number(row: List[Any], page_w: float) -> Tuple[List[Any], Optional[int]]:
    """Strips trailing right-aligned printed page number (Arabic or frontmatter Roman) from a Contents row."""
    if not row:
        return row, None
    last = row[-1]
    last_txt = _line_text(last).strip()
    last_x0 = _line_attr(last, "x0")
    if re.fullmatch(r"\d{1,4}", last_txt) and last_x0 >= page_w * 0.58 and len(row) >= 2:
        pnum = int(last_txt)
        if 1 <= pnum <= 3000:
            return row[:-1], pnum
    if _is_roman_page_num(last_txt) and last_x0 >= page_w * 0.58 and len(row) >= 2:
        return row[:-1], None
    # Check inline trailing page number (`The Cola Wars .... 45` or `Prologue ix`)
    if len(row) >= 1:
        m = re.match(r"^(.*?)(?:[.·…_\s]{2,}|\s+)(\d{1,4})$", last_txt)
        if m:
            head = m.group(1).strip(" .·…_")
            pnum = int(m.group(2))
            if head and 1 <= pnum <= 3000:
                new_last = {"text": head, "x0": _line_attr(last, "x0"), "y0": _line_attr(last, "y0"), "font_size": _line_attr(last, "font_size")}
                return ([new_last] if len(row) == 1 else list(row[:-1]) + [new_last]), pnum
        m_rom = re.match(r"^(.*?)\s+([ivxlcdm]{1,6})$", last_txt)
        if m_rom and _is_roman_page_num(m_rom.group(2)):
            head = m_rom.group(1).strip(" .·…_")
            if head:
                new_last = {"text": head, "x0": _line_attr(last, "x0"), "y0": _line_attr(last, "y0"), "font_size": _line_attr(last, "font_size")}
                return ([new_last] if len(row) == 1 else list(row[:-1]) + [new_last]), None
    return row, None


def _parse_chapter_num_token(tok: str) -> Tuple[Optional[int], bool]:
    """Returns `(number, is_ocr_ambiguous_s)` for tokens like `1.`, `10.`, or OCR'd `s.` (for `5.`)."""
    t = tok.strip()
    m = re.fullmatch(r"(\d{1,3})\.?", t)
    if m:
        return int(m.group(1)), False
    if re.fullmatch(r"[sS]\.", t):
        return None, True
    return None, False


def _fix_contents_ocr_title(title: str, is_numbered: bool = False) -> str:
    """Applies minimal safe cleanup for obvious OCR artifacts inside Contents titles."""
    t = clean_heading_artifacts(title)
    t = re.sub(r"\s*\.{3,}\s*$", "…", t)
    t = re.sub(r"\s+\.{2,}\s*", " ", t)
    t = t.replace("CreativilJ1", "Creativity").replace("Creativilj1", "Creativity")
    return t.strip()


def _page_has_contents_continuation(lines: Sequence[Any]) -> bool:
    if not lines:
        return False
    page_h = max(1.0, _line_attr(lines[0], "page_height", 660.0))
    page_w = max(1.0, _line_attr(lines[0], "page_width", 420.0))
    for ln in lines[:4]:
        frac = _line_attr(ln, "y0") / page_h
        if frac <= 0.20 and _is_contents_header_line(_line_text(ln)):
            return True
    rows = _group_lines_into_rows(lines)
    numbered_tail_rows = 0
    for r in rows:
        _, pnum = _extract_row_page_number(r, page_w)
        if pnum is not None:
            numbered_tail_rows += 1
    return numbered_tail_rows >= 4


def parse_printed_contents(pages_lines: Sequence[Sequence[Any]]) -> Tuple[List[Dict[str, Any]], Set[int]]:
    """Detects and parses printed Contents / 目录 pages from the first 25 pages of a book."""
    scan_limit = min(25, len(pages_lines))
    contents_pages: Set[int] = set()
    first_idx: Optional[int] = None

    for p_idx in range(scan_limit):
        lines = pages_lines[p_idx]
        if not lines:
            continue
        page_h = max(1.0, _line_attr(lines[0], "page_height", 660.0))
        for ln in lines[:10]:
            frac = _line_attr(ln, "y0") / page_h
            if frac <= 0.38 and _is_contents_header_line(_line_text(ln)):
                first_idx = p_idx
                break
        if first_idx is not None:
            break

    if first_idx is None:
        return [], set()

    contents_pages.add(first_idx)
    for nxt in range(first_idx + 1, min(len(pages_lines), first_idx + 5)):
        if _page_has_contents_continuation(pages_lines[nxt]):
            contents_pages.add(nxt)
        else:
            break

    raw_entries: List[Dict[str, Any]] = []
    for p_idx in sorted(contents_pages):
        lines = pages_lines[p_idx]
        if not lines:
            continue
        page_w = max(1.0, _line_attr(lines[0], "page_width", 420.0))
        rows = _group_lines_into_rows(lines)
        for row in rows:
            # Skip the Contents heading line itself
            joined_all = " ".join(_line_text(x).strip() for x in row if _line_text(x).strip())
            if _is_contents_header_line(joined_all):
                continue
            # Ignore pure standalone page numbers
            if re.fullmatch(r"\d{1,4}", joined_all) or re.fullmatch(r"[ivxlcdmIVXLCDM]{1,6}", joined_all):
                continue
            content_cells, printed_page = _extract_row_page_number(row, page_w)
            if not content_cells:
                continue
            first_txt = _line_text(content_cells[0]).strip()
            chap_num: Optional[int] = None
            is_ocr_s = False
            title_parts: List[str] = []

            if len(content_cells) >= 2:
                cn, is_s = _parse_chapter_num_token(first_txt)
                if cn is not None or is_s:
                    chap_num = cn
                    is_ocr_s = is_s
                    title_parts = [_line_text(c).strip() for c in content_cells[1:] if _line_text(c).strip()]
                else:
                    title_parts = [_line_text(c).strip() for c in content_cells if _line_text(c).strip()]
            else:
                m_inline = re.match(r"^(\d{1,3})\.\s+(.+)$", first_txt)
                if m_inline:
                    chap_num = int(m_inline.group(1))
                    title_parts = [m_inline.group(2).strip()]
                else:
                    m_s = re.match(r"^[sS]\.\s+(.+)$", first_txt)
                    if m_s:
                        is_ocr_s = True
                        title_parts = [m_s.group(1).strip()]
                    else:
                        title_parts = [first_txt]

            body_title = _fix_contents_ocr_title(" ".join(title_parts), is_numbered=(chap_num is not None or is_ocr_s))
            if not body_title or len(body_title) > 90:
                continue
            if not re.search(r"[A-Za-z\u4e00-\u9fff]{2,}", body_title):
                continue

            is_numbered = chap_num is not None or is_ocr_s
            is_major = is_numbered or _is_front_back_matter(body_title)

            # Merge wrapped lowercase continuation lines inside old OCR Contents (e.g. `Corpora` + `te America”`)
            if (
                not is_numbered
                and raw_entries
                and raw_entries[-1]["contents_page"] == p_idx
                and raw_entries[-1]["printed_page"] is None
                and body_title[0].isascii()
                and body_title[0].islower()
            ):
                prev_e = raw_entries[-1]
                prev_body = prev_e["body_title"]
                # If previous ended inside a broken word (no closing quote/punct), join tightly when short prefix
                sep = "" if (len(body_title.split()[0]) <= 3 and prev_body[-1].isascii() and prev_body[-1].isalpha()) else " "
                merged_body = f"{prev_body}{sep}{body_title}"
                prev_e["body_title"] = merged_body
                prev_e["raw_title"] = (
                    f"{prev_e['chapter_num']}. {prev_e['body_title']}"
                    if prev_e["chapter_num"] is not None
                    else prev_e["body_title"]
                )
                if printed_page is not None:
                    prev_e["printed_page"] = printed_page
                continue

            raw_entries.append({
                "chapter_num": chap_num,
                "is_ocr_s": is_ocr_s,
                "is_numbered": is_numbered,
                "body_title": body_title,
                "raw_title": f"{chap_num}. {body_title}" if chap_num is not None else body_title,
                "printed_page": printed_page,
                "level": 1 if is_major else 2,
                "contents_page": p_idx,
            })

    # Repair OCR'd `s.` -> `5.` when sandwiched between sequential chapter numbers (e.g. 4 and 6)
    for i, e in enumerate(raw_entries):
        if not e["is_ocr_s"]:
            continue
        prev_num = None
        for j in range(i - 1, -1, -1):
            if raw_entries[j]["chapter_num"] is not None:
                prev_num = raw_entries[j]["chapter_num"]
                break
        next_num = None
        for j in range(i + 1, len(raw_entries)):
            if raw_entries[j]["chapter_num"] is not None:
                next_num = raw_entries[j]["chapter_num"]
                break
        if prev_num == 4 and (next_num is None or next_num == 6):
            e["chapter_num"] = 5
            e["raw_title"] = f"5. {e['body_title']}"
            e["is_numbered"] = True
            e["level"] = 1

    # Balance unmatched quotes only AFTER wrapped continuation lines have been merged
    for e in raw_entries:
        is_num = bool(e.get("is_numbered") or e.get("chapter_num") is not None)
        e["body_title"] = _balance_title_quotes(e["body_title"], is_numbered=is_num)
        e["raw_title"] = (
            f"{e['chapter_num']}. {e['body_title']}"
            if e.get("chapter_num") is not None
            else e["body_title"]
        )

    # Drop contents detection if fewer than 3 plausible entries found
    if len(raw_entries) < 3:
        return [], set()

    # Check if contents had any printed page numbers; if a single-column page lacked right-column numbers,
    # try pairing trailing pure-number blocks from the same page in vertical order (common in Acrobat OCR!).
    entries_missing_pg = [e for e in raw_entries if e["printed_page"] is None]
    if len(entries_missing_pg) >= max(2, len(raw_entries) // 2):
        for p_idx in sorted(contents_pages):
            lines = pages_lines[p_idx]
            if not lines:
                continue
            page_w = max(1.0, _line_attr(lines[0], "page_width", 420.0))
            rows = _group_lines_into_rows(lines)
            page_num_items: List[Tuple[float, int]] = []
            for r in rows:
                if len(r) == 1:
                    ln = r[0]
                    t = _line_text(ln).strip()
                    if re.fullmatch(r"\d{1,4}", t) and _line_attr(ln, "x0") >= page_w * 0.58:
                        page_num_items.append((_line_attr(ln, "y0"), int(t)))
            if page_num_items:
                # Build row y0 map for entries on this page
                row_y_by_title: Dict[str, float] = {}
                for r in rows:
                    joined = " ".join(_line_text(x).strip() for x in r if _line_text(x).strip())
                    row_y_by_title[_norm_key(joined)] = _line_attr(r[0], "y0")
                for e in raw_entries:
                    if e["contents_page"] != p_idx or e["printed_page"] is not None:
                        continue
                    ek = _norm_key(e["body_title"])
                    best_y = None
                    for rk, ry in row_y_by_title.items():
                        if ek and ek in rk:
                            best_y = ry
                            break
                    if best_y is None:
                        continue
                    nearest = min(page_num_items, key=lambda pair: abs(pair[0] - best_y))
                    if abs(nearest[0] - best_y) <= 10.0:
                        e["printed_page"] = nearest[1]

    return raw_entries, contents_pages


def _is_all_caps_running_header(text: str) -> bool:
    t = text.strip()
    if not t or len(t) > 70:
        return False
    letters = [ch for ch in t if ch.isascii() and ch.isalpha()]
    if len(letters) < 3:
        return False
    upper = sum(1 for ch in letters if ch.isupper())
    return (upper / float(len(letters))) >= 0.85


def _strip_running_headers_for_toc(pages_lines: Sequence[Sequence[Any]]) -> List[List[Any]]:
    """Strips top/bottom running headers & page numbers so TOC anchoring never hits headers like `BOOT CAMP`."""
    total_pages = len(pages_lines)
    if total_pages == 0:
        return []
    all_sizes = [
        _line_attr(ln, "font_size", 0.0)
        for pg in pages_lines
        for ln in pg
        if _line_attr(ln, "font_size", 0.0) > 0
    ]
    med_fs = float(statistics.median(all_sizes)) if all_sizes else 11.0
    min_cluster_pages = 3 if total_pages > 5 else 2

    # Build lightweight fuzzy clusters from top/bottom 11% band
    cluster_pages: Dict[str, Set[int]] = {}
    for p_idx, lines in enumerate(pages_lines):
        if not lines:
            continue
        page_h = max(1.0, _line_attr(lines[0], "page_height", 660.0))
        for ln in lines:
            y0 = _line_attr(ln, "y0")
            y1 = _line_attr(ln, "y1", y0 + max(8.0, _line_attr(ln, "font_size", med_fs)))
            frac = (0.5 * (y0 + y1)) / page_h
            if not (frac <= 0.11 or frac >= 0.89):
                continue
            txt = _line_text(ln).strip()
            if not txt or len(txt) > 90:
                continue
            norm = _norm_key(txt)
            if len(norm) < 3 or len(norm) > 60:
                continue
            matched: Optional[str] = None
            for rep in cluster_pages:
                if abs(len(rep) - len(norm)) > max(4, int(max(len(rep), len(norm)) * 0.45)):
                    continue
                if difflib.SequenceMatcher(None, rep, norm).ratio() >= 0.62:
                    matched = rep
                    break
            if matched is not None:
                cluster_pages[matched].add(p_idx)
            else:
                cluster_pages[norm] = {p_idx}
    hf_clusters = [rep for rep, pgs in cluster_pages.items() if len(pgs) >= min_cluster_pages]

    cleaned_pages: List[List[Any]] = []
    for lines in pages_lines:
        if not lines:
            cleaned_pages.append([])
            continue
        page_h = max(1.0, _line_attr(lines[0], "page_height", 660.0))
        kept: List[Any] = []
        for ln in lines:
            y0 = _line_attr(ln, "y0")
            y1 = _line_attr(ln, "y1", y0 + max(8.0, _line_attr(ln, "font_size", med_fs)))
            frac = (0.5 * (y0 + y1)) / page_h
            txt = _line_text(ln).strip()
            fs = _line_attr(ln, "font_size", 0.0)
            if frac <= 0.11 or frac >= 0.89:
                # Drop pure page numbers in edge bands
                if re.fullmatch(r"(?:[-–—\s]*\d{1,5}[-–—\s]*|[ivxlcdmIVXLCDM]{1,6})", txt):
                    continue
                norm = _norm_key(txt)
                matches_cluster = False
                if hf_clusters and 3 <= len(norm) <= 60:
                    for rep in hf_clusters:
                        if abs(len(rep) - len(norm)) > max(4, int(max(len(rep), len(norm)) * 0.45)):
                            continue
                        if difflib.SequenceMatcher(None, rep, norm).ratio() >= 0.62:
                            matches_cluster = True
                            break
                if matches_cluster and (fs <= 0 or fs <= med_fs * 1.25):
                    continue
                if frac <= 0.11 and _is_all_caps_running_header(txt) and (fs <= 0 or fs <= med_fs * 1.18):
                    continue
            kept.append(ln)
        cleaned_pages.append(kept)
    return cleaned_pages


def _build_page_candidate_strings(lines: Sequence[Any]) -> List[Tuple[str, float, float]]:
    """Returns `(candidate_text, norm_y_frac, font_size)` from the top portion of a body page."""
    if not lines:
        return []
    page_h = max(1.0, _line_attr(lines[0], "page_height", 660.0))
    top_lines = sorted(lines, key=lambda ln: (_line_attr(ln, "y0"), _line_attr(ln, "x0")))[:10]
    out: List[Tuple[str, float, float]] = []
    for i, ln in enumerate(top_lines):
        t = clean_heading_artifacts(_line_text(ln))
        if not t:
            continue
        frac = _line_attr(ln, "y0") / page_h
        fs = _line_attr(ln, "font_size", 0.0)
        out.append((t, frac, fs))
        if i + 1 < len(top_lines):
            nxt = top_lines[i + 1]
            nt = clean_heading_artifacts(_line_text(nxt))
            if nt and (_line_attr(nxt, "y0") - _line_attr(ln, "y0")) <= max(16.0, max(fs, _line_attr(nxt, "font_size", 0.0)) * 2.4):
                out.append((merge_heading_texts(t, nt), frac, max(fs, _line_attr(nxt, "font_size", 0.0))))
    return out


def _title_match_score(entry_body_norm: str, cand_text: str) -> float:
    ck = _norm_key(cand_text)
    if not entry_body_norm or not ck:
        return 0.0
    if ck == entry_body_norm:
        return 1.0
    # Strip leading chapter number from candidate when comparing to body title
    ck_no_num = re.sub(r"^\d+", "", ck)
    if ck_no_num == entry_body_norm:
        return 0.98
    if len(entry_body_norm) >= 5 and entry_body_norm in ck and len(ck) <= len(entry_body_norm) + 10:
        return 0.92
    return max(
        difflib.SequenceMatcher(None, entry_body_norm, ck).ratio(),
        difflib.SequenceMatcher(None, entry_body_norm, ck_no_num).ratio() if ck_no_num else 0.0,
    )


def _longest_nondecreasing_offset_anchors(anchors: List[Tuple[int, int, int, int]]) -> List[Tuple[int, int, int, int]]:
    """Selects the longest subsequence of `(entry_idx, printed_page, pdf_page_0, offset)` with non-decreasing offset."""
    if len(anchors) <= 1:
        return anchors
    sorted_a = sorted(anchors, key=lambda x: (x[0], x[1]))
    n = len(sorted_a)
    dp = [1] * n
    prev = [-1] * n
    for i in range(n):
        for j in range(i):
            if (
                sorted_a[j][2] < sorted_a[i][2]
                and sorted_a[j][3] <= sorted_a[i][3]
                and (sorted_a[i][3] - sorted_a[j][3]) <= 80
            ):
                if dp[j] + 1 > dp[i]:
                    dp[i] = dp[j] + 1
                    prev[i] = j
    best_i = max(range(n), key=lambda k: dp[k])
    chain: List[Tuple[int, int, int, int]] = []
    cur = best_i
    while cur >= 0:
        chain.append(sorted_a[cur])
        cur = prev[cur]
    chain.reverse()
    return chain


def _page_has_chapter_number_opener(lines: Sequence[Any], chap_num: Optional[int]) -> bool:
    if chap_num is None or not lines:
        return False
    target = str(chap_num)
    for ln in sorted(lines, key=lambda x: (_line_attr(x, "y0"), _line_attr(x, "x0")))[:5]:
        t = clean_heading_artifacts(_line_text(ln)).rstrip(".")
        if t == target:
            return True
    return False


def validate_pdf_toc(
    toc_entries: Sequence[Sequence[Any]],
    pages_lines: Sequence[Sequence[Any]],
    contents_pages: Set[int],
    photo_plate_pages: Set[int],
) -> bool:
    """Validates an existing embedded PDF TOC against header-stripped pages (±1 page tolerance).

    Returns `False` when >= 40% of sampled entries do not appear near their target pages.
    """
    if not toc_entries or not pages_lines:
        return False
    stripped = _strip_running_headers_for_toc(pages_lines)
    total = len(stripped)
    usable = []
    for row in toc_entries:
        if len(row) < 3:
            continue
        title = clean_heading_artifacts(str(row[1]))
        ek = _norm_key(re.sub(r"^\d{1,3}\.\s+", "", title))
        try:
            pg1 = int(row[2])
        except (TypeError, ValueError):
            continue
        if len(ek) >= 4 and 1 <= pg1 <= total:
            usable.append((ek, pg1 - 1))
    if len(usable) < 3:
        return True
    if len(usable) > 15:
        step = (len(usable) - 1) / 14.0
        sampled = [usable[int(round(i * step))] for i in range(15)]
    else:
        sampled = usable

    misses = 0
    consecutive_misses = 0
    max_consecutive_misses = 0
    for ek, p_idx in sampled:
        matched = False
        for cand_p in range(max(0, p_idx - 1), min(total, p_idx + 2)):
            if cand_p in contents_pages or (cand_p + 1) in photo_plate_pages:
                continue
            for cand_txt, _frac, _fs in _build_page_candidate_strings(stripped[cand_p]):
                if _title_match_score(ek, cand_txt) >= 0.65:
                    matched = True
                    break
            if matched:
                break
        if not matched:
            misses += 1
            consecutive_misses += 1
            if consecutive_misses > max_consecutive_misses:
                max_consecutive_misses = consecutive_misses
        else:
            consecutive_misses = 0
    if max_consecutive_misses >= 3:
        return False
    return (misses / float(len(sampled))) < 0.25


def match_printed_contents_to_pages(
    entries: Sequence[Dict[str, Any]],
    pages_lines: Sequence[Sequence[Any]],
    contents_pages: Set[int],
    photo_plate_pages: Set[int],
) -> Tuple[Dict[int, List[Tuple[int, str, str]]], List[List[Any]]]:
    """Anchors printed Contents entries to 0-based PDF pages using header-stripped pages & piecewise offsets."""
    toc_by_page: Dict[int, List[Tuple[int, str, str]]] = {}
    resolved_list: List[List[Any]] = []
    if not entries:
        return toc_by_page, resolved_list

    cleaned_pages = _strip_running_headers_for_toc(pages_lines)
    all_sizes = [
        _line_attr(ln, "font_size", 0.0)
        for pg in cleaned_pages
        for ln in pg
        if _line_attr(ln, "font_size", 0.0) > 0
    ]
    med_fs = float(statistics.median(all_sizes)) if all_sizes else 11.0

    total_pages = len(cleaned_pages)
    valid_pages = [p for p in range(total_pages) if p not in contents_pages and (p + 1) not in photo_plate_pages]
    page_cands: Dict[int, List[Tuple[str, float, float]]] = {
        p: _build_page_candidate_strings(cleaned_pages[p]) for p in valid_pages
    }
    first_valid_after_toc = (max(contents_pages) + 1) if contents_pages else 0

    # Pass 1: find verified chapter opener anchors with running headers stripped
    raw_anchors: List[Tuple[int, int, int, int]] = []  # (entry_idx, printed_page, pdf_page_0, offset)
    for e_idx, e in enumerate(entries):
        pp = e.get("printed_page")
        if pp is None:
            continue
        ek = _norm_key(e["body_title"])
        if len(ek) < 5:
            continue
        chap_num = e.get("chapter_num")
        best_p: Optional[int] = None
        best_score = 0.0
        for p in valid_pages:
            if p < first_valid_after_toc:
                continue
            has_num_opener = _page_has_chapter_number_opener(cleaned_pages[p], chap_num)
            for cand_txt, frac, fs in page_cands[p]:
                if frac > 0.55 and fs < med_fs * 1.25:
                    continue
                sc = _title_match_score(ek, cand_txt)
                if sc < 0.78:
                    continue
                if fs >= med_fs * 1.25:
                    sc += 0.06
                if has_num_opener:
                    sc += 0.08
                if frac <= 0.25:
                    sc += 0.02
                if sc > best_score:
                    best_score = sc
                    best_p = p
        if best_p is not None and best_score >= 0.80:
            raw_anchors.append((e_idx, int(pp), best_p, (best_p + 1) - int(pp)))

    verified_anchors = _longest_nondecreasing_offset_anchors(raw_anchors)
    anchor_by_entry = {a[0]: a for a in verified_anchors}
    global_fallback_offset: Optional[int] = (
        int(round(statistics.median([a[3] for a in verified_anchors]))) if verified_anchors else None
    )

    def _local_expected_page(e_idx: int, pp: int) -> Optional[int]:
        if not verified_anchors:
            return None
        prev_a = None
        next_a = None
        for a in verified_anchors:
            if a[1] <= pp:
                prev_a = a
            if a[1] >= pp and next_a is None:
                next_a = a
        if prev_a is not None and next_a is not None:
            if prev_a[3] == next_a[3]:
                return pp + prev_a[3] - 1
            # Spanning a mid-book insert (e.g. offset jumps +12 -> +26): test both bracketing offsets!
            cand_prev = max(first_valid_after_toc, min(total_pages - 1, pp + prev_a[3] - 1))
            cand_next = max(first_valid_after_toc, min(total_pages - 1, pp + next_a[3] - 1))
            ek_local = _norm_key(entries[e_idx]["body_title"])
            best_local = cand_prev if abs(pp - prev_a[1]) <= abs(next_a[1] - pp) else cand_next
            best_sc = -1.0
            for base_idx in (cand_prev, cand_next):
                for p in range(max(first_valid_after_toc, base_idx - 2), min(total_pages, base_idx + 3)):
                    if p in contents_pages or (p + 1) in photo_plate_pages:
                        continue
                    for cand_txt, frac, fs in page_cands.get(p, []):
                        sc = _title_match_score(ek_local, cand_txt)
                        if fs >= med_fs * 1.25:
                            sc += 0.05
                        if sc > best_sc:
                            best_sc = sc
                            best_local = p
            if best_sc >= 0.65:
                return best_local
            return cand_prev if abs(pp - prev_a[1]) <= abs(next_a[1] - pp) else cand_next
        if prev_a is not None:
            return pp + prev_a[3] - 1
        if next_a is not None:
            return pp + next_a[3] - 1
        return pp + (global_fallback_offset or 0) - 1

    # Pass 2: anchor every entry monotonically using local piecewise offset
    last_assigned_p = first_valid_after_toc - 1
    for e_idx, e in enumerate(entries):
        ek = _norm_key(e["body_title"])
        pp = e.get("printed_page")
        level = int(e.get("level", 1))
        raw_title = _balance_title_quotes(
            clean_heading_artifacts(str(e.get("raw_title") or e["body_title"])),
            is_numbered=bool(e.get("is_numbered") or e.get("chapter_num") is not None),
        )
        assigned_p: Optional[int] = None

        if e_idx in anchor_by_entry and anchor_by_entry[e_idx][2] > last_assigned_p:
            assigned_p = anchor_by_entry[e_idx][2]
        elif pp is not None and verified_anchors:
            raw_expected = _local_expected_page(e_idx, int(pp))
            expected_idx = max(first_valid_after_toc, min(total_pages - 1, raw_expected if raw_expected is not None else first_valid_after_toc))
            lo = max(last_assigned_p + 1 if expected_idx > last_assigned_p else last_assigned_p, expected_idx - 6)
            hi = min(total_pages - 1, expected_idx + 6)
            best_p: Optional[int] = None
            best_sc = 0.0
            for p in range(max(0, lo), hi + 1):
                if p in contents_pages or (p + 1) in photo_plate_pages:
                    continue
                for cand_txt, frac, fs in page_cands.get(p, []):
                    sc = _title_match_score(ek, cand_txt)
                    if fs >= med_fs * 1.25:
                        sc += 0.05
                    sc -= abs(p - expected_idx) * 0.015
                    if sc > best_sc:
                        best_sc = sc
                        best_p = p
            if best_p is not None and best_sc >= 0.62:
                assigned_p = best_p
            elif lo <= expected_idx <= hi and expected_idx not in contents_pages and (expected_idx + 1) not in photo_plate_pages:
                assigned_p = expected_idx
        else:
            search_lo = max(first_valid_after_toc, last_assigned_p + 1)
            search_hi = min(total_pages - 1, search_lo + 40)
            best_p = None
            best_sc = 0.0
            for p in range(search_lo, search_hi + 1):
                if p in contents_pages or (p + 1) in photo_plate_pages:
                    continue
                for cand_txt, frac, fs in page_cands.get(p, []):
                    if frac > 0.60 and fs < med_fs * 1.25:
                        continue
                    sc = _title_match_score(ek, cand_txt)
                    if fs >= med_fs * 1.25:
                        sc += 0.05
                    if sc > best_sc:
                        best_sc = sc
                        best_p = p
            if best_p is not None and best_sc >= 0.72:
                assigned_p = best_p

        if assigned_p is not None:
            last_assigned_p = max(last_assigned_p, assigned_p)
            toc_by_page.setdefault(assigned_p, []).append((max(1, min(3, level)), ek, raw_title))
            resolved_list.append([max(1, min(3, level)), raw_title, assigned_p + 1])

    return toc_by_page, resolved_list


def extract_toc_from_fitz_doc(doc: Any) -> List[List[Any]]:
    """Extracts a clean bookmark list `[[level, title, page_1based], ...]` from a PyMuPDF document.

    Returns `[]` when the document already contains bookmarks (caller must preserve existing TOC).
    """
    try:
        if doc.get_toc(simple=True):
            return []
    except Exception:
        return []

    total = int(getattr(doc, "page_count", 0))
    if total < 2:
        return []

    from pdf_converter import _compute_page_text_metrics, _extract_page_lines, _page_max_image_coverage

    pages_lines: List[List[Any]] = []
    char_counts: List[int] = []
    noises: List[float] = []
    covs: List[float] = []
    for idx in range(total):
        pg = doc[idx]
        txt = pg.get_text("text") or ""
        cc, _, ns, _ = _compute_page_text_metrics(txt)
        char_counts.append(cc)
        noises.append(ns)
        covs.append(_page_max_image_coverage(pg))
        pages_lines.append(_extract_page_lines(pg, idx))

    substantial = [c for c in char_counts if c >= 100]
    has_text = len(substantial) >= max(1, int(total * 0.2))
    med_chars = float(statistics.median(substantial)) if substantial else 0.0
    photo_cap = max(160.0, min(550.0, med_chars * 0.32)) if med_chars >= 600.0 else 160.0
    photo_plates: Set[int] = set()
    for idx in range(total):
        if char_counts[idx] < 30 and has_text and covs[idx] >= 0.55:
            photo_plates.add(idx + 1)
        elif has_text and covs[idx] >= 0.60 and (char_counts[idx] < photo_cap or (char_counts[idx] < med_chars * 0.50 and noises[idx] >= 0.10)):
            photo_plates.add(idx + 1)

    printed_entries, contents_pages = parse_printed_contents(pages_lines)
    if printed_entries:
        _, resolved = match_printed_contents_to_pages(printed_entries, pages_lines, contents_pages, photo_plates)
        if resolved:
            return resolved

    # Fallback: strict-gated, merged large headings
    is_latin_dom = is_latin_dominant_document(pages_lines)
    all_sizes = [ln.font_size for pg in pages_lines for ln in pg if getattr(ln, "font_size", 0) > 0]
    med_fs = float(statistics.median(all_sizes)) if all_sizes else 11.0
    thresh = med_fs * 1.28
    fallback_toc: List[List[Any]] = []
    for p_idx, lines in enumerate(pages_lines):
        if p_idx in contents_pages or (p_idx + 1) in photo_plates or not lines:
            continue
        x0s = sorted(ln.x0 for ln in lines if len(ln.text) >= 18)
        page_left = x0s[int(len(x0s) * 0.15)] if x0s else 0.0
        i = 0
        while i < len(lines):
            ln = lines[i]
            if ln.font_size >= thresh and is_valid_heading_candidate(
                ln.text,
                font_size=ln.font_size,
                median_font_size=med_fs,
                x0=ln.x0,
                page_left_x=page_left,
                is_latin_dominant=is_latin_dom,
            ):
                merged = clean_heading_artifacts(ln.text)
                j = i + 1
                while j < len(lines) and j <= i + 2:
                    nxt = lines[j]
                    if (
                        nxt.font_size >= thresh * 0.92
                        and (nxt.y0 - lines[j - 1].y0) <= max(ln.font_size, nxt.font_size) * 2.4
                        and is_valid_heading_candidate(
                            nxt.text,
                            font_size=nxt.font_size,
                            median_font_size=med_fs,
                            x0=nxt.x0,
                            page_left_x=page_left,
                            is_latin_dominant=is_latin_dom,
                        )
                    ):
                        merged = merge_heading_texts(merged, nxt.text)
                        j += 1
                    else:
                        break
                if is_standalone_chapter_number(merged) is None or _EXPLICIT_CHAPTER_PREFIX_RE.match(merged):
                    fallback_toc.append([1, merged, p_idx + 1])
                i = j
                continue
            i += 1
    return fallback_toc


def _build_toc_review_prompt(entries: Sequence[Dict[str, Any]], printed_contents: Optional[str] = None) -> Tuple[str, str]:
    sys_prompt = (
        "You are a book table-of-contents editor. Clean OCR heading candidates without inventing chapters or pages. "
        "Return ONLY a strict JSON array of objects with keys: "
        '{"id": <int>, "action": "keep"|"merge_with_next"|"drop", "level": 1|2, "title": "<cleaned title>"}. '
        "Drop body sentences, stray CJK ornaments in Western books, magazine photo captions, and page-number artifacts. "
        "Use merge_with_next when a chapter number (e.g. '8') or prefix ('Epilogue:') is split from its title line."
    )
    compact = [
        {
            "id": int(e.get("id", idx)),
            "page": e.get("page"),
            "level": int(e.get("level", 1)),
            "text": str(e.get("text", ""))[:120],
        }
        for idx, e in enumerate(entries[:180])
    ]
    user_parts: List[str] = []
    if printed_contents and printed_contents.strip():
        user_parts.append("Printed Contents reference:\n" + printed_contents.strip()[:2500])
    user_parts.append("Candidate headings JSON:\n" + json.dumps(compact, ensure_ascii=False))
    return sys_prompt, "\n\n".join(user_parts)


def _extract_json_array(raw: str) -> Optional[List[Dict[str, Any]]]:
    txt = (raw or "").strip()
    if not txt:
        return None
    # Strip <think>...</think> blocks and markdown code fences
    txt = re.sub(r"<think>.*?</think>", "", txt, flags=re.DOTALL).strip()
    if txt.startswith("```"):
        txt = re.sub(r"^```(?:json)?\s*", "", txt)
        txt = re.sub(r"\s*```$", "", txt)
    start = txt.find("[")
    end = txt.rfind("]")
    if start < 0 or end <= start:
        return None
    try:
        parsed = json.loads(txt[start : end + 1])
    except json.JSONDecodeError:
        return None
    if not isinstance(parsed, list):
        return None
    return [x for x in parsed if isinstance(x, dict)]


def apply_toc_decisions(
    entries: Sequence[Dict[str, Any]],
    decisions: Sequence[Dict[str, Any]],
) -> List[Dict[str, Any]]:
    """Safely applies LLM keep/merge_with_next/drop decisions using only verified input ids."""
    by_id: Dict[int, Dict[str, Any]] = {}
    for d in decisions:
        try:
            did = int(d["id"])
        except (KeyError, TypeError, ValueError):
            continue
        by_id[did] = d

    out: List[Dict[str, Any]] = []
    i = 0
    while i < len(entries):
        cur = dict(entries[i])
        cid = int(cur.get("id", i))
        dec = by_id.get(cid)
        if dec is None:
            out.append(cur)
            i += 1
            continue
        action = str(dec.get("action", "keep")).strip().lower()
        lvl = max(1, min(3, int(dec.get("level", cur.get("level", 1)))))
        custom_title = clean_heading_artifacts(str(dec.get("title") or cur.get("text") or ""))
        if action == "drop":
            i += 1
            continue
        if action == "merge_with_next" and i + 1 < len(entries):
            nxt_txt = clean_heading_artifacts(str(entries[i + 1].get("text") or ""))
            merged = custom_title if (custom_title and custom_title != clean_heading_artifacts(str(cur.get("text") or ""))) else merge_heading_texts(str(cur.get("text") or ""), nxt_txt)
            cur["text"] = merged
            cur["level"] = lvl
            out.append(cur)
            i += 2
            continue
        cur["text"] = custom_title or clean_heading_artifacts(str(cur.get("text") or ""))
        cur["level"] = lvl
        out.append(cur)
        i += 1

    # Guard against catastrophic over-dropping (> 80% lost on substantial TOCs)
    if len(entries) >= 5 and len(out) < max(1, int(len(entries) * 0.2)):
        return [dict(e) for e in entries]
    return out


def _call_byok_chat(base_url: str, api_key: str, model: str, sys_prompt: str, user_prompt: str) -> str:
    url = base_url.rstrip("/")
    if not url.endswith("/chat/completions"):
        url = url + "/chat/completions"
    payload = json.dumps({
        "model": model,
        "temperature": 0.1,
        "messages": [
            {"role": "system", "content": sys_prompt},
            {"role": "user", "content": user_prompt},
        ],
    }).encode("utf-8")
    req = urllib.request.Request(
        url,
        data=payload,
        headers={
            "Content-Type": "application/json",
            "Authorization": f"Bearer {api_key}",
        },
        method="POST",
    )
    with urllib.request.urlopen(req, timeout=45) as resp:
        data = json.loads(resp.read().decode("utf-8"))
    return str(data["choices"][0]["message"]["content"])


def review_toc_entries_with_llm(
    entries: Sequence[Dict[str, Any]],
    *,
    printed_contents: Optional[str] = None,
    model_id: Optional[str] = None,
    api_base_url: Optional[str] = None,
    api_key: Optional[str] = None,
    api_model: Optional[str] = None,
    llm_caller: Optional[Callable[[str, str, str], str]] = None,
) -> Dict[str, Any]:
    """1-pass TOC review via general local MLX LLM or BYOK API. Fail-open on runtime errors."""
    norm_entries = [dict(e, id=int(e.get("id", idx))) for idx, e in enumerate(entries)]
    if not norm_entries:
        return {"entries": [], "used_llm": False, "model": ""}

    use_byok = bool(api_base_url and api_key and api_model)
    eff_model = (model_id or "").strip()

    if not use_byok:
        from translator import DEFAULT_TRANSLATION_MODEL, _is_specialist_mt_model

        if not eff_model:
            eff_model = DEFAULT_TRANSLATION_MODEL
        if _is_specialist_mt_model(eff_model):
            raise ValueError(
                "Specialist translation model cannot be used for TOC review; choose a general LLM (e.g. Qwen3-0.6B/1.7B) or cloud API."
            )

    sys_prompt, user_prompt = _build_toc_review_prompt(norm_entries, printed_contents)
    try:
        if llm_caller is not None:
            raw = llm_caller(sys_prompt, user_prompt, api_model if use_byok else eff_model)
            used_model = (api_model if use_byok else eff_model) or ""
        elif use_byok:
            raw = _call_byok_chat(str(api_base_url), str(api_key), str(api_model), sys_prompt, user_prompt)
            used_model = str(api_model)
        else:
            from translator import polish_markdown_chunk

            res = polish_markdown_chunk(user_prompt, sys_prompt, model_id=eff_model)
            raw = str(res.get("polished_text") or "")
            used_model = str(res.get("model") or eff_model)
    except ValueError:
        raise
    except Exception:
        return {"entries": norm_entries, "used_llm": False, "model": eff_model or (api_model or "")}

    decisions = _extract_json_array(raw)
    if not decisions:
        return {"entries": norm_entries, "used_llm": False, "model": used_model}
    cleaned = apply_toc_decisions(norm_entries, decisions)
    return {"entries": cleaned, "used_llm": True, "model": used_model}
