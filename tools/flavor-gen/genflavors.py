#!/usr/bin/env python3
"""Generate per-flavor rootfs-<cname>.yml files mirroring GL flavor package sets.

For each distinct (target, featureset) amd64 build:true flavor in flavors.yaml:
  - resolve features (glresolve), get GL pkg list
  - map each GL binary name -> source:binary we build (binmap.json)
  - emit rootfs-<cname>.yml with the installable subset
  - record coverage (have / dropped) per flavor into /tmp/flavor-coverage.json
"""
import os, sys, json, subprocess, re

GLDIR = "/home/admin/project-glbf-massive-pkg-extravaganza/gardenlinux"
STAGING = "/home/admin/project-glbf-massive-pkg-extravaganza/glbf-staging"
RESOLVE = "/tmp/glresolve.py"
BINMAP = json.load(open("/tmp/binmap.json"))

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

def main():
    targets = load_flavors(f"{GLDIR}/flavors.yaml")
    seen = {}
    for t in targets:
        for fl in t["flavors"]:
            if not fl.get("build") or fl.get("arch") != "amd64":
                continue
            key = (t["name"], tuple(fl["features"]))
            if key in seen:
                continue
            seen[key] = True
    print(f"distinct amd64 build flavors: {len(seen)}")
    coverage = {}
    for (target, feats) in sorted(seen):
        # `bare` targets have no feature dir (file-curated); skip entirely.
        if target == "bare":
            continue
        all_feats = [target] + list(feats)
        featarg = ",".join(all_feats)
        # resolve pkgs
        try:
            out = subprocess.check_output(
                ["python3", RESOLVE, f"{GLDIR}/features", featarg, "amd64", "pkgs"],
                stderr=subprocess.STDOUT, text=True)
        except subprocess.CalledProcessError as e:
            print(f"  RESOLVE FAIL {target} {feats}: {e.output.strip().splitlines()[-1]}")
            continue
        pkgs = [p for p in out.splitlines() if p.strip()]
        have, missing = [], []
        for p in pkgs:
            if p in BINMAP:
                have.append(BINMAP[p])  # full source:binary pair
            else:
                missing.append(p)
        cn = cname(target, feats)
        # kernel cheat: metal flavors ask for linux-image-amd64 but we substitute our
        # cloud kernel (we build only the versioned cloud image for every flavor).
        metal_cheat = "linux-image-amd64" in pkgs
        # coverage is measured over GL-feature pkgs only (have/missing); the base
        # skeleton is bootstrap-implicit and counted separately.
        coverage[cn] = {"target": target, "features": list(feats),
                        "total": len(pkgs), "have": sorted(set(have)),
                        "missing": sorted(missing), "metal_kernel_cheat": metal_cheat}
        # Final shipped set = debootstrap base skeleton + resolved GL-feature pairs.
        # Container (OCI) targets have NO debootstrap base — just the feature pkgs.
        is_container = (target == "container")
        base = [] if is_container else BASE_SKELETON
        shipped = sorted(set(base) | set(have))
        # Skip empty manifests (e.g. bare `container` with 0 feature pkgs) — glbx
        # rejects empty rootfs-*.yml and it would break every build.
        if not shipped:
            print(f"  {cn}: 0 pkgs — skipped (no manifest)")
            continue
        # write rootfs file
        fn = f"{STAGING}/rootfs-{cn}.yml"
        with open(fn, "w") as f:
            f.write(f"# Auto-generated: GL flavor {cn} (target={target}, features={feats})\n")
            f.write(f"# GL wants {len(pkgs)} feature pkgs; we ship {len(set(have))}, drop {len(missing)}.\n")
            if base:
                f.write(f"# Plus the debootstrap base skeleton ({len(base)} essential pairs).\n")
            if metal_cheat:
                f.write("# DISCLAIMER: metal flavor — GL asks linux-image-amd64 (metal kernel);\n")
                f.write("# we substitute the versioned CLOUD kernel we build for all images.\n")
            f.write(f"# Dropped (not yet built): {', '.join(missing)}\n")
            f.write("packages:\n")
            for sb in shipped:
                f.write(f"  - {sb}\n")
        print(f"  {cn}: {len(set(have))}/{len(pkgs)} feature + {len(base)} base  -> rootfs-{cn}.yml")
    json.dump(coverage, open("/tmp/flavor-coverage.json","w"), indent=1)
    print("coverage -> /tmp/flavor-coverage.json")

if __name__ == "__main__":
    main()
