"""Build the consolidated metrics table from full-grid raw shards + LLM-judge CSV.

Output:
    real_metrics.json — analogous to forecast_option2_data.json, but populated
    with REAL measured numbers. Drop-in replacement for the figures regenerator.

Schema mirrors forecast JSON for compatibility:
    {
      "_meta": {...},
      "main_table": {"qwen": {"B1": {"HR":..., "HR_std":..., "SR":..., "SR_std":..., "Lat":..., "claims":...}, ...},
                     "llama": {...}},
      "per_benchmark": {"qwen": {"OctoBench_structured": {...}, "HotpotQA_multi": {...}}, "llama": {...}},
      "ablations": {...},
      "statistical_tests": {...}
    }
"""
from __future__ import annotations
import argparse, csv, glob, json, math
from collections import defaultdict


def load_records(glob_pattern: str) -> list:
    rows = []
    for fp in glob.glob(glob_pattern):
        for line in open(fp, encoding="utf-8"):
            try:
                rows.append(json.loads(line))
            except json.JSONDecodeError:
                continue
    return rows


def load_judge(csv_path: str) -> dict:
    """Return dict keyed by run_id -> judge row."""
    out = {}
    with open(csv_path, encoding="utf-8") as f:
        for row in csv.DictReader(f):
            out[row["run_id"]] = row
    return out


def benchmark_of(sample_id: str) -> str:
    if sample_id.startswith("hotpot-"):
        return "HotpotQA_multi"
    if sample_id.startswith("octo-"):
        return "OctoBench_structured"
    if sample_id.startswith("toolbench-"):
        return "ToolBench_tool"
    return "unknown"


def stat(xs):
    if not xs:
        return None, None
    n = len(xs)
    mean = sum(xs) / n
    if n < 2:
        return mean, 0.0
    var = sum((x - mean) ** 2 for x in xs) / (n - 1)
    return mean, math.sqrt(var)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--raw-glob", required=True)
    ap.add_argument("--judge-csv", required=True)
    ap.add_argument("--out", required=True)
    args = ap.parse_args()

    raw = load_records(args.raw_glob)
    judge = load_judge(args.judge_csv)
    print(f"[metrics] {len(raw)} raw records | {len(judge)} judged")

    # Bucket: (config, backend) -> list of per-sample (hr_per_sample, sr, wall_s, claims, benchmark)
    by_cb = defaultdict(list)
    for r in raw:
        run_id = r["run_id"]
        j = judge.get(run_id)
        if j is None:
            continue
        cfg = r["config"]; be = r["backend"]
        bench = benchmark_of(r["sample_id"])
        try:
            hr = float(j["hr"]) if j["hr"] else None
        except ValueError:
            hr = None
        sr = int(j["sr_judge"])
        by_cb[(cfg, be)].append({
            "hr": hr, "sr": sr,
            "wall": float(r.get("wall_s", 0)),
            "calls": int(r.get("call_count", 0)),
            "n_claims": int(j.get("n_claims", 0)),
            "benchmark": bench,
            "seed": int(r["seed"]),
        })

    # main_table: per (config, backend) aggregate over benchmark+seed+sample
    main_table = {"qwen": {}, "llama": {}}
    for (cfg, be), rows in by_cb.items():
        hrs = [r["hr"] for r in rows if r["hr"] is not None]
        srs = [r["sr"] for r in rows]
        walls = [r["wall"] for r in rows]
        n_claims_avg = sum(r["n_claims"] for r in rows) / len(rows) if rows else 0
        hr_m, hr_s = stat(hrs)
        sr_m, sr_s = stat(srs)
        wall_m, _ = stat(walls)
        main_table[be][cfg] = {
            "HR": hr_m, "HR_std": hr_s,
            "SR": sr_m, "SR_std": sr_s,
            "Lat_s": wall_m,
            "claims_per_sample": n_claims_avg,
            "n": len(rows),
        }

    # Latency multiplier vs B1 (per backend)
    for be in ("qwen", "llama"):
        b1 = main_table[be].get("B1", {}).get("Lat_s", 1.0)
        if b1 and b1 > 0:
            for cfg, m in main_table[be].items():
                m["Lat_x_B1"] = m["Lat_s"] / b1

    # per_benchmark: same aggregation but bucketed by benchmark too
    per_bench = {"qwen": defaultdict(dict), "llama": defaultdict(dict)}
    by_cbb = defaultdict(list)
    for r in raw:
        run_id = r["run_id"]
        j = judge.get(run_id)
        if j is None:
            continue
        cfg = r["config"]; be = r["backend"]
        bench = benchmark_of(r["sample_id"])
        try:
            hr = float(j["hr"]) if j["hr"] else None
        except ValueError:
            hr = None
        sr = int(j["sr_judge"])
        by_cbb[(cfg, be, bench)].append({"hr": hr, "sr": sr, "wall": float(r.get("wall_s", 0))})
    for (cfg, be, bench), rows in by_cbb.items():
        hrs = [r["hr"] for r in rows if r["hr"] is not None]
        srs = [r["sr"] for r in rows]
        walls = [r["wall"] for r in rows]
        hr_m, hr_s = stat(hrs)
        sr_m, sr_s = stat(srs)
        wall_m, _ = stat(walls)
        per_bench[be][bench][cfg] = {
            "HR": hr_m, "HR_std": hr_s,
            "SR": sr_m, "SR_std": sr_s,
            "Lat_s": wall_m,
            "n": len(rows),
        }

    out = {
        "_meta": {
            "document_type": "REAL_MEASURED",
            "source_grid": args.raw_glob,
            "source_judge": args.judge_csv,
            "n_records_raw": len(raw),
            "n_records_judged": len(judge),
        },
        "main_table": main_table,
        "per_benchmark": {be: dict(d) for be, d in per_bench.items()},
    }
    with open(args.out, "w", encoding="utf-8") as f:
        json.dump(out, f, indent=2, default=str)
    print(f"[metrics] wrote {args.out}")

    # Stdout summary
    print()
    print("== Aggregate (main_table) ==")
    print(f'{"config":<16} {"backend":<6} {"n":<6} {"HR":<8} {"SR":<8} {"Lat_s":<8} {"Lat_x":<7}')
    print("-" * 65)
    for be in ("qwen", "llama"):
        for cfg in ["B1", "B2", "B3", "B4", "octo_ca_only", "octo_lv_only", "octo_full"]:
            m = main_table[be].get(cfg)
            if not m:
                continue
            print(f"{cfg:<16} {be:<6} {m['n']:<6} {m['HR']:<8.3f} {m['SR']:<8.3f} {m['Lat_s']:<8.2f} {m['Lat_x_B1']:<7.2f}")


if __name__ == "__main__":
    main()
