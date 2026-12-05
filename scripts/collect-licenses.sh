#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-2.0-or-later
#
# collect-licenses.sh - licence texts, notices and the list of source packages for exactly what the linker
# put into mbdyn.exe (archives.txt of scripts/linked-archives.sh, made from the linker map).
#
# For every archive from the MSYS2 prefix: the package that owns it (pacman -Qo), its version, base package,
# SPDX licence field and licence files (pacman -Ql .../share/licenses/), plus the licence folder named after
# the archive when a sibling package of the same base installs it (libquadmath.a is in the gcc package, its
# LGPL text in the libquadmath package). MBDyn's own archives (relative paths) are covered by its COPYING.
#
# Nothing is assumed about a licence: it is read from the packages. SuiteSparse ships one LICENSE file with
# a section per component ("==> AMD/Doc/License.txt <=="), so it is judged per linked component, all
# sections of that component; a component without a section must have an SPDX line in its installed header.
#
# An archive listed in the install manifest of a library built from source (MBDYN_LOCAL_BUILD, the
# suitesparse.local of scripts/build-suitesparse.sh) is taken from that build instead: licence texts from
# its source tree, judged per component in the same way, its verified source tarball as the source.
#
# Fails when (MBDyn is GPL-2.0-only):
#   - an archive belongs to no package and no local build, or a package has no licence text;
#   - a linked component is only under GPL-3.0 or LGPL-3.0 (no version-2 option) without the GCC Runtime
#     Library Exception, or under Apache-2.0 or another licence known to conflict with GPL-2.0-only;
#   - a licence is not on the list of known GPL-2.0-compatible licences (classify_one), or a SuiteSparse
#     section cannot be classified: it needs a review;
#   unless that exact component and licence are listed in licenses/accepted.txt (status and reason).
#
# Usage: scripts/collect-licenses.sh ARCHIVES MBDYN_SRC DEST SOURCES
#   ARCHIVES   archives.txt from scripts/linked-archives.sh
#   MBDYN_SRC  the MBDyn source tree (for COPYING)
#   DEST       gets licenses/ and THIRD-PARTY-NOTICES.txt
#   SOURCES    written: one line per source package, tab-separated: base, version, URL, packages, release
#              asset name, local file (empty: make-release.sh downloads the URL)
#
# Environment: MBDYN_LOCAL_BUILD (see above). For tests: MBDYN_ROOT (default /ucrt64), MBDYN_PACMAN
# (default pacman), MBDYN_PACMAN_DB (default /var/lib/pacman/local), MBDYN_ACCEPTED (default
# licenses/accepted.txt beside this script's folder).

set -euo pipefail

