"""B1-B4 baselines, prompts verbatim per target_paper.tex Appendix G.

# export HF_TOKEN=... before running

B3 and B4 only have prose sketches in the paper; the verbatim prompts used
here are documented in inference/baselines_prompts.md and committed under
that filename.

Each baseline returns:
    {
      "final": str,                     # final answer text
      "claims": [                       # flat list, for judge fn
        {"payload": str, "evidence_span": Optional[str], "arm_id": str}, ...
      ],
      "trace": {...},                   # config-specific trace, for logs
      "call_count": int,                # LLM calls used by this run
      "call_latencies_s": [float, ...]  # per-call wall time
    }
"""
from __future__ import annotations

import json
import re
import time
from typing import Callable, Dict, List, Tuple

ChatFn = Callable[[str, str], Tuple[str, float]]
# ChatFn returns (text, wall_time_seconds).


# ---------- B1: Single-Agent RAG (Appendix G.1) ----------------------------

B1_SYSTEM = (
    "You are a precise question-answering assistant. Answer the question "
    "using ONLY the provided CONTEXT. Be concise. If the context does not "
    "contain sufficient information to answer the question, state \"I cannot "
    "answer based on the provided context.\" Do not use any external knowledge."
)

B1_USER_TEMPLATE = (
    "CONTEXT:\n{context}\n\n"
    "QUESTION:\n{question}\n\n"
    "Provide a concise answer based solely on the context above."
)


def b1_single_rag(chat: ChatFn, task: str, context: str) -> Dict:
    raw, dt = chat(B1_SYSTEM, B1_USER_TEMPLATE.format(context=context, question=task))
    return {
        "final": (raw or "").strip(),
        "claims": [{"payload": (raw or "").strip(),
                    "evidence_span": None, "arm_id": "b1"}],
        "trace": {"raw": raw},
        "call_count": 1,
        "call_latencies_s": [dt],
    }


# ---------- B2: Chain-of-Verification (Appendix G.2) -----------------------

B2_DRAFT_SYSTEM = B1_SYSTEM
B2_VERIFY_SYSTEM = (
    "You are a verification specialist. Given the draft answer below, "
    "generate exactly 3 verification questions that, if answered correctly "
    "using the CONTEXT, would confirm or refute the accuracy of the draft. "
    "Each verification question should target a specific factual claim in "
    "the draft.\n\n"
    "Return your output as a JSON array of strings:\n"
    "[\"question_1\", \"question_2\", \"question_3\"]"
)
B2_REVISE_SYSTEM = (
    "You are a careful revision assistant. Given the original question, "
    "context, draft answer, and the results of verification questions, "
    "produce a revised answer that corrects any errors identified during "
    "verification. Use ONLY information present in the CONTEXT. If "
    "verification reveals the draft is unsupported, say so explicitly."
)
B2_VERIFY_ANS_SYSTEM = (
    "Answer strictly from CONTEXT. If the context is silent on the "
    "question, say so. Return JSON: {\"answer\": \"...\"}."
)


def b2_cove(chat: ChatFn, task: str, context: str) -> Dict:
    calls: List[float] = []
    # 1. draft
    draft, dt = chat(B2_DRAFT_SYSTEM,
                     B1_USER_TEMPLATE.format(context=context, question=task))
    calls.append(dt)

    # 2. verify questions
    vq_raw, dt = chat(B2_VERIFY_SYSTEM,
                      f"DRAFT: {draft}\n\nCONTEXT:\n{context}")
    calls.append(dt)
    questions = _extract_json_array(vq_raw)[:3]

    # 3. answer each question
    answers: List[str] = []
    for q in questions:
        a_raw, dt = chat(B2_VERIFY_ANS_SYSTEM,
                         f"CONTEXT:\n{context}\n\nQUESTION: {q}")
        calls.append(dt)
        a = _extract_json(a_raw).get("answer", "") or a_raw.strip()
        answers.append(f"Q: {q}\nA: {a}")

    # 4. revise
    rev_raw, dt = chat(
        B2_REVISE_SYSTEM,
        f"ORIGINAL QUESTION: {task}\nCONTEXT:\n{context}\n\n"
        f"DRAFT: {draft}\n\nVERIFICATION RESULTS:\n" + "\n".join(answers),
    )
    calls.append(dt)
    revised = (rev_raw or draft).strip()

    return {
        "final": revised,
        "claims": [{"payload": revised, "evidence_span": None, "arm_id": "b2"}],
        "trace": {"draft": draft, "questions": questions,
                  "answers": answers, "revised": revised},
        "call_count": len(calls),
        "call_latencies_s": calls,
    }


# ---------- B3: Hierarchical Multi-Agent (Appendix G.3, verbatim per baselines_prompts.md) ----

