import json, glob, difflib, re
from collections import defaultdict

ds = {}
for line in open('/home/jn20658/octo_agent_lnz/benchmarks/all_721.jsonl'):
    r = json.loads(line)
    ds[r['sample_id']] = r

def get_context(sample):
    # HotpotQA: list of [title, [sentences]]
    if 'context_paragraphs' in sample:
        parts = []
        for entry in sample['context_paragraphs']:
            if isinstance(entry, list) and len(entry) >= 2:
                parts.append(str(entry[0]))
                if isinstance(entry[1], list):
                    parts.extend(str(s) for s in entry[1])
                else:
                    parts.append(str(entry[1]))
        return ' '.join(parts)
    # OctoBench: string context
    return str(sample.get('context','') or '')

def get_gold(sample):
    # HotpotQA: 'answer' string
    if 'answer' in sample and sample['answer']:
        return str(sample['answer'])
    # OctoBench: ground_truth dict {answer/spans/...}
    gt = sample.get('ground_truth', {})
    if isinstance(gt, dict):
        return str(gt.get('answer','') or gt.get('text','') or '')
    return str(gt)

def fuzzy80_match(span, context):
    if not span or not context: return False
    if span in context: return True
    if len(span) < 4: return False
    s = difflib.SequenceMatcher(None, span.lower(), context.lower())
    return s.ratio() >= 0.80

def gold_match(final, gold):
    if not final or not gold: return False
    fn = set(re.sub(r'\W+',' ', final.lower()).split())
    gd_tok = [t for t in re.sub(r'\W+',' ', gold.lower()).split() if len(t)>1]
    if not gd_tok: return False
    # all gold tokens must appear in final
    return all(t in fn for t in gd_tok)

records = []
for f in glob.glob('/home/jn20658/octo_agent_lnz/results_pilot/raw/*/shard*.jsonl'):
    records.extend(json.loads(l) for l in open(f))

agg = defaultdict(lambda: {'n':0, 'n_claims':0, 'hallucinated':0, 'correct':0, 'no_claims':0})
for r in records:
    cfg = r['config']
    sample = ds.get(r['sample_id'], {})
    ctx = get_context(sample)
    gold = get_gold(sample)
    final = r.get('final','')
    claims = r.get('claims', []) or []
    agg[cfg]['n'] += 1
    if gold_match(final, gold):
        agg[cfg]['correct'] += 1
    if not claims:
        agg[cfg]['no_claims'] += 1
    for c in claims:
        agg[cfg]['n_claims'] += 1
        span = c.get('evidence_span') or c.get('payload','')
        if not fuzzy80_match(span, ctx):
            agg[cfg]['hallucinated'] += 1

print(f'{"config":<16} {"n":<5} {"HR":<8} {"SR":<8} {"claims":<7} {"no-claims-rate":<14}')
print('-'*70)
for cfg in ['B1','B2','B3','B4','octo_ca_only','octo_lv_only','octo_full']:
    a = agg[cfg]
    hr = a['hallucinated']/a['n_claims'] if a['n_claims'] else 0
    sr = a['correct']/a['n'] if a['n'] else 0
    nc = a['no_claims']/a['n']
    print(f'{cfg:<16} {a["n"]:<5} {hr:<8.3f} {sr:<8.3f} {a["n_claims"]:<7} {nc:<14.2f}')
