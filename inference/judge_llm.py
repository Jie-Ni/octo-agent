"""LLM-as-judge HR + SR for Octo-Agent outputs.

LLM-based evaluation replacing the local fuzzy80 and token-overlap pilot proxies.

HR (Hallucination Rate, per-claim):
    For each emitted claim, the judge LLM decides whether the claim is grounded
    in the retrieved context. NOT grounded => hallucinated.
    HR_per_sample = #hallucinated / #emitted_claims (denominator 0 => excluded from mean).

SR (Success Rate, per-sample):
    The judge LLM decides whether the final answer correctly answers the question
    given the gold answer. Strict semantic match (paraphrase allowed, but key
    facts must agree).

The caller must select either complete-context judging or a declared fixed
character window. The selected mode and effective input lengths are written to
each output row.

The judge runs against an OpenAI-compatible endpoint supplied by the caller.

Output CSV columns:
    run_id, config, backend, sample_id, benchmark,
    n_claims, n_hallucinated, hr,
    sr_judge (0/1), context_mode, max_context_chars, max_answer_chars,
    context_chars, answer_chars, final_truncated, gold_truncated
"""

from __future__ import annotations

import argparse
import csv
import glob
import json
import os
import re
import time
from concurrent.futures import ThreadPoolExecutor, as_completed

import requests

JUDGE_CLAIM_SYSTEM = """You are a strict factual-grounding judge.

You will be shown a CONTEXT (one or more retrieved passages) and a CLAIM. Decide
whether the CLAIM is supported by the CONTEXT. The CLAIM is "supported" only if
its factual content can be inferred directly from the CONTEXT without external
knowledge. Paraphrase is allowed; numerical or named-entity hallucination is not.

Return strict JSON, no prose:
  {"grounded": true|false}
"""

JUDGE_ANSWER_SYSTEM = """You are a strict answer-correctness judge.

You will be shown a QUESTION, a GOLD answer, and a SYSTEM answer. Decide whether
the SYSTEM answer correctly answers the QUESTION at the level of detail required
by the GOLD answer. Paraphrase or extra explanation around the correct answer is
fine. Wrong key facts, missing required entities, or "I don't know"-style
non-answers are incorrect.

Return strict JSON, no prose:
  {"correct": true|false}
"""


def call_judge(
    endpoint: str, model: str, system: str, user: str, timeout: int = 60, max_tokens: int = 64
) -> dict:
    url = endpoint.rstrip("/") + "/v1/chat/completions"
    payload = {
        "model": model,
        "messages": [
            {"role": "system", "content": system},
            {"role": "user", "content": user},
        ],
        "max_tokens": max_tokens,
        "temperature": 0.0,
        "seed": 42,
    }
    r = requests.post(url, json=payload, timeout=timeout)
    r.raise_for_status()
    txt = r.json()["choices"][0]["message"]["content"]
    m = re.search(r"\{[^{}]*\}", txt, re.DOTALL)
    if not m:
        return {}
    try:
        return json.loads(m.group(0))
    except json.JSONDecodeError:
        return {}


def get_context(sample: dict) -> str:
    if "context_paragraphs" in sample:
        parts = []
        for entry in sample["context_paragraphs"]:
            if isinstance(entry, list) and len(entry) >= 2:
                parts.append(str(entry[0]))
                if isinstance(entry[1], list):
                    parts.extend(str(s) for s in entry[1])
                else:
                    parts.append(str(entry[1]))
        return " ".join(parts)
    context = str(sample.get("context", "") or "")
    if context:
        return context
    if sample.get("available_tools"):
        return json.dumps(sample["available_tools"], ensure_ascii=False)
    return ""


def get_gold(sample: dict) -> str:
    if sample.get("answer"):
        return str(sample["answer"])
    gt = sample.get("ground_truth", {})
    if isinstance(gt, dict):
        return str(gt.get("answer", "") or gt.get("text", "") or "")
    return str(gt)


def get_question(sample: dict) -> str:
    return str(sample.get("question") or sample.get("query") or sample.get("task") or "")


def select_judge_text(text: str, context_mode: str, max_chars: int) -> str:
    if context_mode == "complete":
        return text
    return text[:max_chars]


def find_missing_sample_ids(records: list[dict], dataset: dict[str, dict]) -> list[str]:
    return sorted({record["sample_id"] for record in records if record["sample_id"] not in dataset})


