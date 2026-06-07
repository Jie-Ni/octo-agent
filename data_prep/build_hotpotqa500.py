"""Build hotpotqa_500.jsonl from the HotpotQA distractor-dev release.

Deterministic given MASTER_SEED=20260514 and the upstream release.
See manifest/sampling_protocol.md for the full filter spec.

Inputs (auto-detected, first found wins):
  * /home/jn20658/octo_agent_lnz/benchmarks/raw/hotpot_dev_distractor.parquet
  * /home/jn20658/octo_agent_lnz/benchmarks/raw/hotpot_dev_distractor_v1.json

Outputs:
  * benchmarks/hotpotqa_500.jsonl
  * manifest/hotpotqa_500_idmap.csv  (ordinal -> source_id)
  * manifest/hotpotqa_500_sha256.txt
"""
from __future__ import annotations

import argparse
import csv
import hashlib
import json
import os
from pathlib import Path
from typing import Dict, List

MASTER_SEED = 20260514
TARGET_N = 500

DEFAULT_RAW_DIR = "/home/jn20658/octo_agent_lnz/benchmarks/raw"
DEFAULT_OUT_DIR = "/home/jn20658/octo_agent_lnz/benchmarks"
DEFAULT_MANIFEST_DIR = (
    "/home/jn20658/octo_agent_lnz/manifest"
)


def _load_parquet(path: str) -> List[Dict]:
    import pyarrow.parquet as pq  # local import; pyarrow lives in latqd_md
    tbl = pq.read_table(path)
    return tbl.to_pylist()


def _load_json(path: str) -> List[Dict]:
    with open(path, "r", encoding="utf-8") as f:
        return json.load(f)


def load_raw(raw_dir: str) -> List[Dict]:
    parquet = os.path.join(raw_dir, "hotpot_dev_distractor.parquet")
    js = os.path.join(raw_dir, "hotpot_dev_distractor_v1.json")
    if os.path.exists(parquet):
        recs = _load_parquet(parquet)
    elif os.path.exists(js):
        recs = _load_json(js)
    else:
        raise FileNotFoundError(
            f"No HotpotQA dev distractor file found in {raw_dir}. "
            f"Run data_prep/download_datasets.sh first."
        )
    return _normalise(recs)


def _normalise(recs: List[Dict]) -> List[Dict]:
    """Flatten HF-parquet rows into the upstream-JSON convention.

    HuggingFace parquet uses column-major fields:
      'id', 'question', 'answer', 'type', 'level',
      'supporting_facts': {'title': [...], 'sent_id': [...]},
      'context': {'title': [...], 'sentences': [[...], ...]}.

    The original JSON convention:
      '_id', 'question', 'answer', 'type', 'level',
      'supporting_facts': [[title, sent_id], ...],
      'context': [[title, [sent1, sent2, ...]], ...]
    We coerce to the JSON convention.
    """
    out = []
    for r in recs:
        if "_id" in r:
            out.append(r)
            continue
        sf = r.get("supporting_facts", {})
        sf_titles = sf.get("title", []) if isinstance(sf, dict) else []
        sf_sent_ids = sf.get("sent_id", []) if isinstance(sf, dict) else []
        sf_pairs = list(zip(sf_titles, sf_sent_ids))

        ctx = r.get("context", {})
        ctx_titles = ctx.get("title", []) if isinstance(ctx, dict) else []
        ctx_sents = ctx.get("sentences", []) if isinstance(ctx, dict) else []
        ctx_pairs = list(zip(ctx_titles, ctx_sents))

        out.append({
            "_id": r.get("id"),
            "question": r.get("question"),
            "answer": r.get("answer"),
            "type": r.get("type"),
            "level": r.get("level"),
            "supporting_facts": [list(p) for p in sf_pairs],
            "context": [[t, list(s)] for t, s in ctx_pairs],
        })
    return out


def passes_filter(rec: Dict, seen_q_hashes: set) -> bool:
    if rec.get("level") not in ("hard", "medium"):
        return False
    if rec.get("type") not in ("comparison", "bridge"):
        return False
    sf = rec.get("supporting_facts") or []
    if len(sf) < 2:
        return False
    ctx = rec.get("context") or []
    if len(ctx) < 4:
        return False
    q = (rec.get("question") or "").strip().lower()
    if not q:
        return False
    h = hashlib.sha256(q.encode("utf-8")).hexdigest()
    if h in seen_q_hashes:
        return False
    seen_q_hashes.add(h)
    return True


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--raw-dir", default=DEFAULT_RAW_DIR)
    ap.add_argument("--out-dir", default=DEFAULT_OUT_DIR)
    ap.add_argument("--manifest-dir", default=DEFAULT_MANIFEST_DIR)
    args = ap.parse_args()

    raw = load_raw(args.raw_dir)
    print(f"[hotpot500] loaded {len(raw)} dev items")

    seen: set = set()
    universe: List[Dict] = [r for r in raw if passes_filter(r, seen)]
    universe.sort(key=lambda r: r["_id"])
    print(f"[hotpot500] universe after filter: {len(universe)}")
    if len(universe) < TARGET_N:
        raise RuntimeError(
            f"Universe too small ({len(universe)} < {TARGET_N}). "
            f"Loosen the filter or pivot to a different sample size."
        )

    import numpy as np  # noqa: E402
    rng = np.random.default_rng(MASTER_SEED)
    idx = rng.choice(len(universe), size=TARGET_N, replace=False)
    idx = sorted(int(i) for i in idx)
    selected = [universe[i] for i in idx]

    out_dir = Path(args.out_dir)
    out_dir.mkdir(parents=True, exist_ok=True)
    out_path = out_dir / "hotpotqa_500.jsonl"

    manifest_dir = Path(args.manifest_dir)
    manifest_dir.mkdir(parents=True, exist_ok=True)
    idmap_path = manifest_dir / "hotpotqa_500_idmap.csv"
    shafile_path = manifest_dir / "hotpotqa_500_sha256.txt"

    h = hashlib.sha256()
    with open(out_path, "w", encoding="utf-8") as f, \
         open(idmap_path, "w", encoding="utf-8", newline="") as mp:
        w = csv.writer(mp)
        w.writerow(["ordinal", "sample_id", "source_id"])
        for ordinal, rec in enumerate(selected):
            sample_id = f"hotpot-{ordinal:04d}"
            row = {
                "sample_id": sample_id,
                "source_id": rec["_id"],
                "benchmark": "hotpotqa",
                "subtype": "multihop",
                "question": rec["question"],
                "context_paragraphs": rec["context"],
                "supporting_facts": rec["supporting_facts"],
                "answer": rec["answer"],
                "level": rec["level"],
                "qtype": rec["type"],
            }
            line = json.dumps(row, ensure_ascii=False) + "\n"
            f.write(line)
            h.update(line.encode("utf-8"))
            w.writerow([ordinal, sample_id, rec["_id"]])

    with open(shafile_path, "w", encoding="utf-8") as f:
        f.write(h.hexdigest() + "  " + os.path.basename(out_path) + "\n")

    print(f"[hotpot500] wrote {out_path}")
    print(f"[hotpot500] idmap: {idmap_path}")
    print(f"[hotpot500] sha256: {h.hexdigest()}")


if __name__ == "__main__":
    main()
