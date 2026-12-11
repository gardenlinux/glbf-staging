#!/usr/bin/env python3
"""Pure-stdlib reimplementation of GL builder/parse_features feature resolution
+ configure.chroot pkg.include/pkg.exclude application. No networkx/pyyaml.

Faithful to:
  - builder/parse_features filter_graph(): transitive include-closure, then
    iterative exclude removal in lexicographical_topological_sort order,
    one exclude per pass (recomputing closure each time).
  - configure.chroot: union pkg.include across resolved features, union
    pkg.exclude, process lines (strip comments/blank, $arch eval), final =
    include - exclude (sorted).
"""
import os, re, sys, glob

FEATURE_DIR = sys.argv[1] if len(sys.argv) > 1 else "features"

# ---- minimal YAML reader for info.yaml (only needs type + features.include/exclude) ----
def load_info(path):
    """Parse the tiny subset of YAML used by info.yaml."""
    typ = None
    inc, exc = [], []
    cur = None            # None | 'include' | 'exclude'
    in_features = False
    for raw in open(path):
        line = raw.rstrip("\n")
        if not line.strip() or line.lstrip().startswith("#"):
            continue
        stripped = line.strip()
        # strip inline comments (yaml #) — not inside quotes (info.yaml has none)
        if "#" in stripped:
            stripped = stripped.split("#", 1)[0].rstrip()
        if not stripped:
            continue
        indent = len(line) - len(line.lstrip())
        if stripped.startswith("- "):
            item = stripped[2:].strip().strip('"\'')
            if cur == "include":
                inc.append(item)
            elif cur == "exclude":
                exc.append(item)
            continue
        # key: value  OR  key:
        m = re.match(r'^([A-Za-z0-9_]+):\s*(.*)$', stripped)
        if not m:
            continue
        key, val = m.group(1), m.group(2).strip()
        if indent == 0:
            in_features = (key == "features")
            cur = None
            if key == "type":
                typ = val.strip('"\'')
        elif in_features and key in ("include", "exclude"):
            cur = key
            # inline list form `include: [a, b]`
            if val.startswith("["):
                items = [x.strip().strip('"\'') for x in val.strip("[]").split(",") if x.strip()]
                (inc if key == "include" else exc).extend(items)
                cur = None
        else:
            cur = None
    return typ, inc, exc

def read_features(feature_dir):
    nodes = {}   # name -> {'type':..., 'include':[...], 'exclude':[...]}
    for info in glob.glob(f"{feature_dir}/*/info.yaml"):
        name = os.path.basename(os.path.dirname(info))
        typ, inc, exc = load_info(info)
        nodes[name] = {"type": typ, "include": inc, "exclude": exc}
    # validate refs
    for n, d in nodes.items():
        for ref in d["include"] + d["exclude"]:
            assert ref in nodes, f"feature {n} references {ref} but features/{ref}/info.yaml missing"
    return nodes

def include_descendants(nodes, start):
    """All nodes reachable via include edges from the start set (incl. start)."""
    seen = set(start)
    stack = list(start)
    while stack:
        n = stack.pop()
        for ref in nodes[n]["include"]:
            if ref not in seen:
                seen.add(ref)
                stack.append(ref)
    return seen

def topo_sorted(nodes, subset):
    """Lexicographical topological sort over include+exclude edges within subset.
    Matches networkx.lexicographical_topological_sort (edge u->v means u before v)."""
    # build edges u->v for include and exclude, restricted to subset
    succ = {n: set() for n in subset}
    indeg = {n: 0 for n in subset}
    for u in subset:
        for v in nodes[u]["include"] + nodes[u]["exclude"]:
            if v in subset and v not in succ[u]:
                succ[u].add(v)
    for u in subset:
        for v in succ[u]:
            indeg[v] += 1
    import heapq
    ready = [n for n in subset if indeg[n] == 0]
    heapq.heapify(ready)
    order = []
    while ready:
        n = heapq.heappop(ready)
        order.append(n)
        for v in sorted(succ[n]):
            indeg[v] -= 1
            if indeg[v] == 0:
                heapq.heappush(ready, v)
    return order

def filter_graph(nodes, feature_set):
    """Port of parse_features.filter_graph (excludes applied one at a time)."""
    feature_set = set(feature_set)
    # all nodes present initially (subgraph_view starts with everything)
    universe = set(nodes.keys())
    filter_set = universe
    while True:
        include_set = set(feature_set)
        for f in feature_set:
            include_set |= include_descendants(nodes, {f})
        # intersect include-closure with current filter_set (removed excludes stay removed)
        include_set &= filter_set
        filter_set = include_set
        # find excludes: for each node in topo order (over current filter_set), its exclude successors
        exclude_list = []
        for node in topo_sorted(nodes, filter_set):
            for ex in nodes[node]["exclude"]:
                if ex in filter_set:
                    exclude_list.append(ex)
        if not exclude_list:
            break
        exclude = exclude_list[0]
        assert exclude not in feature_set, f"excluding explicitly included feature {exclude}"
        filter_set.remove(exclude)
    return filter_set

def resolved_feature_order(nodes, resolved):
    """configure.chroot iterates features in the sorted (reverse) order parse_features
    emits for `features`: reverse-topo, prefixed by type (platform<element<flag).
    For pkg union order is irrelevant (we sort+comm), so just return the set."""
    return resolved

# ---- pkg.include / pkg.exclude application (configure.chroot) ----
def process_pkg_line(line, arch):
    # configure.chroot does: eval "echo $line" with PATH="" and $arch set.
    # Faithfully emulate with bash so $(if [ $arch = amd64 ]; then echo x; fi)
    # and comments behave exactly as in the real build.
    import subprocess
    s = line.rstrip("\n")
    if not s.strip():
        return None
    try:
        out = subprocess.run(
            ["bash", "-c", f'arch={arch}; eval "echo {s}"'],
            capture_output=True, text=True, timeout=5)
        return out.stdout.strip() or None
    except Exception:
        return None

def collect_pkgs(nodes, resolved, arch, feature_dir):
    inc, exc = set(), set()
    for feat in resolved:
        fi = f"{feature_dir}/{feat}/pkg.include"
        fe = f"{feature_dir}/{feat}/pkg.exclude"
        if os.path.exists(fi):
            for ln in open(fi):
                p = process_pkg_line(ln, arch)
                if p:
                    for tok in p.split():
                        inc.add(tok)
        if os.path.exists(fe):
            for ln in open(fe):
                p = process_pkg_line(ln, arch)
                if p:
                    for tok in p.split():
                        exc.add(tok)
    final = sorted(inc - exc)
    return final, sorted(inc), sorted(exc)

if __name__ == "__main__":
    # usage: resolve.py FEATURE_DIR feat1,feat2,... arch
    feats = set(x for x in sys.argv[2].split(",") if x)
    arch = sys.argv[3] if len(sys.argv) > 3 else "amd64"
    nodes = read_features(FEATURE_DIR)
    for f in feats:
        assert f in nodes, f"feature {f} not found"
    resolved = filter_graph(nodes, feats)
    mode = sys.argv[4] if len(sys.argv) > 4 else "pkgs"
    if mode == "features":
        print(",".join(sorted(resolved)))
    else:
        final, inc, exc = collect_pkgs(nodes, resolved, arch, FEATURE_DIR)
        print("\n".join(final))
