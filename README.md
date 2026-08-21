# Octo-Agent

**Reference-preserving claim integration for evidence-bounded multi-agent systems.**

Octo-Agent is a training-free architecture in which agents emit typed records that pair a
claim with a declared source reference. A deterministic pre-entry gate checks reference
membership, an append-only blackboard records admitted candidates, and a non-rewriting
arbiter changes status without changing the admitted payload-reference pair.

This repository accompanies the manuscript *Octo-Agent: Reference-Preserving Claim
Integration in Evidence-Bounded Multi-Agent Systems*. It provides retained experiment code,
benchmark files, focused protocol tests, and the aggregate data released with the TKDE
submission. Its reproducibility boundary is stated explicitly below.

## Repository map

```text
inference/                  retained generation and judging scripts
tests/                      focused judge-protocol tests
benchmarks/
  all_721.jsonl             legacy filename; actual 521-item primary panel
  octobench_21.jsonl        21 curated OctoBench-structured items
  hotpotqa_500.jsonl        500 HotpotQA-multihop items
  toolbench_200.jsonl       separate static 200-item ToolBench evaluated slice
data/
  TKDE_Supplementary_Data_Aggregates.zip
                             README plus seven current aggregate products
manifest/                   benchmark record and retained run specifications
results/, figures/          retained fixed-window diagnostic artifacts
```

The legacy filename `benchmarks/all_721.jsonl` is retained to avoid breaking existing
scripts. The file contains exactly 521 records: 21 OctoBench-structured items followed by
500 HotpotQA items. It contains no ToolBench records. ToolBench is a separate static
200-item, multi-API evaluated slice; the manuscript comparison uses the common 178-item
panel reported in the aggregate archive. See
[`manifest/sampling_protocol.md`](manifest/sampling_protocol.md) for hashes, counts, and
protocol boundaries.

## Code and protocol checks

The retained `inference/` scripts expose the experiment code path. The small public test set
checks the complete-versus-fixed judge boundary, ToolBench registry serialization, and
fail-closed dataset identity handling.

```bash
python -m pip install pytest requests
python -m pytest -q
```

Machine-specific cluster launch files are intentionally not part of this release. Install
`requirements.txt` only when running the broader inference scripts.

## Judge context modes

`inference/judge_llm.py` requires the context mode to be stated explicitly:

```bash
# Primary protocol: complete available evidence and complete system answer.
python inference/judge_llm.py \
  --results-glob "raw/shard_*.jsonl" \
  --dataset benchmarks/all_721.jsonl \
  --endpoint http://127.0.0.1:8001 \
  --model <judge-model> \
  --context-mode complete \
  --out results/judge_complete.csv

# Diagnostic protocol: declared fixed evidence and answer windows.
python inference/judge_llm.py \
  --results-glob "raw/shard_*.jsonl" \
  --dataset benchmarks/all_721.jsonl \
  --endpoint http://127.0.0.1:8001 \
  --model <judge-model> \
  --context-mode fixed \
  --max-context-chars 4000 \
  --max-answer-chars 2000 \
  --out results/judge_fixed.csv
```

Complete-context and fixed-window hallucination rates are protocol-specific and must not be
pooled. Existing files under `results/` and `figures/` are retained fixed-window diagnostic
artifacts, not raw sources for the manuscript's complete-context primary estimates.

## Aggregate data and reproducibility boundary

[`data/TKDE_Supplementary_Data_Aggregates.zip`](data/TKDE_Supplementary_Data_Aggregates.zip)
contains a README and seven checked aggregate products covering:

- the two-backend, 521-item complete-context configuration summaries;
- paired comparisons, human validation, and evidence-window sensitivity;
- the ToolBench common-178 comparison; and
- retained fixed-window cross-backend, cross-judge, and threshold diagnostics.

The archive supports direct cross-checking of reported aggregate values. It does not contain
the complete item-by-seed generation grid, complete-context judge traces, raw human labels or
adjudication rows, or all bootstrap inputs. The repository therefore does not claim that the
complete-context and human-validation aggregates can be independently recomputed from raw
records. No separate Zenodo archive is claimed for this release.

## Citation

Citation details will be added after publication.

## License

Released under the MIT License; see [LICENSE](LICENSE).
