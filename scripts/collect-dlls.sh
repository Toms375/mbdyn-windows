#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-2.0-or-later
#
# collect-dlls.sh - copy mbdyn.exe and every DLL it needs from the MSYS2 UCRT64 prefix into a program
# folder, following ldd recursively (the list is never hard-coded).
#
# Fails when:
#   - a dependency is "not found";
#   - msys-2.0.dll or cygwin1.dll appears anywhere (the build would not be native);
#   - after copying, the exe in the program folder still resolves a non-system DLL outside that folder.
#
# Usage: scripts/collect-dlls.sh [--expect-none] EXE DEST [LIST]
#   --expect-none   static build: no DLL from the prefix may be needed; DEST gets mbdyn.exe only
#   EXE    the real mbdyn.exe (see build/mbdyn-exe.txt)
#   DEST   program folder to fill (created; mbdyn.exe and the DLLs go side by side)
#   LIST   file for the DLL list (default: DEST/../dll-list.txt); full ldd output goes to LIST.ldd.txt
#
# MBDYN_DLL_PREFIX overrides the folder the DLLs are taken from (default /ucrt64/bin; for tests).

set -euo pipefail

die() { echo "collect-dlls: $*" >&2; exit 1; }
EXPECT_NONE=no
if [ "${1:-}" = --expect-none ]; then EXPECT_NONE=yes; shift; fi
[ $# -ge 2 ] && [ $# -le 3 ] || die "usage: $0 [--expect-none] EXE DEST [LIST]"
EXE=$1
DEST=$2
[ -f "$EXE" ] || die "executable not found: $EXE"
command -v ldd >/dev/null || die "ldd not found (run in MSYS2)"

PREFIX_BIN=${MBDYN_DLL_PREFIX:-/ucrt64/bin}
PREFIX_BIN=${PREFIX_BIN%/}
mkdir -p "$DEST"
DEST=$(cd "$DEST" && pwd)
LIST=${3:-$(dirname "$DEST")/dll-list.txt}
LDD_LOG="$LIST.ldd.txt"
: > "$LDD_LOG"

lower() { printf '%s' "$1" | tr '[:upper:]' '[:lower:]'; }
PREFIX_LC=$(lower "$PREFIX_BIN")

# ldd lines look like:   libopenblas.dll => /ucrt64/bin/libopenblas.dll (0x7ffb...)
#                        ntdll.dll => /c/WINDOWS/SYSTEM32/ntdll.dll (0x7ffb...)
#                        libfoo.dll => not found
# Writes "name<TAB>path" per dependency to $DEPS; fails on "not found" and on the MSYS/Cygwin runtime.
# Called directly (not in a subshell), so die stops the script.
DEPS=$(mktemp)
trap 'rm -f "$DEPS"' EXIT
deps_of() {
    local file=$1 out line name path
    : > "$DEPS"
    out=$(ldd "$file") || die "ldd failed on $file"
    printf '== ldd %s\n%s\n\n' "$file" "$out" >> "$LDD_LOG"
    while IFS= read -r line; do
        line=${line#"${line%%[![:space:]]*}"}
        [ -n "$line" ] || continue
        case "$line" in *' => '*) ;; *) continue ;; esac
        name=${line%% => *}
        path=${line#* => }
        path=${path% (0x*}
        case "$(lower "$name")" in
            msys-2.0.dll|cygwin1.dll) die "not native: $file depends on $name ($path)" ;;
        esac
        case "$path" in
            'not found') die "$file: dependency $name not found" ;;
            '???') echo "collect-dlls: warning: ldd could not resolve $name for $file" >&2; continue ;;
        esac
        printf '%s\t%s\n' "$name" "$path" >> "$DEPS"
    done <<< "$out"
}

declare -A COPY=()     # lower-case DLL name -> source path under PREFIX_BIN
declare -A SYSTEM=()   # lower-case DLL name -> path outside PREFIX_BIN (Windows)
queue=("$EXE")
while [ ${#queue[@]} -gt 0 ]; do
    file=${queue[0]}
    queue=("${queue[@]:1}")
    deps_of "$file"
    while IFS=$'\t' read -r name path; do
        [ -n "$name" ] || continue
        key=$(lower "$name")
        case "$(lower "$path")" in
            "$PREFIX_LC"/*)
                if [ -z "${COPY[$key]+x}" ]; then COPY[$key]=$path; queue+=("$path"); fi ;;
            *)
                SYSTEM[$key]=$path ;;
        esac
    done < "$DEPS"
done
if [ "$EXPECT_NONE" = yes ]; then
    if [ ${#COPY[@]} -gt 0 ]; then
        needed=$(for k in "${!COPY[@]}"; do basename "${COPY[$k]}"; done | sort | tr '\n' ' ')
        die "static build still needs DLLs from $PREFIX_BIN: $needed"
    fi
else
    [ ${#COPY[@]} -gt 0 ] || die "no DLLs from $PREFIX_BIN found; is $EXE a MinGW build?"
fi

cp -f "$EXE" "$DEST/mbdyn.exe"
for key in "${!COPY[@]}"; do cp -f "${COPY[$key]}" "$DEST/"; done

# The copy must be self-contained: every non-system DLL resolves inside DEST.
outside=()
deps_of "$DEST/mbdyn.exe"
while IFS=$'\t' read -r name path; do
    [ -n "$name" ] || continue
    case "$(lower "$path")" in
        "$(lower "$DEST")"/*) ;;
        "$PREFIX_LC"/*) outside+=("$name => $path") ;;
    esac
done < "$DEPS"
[ ${#outside[@]} -eq 0 ] || die "$DEST/mbdyn.exe still loads from $PREFIX_BIN: ${outside[*]}"

{
    echo "DLLs copied from $PREFIX_BIN (${#COPY[@]}):"
    for key in "${!COPY[@]}"; do printf '  %s\n' "$(basename "${COPY[$key]}")"; done | sort
    echo
    echo "Windows system DLLs (not shipped, ${#SYSTEM[@]}):"
    for key in "${!SYSTEM[@]}"; do printf '  %s\n' "$key"; done | sort
} > "$LIST"
cat "$LIST"
echo "collect-dlls: $DEST is self-contained; full ldd output in $LDD_LOG"
