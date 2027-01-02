#!/usr/bin/env python3
"""Zero-hallucination geometric paragraph reflow and hyphen rejoining (stdlib only)."""

from __future__ import annotations

import json
import os
import re
import statistics
import urllib.request
from functools import lru_cache
from typing import Any, Callable, Dict, List, Optional, Sequence, Tuple


_COMPOUND_HYPHEN_PREFIXES = frozenset({
    "twenty", "thirty", "forty", "fifty", "sixty", "seventy", "eighty", "ninety",
    "self", "co", "well", "high", "low", "long", "short", "full", "half",
    "multi", "anti", "non", "ex", "re", "pre", "post", "all", "cross", "mid",
    "old", "new", "first", "second", "third", "real", "one", "two", "three",
    "four", "five", "six", "seven", "eight", "nine", "ten", "free", "open",
    "hard", "soft", "wide", "narrow", "large", "small", "top", "end", "up",
    "down", "out", "in", "off", "on", "over", "under", "sub", "super",
    "also", "ever", "best", "worst", "fast", "slow", "single", "double",
    "triple", "part", "brand", "heavy", "light", "right", "left", "near",
    "far", "ill", "back", "side", "front", "hand", "time", "life", "year",
    "day", "world", "home", "user", "cost", "mind", "word", "line", "page",
    "mass", "face", "head", "body", "power", "paper", "money", "price",
    "value", "blue", "red", "black", "white", "green", "dark", "gold",
    "mini", "micro", "macro", "mega", "ultra", "extra", "inter", "intra",
    "trans", "counter", "semi", "quasi", "pseudo", "meta", "auto", "pro",
    "vice", "pan", "neo", "bio", "eco", "geo", "tele", "cyber", "hyper",
})

_SENTENCE_END_RE = re.compile(r'(?:[.!?](?:["”’\')\]])?|[。！？](?:[”’」』）])?|[:：])\s*$')
_LIST_START_RE = re.compile(
    r'^(?:\d+[.)]|[-•·*▪▸‣]|（[一二三四五六七八九十百\d]+）|\([a-zA-Z\d]+\)|[一二三四五六七八九十]+[、.])\s+'
)
_CJK_CHAR_RE = re.compile(r'[\u2e80-\u2fff\u3000-\u30ff\u31f0-\u31ff\u3400-\u4dbf\u4e00-\u9fff\uf900-\ufaff\uff00-\uffef]')
_HYPHEN_END_RE = re.compile(r'([A-Za-z]{1,})-$')
_LOWER_START_RE = re.compile(r'^([a-z]{1,})(.*)$', re.DOTALL)
_DICT_CANDIDATES = ("/usr/share/dict/words", "/usr/share/dict/american-english")


@lru_cache(maxsize=1)
def _load_english_words() -> frozenset[str]:
    for path in _DICT_CANDIDATES:
        if os.path.isfile(path):
            try:
                with open(path, "r", encoding="utf-8", errors="ignore") as f:
                    return frozenset(w.strip().lower() for w in f if w.strip().isalpha())
            except OSError:
                continue
    return frozenset()


def _in_dict(word: str, words: frozenset[str]) -> bool:
    if not words:
        return False
    low = word.lower()
    if low in words:
        return True
    for suffix in ("s", "es", "ed", "ing", "ly", "er", "ers", "d"):
        if len(low) > len(suffix) + 2 and low.endswith(suffix):
            stem = low[: -len(suffix)]
            if stem in words or (suffix in ("ed", "ing") and (stem + "e") in words):
                return True
    return False


