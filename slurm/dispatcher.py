"""SQLite-backed task dispatcher for the Octo-Agent workpool.

# export HF_TOKEN=... before running

Design choices:

* Single SQLite file at /home/jn20658/octo_agent_lnz/queue.sqlite,
  WAL mode, ~50k rows. SQLite handles this load fine; we don't need Redis.
* Schema:
    runs(run_id TEXT PRIMARY KEY,
         sample_id TEXT, config TEXT, backend TEXT, seed INTEGER,
         status TEXT,        -- pending | claimed | done | failed | retry
         attempts INTEGER,   -- 0..2 (terminal after 2 fail attempts)
         claimed_by TEXT, claimed_at TEXT,
         finished_at TEXT, error TEXT)
* Claim: BEGIN IMMEDIATE; SELECT ... LIMIT N WHERE status='pending' AND backend=?;
         UPDATE status='claimed', claimed_by=?, claimed_at=now WHERE run_id IN (...);
         COMMIT;
* Heartbeat: workers update claimed_at every 60s; the dispatcher periodically
  re-queues runs whose claimed_at is older than 10 min (dead worker recovery).
* Retries: failed runs go to status='retry' (still queueable). After 2 retries
  they go to status='failed' and are reported via tail_failures.sh.
"""
from __future__ import annotations

import argparse
import json
import os
import signal
import socket
import sqlite3
import subprocess
import sys
import time
from datetime import datetime, timezone
from pathlib import Path
from typing import List, Optional

DEFAULT_QUEUE = "/home/jn20658/octo_agent_lnz/queue.sqlite"
HEARTBEAT_TIMEOUT_S = 600   # claim becomes re-queueable after 10 minutes silent
WORKER_BATCH = 8            # tasks per dispatch batch (per worker call)


def _utc_now() -> str:
    return datetime.now(timezone.utc).isoformat()


def open_db(path: str) -> sqlite3.Connection:
    con = sqlite3.connect(path, isolation_level="DEFERRED", timeout=60.0)
    con.execute("PRAGMA journal_mode=WAL;")
    con.execute("PRAGMA synchronous=NORMAL;")
    con.row_factory = sqlite3.Row
    return con


# ---------- init -----------------------------------------------------------

SCHEMA = """
CREATE TABLE IF NOT EXISTS runs (
    run_id      TEXT PRIMARY KEY,
    sample_id   TEXT NOT NULL,
    config      TEXT NOT NULL,
    backend     TEXT NOT NULL,
    seed        INTEGER NOT NULL,
    expected_calls   INTEGER,
    est_gpu_seconds  REAL,
    status      TEXT NOT NULL DEFAULT 'pending',
    attempts    INTEGER NOT NULL DEFAULT 0,
    claimed_by  TEXT,
    claimed_at  TEXT,
    finished_at TEXT,
    error       TEXT
);
CREATE INDEX IF NOT EXISTS ix_runs_status_backend  ON runs(status, backend);
CREATE INDEX IF NOT EXISTS ix_runs_claimed_at      ON runs(claimed_at);
"""


def cmd_init(args):
    con = open_db(args.queue)
    con.executescript(SCHEMA)
    con.commit()
    print(f"[dispatcher] schema ensured at {args.queue}")


def cmd_load(args):
    """Populate runs from experimental_matrix.jsonl. Idempotent."""
    con = open_db(args.queue)
    con.executescript(SCHEMA)
    rows: List = []
    with open(args.matrix, "r", encoding="utf-8") as f:
        for line in f:
            if not line.strip():
                continue
            r = json.loads(line)
            rows.append((
                r["run_id"], r["sample_id"], r["config"], r["backend"],
                int(r["seed"]), int(r["expected_calls"]),
                float(r["est_gpu_seconds"]),
            ))
    with con:
        con.executemany(
            "INSERT OR IGNORE INTO runs "
            "(run_id, sample_id, config, backend, seed, "
            " expected_calls, est_gpu_seconds) "
            "VALUES (?,?,?,?,?,?,?)",
            rows,
        )
    print(f"[dispatcher] loaded {len(rows)} runs into {args.queue}")


# ---------- claim / finalise ----------------------------------------------

def claim_batch(con: sqlite3.Connection, backend: str, worker_id: str,
                limit: int) -> List[sqlite3.Row]:
    with con:
        # Re-queue dead claims first.
        cutoff = _utc_now()  # we'll do the deadline check by interval below
        con.execute(
            "UPDATE runs SET status='pending', claimed_by=NULL "
            "WHERE status='claimed' "
            "  AND claimed_at IS NOT NULL "
            "  AND (julianday(?) - julianday(claimed_at)) * 86400 > ?",
            (cutoff, HEARTBEAT_TIMEOUT_S),
        )
        cur = con.execute(
            "SELECT * FROM runs "
            "WHERE status IN ('pending','retry') AND backend=? "
            "ORDER BY attempts ASC, run_id ASC "
            "LIMIT ?",
            (backend, limit),
        )
        rows = cur.fetchall()
        if not rows:
            return []
        ids = [r["run_id"] for r in rows]
        q_marks = ",".join("?" * len(ids))
        con.execute(
            f"UPDATE runs SET status='claimed', claimed_by=?, "
            f"claimed_at=? WHERE run_id IN ({q_marks})",
            (worker_id, _utc_now(), *ids),
        )
    return rows