die() { echo "collect-licenses: $*" >&2; exit 1; }
[ $# -eq 4 ] || die "usage: $0 ARCHIVES MBDYN_SRC DEST SOURCES"
ARCHIVES=$1; MBDYN_SRC=$2; DEST=$3; SOURCES=$4
[ -f "$ARCHIVES" ] || die "archives list not found: $ARCHIVES"
[ -f "$MBDYN_SRC/COPYING" ] || die "MBDyn COPYING not found in $MBDYN_SRC"

HERE=$(cd "$(dirname "$0")/.." && pwd)
ROOT=${MBDYN_ROOT:-/ucrt64}
PACMAN=${MBDYN_PACMAN:-pacman}
PDB=${MBDYN_PACMAN_DB:-/var/lib/pacman/local}
ACCEPTED=${MBDYN_ACCEPTED:-$HERE/licenses/accepted.txt}
PKG_PREFIX=mingw-w64-ucrt-x86_64-
MIRROR=https://mirror.msys2.org/mingw/sources

mkdir -p "$DEST/licenses"
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT

to_unix() { # Windows path from the linker map -> MSYS path, ../ collapsed
    local p=$1
    command -v cygpath >/dev/null && p=$(cygpath -u "$p")
    realpath -m "$p"
}
short() { local s=${1#"$PKG_PREFIX"}; echo "$s"; }
base_of() { # base package from the local pacman database
    local d
    d=$(ls -d "$PDB/$1-"[0-9]* 2>/dev/null | head -n 1)
    [ -n "$d" ] && [ -f "$d/desc" ] || { echo "$1"; return; }
    awk '/^%BASE%$/ { getline; print; exit }' "$d/desc"
}
info_field() { "$PACMAN" -Qi "$1" | sed -n "s/^$2 *: *//p" | head -n 1; }

declare -A ACC=()       # "component|licence" -> status and reason
if [ -f "$ACCEPTED" ]; then
    while IFS=$'\t' read -r comp lic status reason; do
        case "$comp" in ''|'#'*) continue ;; esac
        ACC["$comp|$lic"]="$status: $reason"
    done < "$ACCEPTED"
fi
problems=()
accepted_used=()
judge() { # component licence -> ok, or recorded as a problem / accepted exception
    local comp=$1 lic=$2 key why
    case "$lic" in
        bad:*|unknown:*)
            why=; [ "${lic%%:*}" = unknown ] && why=" (not on the list of known licences: review it)"
            lic=${lic#*:}; key="$comp|$lic"
            if [ -n "${ACC[$key]+x}" ]; then accepted_used+=("$comp ($lic) - ${ACC[$key]}")
            else problems+=("$comp: $lic$why"); fi ;;
    esac
}

# One SPDX licence (no AND/OR) -> ok, bad (known to conflict with GPL-2.0-only) or unknown. Only licences on
# the list are passed; anything else needs a review (licenses/accepted.txt), so a new or unusual licence
# can never slip through.
classify_one() {
    local l=$1
    case "$l" in
        *" WITH GCC-exception-"*) echo ok ;;                 # GCC runtime: GPL-3.0 with the runtime exception
        GFDL-*) echo ok ;;                                   # documentation, not linked
        GPL-2.0|GPL-2.0-only|GPL-2.0-or-later|GPL-2.0+) echo ok ;;
        LGPL-2.0*|LGPL-2.1|LGPL-2.1-only|LGPL-2.1-or-later|LGPL-2.1+) echo ok ;;
        BSD-2-Clause|BSD-3-Clause|BSD-3-clause|MIT|MIT-0|X11|ISC|Zlib|BSL-1.0|ZPL-2.0|ZPL-2.1) echo ok ;;
        CC0-1.0|Unlicense|Public-Domain|LicenseRef-Public-Domain) echo ok ;;
        Apache-*|GPL-3.0*|LGPL-3.0*|AGPL-*|SSPL-*|EPL-*|CDDL-*|MPL-1.*) echo bad ;;
        *) echo unknown ;;
    esac
}

# SPDX expression of a package (not SuiteSparse): every AND-term must be combinable with GPL-2.0-only; a
# term "A OR B" is when one of its alternatives is. Prints one ok:/bad:/unknown: line per AND-term.
classify_spdx() {
    local term alt r best out=()
    while IFS= read -r term; do
        term=$(sed 's/^ *//; s/ *$//; s/^spdx://; s/^(//; s/)$//' <<< "$term")
        [ -n "$term" ] || continue
        best=unknown
        while IFS= read -r alt; do
            alt=$(sed 's/^ *(* *//; s/ *)* *$//' <<< "$alt")
            r=$(classify_one "$alt")
            if [ "$r" = ok ]; then best=ok; break; fi
            [ "$r" = bad ] && best=bad
        done < <(sed 's/ OR /\n/g' <<< "$term")
        out+=("$best:$term")
    done < <(sed 's/ AND /\n/g' <<< "$1")
    printf '%s\n' "${out[@]}"
}

# a SuiteSparse LICENSE section -> licence
classify_section() {
    local f=$1
    if grep -q -i 'Apache' "$f"; then echo "bad:Apache-2.0"
    elif grep -q 'Lesser General Public' "$f"; then
        # "version 2" may end a line ("...; either version 2" / "of the License"), as in CHOLMOD's texts
        if grep -q -E 'version 2(\.1)?([ ,]|$)' "$f"; then echo "ok:LGPL-2.1-or-later"
        elif grep -q 'version 3' "$f"; then echo "bad:LGPL-3.0"
        else echo "bad:unclassified LGPL"; fi
    elif grep -q 'General Public License' "$f"; then
        if grep -q -E 'version 2([ ,]|$)' "$f"; then echo "ok:GPL-2.0-or-later"
        elif grep -q 'version 3' "$f"; then echo "bad:GPL-3.0"
        else echo "bad:unclassified GPL"; fi
    elif grep -q -i 'BSD' "$f"; then echo "ok:BSD"
    elif grep -q -i 'licensed separately' "$f"; then echo "ok:no licence of its own (see the module sections)"
    else echo "bad:unclassified"; fi
}
declare -A SS_COMP=([libumfpack.a]=UMFPACK [libcholmod.a]=CHOLMOD [libklu.a]=KLU [libbtf.a]=BTF
                    [libamd.a]=AMD [libcamd.a]=CAMD [libcolamd.a]=COLAMD [libccolamd.a]=CCOLAMD
                    [libsuitesparseconfig.a]=SuiteSparse_config)

