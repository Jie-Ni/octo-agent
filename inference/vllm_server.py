"""vLLM async server launcher.

Boots vLLM 0.19's OpenAI-compatible REST endpoint, pinned to 4 GPUs and
the specified port. No HuggingFace inference fallback — if the model can't
be served locally, fail loudly.

# export HF_TOKEN=... before running

Usage:
  python vllm_server.py \
      --model /scratch/fs201130/jn20658/shared_hf/Qwen2.5-72B-Instruct \
      --port 8001

Environment expected:
  HF_HOME=/scratch/fs201130/jn20658/shared_hf
  CUDA_VISIBLE_DEVICES=0,1,2,3   (set by the SLURM step)
"""
from __future__ import annotations

import argparse
import os
import sys


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--model", required=True,
                    help="Path or HF id of the model to serve.")
    ap.add_argument("--port", type=int, required=True)
    ap.add_argument("--served-model-name", default=None,
                    help="Name exposed via OpenAI API. Defaults to basename(model).")
    ap.add_argument("--host", default="0.0.0.0")
    ap.add_argument("--max-model-len", type=int, default=16384)
    ap.add_argument("--gpu-memory-utilization", type=float, default=0.92)
    ap.add_argument("--tensor-parallel-size", type=int, default=4)
    ap.add_argument("--dtype", default="bfloat16")
    ap.add_argument("--quantization", default=None, help="Quantization method (e.g., awq).")
    ap.add_argument("--enforce-eager", action="store_true", default=True,
                    help="Disable CUDA graph capture for reproducibility.")
    args = ap.parse_args()

    served = args.served_model_name or os.path.basename(args.model.rstrip("/"))

    # Sanity: HF cache pointer must be set.
    hf_home = os.environ.get("HF_HOME", "")
    if "shared_hf" not in hf_home:
        print(f"[vllm_server] WARNING: HF_HOME={hf_home!r} doesn't point at "
              f"shared_hf cache. Did you `export HF_HOME=...`?", file=sys.stderr)

    # Replace this process with the vLLM API server. Re-exec ensures clean
    # signal/exit semantics for SLURM job cancellation.
    cmd = [
        sys.executable, "-m", "vllm.entrypoints.openai.api_server",
        "--model", args.model,
        "--served-model-name", served,
        "--host", args.host,
        "--port", str(args.port),
        "--tensor-parallel-size", str(args.tensor_parallel_size),
        "--gpu-memory-utilization", str(args.gpu_memory_utilization),
        "--max-model-len", str(args.max_model_len),
        "--dtype", args.dtype,
        "--trust-remote-code",
    ]
    if args.quantization:
        cmd.extend(["--quantization", args.quantization])
    if args.enforce_eager:
        cmd.append("--enforce-eager")

    print("[vllm_server] exec:", " ".join(cmd), file=sys.stderr, flush=True)
    os.execvp(cmd[0], cmd)


if __name__ == "__main__":
    main()
