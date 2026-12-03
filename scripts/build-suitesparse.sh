#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-2.0-or-later
#
# build-suitesparse.sh - build the parts of SuiteSparse that MBDyn uses, from the upstream source, without
# CHOLMOD, and install them into the MSYS2 UCRT64 prefix.
#
# Why: MSYS2's SuiteSparse package builds UMFPACK and KLU with CHOLMOD, whose public headers
# (CHOLMOD/Include) are Apache-2.0. Apache-2.0 cannot be combined with GPL version 2, and MBDyn is
# GPL-2.0-only. UMFPACK and KLU use CHOLMOD only for optional orderings that MBDyn never asks for (UMFPACK's
# default ordering is AMD with or without CHOLMOD), so they are built with UMFPACK_USE_CHOLMOD=OFF and
# KLU_USE_CHOLMOD=OFF. Built: SuiteSparse_config, AMD, COLAMD, BTF, KLU, UMFPACK (BSD-3-Clause,
# LGPL-2.1-or-later, GPL-2.0-or-later), static and shared, BLAS from OpenBLAS.
#
# Fails when:
#   - MSYS2's SuiteSparse package is installed (its files would clash, its CHOLMOD could be found);
#   - the source tarball does not have the pinned SHA256;
#   - CMake reports CHOLMOD in use, a CHOLMOD/CAMD/CCOLAMD or other unrequested file is installed, a
#     required library is missing, or an installed UMFPACK/KLU archive refers to a cholmod_ symbol.
#
# Usage: scripts/build-suitesparse.sh [--work DIR] [--jobs N]
#        scripts/build-suitesparse.sh --check-manifest FILE
#   --work DIR             work folder (default: suitesparse-build); must not hold an earlier build
#   --jobs N               parallel build jobs (default: 4)
#   --check-manifest FILE  only check an install manifest (one installed path per line) and exit
#
# Files written in the work folder:
#   SuiteSparse-<version>.tar.gz   the verified upstream source (a release asset)
#   cmake.log, build.log           full output of configure and build/install
#   install-manifest.txt           every file installed (CMake's install_manifest.txt)
#   suitesparse-info.txt           version, SHA256, URL, CMake options, the CHOLMOD lines of the configure
#   suitesparse.local              for collect-licenses.sh / make-release.sh (key<TAB>value lines)
#
# For tests: MBDYN_SS_URL, MBDYN_SS_SHA256 (source and its hash), MBDYN_PACMAN (default pacman).

set -euo pipefail

SS_VERSION=7.14.1
SS_SHA256=81e560e1f74546df139edb765b3f5bc865866da23062312ffe8fd821063c8397
SS_URL=${MBDYN_SS_URL:-https://github.com/DrTimothyAldenDavis/SuiteSparse/archive/refs/tags/v$SS_VERSION.tar.gz}
SS_SHA256=${MBDYN_SS_SHA256:-$SS_SHA256}
PACMAN=${MBDYN_PACMAN:-pacman}
PREFIX=/ucrt64
PROJECTS="suitesparse_config;amd;colamd;btf;klu;umfpack"
REQUIRED_LIBS="suitesparseconfig amd colamd btf klu umfpack"
WORK=suitesparse-build
JOBS=4

die() { echo "build-suitesparse: $*" >&2; exit 1; }
usage() { sed -n '/^# Usage:/,/^#   --check-manifest/p' "$0" | sed 's/^# \{0,1\}//'; }

# install manifest -> fails on anything but the six projects' files, and on a missing library
check_manifest() {
    local m=$1 bad lib
    [ -s "$m" ] || die "install manifest empty or missing: $m"
    bad=$(grep -i -E '(cholmod|camd|ccolamd|spqr|spex|graphblas|lagraph|paru|ldl|cxsparse|rbio|mongoose)' "$m" \
              || true)
    [ -z "$bad" ] || die "installed files that must not be there: $(echo $bad | head -c 400)"
    for lib in $REQUIRED_LIBS; do
        grep -q -E "(^|[\\/])lib$lib\.a$" "$m" || die "lib$lib.a not installed"
    done
    echo "build-suitesparse: manifest $m: only $PROJECTS; static libraries present"
}

MODE=build
while [ $# -gt 0 ]; do
    case "$1" in
        --work)           [ $# -ge 2 ] || die "--work needs a value"; WORK=$2; shift 2 ;;
        --jobs)           [ $# -ge 2 ] || die "--jobs needs a value"; JOBS=$2; shift 2 ;;
        --check-manifest) [ $# -ge 2 ] || die "--check-manifest needs a value"; MODE=check; MANIFEST=$2; shift 2 ;;
        -h|--help)        usage; exit 0 ;;
        *)                die "unknown option '$1' (see --help)" ;;
    esac