def rejoin_hyphenated_pair(prev: str, cur: str) -> Optional[str]:
    """Rejoins a line-end hyphenated word across a soft break, keeping real compound hyphens."""
    if not prev or not cur:
        return None
    if prev.endswith("--") or prev.endswith("—"):
        return None
    m_prev = _HYPHEN_END_RE.search(prev)
    if not m_prev:
        return None
    cur_stripped = cur.lstrip()
    m_cur = _LOWER_START_RE.match(cur_stripped)
    if not m_cur:
        return None

    left_word = m_prev.group(1)
    right_word = m_cur.group(1)
    tail = m_cur.group(2)
    left_low = left_word.lower()
    joined_word = left_word + right_word
    words = _load_english_words()

    if left_low in _COMPOUND_HYPHEN_PREFIXES:
        # Keep real compound hyphen unless the fused form is a known single dictionary word (e.g. re+turn -> return)
        if words and _in_dict(joined_word, words):
            # Some prefixes like 'full', 'real', 'well', 'high', 'low', 'long', 'short', 'thirty' form hyphenated adjectives
            if left_low in {
                "twenty", "thirty", "forty", "fifty", "sixty", "seventy", "eighty", "ninety",
                "self", "well", "high", "low", "long", "short", "full", "half", "real", "all",
                "first", "second", "third", "old", "new", "cross", "wide", "narrow", "large",
                "small", "free", "open", "hard", "soft", "also", "cost", "mind", "time", "life",
                "year", "day", "world", "mass", "fast", "slow", "single", "double", "triple",
                "part", "brand", "heavy", "light", "right", "left", "ill", "co", "ex", "non",
            }:
                return prev + cur_stripped
            return prev[:-1] + cur_stripped
        return prev + cur_stripped

    if words:
        if _in_dict(joined_word, words) or not _in_dict(left_word, words):
            return prev[:-1] + cur_stripped

    return prev[:-1] + cur_stripped


def _join_inline(prev: str, cur: str) -> str:
    rejoined = rejoin_hyphenated_pair(prev, cur)
    if rejoined is not None:
        return rejoined
    p_tail = prev[-1] if prev else ""
    c_head = cur[0] if cur else ""
    if _CJK_CHAR_RE.match(p_tail) or _CJK_CHAR_RE.match(c_head):
        return prev + cur
    return prev + " " + cur


class _VisualLine:
    __slots__ = ("text", "y0", "x0", "y1", "x1")

    def __init__(self, text: str, y0: float, x0: float, y1: float, x1: float) -> None:
        self.text = text
        self.y0 = y0
        self.x0 = x0
        self.y1 = y1
        self.x1 = x1

    @property
    def height(self) -> float:
        return max(0.0, self.y1 - self.y0)

    @property
    def width(self) -> float:
        return max(0.0, self.x1 - self.x0)

    @property
    def mid_y(self) -> float:
        return (self.y0 + self.y1) * 0.5

    @property
    def mid_x(self) -> float:
        return (self.x0 + self.x1) * 0.5


def _merge_same_visual_row(raw_lines: Sequence[_VisualLine]) -> List[_VisualLine]:
    if not raw_lines:
        return []
    ordered = sorted(raw_lines, key=lambda ln: ln.mid_y)
    rows: List[List[_VisualLine]] = []
    for item in ordered:
        if rows:
            anchor = rows[-1][0]
            tol = max(4.0, min(anchor.height, item.height) * 0.55)
            if abs(anchor.mid_y - item.mid_y) <= tol:
                rows[-1].append(item)
                continue
        rows.append([item])

    merged: List[_VisualLine] = []
    for row in rows:
        row.sort(key=lambda ln: ln.x0)
        cur = _VisualLine(row[0].text, row[0].y0, row[0].x0, row[0].y1, row[0].x1)
        for nxt in row[1:]:
            if nxt.x0 - cur.x1 > 60.0:
                merged.append(cur)
                cur = _VisualLine(nxt.text, nxt.y0, nxt.x0, nxt.y1, nxt.x1)
            else:
                cur.text = _join_inline(cur.text, nxt.text)
                cur.y0 = min(cur.y0, nxt.y0)
                cur.y1 = max(cur.y1, nxt.y1)
                cur.x1 = max(cur.x1, nxt.x1)
        merged.append(cur)
    return merged


def _percentile(values: Sequence[float], q: float) -> float:
    if not values:
        return 0.0
    s = sorted(values)
    idx = max(0, min(len(s) - 1, int(round((len(s) - 1) * q))))
    return s[idx]


