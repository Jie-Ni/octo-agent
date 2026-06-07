"""Tau sensitivity: re-threshold Gate 1 (fuzzy partial_ratio) on existing raw shards.

Original gate logic (per octo_agent_runner.py): a claim passes Gate 1 if
  rapidfuzz.fuzz.partial_ratio(claim_payload, evidence_span) >= tau * 100
The runtime used tau=0.80 ("fuzzy80"). We re-compute the score per claim and
threshold post-hoc at tau in {0.70, 0.75, 0.80, 0.85, 0.90}.

For each (backend, config, tau) we report:
  - n_claims_total
  - n_claims_pass (fraction passing the new tau)
  - implied HR if we assume the judge's "grounded" verdict is correlated with
    passing the gate (we cannot rejudge, so report claim-retention fraction only)

Output: results_judge_v7/tau_sensitivity.csv with cols
  backend, config, tau, n_claims, n_pass, pass_rate
"""
import glob, json, csv, sys
from collections import defaultdict
from rapidfuzz import fuzz

RAW_LOCATIONS = {
    'mistral': '/home/jn20658/octo_agent_lnz/results_mistral_v7judge/raw/all/shard*.jsonl',
    'llama_bf16': '/home/jn20658/octo_agent_lnz/results_llama_bf16/raw/*/shard*.jsonl',
    'qwen14b': '/home/jn20658/octo_agent_lnz/results_qwen14b/raw/*/shard*.jsonl',
}
TAUS = [0.70, 0.75, 0.80, 0.85, 0.90]
OUT = '/home/jn20658/octo_agent_lnz/results_judge_v7/tau_sensitivity.csv'

# Aggregate: (backend, config, tau) -> [n_claims, n_pass]
agg = defaultdict(lambda: [0, 0])

for be, pattern in RAW_LOCATIONS.items():
    seen = {}
    for fp in glob.glob(pattern):
        for line in open(fp, encoding='utf-8', errors='ignore'):
            try:
                r = json.loads(line)
                seen[r['run_id']] = r
            except Exception:
                continue
    print(f'[{be}] {len(seen)} unique runs', file=sys.stderr)

    for r in seen.values():
        cfg = r.get('config', '?')
        claims = r.get('claims', []) or []
        for c in claims:
            payload = (c.get('payload') or '').strip()
            ev = (c.get('evidence_span') or '').strip()
            if not payload or not ev:
                continue
            score = fuzz.partial_ratio(payload, ev) / 100.0
            for tau in TAUS:
                key = (be, cfg, tau)
                agg[key][0] += 1
                if score >= tau:
                    agg[key][1] += 1

# Write CSV
with open(OUT, 'w', newline='') as f:
    w = csv.writer(f)
    w.writerow(['backend','config','tau','n_claims','n_pass','pass_rate'])
    for (be, cfg, tau), (n, p) in sorted(agg.items()):
        rate = p / n if n else 0.0
        w.writerow([be, cfg, f'{tau:.2f}', n, p, f'{rate:.4f}'])
print(f'[done] wrote {OUT}', file=sys.stderr)