done
if [ "$MODE" = check ]; then check_manifest "$MANIFEST"; exit 0; fi
case "$JOBS" in ''|*[!0-9]*) die "--jobs must be a number: '$JOBS'" ;; esac

# --- environment ------------------------------------------------------------------------------------
if "$PACMAN" -Q mingw-w64-ucrt-x86_64-suitesparse >/dev/null 2>&1; then
    die "MSYS2's package mingw-w64-ucrt-x86_64-suitesparse is installed; remove it (pacman -R) first"
fi
[ ! -e "$WORK/install-manifest.txt" ] || die "$WORK holds an earlier build; use a new --work folder"
mkdir -p "$WORK"
WORK=$(cd "$WORK" && pwd)
TARBALL="$WORK/SuiteSparse-$SS_VERSION.tar.gz"

# --- source -----------------------------------------------------------------------------------------
if [ ! -f "$TARBALL" ]; then
    ok=no
    for i in 1 2 3 4 5; do
        if curl -fsSL --retry 2 -o "$TARBALL.part" "$SS_URL"; then ok=yes; break; fi
        echo "download attempt $i of 5 failed: $SS_URL" >&2; sleep 10
    done
    [ "$ok" = yes ] || die "cannot download $SS_URL"
    mv "$TARBALL.part" "$TARBALL"
fi
got=$(sha256sum "$TARBALL" | cut -d' ' -f1)
[ "$got" = "$SS_SHA256" ] || die "SHA256 of $TARBALL is $got, expected $SS_SHA256"
echo "build-suitesparse: source $SS_URL, SHA256 $got"

rm -rf "$WORK/src" "$WORK/build"
mkdir -p "$WORK/src"
tar -xzf "$TARBALL" -C "$WORK/src" --strip-components=1
[ -f "$WORK/src/LICENSE.txt" ] && [ -f "$WORK/src/UMFPACK/CMakeLists.txt" ] || die "unexpected tarball layout"

# --- configure, build, install ----------------------------------------------------------------------
command -v cmake >/dev/null || die "cmake not found; install the packages of docs/BUILDING.md"
command -v ninja >/dev/null || die "ninja not found; install the packages of docs/BUILDING.md"
winpath() { if command -v cygpath >/dev/null; then cygpath -m "$1"; else echo "$1"; fi; }  # for native cmake
CMAKE_OPTS=(
    -G Ninja
    -DCMAKE_BUILD_TYPE=Release
    -DCMAKE_INSTALL_PREFIX="$(winpath "$PREFIX")"
    -DSUITESPARSE_ENABLE_PROJECTS="$PROJECTS"
    -DUMFPACK_USE_CHOLMOD=OFF
    -DKLU_USE_CHOLMOD=OFF
    -DSUITESPARSE_USE_SYSTEM_CHOLMOD=OFF
    -DSUITESPARSE_USE_STRICT=ON
    -DSUITESPARSE_USE_CUDA=OFF
    -DSUITESPARSE_USE_OPENMP=ON
    -DSUITESPARSE_USE_FORTRAN=ON
    -DSUITESPARSE_USE_64BIT_BLAS=OFF
    -DBLA_VENDOR=OpenBLAS
    -DBUILD_SHARED_LIBS=ON
    -DBUILD_STATIC_LIBS=ON
    -DSUITESPARSE_DEMOS=OFF
    -DBUILD_TESTING=OFF
)
echo "build-suitesparse: cmake ${CMAKE_OPTS[*]}"
cmake -S "$(winpath "$WORK/src")" -B "$(winpath "$WORK/build")" "${CMAKE_OPTS[@]}" > "$WORK/cmake.log" 2>&1 ||
    { tail -n 40 "$WORK/cmake.log"; die "cmake configure failed (cmake.log)"; }
