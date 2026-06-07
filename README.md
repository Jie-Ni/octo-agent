# Octo-Agent

**A multi-agent framework for hallucination-resistant structured reasoning in expert systems.**

Octo-Agent makes grounding a *deterministic architectural precondition* rather than a post-hoc check. Three peripheral arms operate under a **Local Verifiability Contract**: every emitted claim must carry an evidence span that is a verbatim substring of that arm's bounded retrieved context (**Gate 1**, a byte-level check requiring no LLM call). A non-rewriting **Central Arbiter** commits or contests entries on a typed, append-only blackboard. A monotonicity theorem proves the Arbiter cannot introduce a claim that no arm could ground — a **judge-independent provenance guarantee**: every claim in the final answer is, by construction, traceable to a verbatim evidence span.

This repository contains the reference implementation, the curated **OctoBench-structured** benchmark, the full evaluation pipeline, and the figure-generation scripts for the paper.

## Key results

- Octo-Full hallucination rate (HR) converges to a **1.5 pp band** across four open-weight backends — Qwen2.5-72B 0.252, Llama-3.3-70B-BF16 0.258, Mistral-Large-2411-AWQ 0.264, Qwen2.5-14B 0.267 — versus a **42.6 pp** spread for un-gated single-agent RAG.
- The convergence is **judge-robust**: an independent, different-family judge reproduces the per-sample HR agreement at Pearson *r* = 0.90 / Cohen *κ* = 0.75.
- A 200-sample **ToolBench-tool** slice reproduces the pattern on tool-identifier fabrication (Octo-Full HR 0.200 vs 0.275 single-agent RAG; multi-agent debate worst at 0.431).
- Honest trade-off: task-success rate drops 20–32 pp through disciplined abstention; latency is ~57× single-agent RAG. Built for audit-trail-critical deployments, not interactive chat.

## Repository layout

```
inference/
  gate1.py                Gate 1 — deterministic verbatim-span / fuzzy80 check (the only component the proof depends on)
  arbiter.py              non-rewriting Central Arbiter over the typed append-only blackboard
  octo_agent_runner.py    per-sample orchestration of arms + gates + arbiter (all 7 configurations)
  baselines.py            B1 single-RAG, B2 Chain-of-Verification, B3 hierarchical, B4 multi-agent debate
  vllm_server.py          vLLM serving wrapper
  judge_llm.py            LLM-as-judge: per-claim grounding (HR) + per-sample success (SR)
  build_real_metrics.py   aggregate raw shards + judge output -> metrics tables
  tau_sensitivity.py      Gate-1 fuzzy-threshold (tau) calibration sweep
  sample_interjudge.py    matched subset sampler for the cross-family judge control
slurm/
  dispatcher.py           sqlite work-queue + worker (load matrix -> dispatch runs to a vLLM endpoint)
data_prep/
  build_octobench21.py    build the curated OctoBench-structured set (21 samples)
  build_hotpotqa500.py    sample HotpotQA-multihop (distractor dev, numpy default_rng seed 20260514)
  build_toolbench200.py   build the ToolBench-tool slice (200 samples)
  combine_to_721.py       combine into the evaluation panel
  download_datasets.sh    fetch upstream HotpotQA / ToolBench releases
benchmarks/
  all_721.jsonl           full evaluation panel (OctoBench 21 + HotpotQA 500 + ToolBench 200)
  octobench_21.jsonl  hotpotqa_500.jsonl  toolbench_200.jsonl
manifest/
  build_matrix.py  sampling_protocol.md  experimental_matrix*.jsonl   (run specifications)
results/
  real_metrics_v3.json    aggregated HR/SR/latency per (config, backend, benchmark)
  judge_metrics_*.csv      per-run LLM-judge output; judge_metrics_toolbench*  for the tool slice
figures/
  make_*.R  nature_style.R   ggplot2 scripts + input CSVs for every paper figure
```

## Configurations

`B1` single-agent RAG · `B2` Chain-of-Verification · `B3` hierarchical (Retriever→Analyst→Manager) · `B4` multi-agent debate · `Octo-CA-only` (arbiter, no gates) · `Octo-LV-only` (gates, no arbiter) · **`Octo-Full`** (Gate 1 + soft entailment pre-filter + Arbiter).

## Quickstart

1. **Environment.** Python 3.11; `pip install -r requirements.txt`. Figures need R ≥ 4.5 with `ggplot2, patchwork, ggsci, dplyr, tidyr, scales, jsonlite, ggrepel`.
2. **Data.** Use the included `benchmarks/all_721.jsonl`, or regenerate: `bash data_prep/download_datasets.sh` then `python data_prep/combine_to_721.py`.
3. **Serve a backend.** `python inference/vllm_server.py --model <hf-id> --served-model-name <name> --port 8001 --tensor-parallel-size 4 --dtype bfloat16`.
4. **Generate.**
   ```
   python slurm/dispatcher.py --queue q.sqlite load --matrix manifest/experimental_matrix.jsonl
   python slurm/dispatcher.py --queue q.sqlite worker \
       --backend <be> --endpoint http://127.0.0.1:8001 --model-name <name> \
       --samples-file benchmarks/all_721.jsonl --out-dir raw \
       --runner-path inference/octo_agent_runner.py
   ```
5. **Judge.** `python inference/judge_llm.py --results-glob 'raw/shard_*.jsonl' --dataset benchmarks/all_721.jsonl --endpoint http://127.0.0.1:8001 --model <judge> --out results/judge.csv`.
6. **Aggregate + figures.** `python inference/build_real_metrics.py ...`; then `cd figures && Rscript make_fig3_baseline_v2.R` (and the other `make_*.R`).

> **Note.** Tool registries are passed to the agents as *context* (the ToolBench slice tests tool-identifier grounding); no live tool execution is performed. Per-seed raw generation shards are large and are archived separately (Zenodo); this repository ships the code, benchmarks, aggregated metrics, judge output, and figure scripts.

## Citation

> Citation details will be added on publication.

## License

Released under the MIT License — see [LICENSE](LICENSE).
