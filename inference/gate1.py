"""Gate 1 (local verifiability, deterministic). Two flavours:

* ``gate1_fuzzy80``  — SequenceMatcher.ratio() >= 0.80 on normalised text.
                       Used for production runs (matches manuscript fuzzy80).
* ``gate1_exact``    — Strict verbatim substring. Used to verify Theorem 1.

A claim can also anchor to a registered tool-call return value (prefix
``tool:``). Production code passes a tool_calls dict to ``check_gate1``.
"""
from __future__ import annotations

import re
from difflib import SequenceMatcher
from typing import Dict, Optional

_WS_RE = re.compile(r"\s+")


def _normalise(text: str) -> str:
    return _WS_RE.sub(" ", text.lower()).strip()


def gate1_exact(span: str, context: str) -> bool:
    if not span:
        return False
    return span in context


def _best_fuzzy_ratio(span: str, context: str) -> float:
    s = _normalise(span)
    c = _normalise(context)
    slen = len(s)
    if slen == 0:
        return 0.0
    if s in c:
        return 1.0
    best = 0.0
    lo = max(1, int(slen * 0.8))
    hi = int(slen * 1.2) + 1
    step = max(1, slen // 10)
    for wlen in range(lo, min(hi, len(c) + 1)):
        for start in range(0, len(c) - wlen + 1, step):
            candidate = c[start:start + wlen]
            ratio = SequenceMatcher(None, s, candidate, autojunk=False).ratio()
            if ratio > best:
                best = ratio
                if best >= 0.95:
                    return best
    return best


def gate1_fuzzy80(span: str, context: str) -> bool:
    if not span:
        return False
    return _best_fuzzy_ratio(span, context) >= 0.80


def check_gate1(span: str, context: str,
                tool_calls: Optional[Dict[str, str]] = None,
                mode: str = "fuzzy80") -> bool:
    """Top-level Gate-1 entrypoint.

    Args:
      span: the claim's evidence_span.
      context: the arm's bounded context.
      tool_calls: registered tool returns (keyed by 'tool:<id>').
      mode: 'fuzzy80' (production) or 'exact' (Theorem-1 verification).
    """
    if not span:
        return False
    if span.startswith("tool:"):
        return tool_calls is not None and span in tool_calls
    if mode == "exact":
        return gate1_exact(span, context)
    if mode == "fuzzy80":
        return gate1_fuzzy80(span, context)
    raise ValueError(f"unknown gate1 mode {mode!r}")