# both projects must say they do not use CHOLMOD, and none may say it does
if grep -q -i 'Using CHOLMOD' "$WORK/cmake.log"; then die "CMake uses CHOLMOD (cmake.log)"; fi
n=$(grep -c 'CHOLMOD not found or not requested' "$WORK/cmake.log" || true)
[ "$n" -ge 2 ] || die "CMake did not confirm 'CHOLMOD not found or not requested' for UMFPACK and KLU ($n)"
if grep -q -i 'Adding "cholmod"' "$WORK/cmake.log"; then die "CMake added cholmod to the projects"; fi

{ cmake --build "$(winpath "$WORK/build")" --parallel "$JOBS" && cmake --install "$(winpath "$WORK/build")"; } \
    > "$WORK/build.log" 2>&1 ||
    { tail -n 40 "$WORK/build.log"; die "build or install failed (build.log)"; }
cp "$WORK/build/install_manifest.txt" "$WORK/install-manifest.txt"
check_manifest "$WORK/install-manifest.txt"

# no installed UMFPACK/KLU archive may need a cholmod_ symbol
for lib in umfpack klu; do
    a=$(grep -E "(^|[\\/])lib$lib\.a$" "$WORK/install-manifest.txt" | head -n 1)
    command -v cygpath >/dev/null && a=$(cygpath -u "$a")
    if nm -u "$a" 2>/dev/null | grep -q -i 'cholmod_'; then die "$a refers to cholmod_ symbols"; fi
done
echo "build-suitesparse: no cholmod_ symbol referenced by libumfpack.a or libklu.a"

# --- records ----------------------------------------------------------------------------------------
{
    echo "SuiteSparse $SS_VERSION, built from source by scripts/build-suitesparse.sh (without CHOLMOD)"
    echo "source:  $SS_URL"
    echo "sha256:  $SS_SHA256"
    echo "prefix:  $PREFIX"
    echo "cmake:   ${CMAKE_OPTS[*]}"
    echo
    echo "CHOLMOD lines of the CMake configure:"
    grep -i 'cholmod' "$WORK/cmake.log" | sed 's/^/  /'
    echo
    echo "libraries installed:"
    grep -E '\.(a|dll)$' "$WORK/install-manifest.txt" | sed 's/^/  /'
} > "$WORK/suitesparse-info.txt"
{
    printf 'name\tSuiteSparse\n'
    printf 'version\t%s\n' "$SS_VERSION"
    printf 'url\t%s\n' "$SS_URL"
    printf 'upstream\t%s\n' "https://github.com/DrTimothyAldenDavis/SuiteSparse"
    printf 'asset\t%s\n' "$(basename "$TARBALL")"
    printf 'tarball\t%s\n' "$TARBALL"
    printf 'source\t%s\n' "$WORK/src"
    printf 'manifest\t%s\n' "$WORK/install-manifest.txt"
} > "$WORK/suitesparse.local"
cat "$WORK/suitesparse-info.txt"
echo "build-suitesparse: done; collect-licenses.sh reads $WORK/suitesparse.local (MBDYN_LOCAL_BUILD)"
