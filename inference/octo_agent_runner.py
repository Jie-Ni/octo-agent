"""Run (sample, config, backend, seed) tuples against a local vLLM endpoint.

# export HF_TOKEN=... before running

The runner reads a list of run_ids from --task-list-file, joins each row with
the all_721 panel (loaded once), dispatches to the appropriate solver
(B1-B4 or octo_*), and writes one JSONL line per completed run to a
node-local raw/ shard. The dispatcher will stage-out from /local/tmp/...
to /scratch/.../results/raw/ at end-of-job.

Records on disk include the COMPLETE trace, required for the P7-B
reviewer-2 reproducibility critique.
"""
from __future__ import annotations

import argparse
import hashlib
import json
import logging
import os
import random
import re
import sys
import time
import uuid
from pathlib import Path
from typing import Any, Callable, Dict, List, Optional, Tuple

import requests

from arbiter import (
    CentralArbiter, Entry, ArbitrationReport,
)
from baselines import b1_single_rag, b2_cove, b3_hierarchical, b4_debate
from gate1 import check_gate1

log = logging.getLogger("octo_runner")


# ---------- vLLM client wrapper --------------------------------------------

def make_chat_fn(endpoint: str, model: str, seed: int,
                 temperature: float = 0.0, max_tokens: int = 2048,
                 timeout: int = 600) -> Callable[[str, str], Tuple[str, float]]:
    """Return a (system, user) -> (text, wall_s) callable.

    No HuggingFace inference API fallback. If the endpoint refuses, fail.
    """
    sess = requests.Session()
    url = endpoint.rstrip("/") + "/v1/chat/completions"

    def chat(system: str, user: str) -> Tuple[str, float]:
        body = {
            "model": model,
            "messages": [
                {"role": "system", "content": system},
                {"role": "user",   "content": user},
            ],
            "temperature": temperature,
            "top_p": 1.0,
            "max_tokens": max_tokens,
            "seed": seed,
        }
        t0 = time.time()
        r = sess.post(url, json=body, timeout=timeout)
        dt = time.time() - t0
        if r.status_code != 200:
            raise RuntimeError(
                f"vLLM {url} returned HTTP {r.status_code}: {r.text[:200]}"
            )
        j = r.json()
        content = j["choices"][0]["message"]["content"]
        return content or "", dt

    return chat


# ---------- Arm (no LLM gate2 in lv variant; tracked exactly) --------------

ARM_SYSTEM_PROMPT = """You are a peripheral agent (Arm {arm_id}, role: {role}) in the Octo-Agent
framework. Your task is to answer a sub-question using ONLY the bounded context
provided below. You MUST return a JSON object conforming to this schema:

{{
  "arm_id": "{arm_id}",
  "claims": [
    {{
      "claim_type": "factual" | "numeric" | "procedural" | "tool_result",
      "payload": "<your claim text>",
      "evidence_span": "<verbatim-or-near-verbatim substring from the CONTEXT
                        that supports this claim; prefer exact copy, but Gate 1
                        accepts fuzzy80 matches after whitespace/Unicode
                        normalisation>",
      "confidence": <float between 0.0 and 1.0>
    }}
  ],
  "status": "complete" | "insufficient_context" | "needs_refinement"
}}

INSTRUCTION: The "evidence_span" field should be a direct quotation from the
CONTEXT. Gate 1 performs a fuzzy80 substring check (normalised LCS ratio >= 0.80):
if evidence_span does not match any substring of CONTEXT at or above this
threshold, the claim will be rejected.

If you cannot find a supporting substring, set status to "insufficient_context"
and omit the claim.
"""

LV_CHECK_SYSTEM_PROMPT = """You are an entailment checker. Determine whether the CLAIM is entailed by the
EVIDENCE. You must evaluate entailment strictly: the evidence must logically
support the claim without requiring external knowledge or inference beyond
what is explicitly stated.

Return a JSON object:
{
  "entailed": true | false,
  "reason": "<one-sentence explanation of your judgement>"
}
"""

_JSON_RE = re.compile(r"\{[\s\S]*\}")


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


