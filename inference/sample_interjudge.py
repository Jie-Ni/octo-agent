# Sample 200 Mistral B1/B2/B3 cases (already Qwen-judged) for Llama-side inter-judge.
import json, csv, glob, random, sys
random.seed(42)
RAW_GLOB = '/home/jn20658/octo_agent_lnz/results_mistral_v7judge/raw/all/shard*.jsonl'
JUDGE_CSV = '/home/jn20658/octo_agent_lnz/results_judge_v7/judge_metrics_mistral_r2.csv'  # use r2 (latest)
OUT_RAW = '/home/jn20658/octo_agent_lnz/results_mistral_v7judge/raw_interjudge_200/shard_inter.jsonl'
# Read judged run_ids (Qwen verdicts available)
judged = set()
with open(JUDGE_CSV) as f:
    for r in csv.DictReader(f):
        cfg = r.get('run_id','').split('__')[0]
        if cfg in ('B1','B2','B3'):
            judged.add(r['run_id'])
print(f'Qwen-judged B1/B2/B3 candidates: {len(judged)}')
# Group by config
from collections import defaultdict
by_cfg = defaultdict(list)
for rid in judged:
    by_cfg[rid.split('__')[0]].append(rid)
sel = set()
for cfg in ('B1','B2','B3'):
    chosen = random.sample(by_cfg[cfg], min(67, len(by_cfg[cfg])))
    sel.update(chosen)
print(f'Selected: {len(sel)} (target 200)')
# Find matching raw records
import os
os.makedirs(os.path.dirname(OUT_RAW), exist_ok=True)
found = 0
seen_rid = set()
with open(OUT_RAW, 'w') as out:
    for fp in glob.glob(RAW_GLOB):
        for line in open(fp):
            try:
                r = json.loads(line)
            except: continue
            if r['run_id'] in sel and r['run_id'] not in seen_rid:
                out.write(line)
                seen_rid.add(r['run_id'])
                found += 1
print(f'Wrote {found} raw records to {OUT_RAW}')
