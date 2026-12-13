#!/usr/bin/env python3
"""Build binmap.json: GL binary-package name -> source:binary we install-prove.

Source of truth = the install-PROVEN (built AND installed into a rootfs we build)
source:binary pairs across our non-flavor rootfs manifests. GL feature pkg lists use
Debian *binary* names, so we key by binary name -> "source:binary".

Plus explicit GL-name aliases where GL's requested name differs from the binary we
ship, and the kernel-meta cheat (map the Debian kernel metas to the single versioned
cloud kernel we actually build for every image).
"""
import re, json, glob, os

HERE = os.path.dirname(os.path.abspath(__file__))
STAGING = os.path.dirname(os.path.dirname(HERE))
BINMAP = os.path.join(HERE, "binmap.json")

# Non-flavor, install-proven manifests. rootfs-extra is the broad test bed; base/deps/
# min/initrd are the real image skeleton. Flavor files (generated) are NOT proof.
PROVEN_MANIFESTS = ["rootfs-extra.yml", "rootfs-base.yml", "rootfs-deps.yml",
                    "rootfs-min.yml", "rootfs-initrd.yml"]

def proven_pairs():
    pairs = set()
    for fn in PROVEN_MANIFESTS:
        p = os.path.join(STAGING, fn)
        if not os.path.exists(p):
            continue
        for ln in open(p):
            # An optional trailing glbx architecture qualifier ([amd64]) is
            # ignored: GL feature names are concrete per arch already, so an
            # arch-specific binary simply maps under its own name.
            m = re.match(r'^\s*-\s+([\w.+-]+):([\w.+-]+)\s*(\[[^]]*\])?\s*$', ln)
            if m:
                pairs.add((m.group(1), m.group(2)))
    return pairs

def main():
    pairs = proven_pairs()
    binmap = {}
    for src, binr in pairs:
        # GL keys by binary name; skip the versioned kernel binary (handled via cheat)
        if "+unreleased" in binr:
            continue
        binmap[binr] = f"{src}:{binr}"

    # --- explicit GL-name -> source:binary aliases (GL asks X, we ship Y) ---
    aliases = {
        "rng-tools": "rng-tools:rng-tools5",     # GL rng-tools, we build rng-tools5
        "dnsutils": "bind9:bind9-dnsutils",      # bind9-dnsutils Provides: dnsutils
        "dracut-live": "dracut:dracut-core",     # merged into dracut-core (Provides: dracut-live, 109-10)
        "sosreport": "sos:sos",                  # GL sosreport, Debian source 'sos'
        "systemd-timesyncd": "systemd:systemd-timesyncd",
    }
    for gl, sb in aliases.items():
        src, binr = sb.split(":")
        if (src, binr) in pairs:
            binmap[gl] = sb
        else:
            print(f"  WARN alias {gl}->{sb}: pair not install-proven, skipping")

    # systemd-timesyncd: proven buildable+installable in isolation, but kept OUT of
    # rootfs-extra because it Conflicts with chrony (also in the test bed). Forced in.
    binmap["systemd-timesyncd"] = "systemd:systemd-timesyncd"

    # --- kernel-meta cheat: GL image metas -> the versioned cloud kernel we build ---
    # We build ONE kernel per arch (linux:linux-image-7.3+unreleased-cloud-<arch>) and
    # install it in every image via rootfs-base. The Debian metas below are wrappers glbx's
    # debian-kernel pkg_type does not emit; we satisfy the feature by substituting our
    # cloud kernel for ALL flavors (incl. metal). Flavors relying on a metal meta carry a
    # "cloud kernel substituted for metal" disclaimer (emitted by genflavors).
    # GL names are resolved per arch ($arch already expanded), so each arch's metas
    # map to that arch's kernel.
    for arch in ["amd64", "arm64"]:
        kernel = f"linux:linux-image-7.3+unreleased-cloud-{arch}"
        for km in [f"linux-image-cloud-{arch}", f"linux-image-{arch}"]:
            binmap[km] = kernel

    json.dump(binmap, open(BINMAP, "w"), indent=1, sort_keys=True)
    print(f"binmap: {len(binmap)} keys -> {BINMAP}")
    # report the newly relevant ones
    for k in ["ignition","google-guest-agent","google-compute-engine-oslogin","tgt",
              "sg3-utils","libsgutils2-1.48","libconfig-general-perl","sosreport",
              "containerd","runc","dracut","linux-image-cloud-amd64","linux-image-amd64"]:
        print(f"  {k:32} -> {binmap.get(k,'<MISSING>')}")

if __name__ == "__main__":
    main()
