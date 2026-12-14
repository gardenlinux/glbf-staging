#!/usr/bin/env python3
"""Generate per-flavor rootfs-<cname>.yml files mirroring GL flavor package sets.

For each distinct (target, featureset) build:true flavor in flavors.yaml, and for
each of its architectures among ARCHES:
  - resolve features (glresolve) for that arch, get GL pkg list
  - map each GL binary name -> source:binary we build (binmap.json)
then emit rootfs-<cname>.yml with the installable subset: an entry shipped on
every arch in ARCHES is written plain, one shipped on only some is written with
a glbx architecture qualifier (`src:bin [amd64]`). A flavor GL builds on only
some arches therefore has every entry qualified, and glbx does not create the
variant on the others. Coverage (have / dropped, per arch) goes to
flavor-coverage.json.

Usage: GL_DIR=<gardenlinux checkout> genflavors.py   (run buildbinmap.py first)
"""
import os, sys, json, subprocess, re

HERE = os.path.dirname(os.path.abspath(__file__))
GLDIR = os.environ.get("GL_DIR") or sys.exit("set GL_DIR to a gardenlinux checkout")
STAGING = os.path.dirname(os.path.dirname(HERE))
RESOLVE = os.path.join(HERE, "glresolve.py")
BINMAP = json.load(open(os.path.join(HERE, "binmap.json")))
COVERAGE = os.path.join(HERE, "flavor-coverage.json")

# The architectures glbx builds every rootfs variant for.
ARCHES = ["amd64", "arm64"]

# Debootstrap-essential base skeleton. GL's `base` feature installs these via
# debootstrap/bootstrap, NOT via pkg.include, so the resolver never emits them — but a
# standalone rootfs:<flavor> build needs them (e.g. base-files ships /etc/nsswitch.conf,
# without which libnss-systemd's postinst fails). Same proven set rootfs-extra hardcodes.
BASE_SKELETON = [
    "base-files:base-files", "base-passwd:base-passwd", "coreutils:coreutils",
    "glibc:libc-bin", "bash:bash", "dpkg:dpkg", "grep:grep", "mawk:mawk", "sed:sed",
    "diffutils:diffutils", "findutils:findutils", "hostname:hostname",
    "util-linux:mount", "util-linux:util-linux", "util-linux:login",
    "systemd:systemd", "systemd:systemd-sysv", "systemd:udev",
]

# minimal yaml list reader for flavors.yaml (targets[].name, flavors[].{features,arch,build})
def load_flavors(path):
    import ast
    targets = []
    cur_t = None
    cur_fl = None
    state = None  # 'features'
    for raw in open(path):
        line = raw.rstrip("\n")
        if not line.strip() or line.lstrip().startswith("#"):
            continue
        ind = len(line) - len(line.lstrip())
        s = line.strip()
        if s.startswith("- name:"):
            cur_t = {"name": s.split(":",1)[1].strip(), "flavors": []}
            targets.append(cur_t)
            state=None; continue
        if s == "- features:" or (s.startswith("- features:")):
            cur_fl = {"features": [], "arch": None, "build": False}
            cur_t["flavors"].append(cur_fl)
            state="features"; continue
        if s.startswith("- ") and state=="features" and ind >= 10:
            cur_fl["features"].append(s[2:].strip()); continue
        m = re.match(r'^([a-z_-]+):\s*(.*)$', s)
        if m and cur_fl is not None:
            k,v = m.group(1), m.group(2).strip()
            if k=="arch": cur_fl["arch"]=v; state=None
            elif k=="build": cur_fl["build"]=(v=="true")
            elif k=="features": state="features"
            else: state=None
    return targets

def cname(target, features):
    # GL cname: platform/elements sorted + flags (_x) glued. Approx: target first,
    # then non-flag features sorted, then flags sorted. Join non-flags with '-',
    # flags appended with their leading _.
    nonflags = sorted([f for f in features if not f.startswith("_")])
    flags = sorted([f for f in features if f.startswith("_")])
    parts = [target] + [f for f in nonflags]
    s = "-".join(parts)
    for fl in flags:
        s += fl  # flag already has leading _
    return s

def source_builds_on(src, arch, _cache={}):
    """Whether our source package src can be built on arch, from its debian/control.
    A source whose arch-specific binaries all exclude arch (e.g. syslinux: amd64 i386
    x32) cannot be built there, so not even its Architecture: all binaries (isolinux)
    exist on that arch, although GL's per-arch feature resolution may list them.
    Sources with only Architecture: all binaries build anywhere."""
    if src not in _cache:
        archs = set()
        ctl = os.path.join(STAGING, "pkgs", src, "src", "debian", "control")
        if os.path.exists(ctl):
            for line in open(ctl):
                if line.startswith("Architecture:"):
                    archs |= set(line.split(":", 1)[1].split())
        _cache[src] = archs - {"all"}
    archs = _cache[src]
    if not archs:
        return True
    return bool(archs & {"any", "linux-any", arch, f"any-{arch}", f"linux-{arch}"})