# SuiteSparse: judge every linked component by its sections of the LICENSE file; adds to notices.
# Usage: judge_suitesparse LICENSE HEADER_DIR ARCHIVE...
judge_suitesparse() {
    local lf=$1 hdir=$2 ss a comp secs sec lic h r
    shift 2
    [ -f "$lf" ] || die "SuiteSparse LICENSE not found: $lf"
    ss=$(mktemp -d "$WORK/ss.XXXXXX")
    # One file per "==> name <==" section. An indented marker is a section nested in the last top-level
    # one: SuiteSparse 7.14 writes CHOLMOD's module licences as "    ==> Check/License.txt <==" under
    # "==> CHOLMOD/Doc/License.txt <=="; such a name gets the component in front (CHOLMOD/Check/...).
    awk -v dir="$ss" '
         match($0, /==> *[^ ]+ *<==/) { name = $0; sub(/^.*==> */, "", name); sub(/ *<==.*$/, "", name)
                                         if ($0 !~ /^[ \t]+==>/) { comp = name; sub(/\/.*$/, "", comp) }
                                         else if (comp != "" && index(name, comp "/") != 1) name = comp "/" name
                                         gsub(/[\/ ]/, "#", name); out = dir "/" name; next }
         out != "" { print > out }' "$lf"
    for a in "$@"; do
        comp=${SS_COMP[$a]:-}
        [ -n "$comp" ] || die "SuiteSparse archive $a has no known component; add it to SS_COMP"
        secs=$(ls "$ss" | grep "^$comp#" || true)
        if [ -n "$secs" ]; then
            for sec in $secs; do
                # a heading with no text, only the nested sections after it (CHOLMOD/Doc/License.txt)
                if ! grep -q '[[:alnum:]]' "$ss/$sec" && [ "$(wc -w <<< "$secs")" -gt 1 ]; then
                    notices+=("    $comp: ${sec//#//}: heading only; the module sections follow")
                    continue
                fi
                lic=$(classify_section "$ss/$sec")
                judge "SuiteSparse/${sec//#//}" "$lic"
                notices+=("    $comp: ${sec//#//}: ${lic#*:}")
            done
        else  # no section: the SPDX line of the component's installed header
            h="$hdir/$comp.h"
            [ -f "$h" ] && grep -q -i 'SPDX-License-Identifier' "$h" ||
                die "SuiteSparse component $comp: no LICENSE section and no SPDX line in $h"
            lic=$(grep -m1 -o -i -E 'SPDX-License-Identifier: *[^ */]+' "$h" | sed 's/.*: *//')
            mkdir -p "$DEST/licenses/suitesparse"
            sed -n '1,/\*\/\|^[^\/]/p' "$h" | head -n 40 > "$DEST/licenses/suitesparse/$comp-header.txt"
            case "$lic" in BSD*|bsd*|LGPL-2*|GPL-2*) r="ok:$lic" ;; *) r="bad:$lic" ;; esac
            judge "SuiteSparse/$comp" "$r"
            notices+=("    $comp: no LICENSE section; header $(basename "$h"): SPDX $lic"
                      "      (header comment in licenses/suitesparse/$comp-header.txt)")
        fi
    done
}

