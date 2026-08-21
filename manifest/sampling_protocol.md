# Benchmark Inventory and Protocol Boundaries

**Release record:** 2026-08-21

**Scope:** files committed in this repository and aggregate data released with the TKDE
submission

This document records the benchmark identities actually present in the repository. It
supersedes the earlier description of a single 721-item panel.

## 1. Primary panel: 521 items

The manuscript's primary evaluation panel consists of:

1. `benchmarks/octobench_21.jsonl`: 21 OctoBench-structured records.
2. `benchmarks/hotpotqa_500.jsonl`: 500 HotpotQA-multihop records.

The legacy file `benchmarks/all_721.jsonl` contains 21 records with `octo-` IDs followed by
500 records with `hotpot-` IDs. Its name is retained only for compatibility with existing
scripts; its content is a 521-item panel, not a 721-item panel.

| File | Records | Bytes | SHA-256 |
|---|---:|---:|---|
| `octobench_21.jsonl` | 21 | 11,141 | `D79F0F47B1A00519C634631874976332E432A76EDB70A021EE49E7AEB62F5A76` |
| `hotpotqa_500.jsonl` | 500 | 3,188,262 | `7E9194DFE1137F7DE2A6A46850C7D7BD4354CAA759E8B61A39D35D6BFD25B7CB` |
| `all_721.jsonl` (legacy name) | 521 | 3,225,058 | `4E7658AC52FEFAD979DDD6FBBBC5B3C57091DAE441B6D4928EEA9025C9FF8378` |

All 521 `sample_id` values are unique. The five evaluation seeds are
`{11, 23, 42, 7919, 104729}`; they control generation and do not alter panel membership.

The retained OctoBench and HotpotQA builders describe the source-specific preparation path.
The committed files and hashes above are the release identities used for audit.

## 2. Separate ToolBench evaluated slice: 200 items

`benchmarks/toolbench_200.jsonl` is separate from the primary 521-item panel.

| Property | Observed value |
|---|---|
| Records / unique IDs | 200 / 200 |
| ID range | `toolbench-tool_001` through `toolbench-tool_200` |
| Relevant APIs per record | 2 APIs: 173; 3 APIs: 16; 4 APIs: 11 |
| Bytes | 1,025,440 |
| SHA-256 | `A405C008F16D66B2D4C0FEAA4651A1B8E0CCEAA83346BC9F9F25DD1F26A4E7B3` |

The manuscript reports a seven-configuration comparison on the common 178-item subset. Its
aggregate metrics are in `data/TKDE_Supplementary_Data_Aggregates.zip`.

The committed ToolBench file is not the output described by
`data_prep/build_toolbench200.py`: that retained script selects single-API candidates and
uses a different ID schema. Likewise, `data_prep/combine_to_721.py` describes an earlier
planned combined panel. Neither script should be used to overwrite the committed evaluated
files. The exact upstream construction lineage of the static evaluated ToolBench slice is
not included in this release.

## 3. Evaluation modes

The repository distinguishes two judge-input protocols:

- `complete`: complete available evidence context and complete serialised system answer;
- `fixed`: an explicitly declared character window, used for diagnostic comparisons.

`inference/judge_llm.py` requires the caller to select one mode. Fixed-window runs must also
record the declared evidence and answer limits. Absolute hallucination-rate values from the
two protocols must not be pooled.

## 4. Released evidence boundary

The aggregate archive contains seven current products plus its own inventory README. It can
be used to cross-check the manuscript's aggregate tables and diagnostic figures.

The release does not include the complete item-by-seed outputs, all complete-context judge
inputs and outputs, raw human-annotation and adjudication rows, or every bootstrap input.
Consequently, it supports aggregate verification but not independent reconstruction of all
reported aggregates from row-level records.
