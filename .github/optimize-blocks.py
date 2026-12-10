#!/usr/bin/env python3
"""Aggregate the glbx build graph into a budgeted set of matrix blocks.

GitHub Actions caps a workflow file at 500 KB, which one caller job per graph
node outgrows. Instead build.yml carries one matrix job per *block*: a set of
graph nodes with no dependency among them, built in parallel by one dynamic
matrix. A block starts once every block holding a dependency of any of its
nodes has finished, so batching adds false waits: a node in block B
effectively depends on every node in B's ancestor blocks, not just on its own
ancestors.

The cost of a partition is the relative growth of each node's dependency set,
summed over all nodes:

    cost = sum_n ln(1 + eff(n)) - ln(1 + native(n))

native(n) is the weight of n's true transitive ancestors, eff(n) the weight of
every node in n's ancestor blocks. The log makes it relative: a node that already
waits for 600 others hardly notices 50 more, while a node with 5 native ancestors
(e.g. the kernel behind its signing module) put behind a block of 300 grows
~50x. Weights default to 1 per node, so eff/native are ancestor counts. With
--weights, a JSON {node Key: weight} can give known-slow nodes more mass.

The partition is found by deterministic agglomerative merging. Start with one
block per node (zero cost) and repeatedly merge the valid pair of blocks with the
smallest cost increase. A merge is valid when neither block is an ancestor of the
other (otherwise the block graph would gain a cycle or a block would depend on
itself) and the merged block fits a single matrix (<= --max-block-size entries).
Merging continues while there are more blocks than --budget, and below the
budget only while a merge is free. Candidate partners for a block are its
--candidates nearest blocks by ancestor-set distance, and the cost of a popped
candidate is re-evaluated lazily against the current partition. All costs are
fixed-point integers and all ties break on block index, so the output is
byte-identical for identical input: the check-graph drift gate depends on that.

Usage:
  optimize-blocks.py --budget N [--weights w.json] ARCH=GRAPH.json [ARCH=GRAPH.json ...]

GRAPH.json is `glbx graph --format=json --arch ARCH`. The budget is the total
number of blocks across all arches. It is split between arches in proportion to
their node counts. The aggregated JSON goes to stdout.
"""

import argparse
import heapq
import json
import math
import sys

SCALE = 1_000_000


