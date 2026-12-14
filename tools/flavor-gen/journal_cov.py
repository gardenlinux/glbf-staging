"""Rewrite the journal's "Flavor rootfs coverage" section from tools/flavor-gen/flavor-coverage.json.

Coverage is per arch (amd64, arm64): each flavor lists, per arch it is built for, the GL
feature packages (total), the ones we ship (have) and the ones dropped (missing).
Usage: python3 -I tools/flavor-gen/journal_cov.py [path/to/PACKAGE-JOURNAL.md]
(default: the journal in the project root, i.e. two levels above the glbf-staging checkout).
"""
import collections, datetime, json, os, sys

HERE = os.path.dirname(os.path.abspath(__file__))
STAGING = os.path.dirname(os.path.dirname(HERE))
JOURNAL = sys.argv[1] if len(sys.argv) > 1 else os.path.join(os.path.dirname(STAGING), "PACKAGE-JOURNAL.md")
ARCHES = ["amd64", "arm64"]

cov = json.load(open(os.path.join(HERE, "flavor-coverage.json")))
s = open(JOURNAL).read()
START, END = "## Flavor coverage\n", "\n# GL feature → package coverage table"
a = s.index(START); b = s.index(END)
sec = s[a:b]
head = sec[:sec.index("\n| Flavor (cname)")]  # keep the hand-written intro paragraph
head = head.split("\n**")[0].rstrip("\n") + "\n\n"
rows = []; per = {x: {"have": 0, "tot": 0, "n": 0, "covs": []} for x in ARCHES}
missing = {x: collections.Counter() for x in ARCHES}; metal = 0
for cn, v in sorted(cov.items()):
    cells = []
    if any(av.get("metal_kernel_cheat") for av in v["arches"].values()):
        metal += 1
    for x in ARCHES:
        av = v["arches"].get(x)
        if not av or av["total"] == 0:
            cells.append("—"); continue
        t, h = av["total"], len(set(av["have"])); c = round(100 * h / t)
        per[x]["have"] += h; per[x]["tot"] += t; per[x]["n"] += 1; per[x]["covs"].append(c)
        missing[x].update(av["missing"])
        cells.append(f"{h}/{t} ({c}%)")
    rows.append(f"| `{cn}` | {' | '.join(cells)} |")

def summ(x):
    p = per[x]
    return (f"{x}: {p['n']} flavors, {p['have']}/{p['tot']} slots ({100 * p['have'] / p['tot']:.1f}%), "
            f"best {max(p['covs'])}%, worst {min(p['covs'])}%")

out = head + "\n".join([
    f"**{len(cov)} flavor manifests · " + " · ".join(summ(x) for x in ARCHES)
    + f"** ({metal} carry the metal-kernel disclaimer). Regenerated {datetime.date.today()}.", "",
    "| Flavor (cname) | " + " | ".join(ARCHES) + " |", "|---|" + "---:|" * len(ARCHES), *rows, "",
    "Missing packages (flavor count per arch): " + ", ".join(
        f"`{pkg}` " + "/".join(str(missing[x][pkg]) for x in ARCHES)
        for pkg in sorted(set().union(*missing.values()), key=lambda q: (-sum(missing[x][q] for x in ARCHES), q))) + ".",
]) + "\n"
s = s[:a] + out + s[b:]; open(JOURNAL, "w").write(s)
for x in ARCHES:
    print(summ(x), missing[x].most_common(4))