def judge_record(
    rec: dict,
    sample: dict,
    endpoint: str,
    model: str,
    context_mode: str,
    max_context_chars: int,
    max_answer_chars: int,
) -> dict:
    ctx = get_context(sample)
    gold = get_gold(sample)
    q = get_question(sample)
    final = rec.get("final", "")
    claims = rec.get("claims", []) or []
    judge_context = select_judge_text(ctx, context_mode, max_context_chars)
    judge_answer = select_judge_text(final, context_mode, max_answer_chars)

    # HR per claim
    n_claims = len(claims)
    n_halu = 0
    for c in claims:
        payload = c.get("payload", "") or c.get("evidence_span", "")
        if not payload:
            n_halu += 1
            continue
        user = f"CONTEXT:\n{judge_context}\n\nCLAIM: {payload}"
        verdict = call_judge(endpoint, model, JUDGE_CLAIM_SYSTEM, user)
        if not verdict.get("grounded", False):
            n_halu += 1

    # SR per sample
    sr = 0
    if final and gold:
        user = f"QUESTION: {q}\n\nGOLD: {gold}\n\nSYSTEM: {judge_answer}"
        verdict = call_judge(endpoint, model, JUDGE_ANSWER_SYSTEM, user)
        sr = 1 if verdict.get("correct", False) else 0

    return {
        "run_id": rec["run_id"],
        "config": rec["config"],
        "backend": rec["backend"],
        "sample_id": rec["sample_id"],
        "benchmark": rec.get("sample_id", "").split("-")[0],
        "n_claims": n_claims,
        "n_hallucinated": n_halu,
        "hr": (n_halu / n_claims) if n_claims else None,
        "sr_judge": sr,
        "context_mode": context_mode,
        "max_context_chars": max_context_chars if context_mode == "fixed" else None,
        "max_answer_chars": max_answer_chars if context_mode == "fixed" else None,
        "context_chars": len(judge_context),
        "answer_chars": len(judge_answer),
        "final_truncated": final[:200],
        "gold_truncated": gold[:200],
    }


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--results-glob", required=True, help="Glob for raw shard JSONL files.")
    ap.add_argument(
        "--dataset",
        required=True,
        help="Path to the benchmark JSONL with question/context/gold fields.",
    )
    ap.add_argument(
        "--endpoint", required=True, help="vLLM OpenAI endpoint, e.g. http://127.0.0.1:8001"
    )
    ap.add_argument(
        "--model",
        required=True,
        help="Served model name for the JUDGE (usually Qwen2.5-72B-Instruct).",
    )
    ap.add_argument("--out", required=True, help="Output CSV path.")
    ap.add_argument(
        "--context-mode",
        required=True,
        choices=("complete", "fixed"),
        help="Use all available judge inputs or explicit fixed character windows.",
    )
    ap.add_argument(
        "--max-context-chars",
        type=int,
        default=4000,
        help="Evidence-character limit used only when --context-mode=fixed.",
    )
    ap.add_argument(
        "--max-answer-chars",
        type=int,
        default=2000,
        help="System-answer character limit used only when --context-mode=fixed.",
    )
    ap.add_argument(
        "--max-workers", type=int, default=8, help="Parallel HTTP calls to the judge endpoint."
    )
    ap.add_argument(
        "--limit", type=int, default=0, help="Optional cap on number of records (for smoke test)."
    )
    args = ap.parse_args()
    if args.max_context_chars <= 0 or args.max_answer_chars <= 0:
        ap.error("fixed-window character limits must be positive")

    # Load dataset
    ds = {}
    for line in open(args.dataset, encoding="utf-8"):
        r = json.loads(line)
        ds[r["sample_id"]] = r

    # Load all results
    records = []
    for fp in glob.glob(args.results_glob):
        for line in open(fp, encoding="utf-8"):
            records.append(json.loads(line))
    if args.limit > 0:
        records = records[: args.limit]
    missing_sample_ids = find_missing_sample_ids(records, ds)
    if missing_sample_ids:
        preview = ", ".join(missing_sample_ids[:10])
        raise ValueError(
            f"{len(missing_sample_ids)} result sample IDs are absent from the dataset: {preview}"
        )
    print(f"[judge_llm] loaded {len(records)} records, {len(ds)} dataset samples", flush=True)

    # Process
    out_rows = []
    failed_runs = []
    t0 = time.time()
    with ThreadPoolExecutor(max_workers=args.max_workers) as ex:
        futures = {}
        for rec in records:
            sample = ds.get(rec["sample_id"], {})
            future = ex.submit(
                judge_record,
                rec,
                sample,
                args.endpoint,
                args.model,
                args.context_mode,
                args.max_context_chars,
                args.max_answer_chars,
            )
            futures[future] = rec["run_id"]
        for i, fut in enumerate(as_completed(futures), 1):
            try:
                row = fut.result()
                out_rows.append(row)
            except Exception as e:
                print(f"[judge_llm] error on {futures[fut]}: {e}", flush=True)
                failed_runs.append(futures[fut])
            if i % 200 == 0:
                elapsed = time.time() - t0
                rate = i / elapsed
                eta = (len(records) - i) / rate
                print(
                    f"[judge_llm] {i}/{len(records)} judged ({rate:.1f}/s, eta {eta/60:.1f}min)",
                    flush=True,
                )

    if failed_runs:
        preview = ", ".join(failed_runs[:10])
        raise RuntimeError(
            f"Judging failed for {len(failed_runs)} records; no CSV was written. Runs: {preview}"
        )

    # Write CSV
    output_directory = os.path.dirname(args.out)
    if output_directory:
        os.makedirs(output_directory, exist_ok=True)
    if not out_rows:
        raise RuntimeError("No records were judged; no output CSV was written.")
    with open(args.out, "w", newline="", encoding="utf-8") as f:
        w = csv.DictWriter(f, fieldnames=list(out_rows[0].keys()))
        w.writeheader()
        for r in out_rows:
            w.writerow(r)
    print(f"[judge_llm] wrote {len(out_rows)} rows to {args.out}", flush=True)

    # Aggregate summary
    from collections import defaultdict

    agg = defaultdict(lambda: {"n": 0, "n_claims": 0, "n_halu": 0, "sr": 0})
    for r in out_rows:
        key = (r["config"], r["backend"])
        agg[key]["n"] += 1
        agg[key]["n_claims"] += r["n_claims"]
        agg[key]["n_halu"] += r["n_hallucinated"]
        agg[key]["sr"] += r["sr_judge"]
    print()
    print(f'{"config":<16} {"backend":<6} {"n":<5} {"HR":<8} {"SR":<8}')
    print("-" * 50)
    for (cfg, be), a in sorted(agg.items()):
        hr = a["n_halu"] / a["n_claims"] if a["n_claims"] else 0
        sr = a["sr"] / a["n"] if a["n"] else 0
        print(f"{cfg:<16} {be:<6} {a['n']:<5} {hr:<8.3f} {sr:<8.3f}")


if __name__ == "__main__":
    main()