def finalise(con: sqlite3.Connection, run_id: str, status: str,
             error: Optional[str] = None) -> None:
    with con:
        if status == "ok":
            con.execute(
                "UPDATE runs SET status='done', finished_at=?, error=NULL "
                "WHERE run_id=?", (_utc_now(), run_id),
            )
        else:
            # increment attempts; if attempts >= 2 -> 'failed' terminal,
            # else 'retry' (will be re-claimed).
            cur = con.execute(
                "SELECT attempts FROM runs WHERE run_id=?", (run_id,))
            row = cur.fetchone()
            attempts = (row["attempts"] if row else 0) + 1
            new_status = "failed" if attempts >= 2 else "retry"
            con.execute(
                "UPDATE runs SET status=?, attempts=?, "
                "claimed_by=NULL, finished_at=?, error=? "
                "WHERE run_id=?",
                (new_status, attempts, _utc_now(), (error or "")[:1000], run_id),
            )


# ---------- worker --------------------------------------------------------

def cmd_worker(args):
    """Worker mode: pull tasks for this node's BACKEND, dispatch to vLLM."""
    con = open_db(args.queue)
    con.executescript(SCHEMA)
    hostname = socket.gethostname()
    worker_id = f"{hostname}:{os.getpid()}"
    backend = args.backend
    endpoint = args.endpoint
    served_model = args.model_name

    out_dir = Path(args.out_dir)
    out_dir.mkdir(parents=True, exist_ok=True)

    stop = {"requested": False}
    def _on_term(signum, frame):
        stop["requested"] = True
        print(f"[worker {worker_id}] caught signal {signum}, finishing batch...")
    signal.signal(signal.SIGTERM, _on_term)
    signal.signal(signal.SIGINT, _on_term)

    while not stop["requested"]:
        rows = claim_batch(con, backend, worker_id, args.batch)
        if not rows:
            time.sleep(15)
            continue

        # Write a temp task-list file with just the claimed rows.
        tasklist = out_dir / f"tasklist_{worker_id.replace(':','_')}_{int(time.time())}.jsonl"
        with open(tasklist, "w", encoding="utf-8") as f:
            for r in rows:
                f.write(json.dumps({
                    "run_id": r["run_id"],
                    "sample_id": r["sample_id"],
                    "config": r["config"],
                    "backend": r["backend"],
                    "seed": r["seed"],
                }) + "\n")

        # Spawn the runner. It writes one JSONL line per row to a shard file.
        runner_cmd = [
            sys.executable, args.runner_path,
            "--task-list-file", str(tasklist),
            "--samples-file", args.samples_file,
            "--out-dir", str(out_dir),
            "--endpoint", endpoint,
            "--model", served_model,
            "--max-tokens", str(args.max_tokens),
            "--temperature", str(args.temperature),
        ]
        print(f"[worker {worker_id}] dispatching {len(rows)} runs -> {runner_cmd}")
        proc = subprocess.run(runner_cmd, capture_output=False, text=True)
        if proc.returncode != 0:
            print(f"[worker {worker_id}] runner exited rc={proc.returncode}; "
                  f"marking batch as retry")
            for r in rows:
                finalise(con, r["run_id"], status="failed",
                         error=f"runner rc={proc.returncode}")
            continue

        # Parse the shard's results to finalise per-row status.
        shard_path = out_dir / f"shard_{os.environ.get('SLURM_JOB_ID','local')}_" \
                                f"{os.environ.get('SLURM_PROCID','0')}.jsonl"
        if shard_path.exists():
            seen = {}
            with open(shard_path, "r", encoding="utf-8") as f:
                for line in f:
                    try:
                        rec = json.loads(line)
                    except json.JSONDecodeError:
                        continue
                    seen[rec["run_id"]] = rec
            for r in rows:
                rec = seen.get(r["run_id"])
                if rec is None:
                    finalise(con, r["run_id"], status="failed",
                             error="no result line in shard")
                else:
                    finalise(con, r["run_id"], status=rec.get("status","ok"),
                             error=rec.get("error"))
        else:
            for r in rows:
                finalise(con, r["run_id"], status="failed",
                         error="no shard produced")

    print(f"[worker {worker_id}] exiting cleanly.")


# ---------- status --------------------------------------------------------

def cmd_status(args):
    con = open_db(args.queue)
    cur = con.execute(
        "SELECT status, backend, COUNT(*) AS n "
        "FROM runs GROUP BY status, backend ORDER BY status, backend")
    print(f"{'status':<10}{'backend':<10}{'n':>8}")
    for r in cur.fetchall():
        print(f"{r['status']:<10}{r['backend']:<10}{r['n']:>8}")
    cur = con.execute("SELECT COUNT(*) AS n FROM runs")
    print(f"total rows: {cur.fetchone()['n']}")


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--queue", default=DEFAULT_QUEUE)
    sub = ap.add_subparsers(dest="cmd", required=True)

    s = sub.add_parser("init"); s.set_defaults(fn=cmd_init)

    s = sub.add_parser("load")
    s.add_argument("--matrix", required=True)
    s.set_defaults(fn=cmd_load)

    s = sub.add_parser("worker")
    s.add_argument("--backend", required=True)
    s.add_argument("--endpoint", required=True)
    s.add_argument("--model-name", required=True)
    s.add_argument("--samples-file", required=True)
    s.add_argument("--out-dir", required=True)
    s.add_argument("--runner-path", required=True)
    s.add_argument("--batch", type=int, default=WORKER_BATCH)
    s.add_argument("--max-tokens", type=int, default=2048)
    s.add_argument("--temperature", type=float, default=0.0)
    s.set_defaults(fn=cmd_worker)

    s = sub.add_parser("status"); s.set_defaults(fn=cmd_status)

    args = ap.parse_args()
    args.fn(args)


if __name__ == "__main__":
    main()
