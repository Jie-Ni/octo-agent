"""Filter the 21-sample structured subset from octobench_v1.jsonl.

Keeps domain in {multihop, tool_analysis} (drops longdoc_qa) per the v2 scope.
Outputs benchmarks/octobench_21.jsonl in the unified all_721 schema.
"""
from __future__ import annotations

import argparse
import hashlib
import json
import os
from pathlib import Path

DEFAULT_SRC = (
    "/home/jn20658/octo_agent_lnz/benchmarks/raw/"
    "octobench_v1.jsonl"
)
DEFAULT_OUT_DIR = "/home/jn20658/octo_agent_lnz/benchmarks"


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--src", default=DEFAULT_SRC)
    ap.add_argument("--out-dir", default=DEFAULT_OUT_DIR)
    args = ap.parse_args()

    out_dir = Path(args.out_dir)
    out_dir.mkdir(parents=True, exist_ok=True)
    out_path = out_dir / "octobench_21.jsonl"

    n_in = 0
    kept = 0
    h = hashlib.sha256()
    with open(args.src, "r", encoding="utf-8") as f, \
         open(out_path, "w", encoding="utf-8") as g:
        for line in f:
            n_in += 1
            rec = json.loads(line)
            dom = rec.get("domain")
            if dom not in ("multihop", "tool_analysis"):
                continue
            row = {
                "sample_id": f"octo-{rec['task_id']}",
                "source_id": rec["task_id"],
                "benchmark": "octobench",
                "subtype": dom,
                "question": rec["task"],
                "context": rec.get("context", ""),
                "ground_truth": rec.get("ground_truth", {}),
            }
            out_line = json.dumps(row, ensure_ascii=False) + "\n"
            g.write(out_line)
            h.update(out_line.encode("utf-8"))
            kept += 1

    print(f"[octo21] read {n_in} rows, kept {kept} structured rows.")
    if kept != 21:
        raise RuntimeError(f"expected 21 structured rows, got {kept}")
    print(f"[octo21] wrote {out_path}  sha256={h.hexdigest()}")


if __name__ == "__main__":
    main()
