#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-2.0-or-later
#
# check-imports.sh - list the DLLs a Windows executable imports (normal and delay-load import tables,
# read with objdump -p) and check them.
#
# Always fails on msys-2.0.dll and cygwin1.dll. With --static every import must be a Windows system DLL:
# an API set name (api-ms-win-*, ext-ms-win-*), or a file in the Windows system folder that is not also
# in the MSYS2 prefix (so libopenblas.dll, libgfortran-5.dll, ... fail even if a copy lies around).
#
# Usage: scripts/check-imports.sh [--static] EXE [LIST]
#   LIST   file for the import list (also printed)
#
# MBDYN_DLL_PREFIX (default /ucrt64/bin) and MBDYN_SYSTEM_DIR (default: System32 of SYSTEMROOT) can be
# overridden for tests.

set -euo pipefail

die() { echo "check-imports: $*" >&2; exit 1; }
STATIC=no
if [ "${1:-}" = --static ]; then STATIC=yes; shift; fi
[ $# -ge 1 ] && [ $# -le 2 ] || die "usage: $0 [--static] EXE [LIST]"
EXE=$1
LIST=${2:-/dev/null}
[ -f "$EXE" ] || die "executable not found: $EXE"
command -v objdump >/dev/null || die "objdump not found (binutils)"

PREFIX_BIN=${MBDYN_DLL_PREFIX:-/ucrt64/bin}
if [ -n "${MBDYN_SYSTEM_DIR:-}" ]; then SYSDIR=$MBDYN_SYSTEM_DIR
elif [ -n "${SYSTEMROOT:-}" ] && command -v cygpath >/dev/null; then
    SYSDIR="$(cygpath -u "$SYSTEMROOT")/System32"
else die "cannot find the Windows system folder (set MBDYN_SYSTEM_DIR)"
fi
lower() { printf '%s' "$1" | tr '[:upper:]' '[:lower:]'; }
exists_ci() { # file NAME exists in DIR, ignoring case
    [ -d "$1" ] && find "$1" -maxdepth 1 -iname "$2" -print -quit 2>/dev/null | grep -q .
}

# objdump -p prints "The Import Tables ..." and, if present, "The Delay Import Tables ..."; each imported
# DLL is a line "DLL Name: <name>".
out=$(objdump -p "$EXE") || die "objdump failed on $EXE"
imports=$(awk '
    /^The Import Tables/        { table = "import" }
    /^The Delay Import Tables/  { table = "delay" }
    /DLL Name:/ { sub(/.*DLL Name:[ \t]*/, ""); sub(/[ \t\r]+$/, ""); print table "\t" $0 }
' <<< "$out" | sort -u)
[ -n "$imports" ] || die "no imports found in $EXE (not a PE executable?)"

bad=()
report=()
while IFS=$'\t' read -r table name; do
    lc=$(lower "$name")
    case "$lc" in
        msys-2.0.dll|cygwin1.dll) bad+=("$name (MSYS/Cygwin runtime)"); kind="NOT NATIVE" ;;
        api-ms-win-*|ext-ms-win-*) kind="Windows API set" ;;
        *)
            if exists_ci "$PREFIX_BIN" "$name"; then kind="third party ($PREFIX_BIN)"
                [ "$STATIC" = no ] || bad+=("$name (third-party DLL)")
            elif exists_ci "$SYSDIR" "$name"; then kind="Windows system"
            else kind="unknown"
                [ "$STATIC" = no ] || bad+=("$name (not in $SYSDIR)")
            fi ;;
    esac
    report+=("$(printf '%-7s %-36s %s' "$table" "$name" "$kind")")
done <<< "$imports"

{
    echo "PE imports of $(basename "$EXE") ($(wc -l <<< "$imports") DLLs; table, DLL, kind):"
    printf '  %s\n' "${report[@]}"
} | tee "$LIST"

[ ${#bad[@]} -eq 0 ] || die "$(basename "$EXE") imports: ${bad[*]}"
if [ "$STATIC" = yes ]; then
    echo "check-imports: only Windows system DLLs; no third-party DLL needed"
else
    echo "check-imports: native (no MSYS/Cygwin runtime)"
fi
