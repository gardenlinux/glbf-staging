#!/bin/bash
# Probe: why does Debian's ghostscript fail with
#   "Could not open the file debian/tmplogo.ps" / "Unable to open the initial device"
# inside glbx build containers on GitHub runners, while the identical .debs work elsewhere?
# Hypotheses: (a) a host AppArmor profile attached to the path /usr/bin/gs,
#             (b) SAFER path handling (realpath/getcwd) behaving differently on the runner kernel.
# Nothing here builds anything; it extracts the exact pinned debs (vim's lockfile closure of
# ghostscript) and runs the exact debian/rules gs call under several namespace setups.
set +e
P=$(cd "$(dirname "$0")" && pwd)
W=${RUNNER_TEMP:-/tmp}/gsprobe
R=$W/root
mkdir -p "$W/debs" "$R"

sec() { echo; echo "################ $* ################"; }

sec "host"
uname -a; cat /etc/os-release | grep -E '^(PRETTY_NAME|VERSION_ID)='
echo "nproc=$(nproc)"; free -h | head -2; df -h / "$W" | tail -n +1
for s in kernel.apparmor_restrict_unprivileged_userns kernel.apparmor_restrict_unprivileged_unconfined user.max_user_namespaces kernel.unprivileged_userns_clone kernel.yama.ptrace_scope; do
  echo "$s = $(sysctl -n $s 2>&1)"; done
echo "my label: $(cat /proc/self/attr/current 2>&1)"
unshare --version; id

sec "apparmor"
sudo aa-status 2>&1 | head -15
echo "-- loaded profiles mentioning gs/ghostscript/userns:"
sudo cat /sys/kernel/security/apparmor/profiles 2>&1 | grep -i -E 'gs|ghost|userns|unpriv' | head -40
echo "-- /etc/apparmor.d files whose attachment could match /usr/bin/gs:"
sudo grep -l -E '/usr/bin/(gs|ghostscript)\b|/usr/bin/gs\*|@\{bin\}/gs|profile +gs\b|ghostscript' -r /etc/apparmor.d 2>/dev/null | head -20
for f in $(sudo grep -l -E '/usr/bin/(gs|ghostscript)\b|@\{bin\}/gs|profile +gs\b|ghostscript' -r /etc/apparmor.d 2>/dev/null | head -5); do
  echo "------ $f"; sudo sed -n '1,80p' "$f"; done
echo "-- profiles count: $(sudo cat /sys/kernel/security/apparmor/profiles 2>/dev/null | wc -l)"

sec "fetch pinned debs"
fails=0
while IFS=$'\t' read -r name sha urls; do
  f="$W/debs/$name.deb"; ok=0
  for u in $urls; do
    curl -fsSL --retry 3 --retry-delay 2 -o "$f" "$u" && echo "$sha  $f" | sha256sum -c --quiet - 2>/dev/null && { ok=1; break; }
  done
  [ $ok = 1 ] || { echo "FETCH FAIL $name"; fails=$((fails+1)); }
done < "$P/debs.tsv"
echo "fetched $(ls "$W/debs" | wc -l) debs, $fails failures"

