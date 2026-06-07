"""Concatenate octobench_21 + hotpotqa_500 + toolbench_200 into all_721.jsonl.

Order is fixed: OctoBench, then HotpotQA (ordinal asc), then ToolBench
(ordinal asc). Records preserve their per-source schema fields under a
unified envelope.
"""
from __future__ import annotations

import argparse
import hashlib
import json
from pathlib import Path

DEFAULT_DIR = "/home/jn20658/octo_agent_lnz/benchmarks"


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--dir", default=DEFAULT_DIR)
    ap.add_argument(
        "--manifest-dir",
        default="/home/jn20658/octo_agent_lnz/manifest",
    )
    args = ap.parse_args()

    root = Path(args.dir)
    inputs = [
        ("octobench_21.jsonl",   21),
        ("hotpotqa_500.jsonl",  500),
        ("toolbench_200.jsonl", 200),
    ]
    out_path = root / "all_721.jsonl"
    h = hashlib.sha256()
    total = 0
    per_source = {}

    with open(out_path, "w", encoding="utf-8") as out:
        for name, expected in inputs:
            src = root / name
            if not src.exists():
                raise FileNotFoundError(src)
            count = 0
            with open(src, "r", encoding="utf-8") as f:
                for line in f:
                    if not line.strip():
                        continue
                    out.write(line)
                    h.update(line.encode("utf-8"))
                    count += 1
                    total += 1
            if count != expected:
                raise RuntimeError(
                    f"{name}: expected {expected}, got {count}"
                )
            per_source[name] = count

    if total != 721:
        raise RuntimeError(f"total expected 721, got {total}")

    Path(args.manifest_dir).mkdir(parents=True, exist_ok=True)
    sha_path = Path(args.manifest_dir) / "all_721_sha256.txt"
    with open(sha_path, "w", encoding="utf-8") as f:
        f.write(h.hexdigest() + "  all_721.jsonl\n")

    print(f"[combine] per-source counts: {per_source}")
    print(f"[combine] wrote {out_path} (sha256 {h.hexdigest()})")


if __name__ == "__main__":
    main()
