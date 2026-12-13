# probe/gs-apparmor (diagnostic branch, not for merging)

`git push origin probe/gs-apparmor` runs `.github/workflows/gs-apparmor-probe.yml` on
`ubuntu-latest` (same as the glbx-ci amd64 workers) and `ubuntu-24.04`.

It fetches the exact Debian debs vim's lockfile pins for ghostscript (`probe/debs.tsv`, sha256-checked),
extracts them into a root and runs vim's `debian/rules` gs call
(`gs … -dSAFER -sDEVICE=ps2write -sOutputFile=debian/tmplogo.ps runtime/vimlogo.eps`) under:

- A: chroot / pivot_root in an unprivileged userns, with the runner's default sysctls
- B: the same with `kernel.apparmor_restrict_unprivileged_userns=0` (as the glbx-ci workers set it)
- C: a glbx-like two-range idmap (newuidmap), running as uid 1000
- D: strace of the exact call
- E/F: Ubuntu's own gs on the host, and Debian's gs on the host without namespaces

Each case prints the AppArmor label gs itself runs under, and also tries a copy of the gs binary at
another path (that rules a path-attached profile in or out). The kernel log is checked for
AppArmor denials after every section.

Results go to the job summary (`RESULT` lines); the full log and strace are uploaded as artifacts.
