"""No-rewrite Central Arbiter.

Three decidable checks on the blackboard, in order:

  1. evidence-presence: any entry missing evidence_span is contested
     (belt-and-braces; Gate 1 should have caught this upstream).
  2. pairwise consistency within each claim_type: cheap numeric short-circuit
     first, then an LLM contradiction check for the rest.
  3. coverage: every sub-task must have at least one non-contested entry.

The arbiter NEVER rewrites, paraphrases, or synthesises claims.
"""
from __future__ import annotations

import json
import logging
import re
import time
from dataclasses import dataclass, field
from typing import Callable, Dict, List, Optional

log = logging.getLogger(__name__)
ChatFn = Callable[[str, str], str]


# ---------- prompts (verbatim, frozen) -------------------------------------

DECOMPOSE_SYSTEM_PROMPT = """You are the central arbiter of an Octo-Agent system.

Your ONLY job here is to decompose the user TASK into exactly one sub-task
per provided arm role. You do NOT solve the task. You do NOT produce any
factual claims.

Return strict JSON:
  {"assignments": {"<role>": "<one sub-task>", ...}}

Rules:
  - One sub-task per role, no more, no less.
  - Sub-tasks must be answerable from a bounded context each arm will fetch.
  - No sub-task should require reading another arm's output.
"""

CONTRADICTION_SYSTEM_PROMPT = """You are a narrow contradiction detector.

Input: two claims A and B, each with its evidence span.
Decide whether A and B logically contradict each other. Two claims that
simply discuss different aspects of the same topic are NOT a contradiction.
Two claims with different numerical values for the same quantity ARE.

Return strict JSON:
  {"contradict": true|false, "reason": "<short>"}

Use ONLY the provided claims and evidence. Do not introduce facts.
"""


# ---------- data classes ----------------------------------------------------

@dataclass
class Entry:
    arm_id: str
    claim_type: str
    payload: str
    evidence_span: str
    confidence: float = 1.0
    entry_id: str = ""
    committed: bool = False
    contested: bool = False
    contested_reason: Optional[str] = None

    def to_dict(self) -> Dict:
        return {
            "arm_id": self.arm_id,
            "claim_type": self.claim_type,
            "payload": self.payload,
            "evidence_span": self.evidence_span,
            "confidence": self.confidence,
            "entry_id": self.entry_id,
            "committed": self.committed,
            "contested": self.contested,
            "contested_reason": self.contested_reason,
        }


@dataclass
class ArbitrationReport:
    complete: bool = False
    committed: List[str] = field(default_factory=list)
    contested: List[str] = field(default_factory=list)
    refine_requests: Dict[str, str] = field(default_factory=dict)
    notes: List[str] = field(default_factory=list)
    contradiction_calls: int = 0
    wall_s: float = 0.0

    def to_dict(self) -> Dict:
        return {
            "complete": self.complete,
            "committed": list(self.committed),
            "contested": list(self.contested),
            "refine_requests": dict(self.refine_requests),
            "notes": list(self.notes),
            "contradiction_calls": self.contradiction_calls,
            "wall_s": self.wall_s,
        }


# ---------- arbiter ---------------------------------------------------------

