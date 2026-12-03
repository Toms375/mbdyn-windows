#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-2.0-or-later
#
# linked-archives.sh - which archive members went into the executable, from a GNU ld linker map
# (section "Archive member included to satisfy reference by file (symbol)").
#
# Prints one line per archive: members included, archive name, path. An archive named *.dll.a is an
# import library: its members mean a DLL import, not linked-in code. Fails when code from SuiteSparse
# components whose licences cannot be combined with GPL-2.0-only was linked in: SPEX, GraphBLAS, LAGraph, and
# CHOLMOD (its public headers are Apache-2.0; scripts/build-suitesparse.sh builds UMFPACK and KLU without it).
#
# Usage: scripts/linked-archives.sh MAP [OUT]

set -euo pipefail

die() { echo "linked-archives: $*" >&2; exit 1; }
[ $# -ge 1 ] && [ $# -le 2 ] || die "usage: $0 MAP [OUT]"
MAP=$1
OUT=${2:-/dev/null}
[ -f "$MAP" ] || die "linker map not found: $MAP"
grep -q '^Archive member included' "$MAP" || die "$MAP has no 'Archive member included' section"

# In that section an included member starts in column 1 as  path/libfoo.a(member.o)  and the next,
# indented line names the file and symbol that pulled it in. The section ends at the next heading.
members=$(awk '
    /^Archive member included/ { on = 1; next }
    on && /^(Discarded input sections|Allocating common symbols|Memory Configuration|Linker script)/ { exit }
    on && /^[^ \t].*\(.*\)/ { line = $0; sub(/[ \t].*$/, "", line); print line }
' "$MAP" | sort -u)
[ -n "$members" ] || die "no archive members found in $MAP"

table=$(sed -E 's/^(.*)\(([^()]*)\)$/\1/' <<< "$members" | sort | uniq -c |
        awk '{ path = $2; n = split(path, p, /[\\\/]/); printf "%5d  %-30s %s\n", $1, p[n], path }' | sort -k2)

{
    echo "Archives linked into the executable (members, archive, path):"
    echo "$table"
} | tee "$OUT"

bad=$(awk '{ print tolower($2) }' <<< "$table" | grep -E '^lib(spex|graphblas|lagraph|cholmod)' || true)
[ -z "$bad" ] || die "code linked in that may not go into a GPL-2.0-only program: $(echo $bad)"
echo "linked-archives: no SPEX, GraphBLAS, LAGraph or CHOLMOD code linked in"