class Arm:
    def __init__(self, arm_id: str, role: str, chat: Callable,
                 gate1_mode: str = "fuzzy80",
                 enable_gates: bool = True,
                 enable_gate2: bool = True):
        self.arm_id = arm_id
        self.role = role
        self.chat = chat
        self.gate1_mode = gate1_mode
        self.enable_gates = enable_gates
        self.enable_gate2 = enable_gate2
        self.tool_calls: Dict[str, str] = {}
        self.call_latencies: List[float] = []
        self.stats = {
            "attempted": 0, "gate1_rejected": 0,
            "gate2_rejected": 0, "accepted": 0,
        }

    def run(self, subtask: str, context: str, round_idx: int) -> List[Entry]:
        sys_p = ARM_SYSTEM_PROMPT.format(arm_id=self.arm_id, role=self.role)
        user = (f"ROLE: {self.role}\n\nSUBTASK: {subtask}\n\n"
                f"CONTEXT:\n{context}\n\n"
                f"Emit claims per the schema above. Evidence spans must be "
                f"verbatim (or fuzzy80) from CONTEXT.")
        raw, dt = self.chat(sys_p, user)
        self.call_latencies.append(dt)
        obj = _extract_json(raw)
        claims = obj.get("claims", []) if isinstance(obj, dict) else []
        out: List[Entry] = []
        for c in claims:
            self.stats["attempted"] += 1
            payload = (c.get("payload") or "").strip()
            span = (c.get("evidence_span") or "").strip()
            ctype = (c.get("claim_type") or c.get("type") or "factual").strip()
            try:
                conf = float(c.get("confidence", 1.0))
            except (TypeError, ValueError):
                conf = 1.0
            if not payload or not span:
                self.stats["gate1_rejected"] += 1
                continue
            if self.enable_gates and not check_gate1(
                span, context, self.tool_calls, mode=self.gate1_mode
            ):
                self.stats["gate1_rejected"] += 1
                continue
            if self.enable_gates and self.enable_gate2:
                ok = self._gate2(payload, span)
                if not ok:
                    self.stats["gate2_rejected"] += 1
                    continue
            self.stats["accepted"] += 1
            out.append(Entry(
                arm_id=self.arm_id,
                claim_type=ctype,
                payload=payload,
                evidence_span=span,
                confidence=conf,
                entry_id=uuid.uuid4().hex[:12],
            ))
        return out

    def _gate2(self, claim: str, span: str) -> bool:
        raw, dt = self.chat(
            LV_CHECK_SYSTEM_PROMPT,
            f"CLAIM: {claim}\nEVIDENCE: {span}\n\n"
            f"Return JSON: {{\"entailed\": true|false, \"reason\": \"...\"}}"
        )
        self.call_latencies.append(dt)
        obj = _extract_json(raw)
        return bool(obj.get("entailed", False)) if isinstance(obj, dict) else False


# ---------- Octo-Agent solver ----------------------------------------------

ROLES = ["retriever", "analyst", "checker"]


def build_context_for_sample(sample: Dict) -> str:
    """Render a sample's context as a single string the arms can index."""
    bench = sample["benchmark"]
    if bench == "octobench":
        return str(sample.get("context", ""))
    if bench == "hotpotqa":
        paragraphs = sample.get("context_paragraphs", [])
        out_parts = []
        for title, sents in paragraphs:
            out_parts.append(f"## {title}\n" + " ".join(sents))
        return "\n\n".join(out_parts)
    if bench == "toolbench":
        # Tools serialised as JSON; query separate
        tools = sample.get("available_tools", [])
        return ("AVAILABLE TOOLS:\n" + json.dumps(tools, ensure_ascii=False)
                + "\n\nQUERY: " + sample.get("query", ""))
    raise ValueError(f"unknown benchmark {bench!r}")


def get_task_text(sample: Dict) -> str:
    bench = sample["benchmark"]
    if bench == "octobench":
        return sample["question"]
    if bench == "hotpotqa":
        return sample["question"]
    if bench == "toolbench":
        return sample["query"]
    raise ValueError(bench)


