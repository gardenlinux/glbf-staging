#!/usr/bin/env bash
set -euo pipefail

# Generate .github/blocks.json and .github/workflows/build.yml from the package
# sources.
#
# GitHub Actions cannot derive job structure at run time, and it refuses a
# workflow file over 500 KB, which one job per graph node outgrew. So the graph
# is aggregated offline into a fixed number of blocks: sets of mutually
# independent nodes, each built by one matrix job whose entries are chosen at run
# time. The pipeline is
#
#   pkgs/ --(glbx graph)--> graph JSON per arch
#         --(optimize-blocks.py, BUDGET)--> blocks.json      (block partition)
#         --(generate-build-yml.py)--> build.yml             (one job per block)
#
# and at run time the plan job (plan-matrix.py) turns blocks.json plus the
# registry state into each block's matrix, leaving out already-built nodes.
# blocks.json and build.yml are both committed. The check-graph CI job
# regenerates both and fails the run if either has drifted, so both steps must
# be deterministic.
#
# BUDGET is the total block count across all arches, sized to the workflow limit.
# generate-build-yml.py reports 852 bytes of static preamble plus about 340-365
# bytes per block (the per-block average grows with the budget, as needs: lists
# get longer). 1400 blocks measured 509 KB, so the limit falls at about 1385.
# 1200 measures ~430 KB, leaving ~14% for graph growth. Overhead (sum of the
# relative growth of every node's dependency set, amd64) by budget: 200 -> 1718,
# 400 -> 1133, 700 -> 583, 1000 -> 253, 1400 -> 58. generate-build-yml.py fails
# hard if the result exceeds the limit.
#
# MAX_BLOCK_SIZE is GitHub's cap of 256 jobs per matrix. A block never holds more
# nodes than one matrix can run.
#
# Usage: .github/generate-workflow.sh [output-yml [output-blocks-json]]
#   output-yml          default .github/workflows/build.yml
#   output-blocks-json  default .github/blocks.json
# Environment:
#   GLBX    path to the glbx binary          (default: glbx on PATH)
#   STUB    path to the exec_env_stub binary (default: exec_env_stub on PATH)
#   ARCHES  space-separated target arches    (default: "amd64 arm64")
#   BUDGET  total block count                (default: 1200)

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CONF_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
OUT="${1:-$SCRIPT_DIR/workflows/build.yml}"
BLOCKS="${2:-$SCRIPT_DIR/blocks.json}"

GLBX="${GLBX:-glbx}"
STUB="${STUB:-exec_env_stub}"
ARCHES="${ARCHES:-amd64 arm64}"
BUDGET="${BUDGET:-1200}"
MAX_BLOCK_SIZE=256

tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT

graphs=()
for a in $ARCHES; do
	"$GLBX" graph --format=json --conf-dir "$CONF_DIR" --stub "$STUB" --arch "$a" 2>/dev/null >"$tmp/graph.$a.json"
	graphs+=("$a=$tmp/graph.$a.json")
done

mkdir -p "$(dirname "$OUT")" "$(dirname "$BLOCKS")"
python3 "$SCRIPT_DIR/optimize-blocks.py" --budget "$BUDGET" --max-block-size "$MAX_BLOCK_SIZE" "${graphs[@]}" >"$tmp/blocks.json"
python3 "$SCRIPT_DIR/generate-build-yml.py" "$tmp/blocks.json" >"$tmp/build.yml"
mv "$tmp/blocks.json" "$BLOCKS"
mv "$tmp/build.yml" "$OUT"

echo "wrote $BLOCKS and $OUT ($(wc -c <"$OUT") bytes)"