def reflow_ocr_lines_to_markdown(lines: Sequence[dict], is_vertical: bool = False) -> str:
    """Reflows OCR line dicts (`text`, `bbox=[y0,x0,y1,x1]` in 0..1000) into natural paragraphs."""
    if not lines:
        return ""
    if is_vertical:
        parts = [str(item.get("text") or "").strip() for item in lines]
        return "\n".join(p for p in parts if p)

    parsed: List[_VisualLine] = []
    for item in lines:
        text = str(item.get("text") or "").strip()
        if not text:
            continue
        bbox = item.get("bbox")
        if not bbox or len(bbox) < 4:
            return reflow_plain_text("\n".join(str(x.get("text") or "").strip() for x in lines if str(x.get("text") or "").strip()))
        y0, x0, y1, x1 = float(bbox[0]), float(bbox[1]), float(bbox[2]), float(bbox[3])
        if y1 < y0:
            y0, y1 = y1, y0
        if x1 < x0:
            x0, x1 = x1, x0
        parsed.append(_VisualLine(text, y0, x0, y1, x1))

    if not parsed:
        return ""
    vlines = _merge_same_visual_row(parsed)
    if len(vlines) == 1:
        return vlines[0].text

    heights = [ln.height for ln in vlines if ln.height >= 4.0]
    med_h = _percentile(heights, 0.5) if heights else 16.0
    gaps: List[float] = []
    for prev, cur in zip(vlines, vlines[1:]):
        g = cur.y0 - prev.y1
        if 0.0 < g <= med_h * 2.5:
            gaps.append(g)
    med_gap = _percentile(gaps, 0.5) if gaps else 0.0

    wide_lines = [ln for ln in vlines if ln.width >= 300.0]
    ref_lines = wide_lines if len(wide_lines) >= 2 else vlines
    body_x0 = _percentile([ln.x0 for ln in ref_lines], 0.20)
    body_x1 = _percentile([ln.x1 for ln in ref_lines], 0.80)

    def _is_centered_short(ln: _VisualLine) -> bool:
        return abs(ln.mid_x - 500.0) < 65.0 and ln.width < 550.0

    paragraphs: List[str] = []
    cur_buf = vlines[0].text
    for prev, cur in zip(vlines, vlines[1:]):
        v_gap = cur.y0 - prev.y1
        gap_break = v_gap > max(med_gap * 1.65, med_h * 0.85) if med_gap > 0.0 else v_gap > med_h * 0.85
        prev_hyphen = bool(_HYPHEN_END_RE.search(prev.text)) and not prev.text.endswith("--")
        indent_break = (cur.x0 - body_x0) >= max(med_h * 0.9, 14.0) and not prev_hyphen
        short_end_break = (prev.x1 < body_x1 - 55.0) and bool(_SENTENCE_END_RE.search(prev.text))
        size_jump_break = (prev.height >= med_h * 1.28) or (cur.height >= med_h * 1.28)
        centered_break = _is_centered_short(prev) or _is_centered_short(cur)
        list_break = bool(_LIST_START_RE.match(cur.text))
        edge_break = (prev.y1 < 85.0 or cur.y0 > 915.0) and v_gap > med_h * 0.7

        should_break = (
            gap_break
            or indent_break
            or short_end_break
            or size_jump_break
            or centered_break
            or list_break
            or edge_break
        )
        if should_break:
            paragraphs.append(cur_buf.strip())
            cur_buf = cur.text
        else:
            cur_buf = _join_inline(cur_buf, cur.text)

    if cur_buf.strip():
        paragraphs.append(cur_buf.strip())

    return "\n\n".join(p for p in paragraphs if p)


def _is_md_block_boundary(line: str) -> bool:
    s = line.strip()
    if not s:
        return True
    if s.startswith(("#", ">", "|", "---", "***", "___", "<!--")):
        return True
    if _LIST_START_RE.match(s):
        return True
    return False


