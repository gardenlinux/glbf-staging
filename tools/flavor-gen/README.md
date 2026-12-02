# Flavor rootfs manifest generator

Generates `rootfs-<cname>.yml` for each distinct amd64 `build:true` flavor in GL
`flavors.yaml`, mirroring the feature-resolved package set.

## Pipeline

1. **`glresolve.py`** — pure-stdlib port of GL `builder/parse_features` (feature DAG
   include-closure + lexicographic exclude removal) + `configure.chroot` pkg logic
   (union pkg.include − union pkg.exclude, with `bash eval` expansion of `$arch` etc.).
   Usage: `glresolve.py <features-dir> <feat1,feat2,...> <arch> {pkgs|features}`.

2. **`buildbinmap.py`** — builds `binmap.json`: GL binary-package name → the
   `source:binary` pair we install-prove. Derived from the install-PROVEN manifests
   (rootfs-extra/base/deps/min/initrd — NOT the generated flavor files), plus explicit
   GL-name aliases (rng-tools→rng-tools5, sosreport→sos, systemd-timesyncd) and the
   kernel-meta cheat (both `linux-image-cloud-amd64` and `linux-image-amd64` → the one
   versioned cloud kernel we build).

3. **`genflavors.py`** — resolves each flavor, maps GL names via binmap, prepends the
   debootstrap-essential BASE_SKELETON (base-files … systemd; GL installs these via
   bootstrap, not pkg.include, but a standalone `rootfs:<flavor>` build needs them —
   e.g. base-files ships /etc/nsswitch.conf, without which libnss-systemd's postinst
   fails), and writes `rootfs-<cname>.yml` + `flavor-coverage.json`. Container (OCI)
   targets get no base skeleton; the empty `container` and file-curated `bare` targets
   are skipped.

## Regenerate

```
python3 -I /tmp/buildbinmap.py     # or tools/flavor-gen/buildbinmap.py (fix paths)
python3 -I /tmp/genflavors.py
```

Scripts currently hardcode absolute paths (`/home/admin/...`, `/tmp/binmap.json`).
Kept as-is for reproducibility of this session's output; parameterize before reuse
elsewhere.

## Caveats

- **Kernel cheat**: one versioned cloud kernel for every flavor. The 12 metal flavors
  ask for `linux-image-amd64` (metal) and get the cloud kernel + a DISCLAIMER header.
- **Coverage** is measured over GL-feature packages only (base skeleton excluded).
- Flavor manifests are proven buildable (gcp/metal/fips rootfs builds green); the
  `source:binary` pairs come only from install-proven non-flavor manifests.
