#!/bin/bash
# Runs INSIDE the extracted Debian build-deps root (after chroot or pivot_root).
# Tries the exact vim debian/rules ghostscript call plus variants that isolate
# SAFER path handling vs. a path-attached (AppArmor) confinement of /usr/bin/gs.
set +e
mode="$1"
cd /src/vim || exit 99
echo "== inner [$mode] uid=$(id -u) gid=$(id -g) cwd=$(pwd) root-inode=$(stat -c %i /)"
echo "   shell label: $(cat /proc/self/attr/current 2>&1)"
echo "   apparmor label (new api): $(cat /proc/self/attr/apparmor/current 2>&1)"

GSARGS=(-sDefaultCMYKProfile=ps_cmyk.icc -sOutputICCProfile=ps_rgb.icc -dEPSCrop -dBATCH -dNOPAUSE -q)

run() { # name, binary, args...
  local name="$1" bin="$2"; shift 2
  rm -f debian/out.ps /tmp/out.ps
  out=$("$bin" "$@" 2>&1); rc=$?
  res=FAIL; [ $rc -eq 0 ] && res=PASS
  printf 'RESULT [%s] %-44s rc=%-3s %s\n' "$mode" "$name" "$rc" "$res"
  [ $rc -ne 0 ] && echo "$out" | sed 's/^/      | /' | head -8
}

# what label does gs itself run under? (NOSAFER so it may read /proc)
lbl=$(/usr/bin/gs -q -dNOSAFER -dNODISPLAY -dBATCH -c '(/proc/self/attr/current) (r) file 200 string readstring pop print quit' 2>&1)
echo "   gs process label: $lbl"

run "exact (SAFER, rel OutputFile)"       /usr/bin/gs "${GSARGS[@]}" -dSAFER   -sDEVICE=ps2write -sOutputFile=debian/out.ps runtime/vimlogo.eps
run "SAFER abs OutputFile"                /usr/bin/gs "${GSARGS[@]}" -dSAFER   -sDEVICE=ps2write -sOutputFile=/src/vim/debian/out.ps runtime/vimlogo.eps
run "SAFER ./rel OutputFile"              /usr/bin/gs "${GSARGS[@]}" -dSAFER   -sDEVICE=ps2write -sOutputFile=./debian/out.ps runtime/vimlogo.eps
run "SAFER OutputFile in /tmp"            /usr/bin/gs "${GSARGS[@]}" -dSAFER   -sDEVICE=ps2write -sOutputFile=/tmp/out.ps runtime/vimlogo.eps
run "NOSAFER rel OutputFile"              /usr/bin/gs "${GSARGS[@]}" -dNOSAFER -sDEVICE=ps2write -sOutputFile=debian/out.ps runtime/vimlogo.eps
run "SAFER pdfwrite rel"                  /usr/bin/gs "${GSARGS[@]}" -dSAFER   -sDEVICE=pdfwrite -sOutputFile=debian/out.ps runtime/vimlogo.eps
# same binary under a different path: a path-attached AppArmor profile would not match
cp /usr/bin/gs /tmp/gs-copy 2>/dev/null || cp /usr/bin/gs /src/gs-copy
gscopy=/tmp/gs-copy; [ -x $gscopy ] || gscopy=/src/gs-copy
run "COPY of gs at $gscopy (exact args)"  $gscopy      "${GSARGS[@]}" -dSAFER   -sDEVICE=ps2write -sOutputFile=debian/out.ps runtime/vimlogo.eps
# plain write sanity check from the shell in the same dir
( : > debian/shell-write-test ) 2>/dev/null && echo "RESULT [$mode] shell write to debian/                      PASS" || echo "RESULT [$mode] shell write to debian/                      FAIL"
rm -f debian/shell-write-test
# realpath / getcwd sanity (SAFER path reduction depends on these)
echo "   realpath debian/out.ps -> $(realpath -m debian/out.ps 2>&1)   getcwd -> $(/bin/pwd -P 2>&1)"