def _compute_median_line_len(lines: Sequence[str]) -> float:
    lengths = [len(s.strip()) for s in lines if len(s.strip()) >= 12 and not _is_md_block_boundary(s)]
    if not lengths:
        return 64.0
    return float(statistics.median(lengths))


def select_ambiguous_line_breaks(lines: Sequence[str]) -> List[Dict[str, Any]]:
    """Selects only the ~3-8% genuinely ambiguous line boundaries for optional 1-bit LLM classification.

    Deterministic wraps (mid-sentence, hyphens, code blocks, tables, lists, very short tails) are skipped.
    """
    med_len = _compute_median_line_len(lines)
    in_code = False
    ambiguous: List[Dict[str, Any]] = []
    for idx in range(len(lines) - 1):
        cur_raw = lines[idx]
        nxt_raw = lines[idx + 1]
        cur = cur_raw.strip()
        nxt = nxt_raw.strip()
        if cur.startswith("```"):
            in_code = not in_code
            continue
        if in_code or not cur or not nxt:
            continue
        if _is_md_block_boundary(cur) or _is_md_block_boundary(nxt) or nxt.startswith("```"):
            continue
        if not _SENTENCE_END_RE.search(cur):
            continue
        ratio = len(cur) / max(1.0, med_len)
        if 0.62 <= ratio <= 0.94:
            ambiguous.append({
                "id": idx,
                "prev_tail": cur[-80:],
                "next_head": nxt[:80],
                "prev_len_ratio": round(ratio, 3),
            })
    return ambiguous


def _extract_break_json_array(raw: str) -> Optional[List[Dict[str, Any]]]:
    txt = (raw or "").strip()
    if not txt:
        return None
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


def classify_ambiguous_line_breaks_with_llm(
    pairs: Sequence[Dict[str, Any]],
    *,
    model_id: Optional[str] = None,
    api_base_url: Optional[str] = None,
    api_key: Optional[str] = None,
    api_model: Optional[str] = None,
    llm_caller: Optional[Callable[[str, str, str], str]] = None,
) -> Dict[str, Any]:
    """Zero-hallucination 1-bit line-break classification (`MERGE` vs `BREAK`).

    Never asks the LLM to rewrite prose; strictly rejects specialist translation models.
    """
    if not pairs:
        return {"decisions": {}, "used_llm": False, "model": ""}

    use_byok = bool(api_base_url and api_key and api_model)
    eff_model = (model_id or "").strip()
    if not use_byok:
        from translator import DEFAULT_TRANSLATION_MODEL, _is_specialist_mt_model

        if not eff_model:
            eff_model = DEFAULT_TRANSLATION_MODEL
        if _is_specialist_mt_model(eff_model):
            raise ValueError(
                "Specialist translation model cannot classify line breaks; choose a general LLM (e.g. Qwen3-0.6B/1.7B) or cloud API."
            )

    sys_prompt = (
        "Classify each line boundary from a PDF book as either MERGE (same paragraph) or BREAK (new paragraph). "
        'Return ONLY a strict JSON array: [{"id": <int>, "decision": "MERGE"|"BREAK"}]. Do not rewrite text.'
    )
    compact = [
        {
            "id": int(p.get("id", idx)),
            "prev_tail": str(p.get("prev_tail", ""))[-100:],
            "next_head": str(p.get("next_head", ""))[:100],
            "prev_len_ratio": p.get("prev_len_ratio"),
        }
        for idx, p in enumerate(pairs[:120])
    ]
    user_prompt = json.dumps(compact, ensure_ascii=False)
    valid_ids = {int(c["id"]) for c in compact}

    try:
        if llm_caller is not None:
            raw = llm_caller(sys_prompt, user_prompt, api_model if use_byok else eff_model)
            used_model = (api_model if use_byok else eff_model) or ""
        elif use_byok:
            url = str(api_base_url).rstrip("/")
            if not url.endswith("/chat/completions"):
                url = url + "/chat/completions"
            payload = json.dumps({
                "model": str(api_model),
                "temperature": 0.0,
                "messages": [
                    {"role": "system", "content": sys_prompt},
                    {"role": "user", "content": user_prompt},
                ],
            }).encode("utf-8")
            req = urllib.request.Request(
                url,
                data=payload,
                headers={"Content-Type": "application/json", "Authorization": f"Bearer {api_key}"},
                method="POST",
            )
            with urllib.request.urlopen(req, timeout=30) as resp:
                body = json.loads(resp.read().decode("utf-8"))
            raw = str(body["choices"][0]["message"]["content"])
            used_model = str(api_model)
        else:
            from translator import polish_markdown_chunk

            res = polish_markdown_chunk(user_prompt, sys_prompt, model_id=eff_model)
            raw = str(res.get("polished_text") or "")
            used_model = str(res.get("model") or eff_model)
    except ValueError:
        raise
    except Exception:
        return {"decisions": {}, "used_llm": False, "model": eff_model or (api_model or "")}

    arr = _extract_break_json_array(raw)
    if not arr:
        return {"decisions": {}, "used_llm": False, "model": used_model}

    decisions: Dict[str, str] = {}
    for item in arr:
        try:
            did = int(item["id"])
        except (KeyError, TypeError, ValueError):
            continue
        if did not in valid_ids:
            continue
        dec = str(item.get("decision", "")).strip().upper()
        if dec in ("MERGE", "BREAK"):
            decisions[str(did)] = dec
    return {"decisions": decisions, "used_llm": bool(decisions), "model": used_model}


