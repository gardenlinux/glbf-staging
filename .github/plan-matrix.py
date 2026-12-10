#!/usr/bin/env python3
"""Compute the runtime build matrices for the blocks of build.yml.

build.yml only fixes the block structure. Which nodes a block's matrix builds is
decided here, at run time, from .github/blocks.json and the registry state that
`glbx graph --format=json --check-built` reports. A block's matrix holds its
nodes that are not yet built. Already-built nodes never become jobs, and a block
left with no nodes is absent from the output, so build.yml skips its job.

Each matrix entry is {k: node Key, n: group key (the job name shown in the UI),
r: runner label from runners.json, a: arch}. build-node.yml takes the entry as
one JSON input. The output is one compact JSON object mapping each block job id
to that job's whole strategy, {"fail-fast": false, "matrix": {"include":
[entries]}}. build.yml sets `strategy:` to that single expression, which keeps
each block job at a minimum of YAML nodes (GitHub caps a workflow file at 50000).

With --block ID (replan, used only after an upstream failure) just that block is
computed, and a node is kept only if every direct dependency is built. A node
whose dependency failed, was blocked itself, or did not reproduce is dropped and
listed in the step summary, instead of turning into a doomed build.

The node sets of blocks.json and the graphs must match exactly. A mismatch means
blocks.json is stale, and the script fails: building from it would silently skip
the nodes it does not know.

With --max-parallel N each block's strategy gets a max-parallel share of N, so
that roughly N matrix entries run at once across the whole run (see below).

Usage:
  plan-matrix.py --blocks .github/blocks.json --runners .github/runners.json \\
      [--block ID] [--max-parallel N] ARCH=GRAPH.json [ARCH=GRAPH.json ...]
"""

import argparse
import json
import os
import sys


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--blocks", required=True)
    ap.add_argument("--runners", required=True)
    ap.add_argument("--block", help="replan only this block id, dropping nodes with unbuilt deps")
    ap.add_argument("--max-parallel", type=int, default=0,
                    help="approximate cap on concurrently running entries (0: no cap)")
    ap.add_argument("graphs", nargs="+", metavar="ARCH=GRAPH.json")
    args = ap.parse_args()

    with open(args.blocks) as f:
        blocks = json.load(f)
    with open(args.runners) as f:
        runners = json.load(f)
    graphs = {}
    for spec in args.graphs:
        arch, _, path = spec.partition("=")
        with open(path) as f:
            graphs[arch] = json.load(f)

    out, summary, stale = {}, [], False
    depth_of, total = {}, {}  # block id -> depth; depth -> unbuilt entries at that depth
    for a in blocks["arches"]:
        arch = a["arch"]
        ids = [f"{a['id']}{i}" for i in range(len(a["blocks"]))]
        if args.block and args.block not in ids:
            continue
        g = graphs.get(arch)
        if g is None:
            sys.exit(f"plan-matrix: no graph given for arch {arch}")
        built = g.get("builtStatus")
        if built is None:
            sys.exit(f"plan-matrix: graph for {arch} has no builtStatus (run with --check-built)")
        group = {n["key"]: n["groupKey"] for n in g["nodes"]}
        listed = {k for b in a["blocks"] for k in b["nodes"]}
        if listed != set(group):
            stale = True
            for k in sorted(set(group) - listed):
                print(f"::error::{k} is in the graph but not in blocks.json", file=sys.stderr)
            for k in sorted(listed - set(group)):
                print(f"::error::{k} is in blocks.json but not in the graph", file=sys.stderr)
            continue
        preds = {}
        for e in g["edges"]:
            preds.setdefault(e["to"], []).append(e["from"])
        default = runners["default"][arch]
        todo = 0
        depth = []
        for bid, b in zip(ids, a["blocks"]):
            d = 1 + max((depth[n] for n in b["needs"]), default=-1)
            depth.append(d)
            depth_of[bid] = d
            total[d] = total.get(d, 0) + sum(1 for k in b["nodes"] if built.get(k) is not True)
            if args.block and bid != args.block:
                continue
            entries = []
            for k in b["nodes"]:
                if built.get(k) is True:
                    continue
                if args.block:
                    missing = sorted(p for p in preds.get(k, []) if built.get(p) is not True)
                    if missing:
                        summary.append(f"- `{k}` blocked by unbuilt " + ", ".join(f"`{m}`" for m in missing))
                        continue
                entries.append({"k": k, "n": group[k], "r": runners["overrides"].get(k, default), "a": arch})
            todo += len(entries)
            if entries:
                out[bid] = {"fail-fast": False, "matrix": {"include": entries}}
        if not args.block:
            print(f"{arch}: {len(group) - todo} / {len(group)} nodes already built, {todo} to build",
                  file=sys.stderr)
    if stale:
        sys.exit("plan-matrix: .github/blocks.json is stale; run .github/generate-workflow.sh and commit")

    # GitHub has no global job semaphore, only a per-matrix max-parallel. So the
    # cap is approximated: blocks at the same depth of the block graph tend to
    # run together, and they share the budget in proportion to their entries
    # (at least 1 each). Neighbouring depths overlap in time and the minimum of 1
    # can exceed the budget on a depth with many blocks, so the cap is not exact.
    if args.max_parallel > 0:
        for bid, strat in out.items():
            n = len(strat["matrix"]["include"])
            mp = max(1, args.max_parallel * n // max(total[depth_of[bid]], 1))
            if mp < n:
                strat["max-parallel"] = mp

    if summary and os.environ.get("GITHUB_STEP_SUMMARY"):
        with open(os.environ["GITHUB_STEP_SUMMARY"], "a") as f:
            f.write(f"### {args.block}: skipped after upstream failure\n\n" + "\n".join(summary) + "\n")
    for line in summary:
        print(line, file=sys.stderr)
    json.dump(out, sys.stdout, separators=(",", ":"), sort_keys=True)
    sys.stdout.write("\n")


if __name__ == "__main__":
    main()
