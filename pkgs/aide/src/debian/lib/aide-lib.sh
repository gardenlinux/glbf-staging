# aide-lib.sh - code shared by dailyaidecheck and aideupdate
#
# Copyright (C) 2000-2005 Mike Markley
# Copyright (C) 2006-2026 Marc Haber
# Copyright (C) 2010-2021 Hannes von Haugwitz
# This program is free software; you can redistribute it and/or
# modify it under the terms of the GNU General Public License as
# published by the Free Software Foundation; either version 2 of the
# License, or (at your option) any later version.
#
# This program is distributed in the hope that it will be useful, but
# WITHOUT ANY WARRANTY; without even the implied warranty of
# MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE. See the GNU
# General Public License for more details.
#
# This file is meant to be sourced, never executed. It only defines
# functions: it does not set shell options, traps or umask, and none of its
# functions read the caller's variables. Everything a function needs is
# passed as an argument, the results are written to stdout, to a file named
# by the caller or (for aide_conf_db_paths) to the AIDE_DB_* variables.
#
# Callers are expected to check AIDE_LIB_API after sourcing. It is raised
# whenever a function's interface changes incompatibly.

# shellcheck disable=SC2034  # variables set here are for the sourcing script
AIDE_LIB_API=1

# Suffix of the staging file next to a database, see aide_stage_db. Callers
# set it to a stable value so that the file can be excluded in aide.conf.
AIDE_TMP_SUFFIX="${AIDE_TMP_SUFFIX:-.aide-lib.tmp}"

# --- messages ---------------------------------------------------------------

aide_info() {
    printf >&2 "INFO: %s\n" "$*"
}

aide_err() {
    printf >&2 "ERR: %s\n" "$*"
}

# aide_banner TEXT: loud message on stderr, with figlet if it is installed
aide_banner() {
    printf >&2 "===========\n%s\n===========\n" "$*"
    if command -v figlet >/dev/null; then
        figlet >&2 "$*"
    fi
}