def solve_octo(chat: Callable, sample: Dict, config: str, seed: int,
               max_rounds: int = 2) -> Dict:
    """Octo-Agent solver. `config` in {octo_full, octo_lv_only, octo_ca_only}."""
    enable_gates = config in ("octo_full", "octo_lv_only")
    enable_arbiter = config in ("octo_full", "octo_ca_only")
    enable_gate2 = config == "octo_full"  # LV-only keeps gate2; ca_only drops both

    if config == "octo_lv_only":
        enable_arbiter = False
        enable_gates = True
        enable_gate2 = True
    elif config == "octo_ca_only":
        enable_arbiter = True
        enable_gates = False  # bypass arm-level gates entirely
        enable_gate2 = False
    elif config == "octo_full":
        enable_arbiter = True
        enable_gates = True
        enable_gate2 = True
    else:
        raise ValueError(f"bad octo config {config!r}")

    task = get_task_text(sample)
    context = build_context_for_sample(sample)

    arms = [Arm(arm_id=f"arm_{r}", role=r, chat=chat,
                enable_gates=enable_gates,
                enable_gate2=enable_gate2) for r in ROLES]
    arbiter = CentralArbiter(chat, seed=seed)

    trace: Dict = {"rounds": [], "arms_stats": {}, "arbiter": {}}
    all_entries: List[Entry] = []

    # Decompose: only when arbiter is active.
    if enable_arbiter:
        assignments = arbiter.decompose(task, ROLES)
    else:
        assignments = {r: f"Address the {r} aspect of: {task}" for r in ROLES}
    subtasks_by_arm = {a.arm_id: assignments.get(a.role,
                       f"Address {a.role}") for a in arms}
    trace["assignments"] = dict(assignments)

    active = dict(subtasks_by_arm)
    rep: Optional[ArbitrationReport] = None
    for r in range(max_rounds):
        round_rec = {"round": r, "arms": {}, "arbitration": None}
        for arm in arms:
            if arm.arm_id not in active:
                continue
            emitted = arm.run(active[arm.arm_id], context, round_idx=r)
            all_entries.extend(emitted)
            round_rec["arms"][arm.arm_id] = {
                "subtask": active[arm.arm_id],
                "emitted": len(emitted),
                "stats": dict(arm.stats),
                "entry_ids": [e.entry_id for e in emitted],
                "entries": [e.to_dict() for e in emitted],
            }
        if enable_arbiter:
            rep = arbiter.arbitrate(all_entries, subtasks_by_arm)
            round_rec["arbitration"] = rep.to_dict()
            trace["rounds"].append(round_rec)
            if rep.complete:
                break
            active = dict(rep.refine_requests)
            if not active:
                break
        else:
            # LV-only: accept all gate-passed entries, no arbitration
            for e in all_entries:
                if not e.contested:
                    e.committed = True
            trace["rounds"].append(round_rec)
            break

    committed = [e for e in all_entries if e.committed and not e.contested]
    contested = [e for e in all_entries if e.contested]
    final = _assemble(committed)
    trace["arms_stats"] = {a.arm_id: dict(a.stats) for a in arms}
    trace["arbiter"] = (rep.to_dict() if rep else
                        {"complete": True, "committed": [], "contested": []})
    trace["committed"] = [e.to_dict() for e in committed]
    trace["contested"] = [e.to_dict() for e in contested]

    call_lats = []
    for a in arms:
        call_lats.extend(a.call_latencies)
    return {
        "final": final,
        "claims": [{"payload": e.payload,
                    "evidence_span": e.evidence_span,
                    "arm_id": e.arm_id} for e in committed],
        "trace": trace,
        "call_count": len(call_lats),
        "call_latencies_s": call_lats,
    }


def _assemble(committed: List[Entry]) -> str:
    if not committed:
        return "[no committed claims]"
    by_arm: Dict[str, List[Entry]] = {}
    for e in committed:
        by_arm.setdefault(e.arm_id, []).append(e)
    lines = []
    for k in sorted(by_arm):
        for e in by_arm[k]:
            lines.append(f"- [{e.claim_type}/{e.arm_id}] {e.payload}")
    return "\n".join(lines)


# ---------- run dispatch ---------------------------------------------------

def solve_one(chat: Callable, sample: Dict, config: str, seed: int) -> Dict:
    if config == "B1":
        return b1_single_rag(chat,
                             get_task_text(sample),
                             build_context_for_sample(sample))
    if config == "B2":
        return b2_cove(chat,
                       get_task_text(sample),
                       build_context_for_sample(sample))
    if config == "B3":
        return b3_hierarchical(chat,
                               get_task_text(sample),
                               build_context_for_sample(sample))
    if config == "B4":
        return b4_debate(chat,
                         get_task_text(sample),
                         build_context_for_sample(sample))
    if config in ("octo_full", "octo_lv_only", "octo_ca_only"):
        return solve_octo(chat, sample, config, seed)
    raise ValueError(f"unknown config {config!r}")