def reflow_plain_text(text: str, break_overrides: Optional[Dict[int, str]] = None) -> str:
    """Reflows soft-wrapped plain text/Markdown while preserving headings, tables, code fences, and lists.

    Optional `break_overrides` maps 0-based line index `i` (between `lines[i]` and `lines[i+1]`) to `"MERGE"` or `"BREAK"`.
    """
    if not text:
        return ""
    raw_lines = text.splitlines()
    med_len = _compute_median_line_len(raw_lines)
    out_blocks: List[str] = []
    para_buf: Optional[str] = None
    in_code_fence = False
    prev_line_idx: Optional[int] = None

    def flush_para() -> None:
        nonlocal para_buf, prev_line_idx
        if para_buf is not None:
            out_blocks.append(para_buf.strip())
            para_buf = None
        prev_line_idx = None

    for idx, raw in enumerate(raw_lines):
        stripped = raw.strip()
        if stripped.startswith("```"):
            flush_para()
            in_code_fence = not in_code_fence
            out_blocks.append(raw)
            continue
        if in_code_fence:
            out_blocks.append(raw)
            continue
        if not stripped:
            flush_para()
            out_blocks.append("")
            continue
        if _is_md_block_boundary(stripped):
            flush_para()
            out_blocks.append(raw)
            continue

        if para_buf is None:
            para_buf = stripped
            prev_line_idx = idx
        else:
            decision = break_overrides.get(prev_line_idx) if (break_overrides and prev_line_idx is not None) else None
            if decision == "BREAK":
                flush_para()
                out_blocks.append("")
                para_buf = stripped
                prev_line_idx = idx
            elif decision == "MERGE":
                para_buf = _join_inline(para_buf, stripped)
                prev_line_idx = idx
            else:
                prev_stripped = raw_lines[prev_line_idx].strip() if prev_line_idx is not None else ""
                short_sentence_end = (
                    bool(_SENTENCE_END_RE.search(prev_stripped))
                    and len(prev_stripped) < med_len * 0.80
                    and len(prev_stripped) >= 8
                    and not (stripped[0].isascii() and stripped[0].islower())
                )
                if short_sentence_end:
                    flush_para()
                    out_blocks.append("")
                    para_buf = stripped
                    prev_line_idx = idx
                else:
                    para_buf = _join_inline(para_buf, stripped)
                    prev_line_idx = idx

    flush_para()

    result: List[str] = []
    prev_blank = False
    for blk in out_blocks:
        if blk == "":
            if not prev_blank and result:
                result.append("")
            prev_blank = True
        else:
            result.append(blk)
            prev_blank = False
    while result and result[-1] == "":
        result.pop()
    return "\n".join(result)
