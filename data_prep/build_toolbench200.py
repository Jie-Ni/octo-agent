"""Build toolbench_200.jsonl from the OpenBMB/ToolBench G1 release.

Deterministic given MASTER_SEED=20260514 and the upstream release.
See manifest/sampling_protocol.md for the full filter spec.

Inputs (auto-detected):
  * /home/jn20658/octo_agent_lnz/benchmarks/raw/G1_query.json
  * /home/jn20658/octo_agent_lnz/benchmarks/raw/G1_answer.json
  OR
  * /home/jn20658/octo_agent_lnz/benchmarks/raw/ToolBench/data/instruction/G1_query.json
  * /home/jn20658/octo_agent_lnz/benchmarks/raw/ToolBench/data/answer/G1_answer.json

Outputs:
  * benchmarks/toolbench_200.jsonl
  * manifest/toolbench_200_idmap.csv
  * manifest/toolbench_200_sha256.txt
"""
from __future__ import annotations

import argparse
import csv
import hashlib
import json
import os
from pathlib import Path
from typing import Dict, List, Optional

MASTER_SEED = 20260514
TARGET_N = 200

DEFAULT_RAW_DIR = "/home/jn20658/octo_agent_lnz/benchmarks/raw"
DEFAULT_OUT_DIR = "/home/jn20658/octo_agent_lnz/benchmarks"
DEFAULT_MANIFEST_DIR = (
    "/home/jn20658/octo_agent_lnz/manifest"
)


def _find_file(raw_dir: str, basename: str) -> Optional[str]:
    candidates = [
        os.path.join(raw_dir, basename),
        os.path.join(raw_dir, "ToolBench", "data", "instruction", basename),
        os.path.join(raw_dir, "ToolBench", "data", "answer", basename),
    ]
    for c in candidates:
        if os.path.exists(c):
            return c
    return None


def load_g1(raw_dir: str):
    q_path = _find_file(raw_dir, "G1_query.json")
    a_path = _find_file(raw_dir, "G1_answer.json")
    if q_path is None or a_path is None:
        raise FileNotFoundError(
            f"Missing G1_query.json / G1_answer.json in {raw_dir}. "
            f"Run data_prep/download_datasets.sh first."
        )
    with open(q_path, "r", encoding="utf-8") as f:
        queries = json.load(f)
    with open(a_path, "r", encoding="utf-8") as f:
        answers = json.load(f)
    return _normalise(queries, answers)


def _normalise(queries, answers):
    """Index queries and answers by query_id; return list of merged records.

    The exact shape of the public ToolBench dump has shifted across releases;
    we attempt to be permissive about the top-level container.
    """
    def _to_dict(obj):
        # Accept either a dict keyed by id, or a list of records each carrying
        # a query_id field.
        if isinstance(obj, dict):
            return obj
        if isinstance(obj, list):
            d = {}
            for r in obj:
                qid = (r.get("query_id")
                       or r.get("id")
                       or r.get("conv_id"))
                if qid is not None:
                    d[str(qid)] = r
            return d
        raise ValueError(f"Unexpected container type {type(obj)} in ToolBench dump")

    qmap = _to_dict(queries)
    amap = _to_dict(answers)

    out = []
    for qid in sorted(qmap.keys(), key=lambda x: (len(x), x)):
        if qid not in amap:
            continue
        q = qmap[qid]
        a = amap[qid]
        out.append({"query_id": qid, "query": q, "answer": a})
    return out


def _extract_tools(query_rec: Dict) -> List[Dict]:
    tools = (
        query_rec.get("api_list")
        or query_rec.get("available_tools")
        or query_rec.get("apis")
        or []
    )
    return tools if isinstance(tools, list) else []


def _extract_relevant_apis(answer_rec: Dict):
    return (
        answer_rec.get("relevant APIs")
        or answer_rec.get("relevant_apis")
        or answer_rec.get("relevant_APIs")
        or []
    )


def _extract_final_answer(answer_rec: Dict) -> str:
    fa = (
        answer_rec.get("final_answer")
        or answer_rec.get("answer_generation", {}).get("final_answer")
        or ""
    )
    return str(fa)