B3_WORKER_SYSTEM_TEMPLATE = (
    "You are a {role} agent in a hierarchical multi-agent system. Your task "
    "is to address the {role} aspect of the question using ONLY the "
    "provided CONTEXT. Be precise. Return strict JSON:\n"
    "{{\"answer\": \"...\", \"evidence\": \"<short verbatim quote from CONTEXT>\"}}"
)

B3_MANAGER_SYSTEM = (
    "You are the manager agent in a hierarchical multi-agent system. Three "
    "workers have produced role-conditioned answers. Rewrite and merge them "
    "into a single final answer that addresses the user QUESTION using ONLY "
    "the CONTEXT. Do not invent facts. Return strict JSON:\n"
    "{\"answer\": \"...\"}"
)


def b3_hierarchical(chat: ChatFn, task: str, context: str,
                    worker_roles: List[str] | None = None) -> Dict:
    worker_roles = worker_roles or ["retriever", "analyst", "checker"]
    workers: Dict[str, Dict] = {}
    calls: List[float] = []
    for role in worker_roles:
        sys_p = B3_WORKER_SYSTEM_TEMPLATE.format(role=role)
        user = (f"QUESTION: {task}\nCONTEXT:\n{context}")
        raw, dt = chat(sys_p, user)
        calls.append(dt)
        obj = _extract_json(raw)
        workers[role] = {
            "answer": obj.get("answer", raw),
            "evidence": obj.get("evidence", ""),
        }
    summary = "\n".join(
        f"[{r}] answer={w['answer']!r} evidence={w['evidence']!r}"
        for r, w in workers.items()
    )
    raw, dt = chat(
        B3_MANAGER_SYSTEM,
        f"QUESTION: {task}\nCONTEXT:\n{context}\n\nWORKERS:\n{summary}"
    )
    calls.append(dt)
    final = _extract_json(raw).get("answer", raw).strip()
    return {
        "final": final,
        "claims": [{"payload": final, "evidence_span": None, "arm_id": "b3"}],
        "trace": {"workers": workers, "final": final},
        "call_count": len(calls),
        "call_latencies_s": calls,
    }


# ---------- B4: Multi-Agent Debate (Appendix G.4, single-shot, majority vote) ----

B4_EXPERT_SYSTEM_TEMPLATE = (
    "You are expert #{idx} ({role}) in a multi-agent system. Answer the "
    "QUESTION independently, using ONLY the CONTEXT. Other experts will "
    "not see your reasoning, only your final answer. Return strict JSON:\n"
    "{{\"answer\": \"...\", \"justification\": \"<one short sentence>\"}}"
)

B4_AGG_SYSTEM = (
    "You are the aggregator in a multi-agent system. Three independent "
    "experts produced answers to the same QUESTION. Take the majority "
    "answer; if there is no majority, pick the answer with the strongest "
    "justification from the CONTEXT. Do not invent new information. "
    "Return strict JSON:\n"
    "{\"answer\": \"...\"}"
)


def b4_debate(chat: ChatFn, task: str, context: str,
              roles: List[str] | None = None) -> Dict:
    roles = roles or ["retriever", "analyst", "checker"]
    experts = []
    calls: List[float] = []
    for i, role in enumerate(roles, 1):
        sys_p = B4_EXPERT_SYSTEM_TEMPLATE.format(idx=i, role=role)
        user = f"QUESTION: {task}\nCONTEXT:\n{context}"
        raw, dt = chat(sys_p, user)
        calls.append(dt)
        obj = _extract_json(raw)
        experts.append({
            "role": role,
            "answer": obj.get("answer", raw),
            "justification": obj.get("justification", ""),
        })
    raw, dt = chat(
        B4_AGG_SYSTEM,
        f"QUESTION: {task}\nCONTEXT:\n{context}\n\n"
        + "\n".join(f"EXPERT_{e['role']}: answer={e['answer']!r} "
                    f"justification={e['justification']!r}"
                    for e in experts),
    )
    calls.append(dt)
    final = _extract_json(raw).get("answer", raw).strip()
    return {
        "final": final,
        "claims": [{"payload": final, "evidence_span": None, "arm_id": "b4"}],
        "trace": {"experts": experts, "final": final},
        "call_count": len(calls),
        "call_latencies_s": calls,
    }


# ---------- utils -----------------------------------------------------------

_JSON_RE = re.compile(r"\{[\s\S]*\}")
_JSON_ARR_RE = re.compile(r"\[[\s\S]*\]")


def _extract_json(text: str) -> Dict:
    if not text:
        return {}
    m = _JSON_RE.search(text)
    if not m:
        return {}
    try:
        return json.loads(m.group(0))
    except json.JSONDecodeError:
        return {}


def _extract_json_array(text: str) -> List:
    if not text:
        return []
    m = _JSON_ARR_RE.search(text)
    if not m:
        return []
    try:
        v = json.loads(m.group(0))
        return v if isinstance(v, list) else []
    except json.JSONDecodeError:
        return []
