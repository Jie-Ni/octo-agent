# Sampling Protocol — Octo-Agent v2 Real Experiment

**Author:** P2 Experimental Design lead
**Date:** 2026-05-15
**Status:** Locked. Any deviation requires PI sign-off.

This document defines exactly how the 721-sample benchmark panel is constructed,
so that any reviewer can re-derive sample IDs bit-for-bit from the public source
releases.

---

## 1. Master RNG seed

`MASTER_SEED = 20260514` (year-month-day of the freeze).

This single integer is the only seed used to draw subsamples from HotpotQA and
ToolBench. It propagates into:

* `numpy.random.default_rng(MASTER_SEED)` — primary draw
* `random.seed(MASTER_SEED)` — fallback for stable-dict iteration order
* SHA256(sample_id_canonical) used only for tie-breaking dedupe

The five evaluation seeds `{11, 23, 42, 7919, 104729}` are separate and only
control LLM decoding / per-call RNG; they never touch sample selection.

---

## 2. OctoBench-structured (n = 21)

* Source: `4_SUPPORTING/benchmark_data/octobench_v1.jsonl` (committed in repo).
* Filter: `domain in {"multihop", "tool_analysis"}`. Yields 11 + 10 = 21.
* Sample ID format: `octo-{task_id}` (keep original `task_id` from JSONL).
* No subsampling. All 21 are included.

Built by `data_prep/build_octobench21.py`.

---

## 3. HotpotQA-multihop (n = 500)

* Source release: HotpotQA distractor-setting dev split, JSON file
  `hotpot_dev_distractor_v1.json` from `https://hotpotqa.github.io/`.
* SHA256 of the dev distractor file is recorded in
  `8_REAL_EXPERIMENT/manifest/source_sha256.txt` after `download_datasets.sh`
  completes; the value MUST match the upstream-published one.
  Expected size: ~46 MB, 7,405 items.
* Eligibility filter (all must hold to be a candidate):
  1. `level == "hard"` OR `level == "medium"` (we drop "easy" — too saturated)
  2. `type in {"comparison", "bridge"}` — both are explicitly multi-hop
  3. `len(supporting_facts) >= 2` — guarantees at least two-paragraph chain
  4. `len(context) >= 4` — at least 4 candidate paragraphs (signal vs noise)
  5. question is unique by `sha256(strip(question.lower()))`
     (drops the ~30 known duplicates in the dev split)

* Draw protocol:
  1. Load every dev item, apply filter, sort by `_id` (lexicographic) for a
     stable deterministic universe.
  2. `rng = numpy.random.default_rng(20260514)`
  3. `idx = rng.choice(len(universe), size=500, replace=False)`
  4. `selected = [universe[i] for i in sorted(idx)]`
  5. Verify post-hoc: every selected item passes the filter again; emit hash
     of the ordered ID list (see `manifest/hotpotqa_500_ids.sha256`).

* Sample ID format: `hotpot-{ordinal:04d}` where ordinal is the position in
  the sorted-selected list (0000 .. 0499). The mapping
  `ordinal -> hotpot_id` is dumped to `manifest/hotpotqa_500_idmap.csv`.

* Output record schema (jsonl):
  ```
  {"sample_id": "hotpot-0000",
   "source_id": "<original HotpotQA _id>",
   "benchmark": "hotpotqa",
   "subtype": "multihop",
   "question": "...",
   "context_paragraphs": [[title, [sent1, sent2, ...]], ...],
   "supporting_facts": [[title, sent_idx], ...],
   "answer": "...",
   "level": "hard|medium",
   "qtype": "comparison|bridge"}
  ```

Built by `data_prep/build_hotpotqa500.py`.

---

## 4. ToolBench-tool (n = 200)