# --- a library built from source (scripts/build-suitesparse.sh writes the descriptor) ------------------
declare -A LB=()        # descriptor: name, version, url, upstream, asset, tarball, source, manifest
declare -A LOCAL=()     # installed path (MSYS form) -> 1
if [ -n "${MBDYN_LOCAL_BUILD:-}" ]; then
    [ -f "$MBDYN_LOCAL_BUILD" ] || die "MBDYN_LOCAL_BUILD: $MBDYN_LOCAL_BUILD not found"
    while IFS=$'\t' read -r k v; do [ -n "$k" ] && LB[$k]=$v; done < "$MBDYN_LOCAL_BUILD"
    for k in name version url asset tarball source manifest; do
        [ -n "${LB[$k]:-}" ] || die "MBDYN_LOCAL_BUILD: no '$k' in $MBDYN_LOCAL_BUILD"
    done
    [ "${LB[name]}" = SuiteSparse ] || die "MBDYN_LOCAL_BUILD: only SuiteSparse is known, not ${LB[name]}"
    [ -f "${LB[manifest]}" ] || die "install manifest not found: ${LB[manifest]}"
    while IFS= read -r f; do [ -n "$f" ] && LOCAL[$(to_unix "$f")]=1; done < "${LB[manifest]}"
fi

# --- archives -> packages -------------------------------------------------------------------------------
declare -A OWN=()       # package -> archive names
mbdyn_archives=()
local_archives=()
while read -r count name path; do
    case "$count" in ''|*[!0-9]*) continue ;; esac
    if [[ $path =~ ^([A-Za-z]:|/) ]]; then
        p=$(to_unix "$path")
        if [ -n "${LOCAL[$p]+x}" ]; then local_archives+=("$name"); continue; fi
        owner=$("$PACMAN" -Qqo "$p" 2>/dev/null) || die "no package owns $p (from $path), nor a local build"
        OWN[$owner]="${OWN[$owner]:-}${OWN[$owner]:+ }$name"
    else
        mbdyn_archives+=("$name")
    fi