class CentralArbiter:
    """Decompose-and-arbitrate. Does NOT rewrite arm outputs."""

    def __init__(self, chat: ChatFn, seed: int = 42):
        self.chat = chat
        self.seed = seed
        self.contradiction_calls = 0

    def decompose(self, task: str, roles: List[str]) -> Dict[str, str]:
        user = (f"TASK: {task}\n"
                f"ROLES: {json.dumps(roles)}\n\n"
                f"Return JSON per the schema.")
        _resp = self.chat(DECOMPOSE_SYSTEM_PROMPT, user); raw = (_resp[0] if isinstance(_resp, tuple) else _resp) or ""
        obj = _extract_json(raw)
        out = {}
        assignments = obj.get("assignments", {}) if isinstance(obj, dict) else {}
        for r in roles:
            v = assignments.get(r)
            if isinstance(v, str) and v.strip():
                out[r] = v.strip()
            else:
                out[r] = f"Address the {r} aspect of the task: {task}"
        return out

    def arbitrate(self, entries: List[Entry],
                  subtasks_by_arm: Dict[str, str]) -> ArbitrationReport:
        t0 = time.time()
        rep = ArbitrationReport()

        # 1. evidence presence (belt & braces)
        for e in entries:
            if not e.evidence_span:
                e.contested = True
                e.contested_reason = "missing evidence span"
                rep.contested.append(e.entry_id)

        # 2. pairwise consistency within claim_type
        by_type: Dict[str, List[Entry]] = {}
        for e in entries:
            if e.contested or e.committed:
                continue
            by_type.setdefault(e.claim_type, []).append(e)

        for ctype, group in by_type.items():
            if len(group) > 40:
                rep.notes.append(
                    f"consistency skipped for claim_type={ctype}: "
                    f"{len(group)} entries (threshold 40)"
                )
                continue
            for i in range(len(group)):
                for j in range(i + 1, len(group)):
                    a, b = group[i], group[j]
                    if a.contested or b.contested:
                        continue
                    if self._contradict(a, b):
                        a.contested = True
                        a.contested_reason = f"contradicts {b.entry_id}"
                        b.contested = True
                        b.contested_reason = f"contradicts {a.entry_id}"
                        rep.contested.extend([a.entry_id, b.entry_id])

        # 3. coverage
        covered = {arm: False for arm in subtasks_by_arm}
        for e in entries:
            if e.arm_id in covered and not e.contested:
                covered[e.arm_id] = True
        for arm, ok in covered.items():
            if not ok:
                rep.refine_requests[arm] = subtasks_by_arm[arm]

        # 4. commit survivors
        for e in entries:
            if not e.committed and not e.contested:
                e.committed = True
                rep.committed.append(e.entry_id)

        rep.complete = not rep.refine_requests and not rep.contested
        rep.contradiction_calls = self.contradiction_calls
        rep.wall_s = time.time() - t0
        return rep

    def _contradict(self, a: Entry, b: Entry) -> bool:
        # Cheap numeric short-circuit.
        a_num = _extract_number(a.payload)
        b_num = _extract_number(b.payload)
        if (a_num is not None and b_num is not None
                and a_num != b_num and _share_noun_root(a.payload, b.payload)):
            return True
        self.contradiction_calls += 1
        user = (f"A: {a.payload}\nA_EVIDENCE: {a.evidence_span}\n\n"
                f"B: {b.payload}\nB_EVIDENCE: {b.evidence_span}\n")
        _resp = self.chat(CONTRADICTION_SYSTEM_PROMPT, user); raw = (_resp[0] if isinstance(_resp, tuple) else _resp) or ""
        obj = _extract_json(raw)
        return bool(obj.get("contradict", False)) if isinstance(obj, dict) else False


# ---------- utils -----------------------------------------------------------

_JSON_RE = re.compile(r"\{[\s\S]*\}")
_NUM_RE = re.compile(r"-?\d+(?:\.\d+)?")
_WORD_RE = re.compile(r"[A-Za-z]{4,}")


def _extract_json(text: str) -> Dict:
    if not text:
        return {}
    m = _JSON_RE.search(text)
    if not m:
        return {}
    try:
        return json.loads(m.group(0))
    except json.JSONDecodeError:
        try:
            last = m.group(0).rfind("}")
            if last > 0:
                return json.loads(m.group(0)[: last + 1])
        except Exception:
            pass
        return {}


def _extract_number(text: str) -> Optional[float]:
    if not text:
        return None
    m = _NUM_RE.search(text)
    if not m:
        return None
    try:
        return float(m.group(0))
    except ValueError:
        return None


def _share_noun_root(a: str, b: str) -> bool:
    wa = {w.lower() for w in _WORD_RE.findall(a or "")}
    wb = {w.lower() for w in _WORD_RE.findall(b or "")}
    return bool(wa & wb)