sec "build root"
for d in "$W"/debs/*.deb; do dpkg-deb -x "$d" "$R"; done
mkdir -p "$R/proc" "$R/tmp" "$R/dev" "$R/src/vim/debian" "$R/src/vim/runtime"
cp "$P/vimlogo.eps" "$R/src/vim/runtime/"; cp "$P/inner.sh" "$R/probe-inner.sh"; chmod +x "$R/probe-inner.sh"
chmod 1777 "$R/tmp"; chmod 777 "$R/src" "$R/src/vim" "$R/src/vim/debian"
ls -la "$R/usr/bin/gs"; du -sh "$R" | cut -f1

# --- namespace runners -------------------------------------------------------
chroot_run() { # label, extra unshare args
  timeout 180 unshare $2 -m -p -f bash -c "
    mount -t proc proc '$R/proc' && mount -t tmpfs tmpfs '$R/tmp' && chmod 1777 '$R/tmp' || echo 'MOUNT FAIL'
    exec /usr/sbin/chroot '$R' /bin/bash /probe-inner.sh '$1' $3" 2>&1
}
pivot_run() { # label, extra unshare args, [as-uid]   -- mirrors glbx (pivot_root into the build root)
  local asuid="$3"
  timeout 180 unshare $2 -m -p -f bash -c "
    set -e
    mount --make-rprivate /
    mount --bind '$R' '$R'
    mount -t proc proc '$R/proc'
    mount -t tmpfs -o mode=1777 tmpfs '$R/tmp'
    mount --rbind /dev '$R/dev'
    cd '$R'; mkdir -p .oldroot; /usr/sbin/pivot_root . .oldroot; cd /; /usr/bin/umount -l /.oldroot
    set +e
    if [ -n '$asuid' ]; then exec /usr/bin/setpriv --reuid=$asuid --regid=$asuid --clear-groups /bin/bash /probe-inner.sh '$1'
    else exec /bin/bash /probe-inner.sh '$1'; fi" 2>&1
}
dmesg_mark() { sudo dmesg -c > /dev/null 2>&1; }
dmesg_show() { echo "-- kernel log since last mark (apparmor/denied):"; sudo dmesg 2>/dev/null | grep -i -E 'apparmor|denied|audit' | tail -30; }

sec "A: runner default sysctl ($(sysctl -n kernel.apparmor_restrict_unprivileged_userns 2>/dev/null))"
dmesg_mark
chroot_run "A-chroot-uid0" "-r"
pivot_run  "A-pivot-uid0"  "-r"
dmesg_show

sec "B: like the glbx-ci workers (restrict_unprivileged_userns=0)"
sudo sysctl -w kernel.apparmor_restrict_unprivileged_userns=0
dmesg_mark
chroot_run "B-chroot-uid0" "-r"
pivot_run  "B-pivot-uid0"  "-r"
dmesg_show

sec "C: glbx-like 2-range idmap, build runs as uid 1000 (newuidmap)"
sudo apt-get install -y -qq uidmap strace ghostscript > /dev/null 2>&1; echo "apt rc=$?"
u=$(id -un); sudo sed -i "/^$u:/d" /etc/subuid /etc/subgid
echo "$u:200000:1000000" | sudo tee -a /etc/subuid /etc/subgid > /dev/null
MAP="--map-root-user --map-users=1:200000:65535 --map-groups=1:200000:65535"
timeout 20 unshare $MAP bash -c 'echo "idmap inside: $(cat /proc/self/uid_map | tr -s " " | tr "\n" ";")"' 2>&1
dmesg_mark
pivot_run "C-pivot-uid1000" "$MAP" 1000
pivot_run "C-pivot-uid0"    "$MAP"
dmesg_show

sec "D: strace of the exact call (pivot, uid0) — file syscalls of gs only"
dmesg_mark
timeout 240 strace -f -qq -e trace=%file,openat,openat2,getcwd -e signal=none -o "$W/strace.log" \
  bash -c "$(declare -f pivot_run); R='$R'; pivot_run D-strace '-r'" > "$W/strace-run.out" 2>&1
if grep -q RESULT "$W/strace-run.out"; then grep RESULT "$W/strace-run.out" | head -3; else tail -20 "$W/strace-run.out"; fi
echo "-- strace lines touching out.ps / getcwd / EACCES / EPERM / ENOENT on writes:"
grep -E 'out\.ps|/gs_|getcwd|EACCES|EPERM|EROFS' "$W/strace.log" | grep -v -E 'locale|gconv|\.so' | head -40
dmesg_show

sec "E: host (Ubuntu) ghostscript, same command, no namespaces"
mkdir -p "$W/host/debian" "$W/host/runtime"; cp "$P/vimlogo.eps" "$W/host/runtime/"; cd "$W/host"
gs --version
echo "host gs label: $(gs -q -dNOSAFER -dNODISPLAY -dBATCH -c '(/proc/self/attr/current) (r) file 200 string readstring pop print quit' 2>&1)"
gs -sDefaultCMYKProfile=ps_cmyk.icc -sOutputICCProfile=ps_rgb.icc -dSAFER -dEPSCrop -dBATCH -dNOPAUSE -q \
  -sDEVICE=ps2write -sOutputFile=debian/tmplogo.ps runtime/vimlogo.eps; echo "RESULT [E-host-ubuntu-gs] exact rc=$?"
cd - > /dev/null
dmesg_show

sec "F: debian gs from the extracted root run directly on the host (LD_LIBRARY_PATH, no ns)"
cd "$R/src/vim"
GS_LIB="$R/usr/share/ghostscript/10.08.0/Resource/Init:$R/usr/share/ghostscript/10.08.0/lib:$R/var/lib/ghostscript/fonts:$R/usr/share/ghostscript/fonts" \
  "$R/usr/lib64/ld-linux-x86-64.so.2" --library-path "$R/usr/lib/x86_64-linux-gnu" "$R/usr/bin/gs" -sDefaultCMYKProfile=ps_cmyk.icc -sOutputICCProfile=ps_rgb.icc -dSAFER -dEPSCrop -dBATCH -dNOPAUSE -q \
  -sDEVICE=ps2write -sOutputFile=debian/host-out.ps runtime/vimlogo.eps; echo "RESULT [F-debian-gs-on-host] exact rc=$?"
cd - > /dev/null
dmesg_show