done < "$ARCHIVES"
[ ${#mbdyn_archives[@]} -gt 0 ] || die "no MBDyn archives in $ARCHIVES (wrong file?)"

# --- MBDyn ------------------------------------------------------------------------------------------
mkdir -p "$DEST/licenses/MBDyn"
cp "$MBDYN_SRC/COPYING" "$DEST/licenses/MBDyn/COPYING.txt"
notices=("MBDyn  (archives: ${mbdyn_archives[*]})"
         "  licence: GPL-2.0-only, licenses/MBDyn/COPYING.txt"
         "  source: mbdyn-source-<commit>.tar.gz in the same release (and the patch in mbdyn-windows-build-*.tar.gz)"
         "")
: > "$SOURCES"
declare -A SRC_PKGS=()  # "base\tversion" -> packages

# --- third-party packages ---------------------------------------------------------------------------
for owner in $(printf '%s\n' "${!OWN[@]}" | sort); do
    ver=$("$PACMAN" -Q "$owner" | awk '{ print $2 }')
    base=$(base_of "$owner")
    spdx=$(info_field "$owner" Licenses)
    url=$(info_field "$owner" URL)
    s=$(short "$owner")

    files=$("$PACMAN" -Qql "$owner" | grep '/share/licenses/' | grep -v '/$' || true)
    extra=""
    for a in ${OWN[$owner]}; do   # licence folder named after the archive, from a sibling of the same base
        d="$ROOT/share/licenses/${a%.a}"
        [ -d "$d" ] || continue
        for f in "$d"/*; do
            [ -f "$f" ] || continue
            grep -q -x -F "$f" <<< "$files" && continue
            sib=$("$PACMAN" -Qqo "$f" 2>/dev/null) || continue
            [ "$(base_of "$sib")" = "$base" ] || continue
            extra="$extra$f"$'\n'
        done
    done
    all=$(printf '%s\n%s' "$files" "$extra" | grep -v '^$' || true)
    if [ -z "$all" ] && [ -d "$HERE/licenses/$s" ]; then all=$(find "$HERE/licenses/$s" -type f | sort); fi
    [ -n "$all" ] || die "$owner ($ver) installs no licence text and licenses/$s/ has none"

    copied=()
    while IFS= read -r f; do
        rel=${f#"$ROOT/share/licenses/"}
        [ "$rel" = "$f" ] && rel="$s/$(basename "$f")"
        mkdir -p "$DEST/licenses/$(dirname "$rel")"
        cp "$f" "$DEST/licenses/$rel"
        copied+=("licenses/$rel")
    done <<< "$all"

    notices+=("$s $ver  (MSYS2 package $owner, base $base)")
    notices+=("  archives linked in: ${OWN[$owner]}")
    notices+=("  licence field: ${spdx:-none}")
    notices+=("  licence texts: ${copied[*]}")
    [ -n "$url" ] && notices+=("  upstream: $url")
    notices+=("  source: $MIRROR/$base-$ver.src.tar.zst")

    if [ "$s" = suitesparse ]; then
        # shellcheck disable=SC2086
        judge_suitesparse "$ROOT/share/licenses/suitesparse/LICENSE" "$ROOT/include/suitesparse" ${OWN[$owner]}
    else
        while IFS= read -r c; do judge "$s" "$c"; done < <(classify_spdx "$spdx")
    fi
    notices+=("")
    key="$base"$'\t'"$ver"
    SRC_PKGS[$key]="${SRC_PKGS[$key]:-}${SRC_PKGS[$key]:+ }$s"
done

# --- the library built from source ------------------------------------------------------------------
if [ ${#local_archives[@]} -gt 0 ]; then
    src=${LB[source]}
    mkdir -p "$DEST/licenses/suitesparse"
    cp "$src/LICENSE.txt" "$DEST/licenses/suitesparse/LICENSE.txt"
    copied=("licenses/suitesparse/LICENSE.txt")
    for a in "${local_archives[@]}"; do   # each linked component's own licence file, when it has one
        comp=${SS_COMP[$a]:-}
        [ -n "$comp" ] && [ -f "$src/$comp/Doc/License.txt" ] || continue
        mkdir -p "$DEST/licenses/suitesparse/$comp"
        cp "$src/$comp/Doc/License.txt" "$DEST/licenses/suitesparse/$comp/License.txt"
        copied+=("licenses/suitesparse/$comp/License.txt")
    done
    notices+=("${LB[name]} ${LB[version]}  (built from the upstream source by scripts/build-suitesparse.sh, without CHOLMOD)")
    notices+=("  archives linked in: ${local_archives[*]}")
    notices+=("  licence texts: ${copied[*]}")
    [ -n "${LB[upstream]:-}" ] && notices+=("  upstream: ${LB[upstream]}")
    notices+=("  source: ${LB[asset]} in the same release (from ${LB[url]})")
    judge_suitesparse "$src/LICENSE.txt" "$ROOT/include/suitesparse" "${local_archives[@]}"
    notices+=("")
fi

# sources: base, version, URL, packages, release asset, local file (empty: download the URL)
for key in $(printf '%s\n' "${!SRC_PKGS[@]}" | sort | tr '\t' '|'); do
    base=${key%%|*}; ver=${key#*|}
    printf '%s\t%s\t%s\t%s\t%s\t\n' "$base" "$ver" "$MIRROR/$base-$ver.src.tar.zst" \
        "${SRC_PKGS[$base$'\t'$ver]}" "$base-$ver.src.tar.zst" >> "$SOURCES"
done
if [ ${#local_archives[@]} -gt 0 ]; then
    printf '%s\t%s\t%s\t%s\t%s\t%s\n' "${LB[name]}" "${LB[version]}" "${LB[url]}" "suitesparse-from-source" \
        "${LB[asset]}" "${LB[tarball]}" >> "$SOURCES"
fi

{
    echo "THIRD-PARTY NOTICES"
    echo
    echo "mbdyn.exe is one statically linked program. Below: every component the linker put into it (from the"
    echo "linker map of this build), the licence texts in licenses/, and where the source is. The sources of all"
    echo "third-party packages listed here are assets of the same GitHub release."
    echo
    printf '%s\n' "${notices[@]}"
    if [ ${#accepted_used[@]} -gt 0 ]; then
        echo "Licence points accepted after review (licenses/accepted.txt):"
        printf '  %s\n' "${accepted_used[@]}"
    fi
} > "$DEST/THIRD-PARTY-NOTICES.txt"

cat "$DEST/THIRD-PARTY-NOTICES.txt"
echo "-- source packages:"; cat "$SOURCES"
[ ${#problems[@]} -eq 0 ] || die "licences that cannot go into a GPL-2.0-only program: ${problems[*]}"
echo "collect-licenses: every linked component has its licence text; none conflicts with GPL-2.0-only" \
     "${accepted_used:+(${#accepted_used[@]} accepted after review)}"