class Partition:
    def __init__(self, keys, preds, weight):
        self.keys = keys
        self.n = len(keys)
        self.preds = preds
        self.weight = weight
        self.unit = all(w == 1 for w in weight)
        self._log = {}
        order = topo_order(self.n, preds)
        nat = [0] * self.n
        for i in order:
            b = 0
            for p in preds[i]:
                b |= (1 << p) | nat[p]
            nat[i] = b
        self.native_mass = [self.mass(b) for b in nat]
        self.blk = list(range(self.n))
        self.members = {i: 1 << i for i in range(self.n)}
        self.size = {i: 1 for i in range(self.n)}
        self.recompute()

    def mass(self, bits):
        if self.unit:
            return bits.bit_count()
        m = 0
        while bits:
            low = bits & -bits
            m += self.weight[low.bit_length() - 1]
            bits ^= low
        return m

    def lg(self, mass):
        v = self._log.get(mass)
        if v is None:
            v = round(math.log1p(mass) * SCALE)
            self._log[mass] = v
        return v

    def recompute(self):
        """Derive the block graph and each block's ancestor closure.

        anc[b]   nodes in b's ancestor blocks (bitset over nodes)
        ancb[b]  b's ancestor blocks (bitset over block ids)
        mass[b]  weighted size of anc[b]
        """
        bpred = {b: set() for b in self.members}
        for i in range(self.n):
            b = self.blk[i]
            for p in self.preds[i]:
                bpred[b].add(self.blk[p])
        self.bpred = bpred
        succ = {b: [] for b in self.members}
        indeg = {}
        for b, ps in bpred.items():
            indeg[b] = len(ps)
            for p in ps:
                succ[p].append(b)
        ready = sorted(b for b, d in indeg.items() if d == 0)
        heapq.heapify(ready)
        anc, ancb, order = {}, {}, []
        while ready:
            b = heapq.heappop(ready)
            order.append(b)
            a = ab = 0
            for p in bpred[b]:
                a |= self.members[p] | anc[p]
                ab |= (1 << p) | ancb[p]
            anc[b], ancb[b] = a, ab
            for s in succ[b]:
                indeg[s] -= 1
                if indeg[s] == 0:
                    heapq.heappush(ready, s)
        if len(order) != len(self.members):
            raise SystemExit("optimize-blocks: block graph has a cycle (bug)")
        self.anc, self.ancb, self.order = anc, ancb, order
        self.bmass = {b: self.mass(a) for b, a in anc.items()}

    def cost(self):
        c = 0
        for i in range(self.n):
            c += self.lg(self.bmass[self.blk[i]]) - self.lg(self.native_mass[i])
        return c

    def valid(self, x, y, cap):
        if (self.ancb[y] >> x) & 1 or (self.ancb[x] >> y) & 1:
            return False
        return self.size[x] + self.size[y] <= cap

    def delta(self, x, y):
        """Exact cost increase of merging blocks x and y.

        The merged block inherits both ancestor sets. A strict descendant of x
        gains y and y's ancestors, a descendant of y gains x and x's ancestors.
        No other block changes, because merging adds block-graph edges only at
        the merged block.
        """
        lg, mass = self.lg, self.mass
        merged = mass(self.anc[x] | self.anc[y])
        d = self.size[x] * (lg(merged) - lg(self.bmass[x]))
        d += self.size[y] * (lg(merged) - lg(self.bmass[y]))
        gain_x = self.members[y] | self.anc[y]
        gain_y = self.members[x] | self.anc[x]
        for z, ab in self.ancb.items():
            in_x, in_y = (ab >> x) & 1, (ab >> y) & 1
            if not (in_x or in_y) or z == x or z == y:
                continue
            old = self.anc[z]
            new = old | (gain_x if in_x else 0) | (gain_y if in_y else 0)
            if new != old:
                d += self.size[z] * (lg(mass(new)) - lg(self.bmass[z]))
        return d

    def merge(self, x, y):
        moved = bits = self.members.pop(y)
        while bits:
            low = bits & -bits
            self.blk[low.bit_length() - 1] = x
            bits ^= low
        self.members[x] |= moved
        self.size[x] += self.size.pop(y)

    def nearest(self, x, k, cap):
        fx = self.anc[x] | self.members[x]
        scored = []
        for y in self.members:
            if y == x or not self.valid(x, y, cap):
                continue
            scored.append(((fx ^ (self.anc[y] | self.members[y])).bit_count(), y))
        scored.sort()
        return [y for _, y in scored[:k]]


def topo_order(n, preds):
    succ = [[] for _ in range(n)]
    indeg = [0] * n
    for t in range(n):
        indeg[t] = len(preds[t])
        for p in preds[t]:
            succ[p].append(t)
    ready = [i for i in range(n) if indeg[i] == 0]
    heapq.heapify(ready)
    out = []
    while ready:
        i = heapq.heappop(ready)
        out.append(i)
        for s in succ[i]:
            indeg[s] -= 1
            if indeg[s] == 0:
                heapq.heappush(ready, s)
    if len(out) != n:
        raise SystemExit("optimize-blocks: graph has a cycle")
    return out