def qualified(pair, arches):
    """A rootfs entry for pair, qualified unless it ships on every arch."""
    if set(arches) == set(ARCHES):
        return pair
    return f"{pair} [{' '.join(a for a in ARCHES if a in arches)}]"

def main():
    targets = load_flavors(f"{GLDIR}/flavors.yaml")
    seen = {}
    for t in targets:
        for fl in t["flavors"]:
            if not fl.get("build") or fl.get("arch") not in ARCHES:
                continue
            seen.setdefault((t["name"], tuple(fl["features"])), set()).add(fl["arch"])
    print(f"distinct build flavors: {len(seen)}")
    coverage = {}
    for (target, feats), flavor_arches in sorted(seen.items()):
        # `bare` targets have no feature dir (file-curated); skip entirely.
        if target == "bare":
            continue
        all_feats = [target] + list(feats)
        featarg = ",".join(all_feats)
        cn = cname(target, feats)
        # Container (OCI) targets have NO debootstrap base — just the feature pkgs.
        is_container = (target == "container")
        base = [] if is_container else BASE_SKELETON
        per_arch = {}  # arch -> {"pkgs", "have", "missing"}
        for arch in [a for a in ARCHES if a in flavor_arches]:
            try:
                out = subprocess.check_output(
                    ["python3", "-I", RESOLVE, f"{GLDIR}/features", featarg, arch, "pkgs"],
                    stderr=subprocess.STDOUT, text=True)
            except subprocess.CalledProcessError as e:
                print(f"  RESOLVE FAIL {target} {feats} {arch}: {e.output.strip().splitlines()[-1]}")
                continue
            pkgs = [p for p in out.splitlines() if p.strip()]
            have, missing = [], []
            for p in pkgs:
                if p in BINMAP and source_builds_on(BINMAP[p].split(":")[0], arch):
                    have.append(BINMAP[p])  # full source:binary pair
                else:
                    missing.append(p)
            per_arch[arch] = {"pkgs": pkgs, "have": set(have), "missing": sorted(missing)}
        if not per_arch:
            continue
        # kernel cheat: metal flavors ask for linux-image-<arch> but we substitute our
        # cloud kernel (we build only the versioned cloud image for every flavor).
        metal_cheat = any(f"linux-image-{a}" in v["pkgs"] for a, v in per_arch.items())
        # coverage is measured over GL-feature pkgs only (have/missing); the base
        # skeleton is bootstrap-implicit and counted separately.
        coverage[cn] = {"target": target, "features": list(feats), "arches": {
            a: {"total": len(v["pkgs"]), "have": sorted(v["have"]),
                "missing": v["missing"], "metal_kernel_cheat": f"linux-image-{a}" in v["pkgs"]}
            for a, v in per_arch.items()}}
        # Final shipped set per arch = debootstrap base skeleton + resolved pairs.
        shipped = {a: set(base) | v["have"] for a, v in per_arch.items()}
        pair_arches = {}
        for a, pairs in shipped.items():
            for sb in pairs:
                pair_arches.setdefault(sb, set()).add(a)
        # Skip empty manifests (e.g. bare `container` with 0 feature pkgs) — glbx
        # rejects empty rootfs-*.yml and it would break every build.
        if not pair_arches:
            print(f"  {cn}: 0 pkgs — skipped (no manifest)")
            continue
        # write rootfs file
        fn = f"{STAGING}/rootfs-{cn}.yml"
        with open(fn, "w") as f:
            f.write(f"# Auto-generated: GL flavor {cn} (target={target}, features={feats})\n")
            for a, v in per_arch.items():
                f.write(f"# {a}: GL wants {len(v['pkgs'])} feature pkgs; we ship {len(v['have'])}, drop {len(v['missing'])}.\n")
            if base:
                f.write(f"# Plus the debootstrap base skeleton ({len(base)} essential pairs).\n")
            if metal_cheat:
                f.write("# DISCLAIMER: metal flavor — GL asks linux-image-<arch> (metal kernel);\n")
                f.write("# we substitute the versioned CLOUD kernel we build for all images.\n")
            for a, v in per_arch.items():
                f.write(f"# Dropped on {a} (not yet built): {', '.join(v['missing'])}\n")
            f.write("packages:\n")
            for sb in sorted(pair_arches):
                f.write(f"  - {qualified(sb, pair_arches[sb])}\n")
        # Shared per-instance-state cleanup (ssh host keys, machine-id, nvme/iscsi ids,
        # install logs ...) for reproducible flavor rootfs. Containers have no shell to
        # run conf.d scripts, so they get none.
        link = f"{STAGING}/rootfs-{cn}.conf.d"
        if os.path.islink(link):
            os.unlink(link)
        if not is_container:
            os.symlink("rootfs-flavor.conf.d", link)
        print(f"  {cn}: " + ", ".join(f"{a} {len(v['have'])}/{len(v['pkgs'])}" for a, v in per_arch.items())
              + f" feature + {len(base)} base  -> rootfs-{cn}.yml")
    json.dump(coverage, open(COVERAGE, "w"), indent=1)
    print(f"coverage -> {COVERAGE}")

if __name__ == "__main__":
    main()
