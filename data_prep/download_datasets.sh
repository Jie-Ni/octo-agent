#!/usr/bin/env bash
# Fetch HotpotQA distractor-dev and ToolBench G1 instructions.
# Run on MUSICA-LNZ. Writes to /home/jn20658/octo_agent_lnz/benchmarks/raw/.
#
# export HF_TOKEN=... before running   (not strictly needed here; both sources are public)

set -euo pipefail

BENCH_ROOT="/home/jn20658/octo_agent_lnz/benchmarks"
RAW="${BENCH_ROOT}/raw"
mkdir -p "${RAW}"

# ---- 1. HotpotQA distractor-dev ----
# Canonical public download URL from the HotpotQA project page.
HOTPOTQA_URL="https://huggingface.co/datasets/hotpotqa/hotpot_qa/resolve/main/data/distractor/dev-00000-of-00001.parquet"
HOTPOTQA_FALLBACK_URL="http://curtis.ml.cmu.edu/datasets/hotpot/hotpot_dev_distractor_v1.json"

HOTPOTQA_FILE_PARQUET="${RAW}/hotpot_dev_distractor.parquet"
HOTPOTQA_FILE_JSON="${RAW}/hotpot_dev_distractor_v1.json"

if [[ ! -f "${HOTPOTQA_FILE_PARQUET}" && ! -f "${HOTPOTQA_FILE_JSON}" ]]; then
  echo "[downloads] Fetching HotpotQA dev distractor (parquet preferred)..."
  if curl -fSL --retry 4 --retry-delay 5 -o "${HOTPOTQA_FILE_PARQUET}.tmp" \
       "${HOTPOTQA_URL}"; then
    mv "${HOTPOTQA_FILE_PARQUET}.tmp" "${HOTPOTQA_FILE_PARQUET}"
  else
    echo "[downloads] Parquet failed; trying original JSON dump..."
    curl -fSL --retry 4 --retry-delay 5 -o "${HOTPOTQA_FILE_JSON}.tmp" \
         "${HOTPOTQA_FALLBACK_URL}"
    mv "${HOTPOTQA_FILE_JSON}.tmp" "${HOTPOTQA_FILE_JSON}"
  fi
else
  echo "[downloads] HotpotQA already present, skipping."
fi

# ---- 2. ToolBench G1 ----
# We clone the OpenBMB/ToolBench repo to get the canonical instruction file
# layout. We only need the G1_query.json + G1_answer.json files.
TOOLBENCH_DIR="${RAW}/ToolBench"
TOOLBENCH_REPO="https://github.com/OpenBMB/ToolBench.git"
TOOLBENCH_REF="main"  # pinned tag; fall back to commit e6b9b81 if needed

if [[ ! -d "${TOOLBENCH_DIR}" ]]; then
  echo "[downloads] Cloning ToolBench repo @ ${TOOLBENCH_REF}..."
  git clone --depth 1 --branch "${TOOLBENCH_REF}" "${TOOLBENCH_REPO}" \
        "${TOOLBENCH_DIR}" || {
    echo "[downloads] Tag clone failed; trying full clone + checkout pinned commit..."
    git clone "${TOOLBENCH_REPO}" "${TOOLBENCH_DIR}"
    (cd "${TOOLBENCH_DIR}" && git checkout e6b9b81)
  }
else
  echo "[downloads] ToolBench repo already present, skipping clone."
fi

# Optional bulk-download of the actual instruction/answer dumps if they live on
# Tsinghua cloud. Most ToolBench releases publish data via a release artifact;
# the project's README points at a Tsinghua tarball ~1 GB. We fetch only the
# G1 slice if the release URL is set.
if [[ -n "${TOOLBENCH_G1_QUERY_URL:-}" && -n "${TOOLBENCH_G1_ANSWER_URL:-}" ]]; then
  curl -fSL --retry 4 -o "${RAW}/G1_query.json" "${TOOLBENCH_G1_QUERY_URL}"
  curl -fSL --retry 4 -o "${RAW}/G1_answer.json" "${TOOLBENCH_G1_ANSWER_URL}"
fi

# ---- 3. Source SHA256s ----
SHAFILE="${BENCH_ROOT}/../manifest/source_sha256.txt"
mkdir -p "$(dirname "${SHAFILE}")"
{
  echo "# Generated $(date -Iseconds) on $(hostname)"
  for f in \
      "${HOTPOTQA_FILE_PARQUET}" "${HOTPOTQA_FILE_JSON}" \
      "${RAW}/G1_query.json" "${RAW}/G1_answer.json"; do
    if [[ -f "${f}" ]]; then
      sha256sum "${f}"
    fi
  done
} > "${SHAFILE}"

echo "[downloads] Source SHA256s written to ${SHAFILE}"
echo "[downloads] Done. Inspect ${RAW}/ for raw artefacts."
