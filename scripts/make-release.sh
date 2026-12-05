#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-2.0-or-later
#
# make-release.sh - the release files of one static build, from the exe the smoke test ran and the build
# folder it came from (its linker map decides the licences and the sources).
#
# Writes into OUT:
#   mbdyn.exe                               the tested exe
#   mbdyn-windows-x64-<tag>.zip             the same exe + README.txt, BUILD-INFO.txt,
#                                           THIRD-PARTY-NOTICES.txt, licenses/, examples/pendulum.mbd
#   mbdyn-source-<commit>.tar.gz            the MBDyn source of the commit built (git archive)
#   mbdyn-windows-build-<tag>.tar.gz        this repository at the commit that built it: scripts, patches,
#                                           workflow, build and relink instructions (docs/BUILDING.md)
#   <base>-<version>.src.tar.zst            the MSYS2 source package of every third-party package linked in
#   SuiteSparse-<version>.tar.gz            the upstream source of SuiteSparse, built here without CHOLMOD
#                                           (scripts/build-suitesparse.sh; MBDYN_LOCAL_BUILD)
#   third-party-sources.md, SHA256SUMS.txt, release-notes.md
# Fails unless the tested exe, OUT/mbdyn.exe and the exe in the zip have the same SHA256.
# Writes OUT/.draft-only when a licence point is only PROPOSED (licenses/accepted.txt): no public release.
#
# Usage: scripts/make-release.sh EXE BUILD TAG MBDYN_SRC OUT
#   EXE        the exe the smoke test ran (dist/<name>/mbdyn.exe)
#   BUILD      its build folder (exe-info.txt, archives.txt, configure-info.txt, link-info.txt, ...)
#   TAG        release tag, mbdyn-<8 hex>-<yyyymmdd>
#   MBDYN_SRC  the MBDyn checkout (git) that was built
#   OUT        output folder (must not exist)
# Environment: MBDYN_REPO, GITHUB_* (run URL in BUILD-INFO.txt); PACMAN_Q (default pacman-Q.txt);
# MBDYN_LOCAL_BUILD (the suitesparse.local of scripts/build-suitesparse.sh, read by collect-licenses.sh).

set -euo pipefail