* Source release: ToolBench (OpenBMB), commit pinned via git tag, public on
  GitHub `https://github.com/OpenBMB/ToolBench`. We use the **G1** instruction
  set (single-tool tasks), files `data/instruction/G1_query.json` and
  `data/answer/G1_answer.json`. SHA256 recorded in `manifest/source_sha256.txt`.
* Pinned git ref: `v0.2.4` (tag exists as of project freeze; if upstream is
  reorganised, fall back to commit `e6b9b81` which is the last commit before
  the 2025-Q4 schema migration).
* Eligibility filter (all must hold):
  1. There is exactly one entry in `G1_answer.json` keyed on the same `query_id`.
  2. The answer contains a non-empty `final_answer` and a non-empty
     `relevant_apis` list (so we have a gold tool name).
  3. `len(relevant_apis) == 1` — we restrict to single-tool tasks to keep
     the evaluation deterministic (gold-tool match is unambiguous).
  4. The query text is unique by `sha256(strip(query.lower()))`.

* Draw protocol:
  1. Build the universe as the sorted intersection (by `query_id`) of queries
     and answers that pass the filter.
  2. `rng = numpy.random.default_rng(20260514)` — **same master seed as
     HotpotQA**; the two draws are statistically independent because they draw
     from disjoint populations, and using the same seed makes the manifest a
     pure function of the master seed plus the two source-release hashes.
  3. `idx = rng.choice(len(universe), size=200, replace=False)`
  4. `selected = [universe[i] for i in sorted(idx)]`

* Sample ID format: `tool-{ordinal:04d}` (0000 .. 0199). Mapping
  `ordinal -> query_id` written to `manifest/toolbench_200_idmap.csv`.

* Output record schema (jsonl):
  ```
  {"sample_id": "tool-0000",
   "source_id": "<original query_id>",
   "benchmark": "toolbench",
   "subtype": "tool_use",
   "query": "...",
   "available_tools": [{"name":..., "description":..., "parameters":{...}}, ...],
   "gold_tool": "<api name>",
   "gold_arguments": {...},
   "final_answer": "..."}
  ```

Built by `data_prep/build_toolbench200.py`.

---

## 5. Combined panel (n = 721)

Concatenation in fixed order:

1. OctoBench-structured (21 samples, IDs `octo-...`)
2. HotpotQA (500 samples, IDs `hotpot-0000` .. `hotpot-0499`)
3. ToolBench (200 samples, IDs `tool-0000` .. `tool-0199`)

Total: 721 rows. Written by `data_prep/combine_to_721.py` to
`benchmarks/all_721.jsonl`. SHA256 of the resulting file is logged so that
any divergence between runs can be detected immediately.

---

## 6. Reproducibility checklist

Before kicking off the full grid, the secretary verifies that on a fresh
checkout of this directory, running `data_prep/build_hotpotqa500.py` and
`data_prep/build_toolbench200.py` from a clean state produces files whose
SHA256 matches the ones recorded at:

* `manifest/hotpotqa_500_sha256.txt`
* `manifest/toolbench_200_sha256.txt`
* `manifest/all_721_sha256.txt`

If any of these mismatch, ABORT and inspect upstream releases before
proceeding — this is the v2 §P2 gate.

---

## 7. Why these filters

* **HotpotQA `level != "easy"`**: easy questions are single-hop in practice;
  Octo-Agent's multihop machinery doesn't fire and the comparison is
  uninformative. Forecast assumes >= medium difficulty.
* **HotpotQA `len(context) >= 4`**: with fewer distractors, the retrieval-style
  arm sub-task degenerates; we need genuine distractor pressure.
* **ToolBench `len(relevant_apis) == 1`**: multi-API tasks have ambiguous gold
  in the public release (some tasks have alt-paths). Single-API tasks have
  unambiguous gold_tool_name for the SR metric.
* **Dedup by question hash**: HotpotQA dev has confirmed near-duplicates;
  ToolBench G1 has paraphrase clusters. Without dedup, paired t-tests violate
  independence-within-cluster and inflate Type I error.
