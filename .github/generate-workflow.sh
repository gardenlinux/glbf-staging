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
# BUDGET is the total block count across all arches. GitHub caps a workflow file
# at 500 KB (documented) and at 50000 YAML nodes (undocumented, actions/runner
# YamlObjectReader.cs c_maxYamlNodes; the first version of this pipeline hit it
# at 50750). generate-build-yml.py measures about 300-315 bytes and 31-33 YAML
# nodes per block (both grow slowly with the budget, as needs: lists get
# longer), so both limits fall near 1500 blocks. 1200 measures about 38.5k nodes
# and 370 KB, leaving about 20% headroom on each for graph growth. Overhead (sum
# of the relative growth of every node's dependency set, amd64) by budget:
# 200 -> 1718, 400 -> 1133, 700 -> 583, 1000 -> 253, 1200 -> 132, 1400 -> 58.
# generate-build-yml.py fails hard if either limit is exceeded.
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