def optimize(graph, budget, weights, k, cap):
    keys = sorted(n["key"] for n in graph["nodes"])
    ix = {key: i for i, key in enumerate(keys)}
    preds = [set() for _ in keys]
    for e in graph["edges"]:
        preds[ix[e["to"]]].add(ix[e["from"]])
    weight = [int(weights.get(key, 1)) for key in keys]
    part = Partition(keys, preds, weight)

    def push_candidates(heap, x):
        for y in part.nearest(x, k, cap):
            a, b = min(x, y), max(x, y)
            heapq.heappush(heap, (part.delta(a, b), a, b))

    heap = []
    for x in sorted(part.members):
        push_candidates(heap, x)
    while heap:
        d, a, b = heapq.heappop(heap)
        if a not in part.members or b not in part.members or not part.valid(a, b, cap):
            continue
        nd = part.delta(a, b)
        if heap and (nd, a, b) > heap[0]:
            heapq.heappush(heap, (nd, a, b))
            continue
        if len(part.members) <= budget and nd > 0:
            break
        part.merge(a, b)
        part.recompute()
        push_candidates(heap, a)

    # Renumber blocks in topological order (ties on the smallest member Key) and
    # keep only the transitive reduction of the block graph as needs.
    order = topo_blocks(part)
    new_id = {b: i for i, b in enumerate(order)}
    blocks = []
    for b in order:
        direct = part.bpred[b]
        implied = 0
        for p in direct:
            implied |= part.ancb[p]
        needs = sorted(new_id[p] for p in direct if not (implied >> p) & 1)
        bits, nodes = part.members[b], []
        while bits:
            low = bits & -bits
            nodes.append(keys[low.bit_length() - 1])
            bits ^= low
        blocks.append({"needs": needs, "nodes": sorted(nodes)})
    return blocks, part.cost() / SCALE


def topo_blocks(part):
    """Topological order of the blocks, ties broken on the smallest member Key."""
    keys = part.keys

    def tie(b):
        bits = part.members[b]
        return keys[(bits & -bits).bit_length() - 1]

    succ = {b: [] for b in part.members}
    indeg = {b: len(ps) for b, ps in part.bpred.items()}
    for b, ps in part.bpred.items():
        for p in ps:
            succ[p].append(b)
    ready = [(tie(b), b) for b, d in indeg.items() if d == 0]
    heapq.heapify(ready)
    out = []
    while ready:
        _, b = heapq.heappop(ready)
        out.append(b)
        for s in succ[b]:
            indeg[s] -= 1
            if indeg[s] == 0:
                heapq.heappush(ready, (tie(s), s))
    return out


def main():
    ap = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    ap.add_argument("--budget", type=int, required=True, help="total block count across all arches")
    ap.add_argument("--weights", help="JSON {node Key: integer weight}; default weight 1")
    ap.add_argument("--candidates", type=int, default=12, help="merge partners considered per block")
    ap.add_argument("--max-block-size", type=int, default=256, help="matrix entry cap per block")
    ap.add_argument("graphs", nargs="+", metavar="ARCH=GRAPH.json")
    args = ap.parse_args()

    weights = {}
    if args.weights:
        with open(args.weights) as f:
            weights = json.load(f)
    graphs = []
    for spec in args.graphs:
        arch, _, path = spec.partition("=")
        with open(path) as f:
            graphs.append((arch, json.load(f)))
    graphs.sort(key=lambda t: t[0])
    if len(graphs) > 26:
        raise SystemExit("optimize-blocks: at most 26 arches (one job-id letter each)")

    total = sum(len(g["nodes"]) for _, g in graphs)
    out = {"budget": args.budget, "arches": []}
    for idx, (arch, g) in enumerate(graphs):
        share = max(1, args.budget * len(g["nodes"]) // total)
        blocks, cost = optimize(g, share, weights, args.candidates, args.max_block_size)
        print(f"optimize-blocks: {arch}: {len(g['nodes'])} nodes -> {len(blocks)} blocks "
              f"(budget {share}), overhead {cost:.1f}", file=sys.stderr)
        out["arches"].append({"arch": arch, "id": chr(ord("a") + idx), "blocks": blocks})
    json.dump(out, sys.stdout, indent=1, sort_keys=True)
    sys.stdout.write("\n")


if __name__ == "__main__":
    main()