die() { echo "make-release: $*" >&2; exit 1; }
[ $# -eq 5 ] || die "usage: $0 EXE BUILD TAG MBDYN_SRC OUT"
EXE=$1; BUILD=$2; TAG=$3; SRC=$4; OUT=$5
HERE=$(cd "$(dirname "$0")/.." && pwd)
MBDYN_REPO=${MBDYN_REPO:-https://public.gitlab.polimi.it/DAER/mbdyn.git}
PACMAN_Q=${PACMAN_Q:-pacman-Q.txt}
for f in "$EXE" "$BUILD/exe-info.txt" "$BUILD/archives.txt" "$BUILD/configure-info.txt" "$BUILD/link-info.txt" \
         "$BUILD/imports.txt" "$BUILD/patches-applied.txt" "$BUILD/smoke-info.txt"; do
    [ -f "$f" ] || die "missing: $f"
done
[ ! -e "$OUT" ] || die "$OUT exists already"
SHA=$(git -C "$SRC" rev-parse HEAD)
[[ $TAG =~ ^mbdyn-${SHA:0:8}-[0-9]{8}$ ]] || die "tag $TAG does not match commit $SHA"
grep -q '^linkage: static$' "$BUILD/exe-info.txt" || die "$BUILD is not a static build"
# SuiteSparse comes from scripts/build-suitesparse.sh (without CHOLMOD), never from the MSYS2 package
[ -f "${MBDYN_LOCAL_BUILD:-}" ] || die "MBDYN_LOCAL_BUILD must name the suitesparse.local of build-suitesparse.sh"
SS_VERSION=$(awk -F'\t' '$1 == "version" { print $2 }' "$MBDYN_LOCAL_BUILD")
SS_INFO="$(dirname "$MBDYN_LOCAL_BUILD")/suitesparse-info.txt"
[ -n "$SS_VERSION" ] && [ -f "$SS_INFO" ] || die "no version in $MBDYN_LOCAL_BUILD, or $SS_INFO missing"

sha() { sha256sum "$1" | cut -d' ' -f1; }
TESTED=$(sed -n 's/^mbdyn.exe sha256: //p' "$BUILD/exe-info.txt")
[ -n "$TESTED" ] || die "no SHA256 in $BUILD/exe-info.txt"
[ "$(sha "$EXE")" = "$TESTED" ] || die "$EXE is not the exe the smoke test ran ($TESTED)"

mkdir -p "$OUT"
OUT=$(cd "$OUT" && pwd)
NAME=mbdyn-windows-x64-$TAG
STAGE=$(mktemp -d)
trap 'rm -rf "$STAGE"' EXIT
ROOTDIR="$STAGE/$NAME"
mkdir -p "$ROOTDIR/examples"

# --- licences and notices from the linker map ---------------------------------------------------------
"$HERE/scripts/collect-licenses.sh" "$BUILD/archives.txt" "$SRC" "$ROOTDIR" "$STAGE/sources.tsv"

# --- program folder ---------------------------------------------------------------------------------
cp "$EXE" "$ROOTDIR/mbdyn.exe"
sed -e "s/@TAG@/$TAG/g" -e "s/@COMMIT@/$SHA/g" "$HERE/release/README.txt" > "$ROOTDIR/README.txt"
{
    echo "# Example model: a pendulum on a revolute hinge (the smoke test of this build, with UMFPACK)."
    echo "# Run it with:  .\\mbdyn.exe -f .\\examples\\pendulum.mbd -o .\\pendulum"
    sed -E 's/^( *linear solver: *)@SOLVER@( *;)/\1umfpack\2/' "$HERE/tests/pendulum.mbd"
} > "$ROOTDIR/examples/pendulum.mbd"
grep -q '^ *linear solver: *umfpack *;' "$ROOTDIR/examples/pendulum.mbd" || die "example: solver not set"

RUN_URL=""
[ -n "${GITHUB_RUN_ID:-}" ] && RUN_URL="${GITHUB_SERVER_URL:-https://github.com}/${GITHUB_REPOSITORY:-}/actions/runs/$GITHUB_RUN_ID"
section() { echo; echo "== $1 =="; cat "$2"; }
{
    echo "MBDyn for Windows (x64), build information"
    echo
    echo "release tag:     $TAG"
    echo "MBDyn commit:    $SHA"
    echo "MBDyn source:    ${MBDYN_REPO%.git} (${MBDYN_REPO%.git}/-/commit/$SHA)"
    echo "built (UTC):     $(date -u '+%Y-%m-%d %H:%M')"
    [ -n "$RUN_URL" ] && echo "build run:       $RUN_URL"
    [ -n "${GITHUB_SHA:-}" ] && echo "build files:     ${GITHUB_SERVER_URL:-https://github.com}/${GITHUB_REPOSITORY:-}/tree/$GITHUB_SHA"
    echo "linkage:         static (one exe; Windows system DLLs only)"
    echo "mbdyn.exe:       $(stat -c %s "$EXE") bytes, SHA256 $TESTED"
    grep '^LINEAR_SOLVERS:' "$BUILD/smoke-info.txt" | head -n 1
    section "SuiteSparse, built from source" "$SS_INFO"
    section "patches applied to the MBDyn source" "$BUILD/patches-applied.txt"
    section "configure" "$BUILD/configure-info.txt"
    section "link" "$BUILD/link-info.txt"
    section "PE imports (objdump -p)" "$BUILD/imports.txt"
    section "archives linked in (from the linker map)" "$BUILD/archives.txt"
    [ -f "$PACMAN_Q" ] && section "MSYS2 packages installed for the build (pacman -Q)" "$PACMAN_Q"
    section "smoke test of this exe" "$BUILD/smoke-info.txt"
} > "$ROOTDIR/BUILD-INFO.txt"

# --- zip and the loose exe ----------------------------------------------------------------------------
(cd "$STAGE" && zip -q -r -X "$OUT/$NAME.zip" "$NAME")
cp "$EXE" "$OUT/mbdyn.exe"
IN_ZIP=$(unzip -p "$OUT/$NAME.zip" "$NAME/mbdyn.exe" | sha256sum | cut -d' ' -f1)
LOOSE=$(sha "$OUT/mbdyn.exe")
echo "SHA256 tested exe:   $TESTED"
echo "SHA256 mbdyn.exe:    $LOOSE"
echo "SHA256 exe in zip:   $IN_ZIP"
[ "$LOOSE" = "$TESTED" ] && [ "$IN_ZIP" = "$TESTED" ] || die "the three exe hashes differ"

# --- sources ----------------------------------------------------------------------------------------
git -C "$SRC" archive --format=tar.gz --prefix="mbdyn-$SHA/" HEAD > "$OUT/mbdyn-source-$SHA.tar.gz"
[ "$(gzip -dc "$OUT/mbdyn-source-$SHA.tar.gz" | git get-tar-commit-id)" = "$SHA" ] || die "source tarball commit id"
git -C "$HERE" archive --format=tar.gz --prefix="mbdyn-windows-$TAG/" HEAD > "$OUT/mbdyn-windows-build-$TAG.tar.gz"

fetch() { # url file: up to 5 attempts
    local i
    for i in 1 2 3 4 5; do
        curl -fsSL --retry 2 -o "$2" "$1" && return 0
        echo "download attempt $i failed: $1" >&2; sleep 10
    done
    return 1
}
{
    echo "# Third-party sources of $TAG"
    echo
    echo "mbdyn.exe is statically linked. These are the sources of every third-party package whose code the"
    echo "linker put into it (see THIRD-PARTY-NOTICES.txt in the zip), at the exact versions used: the MSYS2"
    echo "source packages, and the upstream source of SuiteSparse, which this build compiles itself without"
    echo "CHOLMOD (scripts/build-suitesparse.sh). Each is attached to this release; the original location is"
    echo "given too."
    echo
    echo "| Source package | Version | Packages linked in | Asset | Original |"
    echo "|---|---|---|---|---|"
} > "$OUT/third-party-sources.md"
while IFS=$'\t' read -r base ver url pkgs file localfile; do
    [ -n "$file" ] || die "sources list: no asset name for $base $ver"
    if [ -n "${localfile:-}" ]; then
        [ -f "$localfile" ] || die "local source not found: $localfile"
        cp "$localfile" "$OUT/$file"
    else
        fetch "$url" "$OUT/$file" || die "cannot download $url"
    fi
    echo "| $base | $ver | $pkgs | $file | $url |" >> "$OUT/third-party-sources.md"
done < "$STAGE/sources.tsv"
{
    echo
    echo "MBDyn itself: mbdyn-source-$SHA.tar.gz (the commit built); the patch applied to it and the build"
    echo "scripts: mbdyn-windows-build-$TAG.tar.gz (docs/BUILDING.md explains how to rebuild and relink)."
} >> "$OUT/third-party-sources.md"

# --- draft only? --------------------------------------------------------------------------------------
if grep -q 'PROPOSED' "$ROOTDIR/THIRD-PARTY-NOTICES.txt"; then
    grep 'PROPOSED' "$ROOTDIR/THIRD-PARTY-NOTICES.txt" > "$OUT/.draft-only"
fi

# --- release notes and checksums ----------------------------------------------------------------------
ver_of() { awk -v p="$1" '$1 == p { print $2 }' "$PACMAN_Q" 2>/dev/null; }
{
    if [ -f "$OUT/.draft-only" ]; then
        echo "> [!WARNING]"
        echo "> **Draft only, not to be published yet:** a licence point is still PROPOSED in licenses/accepted.txt:"
        sed 's/^ */> /' "$OUT/.draft-only"
        echo
    fi
    echo "Native Windows (x64) build of [MBDyn](https://www.mbdyn.org/) commit"
    echo "[\`${SHA:0:8}\`](${MBDYN_REPO%.git}/-/commit/$SHA), built $(date -u '+%Y-%m-%d')."
    echo
    echo "### Download"
    echo
    echo "**\`$NAME.zip\`** below (recommended): \`mbdyn.exe\` with its licence texts, the list of what is in it"
    echo "and an example. \`mbdyn.exe\` is also below on its own: one file, no DLLs, no MSYS2; if you pass it on,"
    echo "pass the zip's \`licenses/\` and \`THIRD-PARTY-NOTICES.txt\` with it. Run it in PowerShell or cmd:"
    echo
    echo '```powershell'
    echo '.\mbdyn.exe --version'
    echo '.\mbdyn.exe -f .\model.mbd -o .\result'
    echo '```'
    echo
    echo "SHA256 of \`mbdyn.exe\`:"
    echo
    echo '```'
    echo "$TESTED"
    echo '```'
    echo
    echo "Check it with \`Get-FileHash -Algorithm SHA256 .\\mbdyn.exe\`; every file is in \`SHA256SUMS.txt\`."
    echo
    echo "### What is in it"
    echo
    echo "| | |"
    echo "|---|---|"
    echo "| Linear solvers (tested on this exe) | \`umfpack\` (default), \`naive, colamd\`, \`klu\` |"
    echo "| Not included | pardiso, y12, MPI/Schur, runtime-loaded modules, the \`utils/\` socket tools, Python/Octave/NetCDF output |"
    echo "| Toolchain | MSYS2 UCRT64, gcc $(ver_of mingw-w64-ucrt-x86_64-gcc), statically linked |"
    echo "| Libraries | OpenBLAS $(ver_of mingw-w64-ucrt-x86_64-openblas), SuiteSparse $SS_VERSION (built from source, without CHOLMOD) |"
    echo
    echo "### Assets"
    echo
    echo "| File | Contents |"
    echo "|---|---|"
    echo "| \`$NAME.zip\` | **recommended**: the exe with README.txt, BUILD-INFO.txt, THIRD-PARTY-NOTICES.txt, licenses/ and an example |"
    echo "| \`mbdyn.exe\` | the same exe on its own |"
    echo "| \`mbdyn-source-$SHA.tar.gz\` | the MBDyn source that was built |"
    echo "| \`mbdyn-windows-build-$TAG.tar.gz\` | the build scripts and the patch applied to MBDyn |"
    echo "| \`*.src.tar.zst\`, \`third-party-sources.md\` | the sources of all third-party code in the exe |"
    echo "| \`SHA256SUMS.txt\` | checksums of every file |"
    echo
    echo "### Licence"
    echo
    echo "MBDyn is GPL-2.0-only. This is an independent build of the original source, **not an official MBDyn"
    echo "release**; report problems with it at this repository's issues."
} > "$OUT/release-notes.md"

(cd "$OUT" && sha256sum $(ls | grep -v -E '^(SHA256SUMS\.txt|release-notes\.md)$') > SHA256SUMS.txt)
grep -q " \*\?mbdyn.exe$" "$OUT/SHA256SUMS.txt" || die "SHA256SUMS.txt lacks mbdyn.exe"
echo "== release files of $TAG:"; ls -l "$OUT"
echo "make-release: done; mbdyn.exe SHA256 $TESTED$( [ -f "$OUT/.draft-only" ] && echo ' (draft only)')"