# aide_frame: read lines from stdin, write them centered in a box of stars.
# Lines that do not fit are passed through unchanged.
aide_frame() {
    local width=78
    local stars spaces line pad out
    printf -v stars "%*s" "$((width+1))" ""
    stars="${stars// /*}"
    printf -v spaces "%*s" "$((width+1))" ""
    printf "%s\n" "${stars:1:$width}"
    while read -r line ; do
        if [ "${#line}" -gt "$((width-2))" ]; then
            printf "%s\n" "$line"
            continue
        fi
        pad=$(( (width-2-${#line})/2 ))
        out="${spaces:0:$pad}$line$spaces"
        printf "*%s*\n" "${out:0:$((width-2))}"
    done
    printf "%s\n" "${stars:1:$width}"
}

# --- aide.conf and dpkg.cfg -------------------------------------------------

# aide_conf_path CONFIG KEYS: print the path of the first
#   KEY = file:/some/path
# line in CONFIG whose KEY matches KEYS (an ERE alternation without groups,
# for example "database_in|database"). Prints nothing if there is none.
aide_conf_path() {
    sed -n -E "/^($2)[[:space:]]*=[[:space:]]*file:\\//{s/^($2)[[:space:]]*=[[:space:]]*file:(\\/.*[^[:space:]]).*\$/\\2/;p;q;}" "$1"
}

# aide_conf_db_paths CONFIG: set AIDE_DB_IN and AIDE_DB_OUT (empty if
# aide.conf does not name a file: database). "database" is the pre-0.16 name
# of "database_in".
aide_conf_db_paths() {
    # shellcheck disable=SC2034  # read by the caller
    AIDE_DB_IN="$(aide_conf_path "$1" 'database_in|database')"
    # shellcheck disable=SC2034  # read by the caller
    AIDE_DB_OUT="$(aide_conf_path "$1" 'database_out')"
}

# aide_conf_grouped CONFIG: print "false" if aide.conf turns grouped reports
# off, "true" otherwise
aide_conf_grouped() {
    if grep -qE "^(report_)?grouped[[:space:]]*=[[:space:]]*(no|false)[[:space:]]*\$" "$1"; then
        echo false
    else
        echo true
    fi
}

# aide_db_date FILE: print the modification time of FILE as
# "YYYY-MM-DD HH:MM:SS" in local time, the format used by dpkg.log. Prints
# nothing if FILE does not exist.
aide_db_date() {
    if [ -f "$1" ]; then
        stat -c %y "$1" | sed -e "s/\\..*//"
    fi
}

# aide_dpkg_log: print the name of the dpkg log file. dpkg itself treats the
# last "log" setting as the effective one. Stock Debian only has the setting
# commented out, in which case dpkg logs to /var/log/dpkg.log.
aide_dpkg_log() {
    local log
    log="$(cat /etc/dpkg/dpkg.cfg /etc/dpkg/dpkg.cfg.d/* 2>/dev/null |
        sed -n -E 's/^log[[:space:]=]+([^[:space:]].*[^[:space:]]|[^[:space:]])[[:space:]]*$/\1/p' |
        tail -n 1)" || true
    echo "${log:-/var/log/dpkg.log}"
}

# --- package update filtering -----------------------------------------------

# aide_pkg_files DBDATE ACTIONS DPKGLOG FILELIST PKGSLIST
#
# Find out which files were touched by dpkg since DBDATE. ACTIONS is an ERE
# alternation of dpkg.log actions, for example "install|upgrade".
#   FILELIST receives, one per line, every file of every matching package
#            that is still installed, plus the package's dpkg info files.
#            Both files are truncated first, never appended to.
#   PKGSLIST receives one "package (action)" line per package and action.
#
# The file lists are read from dpkg's info directory (the same files
# "dpkg-query --listfiles" reads) instead of running dpkg-query once per
# package, which takes a few ms per package and adds up to many seconds after
# a distribution upgrade. A package is installed if it has a .list file.
aide_pkg_files() {
    local dbdate="$1" actions="$2" dpkglog="$3" filelist="$4" pkgslist="$5"
    local infodir="/var/lib/dpkg/info"
    local pkg action base nullglob
    local -a lists=() infofiles=()
    local -A installed=()

    : >| "$filelist"
    : >| "$pkgslist"

    nullglob="$(shopt -p nullglob || true)"   # exits 1 if the option is off
    shopt -s nullglob

    # dpkg.log lines look like "2026-10-01 06:25:01 upgrade pkg:amd64 old new".
    # A package that was upgraded repeatedly is only looked up once.
    while read -r pkg action; do
        if [ -z "${installed[$pkg]+x}" ]; then
            installed[$pkg]=0
            base="$infodir/$pkg"
            if ! [ -f "$base.list" ]; then
                # not multiarch-qualified in dpkg's database
                base="$infodir/${pkg%:*}"
            fi
            if [ -f "$base.list" ]; then
                installed[$pkg]=1
                lists+=("$base.list")
                infofiles+=("$base".*)
            fi
        fi
        if [ "${installed[$pkg]}" = 1 ]; then
            printf "%s (%s)\n" "$pkg" "$action" >> "$pkgslist"
        fi
    done < <(awk -v d="$dbdate" -v a="$actions" '
        NF == 6 && $3 ~ ("^(" a ")$") && ($1 " " $2) > d {
            k = $4 " " $3
            if (!(k in seen)) {
                seen[k] = 1
                print $4, $3
            }
        }' "$dpkglog")

    eval "$nullglob"

    if [ "${#lists[@]}" -gt 0 ]; then
        printf "%s\0" "${lists[@]}" | xargs -0 cat |
            sed -e "/^\$/d" -e "/\\/\\./d" >> "$filelist"
        printf "%s\n" "${infofiles[@]}" >> "$filelist"
    fi
}

# aide_filter_report REPORT OUT GROUPED FILELIST PKGSLIST
#
# Read an AIDE report and write a copy to OUT in which every added, removed
# or changed entry whose path is listed in FILELIST is left out. The result
# consists of
#   - the report header up to and including "Total number of entries:",
#   - new added/removed/changed counters showing how many entries were
#     filtered,
#   - the contents of PKGSLIST,
#   - the entries that were not filtered, grouped by kind if GROUPED is
#     "true", in a single section otherwise,
#   - the "The attributes of the (uncompressed) database(s):" trailer.
# The "Detailed information about changes" section is dropped.
#
# Returns non-zero (and OUT must not be used) if REPORT does not look like an
# AIDE report. The program uses no regex intervals and no gawk extensions so
# that it runs on mawk, which is Debian's default awk.
aide_filter_report() {
    local report="$1" out="$2" grouped="$3" filelist="$4" pkgslist="$5"

    awk -v grouped="$grouped" -v pf="$filelist" -v pk="$pkgslist" '
    function head(a, r, c,    n, l) {
        if (a > 0) l[++n] = "Added"
        if (r > 0) l[++n] = (n ? "removed" : "Removed")
        if (c > 0) l[++n] = (n ? "changed" : "Changed")
        if (n == 1) return l[1]
        if (n == 2) return l[1] " and " l[2]
        return l[1] ", " l[2] " and " l[3]
    }
    function sep(name, cnt) {
        printf "\n---------------------------------------------------\n%s entries (filtered: %s):\n---------------------------------------------------\n\n", name, cnt
    }
    function dump(b,    i) {
        for (i = 1; i <= nb[b]; i++) print bucket[b, i]
    }
    BEGIN {
        # 16 or more attribute characters, built without {16,}
        cls = "[ :l<>=bpugamcinCAHXSEF.+-]"
        re = "^[fdLDBFs?!]"
        for (i = 0; i < 16; i++) re = re cls
        re = re cls "*: "
    }
    FILENAME == pf { inpkg[$0] = 1; next }
    FILENAME == pk { pkgs[++npkgs] = $0; next }
    !seen_total {
        print
        if ($0 ~ /^  Total number of entries:/) seen_total = 1
        next
    }
    /^The attributes of the \(uncompressed\) database\(s\):$/ { trailer = 1 }
    trailer { tail[++ntail] = $0; next }
    /^Detailed information about changes/ { detail = 1 }
    detail { next }
    {
        if ($0 ~ /^(changed|removed|added): /) {
            t = substr($0, 1, index($0, ":") - 1)
            path = substr($0, length(t) + 3)
            kind = (t == "added") ? "A" : ((t == "removed") ? "R" : "C")
        } else if (match($0, re)) {
            path = substr($0, RLENGTH + 1)
            attr = substr($0, 2, RLENGTH - 3)
            kind = "C"
            if (substr($0, 1, 1) != "!") {
                if (attr !~ /[^+]/) kind = "A"
                else if (attr !~ /[^-]/) kind = "R"
            }
        } else {
            next
        }
        total[kind]++
        if (!(path in inpkg)) {
            kept[kind]++
            b = (grouped == "true") ? kind : "C"
            bucket[b, ++nb[b]] = $0
        }
    }
    END {
        if (!seen_total) exit 3
        nA = kept["A"] + 0; nR = kept["R"] + 0; nC = kept["C"] + 0
        fA = total["A"] - nA; fR = total["R"] - nR; fC = total["C"] - nC
        printf "  %s entries:\t\t%s\t(filtered: %s)\n", "Added", nA, fA
        printf "  %s entries:\t\t%s\t(filtered: %s)\n", "Removed", nR, fR
        printf "  %s entries:\t\t%s\t(filtered: %s)\n", "Changed", nC, fC
        printf "\nThe following package changes were detected and were filtered from this mail:\n"
        for (i = 1; i <= npkgs; i++) print pkgs[i]
        if (nA == 0 && nR == 0 && nC == 0) {
            printf "\nAIDE detected no changes after filtering package changes.\n\n"
        } else {
            if (nb["A"] > 0) { sep("Added", fA); dump("A") }
            if (nb["R"] > 0) { sep("Removed", fR); dump("R") }
            if (nb["C"] > 0) {
                if (grouped == "true") sep("Changed", fC)
                else sep(head(nA, nR, nC), fA + fR + fC)
                dump("C")
            }
        }
        printf "\n---------------------------------------------------\n"
        for (i = 1; i <= ntail; i++) print tail[i]
    }' "$filelist" "$pkgslist" "$report" >| "$out"
}

# --- database handling ------------------------------------------------------

# aide_sha512_b64 FILE: base64 encoded SHA512 of the uncompressed contents
# of FILE (compressed or not), the way AIDE reports database checksums
aide_sha512_b64() {
    (
        set -o pipefail
        gzip --decompress --stdout --force -- "$1" | openssl sha512 -binary | openssl base64 -A
    )
}

# aide_log_checksum REPORT DBFILE: print the SHA512 that AIDE reported for
# DBFILE in REPORT (base64, whitespace removed). Prints nothing if the
# report has none.
aide_log_checksum() {
    awk -v f="$2" '$0 == f { on = 1 } on { print } on && /^$/ { on = 0 }' "$1" |
        sed -n '/^[[:space:]]\+SHA512[[:space:]]\+: \(.*\)/{s//\1/;N;N;s/[[:space:]]\+//g;p;}'
}

# aide_stage_db SRC DST: copy SRC to a fresh file next to DST, give it
# DST's permissions (and owner, if allowed to) and print its name.
# The caller moves it into place with mv, or removes it. Staging first
# means the file that gets checked is the file that gets installed, and
# that a full disk cannot leave a truncated database behind.
aide_stage_db() {
    local src="$1" dst="$2" tmp
    tmp="${dst}${AIDE_TMP_SUFFIX}"
    rm -f -- "$tmp" || return 1
    if ! cp -- "$src" "$tmp"; then
        rm -f -- "$tmp"
        return 1
    fi
    if [ -e "$dst" ]; then
        chmod --reference="$dst" -- "$tmp" || true
        chown --reference="$dst" -- "$tmp" 2>/dev/null || true
    fi
    printf "%s\n" "$tmp"
}

# aide_copy_db_atomic SRC DST: replace DST by a copy of SRC, all or nothing
aide_copy_db_atomic() {
    local staged
    staged="$(aide_stage_db "$1" "$2")" || return 1
    if ! mv -f -- "$staged" "$2"; then
        rm -f -- "$staged"
        return 1
    fi
}

# vim: tabstop=4 shiftwidth=4 expandtab
# end of file