# ---------- main -----------------------------------------------------------

def load_samples(path: str) -> Dict[str, Dict]:
    out: Dict[str, Dict] = {}
    with open(path, "r", encoding="utf-8") as f:
        for line in f:
            if not line.strip():
                continue
            r = json.loads(line)
            out[r["sample_id"]] = r
    return out


def set_all_seeds(seed: int) -> None:
    random.seed(seed)
    os.environ["PYTHONHASHSEED"] = str(seed)
    try:
        import numpy as np  # noqa: F401
        np.random.seed(seed)
    except Exception:
        pass
    try:
        import torch  # noqa: F401
        torch.manual_seed(seed)
        if torch.cuda.is_available():
            torch.cuda.manual_seed_all(seed)
    except Exception:
        pass


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--task-list-file", required=True,
                    help="JSONL of (run_id, sample_id, config, backend, seed) rows.")
    ap.add_argument("--samples-file", required=True,
                    help="The all_721.jsonl panel.")
    ap.add_argument("--out-dir", required=True,
                    help="Directory to write per-run JSONL (one line each).")
    ap.add_argument("--endpoint", required=True,
                    help="vLLM REST endpoint, e.g. http://127.0.0.1:8001.")
    ap.add_argument("--model", required=True,
                    help="served-model-name registered on the vLLM endpoint.")
    ap.add_argument("--max-tokens", type=int, default=2048)
    ap.add_argument("--temperature", type=float, default=0.0)
    ap.add_argument("--log-level", default="INFO")
    args = ap.parse_args()

    logging.basicConfig(
        level=args.log_level,
        format="%(asctime)s %(levelname)s %(name)s %(message)s",
    )

    samples = load_samples(args.samples_file)
    out_dir = Path(args.out_dir)
    out_dir.mkdir(parents=True, exist_ok=True)

    shard_name = f"shard_{os.environ.get('SLURM_JOB_ID','local')}_" \
                 f"{os.environ.get('SLURM_PROCID','0')}.jsonl"
    out_path = out_dir / shard_name

    n_ok = 0
    n_fail = 0
    with open(args.task_list_file, "r", encoding="utf-8") as fin, \
         open(out_path, "a", encoding="utf-8") as fout:
        for line in fin:
            if not line.strip():
                continue
            task = json.loads(line)
            run_id = task["run_id"]
            sample_id = task["sample_id"]
            config = task["config"]
            seed = int(task["seed"])
            sample = samples.get(sample_id)
            if sample is None:
                rec = {"run_id": run_id, "status": "failed",
                       "error": f"unknown sample_id {sample_id!r}"}
                fout.write(json.dumps(rec) + "\n")
                fout.flush()
                n_fail += 1
                continue
            set_all_seeds(seed)
            chat = make_chat_fn(args.endpoint, args.model, seed,
                                temperature=args.temperature,
                                max_tokens=args.max_tokens)
            t0 = time.time()
            try:
                result = solve_one(chat, sample, config, seed)
                rec = {
                    "run_id": run_id,
                    "sample_id": sample_id,
                    "config": config,
                    "backend": task.get("backend"),
                    "seed": seed,
                    "status": "ok",
                    "final": result["final"],
                    "claims": result["claims"],
                    "trace": result["trace"],
                    "call_count": result["call_count"],
                    "call_latencies_s": result["call_latencies_s"],
                    "wall_s": time.time() - t0,
                    "trace_sha256": hashlib.sha256(
                        json.dumps(result["trace"], sort_keys=True,
                                   ensure_ascii=False).encode("utf-8")
                    ).hexdigest(),
                }
                n_ok += 1
            except Exception as exc:
                rec = {
                    "run_id": run_id, "sample_id": sample_id,
                    "config": config, "backend": task.get("backend"),
                    "seed": seed, "status": "failed",
                    "error": f"{type(exc).__name__}: {exc}",
                    "wall_s": time.time() - t0,
                }
                n_fail += 1
            fout.write(json.dumps(rec, ensure_ascii=False) + "\n")
            fout.flush()
            log.info("[done] %s status=%s wall=%.2fs",
                     run_id, rec["status"], rec["wall_s"])

    log.info("shard done: ok=%d failed=%d -> %s", n_ok, n_fail, out_path)


if __name__ == "__main__":
    main()