def passes_filter(rec: Dict, seen_q_hashes: set) -> bool:
    q = rec["query"]
    a = rec["answer"]
    if not isinstance(q, dict) or not isinstance(a, dict):
        return False

    tools = _extract_tools(q)
    if len(tools) < 1:
        return False

    rel = _extract_relevant_apis(a)
    if not isinstance(rel, list) or len(rel) != 1:
        return False

    fa = _extract_final_answer(a)
    if not fa.strip():
        return False

    qtext = (q.get("query") or q.get("question") or "").strip().lower()
    if not qtext:
        return False
    h = hashlib.sha256(qtext.encode("utf-8")).hexdigest()
    if h in seen_q_hashes:
        return False
    seen_q_hashes.add(h)
    return True


def _gold_tool_name(rec: Dict) -> str:
    rel = _extract_relevant_apis(rec["answer"])
    if not rel:
        return ""
    first = rel[0]
    if isinstance(first, list) and len(first) >= 2:
        return f"{first[0]}::{first[1]}"
    if isinstance(first, dict):
        return f"{first.get('tool_name','')}::{first.get('api_name','')}"
    return str(first)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--raw-dir", default=DEFAULT_RAW_DIR)
    ap.add_argument("--out-dir", default=DEFAULT_OUT_DIR)
    ap.add_argument("--manifest-dir", default=DEFAULT_MANIFEST_DIR)
    args = ap.parse_args()

    merged = load_g1(args.raw_dir)
    print(f"[tool200] merged {len(merged)} q/a pairs")

    seen: set = set()
    universe = [r for r in merged if passes_filter(r, seen)]
    universe.sort(key=lambda r: r["query_id"])
    print(f"[tool200] universe after filter: {len(universe)}")
    if len(universe) < TARGET_N:
        raise RuntimeError(
            f"Universe too small ({len(universe)} < {TARGET_N})"
        )

    import numpy as np  # noqa: E402
    rng = np.random.default_rng(MASTER_SEED)
    idx = sorted(int(i) for i in
                 rng.choice(len(universe), size=TARGET_N, replace=False))
    selected = [universe[i] for i in idx]

    out_dir = Path(args.out_dir)
    out_dir.mkdir(parents=True, exist_ok=True)
    out_path = out_dir / "toolbench_200.jsonl"

    manifest_dir = Path(args.manifest_dir)
    manifest_dir.mkdir(parents=True, exist_ok=True)
    idmap_path = manifest_dir / "toolbench_200_idmap.csv"
    shafile_path = manifest_dir / "toolbench_200_sha256.txt"

    h = hashlib.sha256()
    with open(out_path, "w", encoding="utf-8") as f, \
         open(idmap_path, "w", encoding="utf-8", newline="") as mp:
        w = csv.writer(mp)
        w.writerow(["ordinal", "sample_id", "source_id"])
        for ordinal, rec in enumerate(selected):
            sample_id = f"tool-{ordinal:04d}"
            qtext = rec["query"].get("query") or rec["query"].get("question") or ""
            row = {
                "sample_id": sample_id,
                "source_id": rec["query_id"],
                "benchmark": "toolbench",
                "subtype": "tool_use",
                "query": qtext,
                "available_tools": _extract_tools(rec["query"]),
                "gold_tool": _gold_tool_name(rec),
                "gold_arguments": (
                    _extract_relevant_apis(rec["answer"])[0]
                    if _extract_relevant_apis(rec["answer"]) else {}
                ),
                "final_answer": _extract_final_answer(rec["answer"]),
            }
            line = json.dumps(row, ensure_ascii=False) + "\n"
            f.write(line)
            h.update(line.encode("utf-8"))
            w.writerow([ordinal, sample_id, rec["query_id"]])

    with open(shafile_path, "w", encoding="utf-8") as f:
        f.write(h.hexdigest() + "  " + os.path.basename(out_path) + "\n")

    print(f"[tool200] wrote {out_path}")
    print(f"[tool200] sha256: {h.hexdigest()}")


if __name__ == "__main__":
    main()
