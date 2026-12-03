#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-2.0-or-later
#
# mbdyn-build.sh - configure and build MBDyn natively for Windows under MSYS2 UCRT64.
#
# Every optional configure feature is set explicitly, so nothing is built in because it happens to be
# installed. After configure, include/mbconfig.h must define the USE_* of every selected feature and of
# LAPACK, must not define those of the features left out, and must never define USE_PARDISO or USE_Y12
# (MBDyn's configure ignores --with-y12=no without patches/0001-configure-honour-with-y12-no.patch).
#
# make runs once with -k (the utils/ socket tools do not build on Windows), then mbdyn.exe is linked
# again on its own, without -k: that link decides. Old outputs are removed first, so an earlier exe can
# never pass for the result of a failed run. --linkage static adds -all-static to that link only (not to
# configure's probes), so the libraries come from their .a archives. The link writes a linker map.
#
# Usage: scripts/mbdyn-build.sh [options]
#   --src DIR         bootstrapped MBDyn source tree (default: mbdyn-src)
#   --build DIR       build folder, out of tree (default: build)
#   --features LIST   comma-separated features: umfpack,klu (default), or "none" for naive only
#   --jobs N          parallel make jobs (default: 4; more ran out of memory before)
#   --linkage MODE    dynamic (default: DLLs beside the exe) or static (one exe, Windows DLLs only)
#   --dry-run         print the configure command, the checks and the make command; run nothing
#   -h, --help        this text
#
# Files written in the build folder:
#   configure.log, make.log   full output
#   configure-info.txt        configure command, USE_* lines of mbconfig.h, the auto options as resolved
#   link.log                  output of the deciding link (V=1: the full libtool and compiler commands)
#   link-info.txt             linkage, link flags and the compiler command that linked mbdyn.exe
#   mbdyn.map                 linker map of that link (which archive members went into the exe)
#   mbdyn-exe.txt             path of the real mbdyn.exe (not the libtool wrapper); written only on success

set -euo pipefail

PREFIX=/ucrt64                 # MSYS2 UCRT64 prefix; the build is only meant for this environment
SRC=mbdyn-src
BUILD=build
FEATURES=umfpack,klu
JOBS=4
LINKAGE=dynamic
DRY_RUN=no

die() { echo "mbdyn-build: $*" >&2; exit 1; }
usage() { sed -n '/^# Usage:/,/^#   -h/p' "$0" | sed 's/^# \{0,1\}//'; }

while [ $# -gt 0 ]; do
    case "$1" in
        --src)      [ $# -ge 2 ] || die "--src needs a value"; SRC=$2; shift 2 ;;
        --build)    [ $# -ge 2 ] || die "--build needs a value"; BUILD=$2; shift 2 ;;
        --features) [ $# -ge 2 ] || die "--features needs a value"; FEATURES=$2; shift 2 ;;
        --jobs)     [ $# -ge 2 ] || die "--jobs needs a value"; JOBS=$2; shift 2 ;;
        --linkage)  [ $# -ge 2 ] || die "--linkage needs a value"; LINKAGE=$2; shift 2 ;;
        --dry-run)  DRY_RUN=yes; shift ;;
        -h|--help)  usage; exit 0 ;;
        *)          die "unknown option '$1' (see --help)" ;;
    esac
done
case "$JOBS" in ''|*[!0-9]*) die "--jobs must be a number: '$JOBS'" ;; esac
case "$LINKAGE" in dynamic|static) ;; *) die "--linkage must be dynamic or static: '$LINKAGE'" ;; esac

# --- features ---------------------------------------------------------------------------------------
# feature -> configure option and the define it must produce in mbconfig.h
KNOWN_FEATURES="umfpack klu"
declare -A FEATURE_DEFINE=([umfpack]=USE_UMFPACK [klu]=USE_KLU)
declare -A WANT=()
if [ "$FEATURES" != none ]; then
    IFS=',' read -r -a requested <<< "$FEATURES"
    for f in "${requested[@]}"; do
        f=${f// /}
        [ -n "$f" ] || continue
        [ -n "${FEATURE_DEFINE[$f]+x}" ] || die "unknown feature '$f' (known: $KNOWN_FEATURES, or none)"
        WANT[$f]=yes
    done
fi
with() { if [ "${WANT[$1]:-no}" = yes ]; then echo yes; else echo no; fi; }
SELECTED=""
for f in $KNOWN_FEATURES; do [ "$(with "$f")" = no ] || SELECTED="$SELECTED${SELECTED:+,}$f"; done

# --- configure command ------------------------------------------------------------------------------
CONFIGURE_ARGS=(
    --enable-Werror=no
    --enable-Wshadow=yes
    --enable-debug=no
    --enable-override-operator-new=auto     # auto = follows --enable-debug; resolved value recorded
    --enable-runtime-loading=no
    --enable-crypt=no
    --enable-eig=yes
    --enable-schur=no
    --enable-multithread=no
    --enable-multithread-naive=no
    --enable-mbc=yes
    --enable-netcdf=no
    --enable-python=no
    --enable-octave=no
    --enable-octave-utils=no
    --enable-install_test_progs=no
    --enable-manuals=no
    --enable-openmp=yes
    --enable-debug-mpi=no
    --with-debug-mode=none
    --with-static-modules=yes
    --with-g2c=no
    --with-mpi=no
    --with-metis=no
    --with-chaco=no
    --with-threads=auto                     # auto = pthreads when they link; resolved value recorded
    --with-rt=no
    --with-rtai=no
    --with-boost=no
    --with-ann=no
    --with-bullet=no
    --with-blas=openblas
    --with-ginac=no
    --with-y12=no
    --with-umfpack="$(with umfpack)"
    --with-klu="$(with klu)"
    --with-lapack=yes
    --with-harwell=no
    --with-superlu=no
    --with-wsmp=no
    --with-pardiso=no                       # Intel MKL: not combinable with the GPL
    --with-pastix=no
    --with-qrupdate=no
    --with-suitesparseqr=no
    --with-strumpack=no
    --with-trilinos=no
    --with-siconos=no
    --with-mfront=no
    --with-arpack=no
    --with-jdqz=no
    --with-pam=no
    --with-sasl2=no
    --with-gtest=no
    --with-charm=no
    "CPPFLAGS=-DWIN32_LEAN_AND_MEAN -DNOGDI -DNOMINMAX -D_USE_MATH_DEFINES -I$PREFIX/include/suitesparse"
    "CXXFLAGS=-O2 -std=gnu++20"
    "LDFLAGS=-static-libgcc -static-libstdc++"
)

# defines that must (REQUIRED) or must not (FORBIDDEN) be in mbconfig.h
REQUIRED=(USE_LAPACK)
FORBIDDEN=(USE_PARDISO USE_Y12)
for f in $KNOWN_FEATURES; do
    if [ "$(with "$f")" = yes ]; then REQUIRED+=("${FEATURE_DEFINE[$f]}")
    else FORBIDDEN+=("${FEATURE_DEFINE[$f]}"); fi
done

quote() { # print one argument, quoted when it contains a space
    case "$1" in *[[:space:]]*) printf "'%s'" "$1" ;; *) printf '%s' "$1" ;; esac
}
print_configure() { # the full command, one argument per line
    printf '%s' "\"$1/configure\""
    local a
    for a in "${CONFIGURE_ARGS[@]}"; do printf ' \\\n    %s' "$(quote "$a")"; done
    printf '\n'
}

MAKE_CMD="make -j$JOBS -k"

# The deciding link of mbdyn.exe: configure's LDFLAGS (overriding LDFLAGS replaces them), plus for the
# static build -all-static and -fopenmp, plus a linker map. -fopenmp: libopenblas.a and
# libsuitesparseconfig.a call OpenMP (omp_*, GOMP_parallel); a DLL brings libgomp along by itself, a static
# link needs the compiler driver to add -lgomp after the libraries, which it does for -fopenmp (libtool
# passes it through). The map path is relative (to build/mbdyn) so it needs no MSYS path conversion on its
# way to the native linker.
LINK_LDFLAGS="-static-libgcc -static-libstdc++"
[ "$LINKAGE" = static ] && LINK_LDFLAGS="$LINK_LDFLAGS -all-static -fopenmp"
LINK_LDFLAGS="$LINK_LDFLAGS -Wl,-Map,mbdyn.map"
LINK_CMD="make -C mbdyn V=1 mbdyn.exe"

if [ "$DRY_RUN" = yes ]; then
    echo "== dry run: nothing is executed"
    echo "features: ${SELECTED:-none}"
    echo "linkage:  $LINKAGE"
    echo "source:   $SRC (must contain configure; run bootstrap.sh there first)"
    echo "build:    $BUILD"
    echo
    echo "== configure (in $BUILD)"
    print_configure "$SRC"
    echo
    echo "== checks on $BUILD/include/mbconfig.h"
    for d in "${REQUIRED[@]}"; do echo "  must define:     #define $d 1"; done
    for d in "${FORBIDDEN[@]}"; do echo "  must not define: $d"; done
    echo
    echo "== make (in $BUILD)"
    echo "rm -f mbdyn/.libs/mbdyn.exe mbdyn/mbdyn.exe mbdyn-exe.txt    # before and after the first pass"
    echo "$MAKE_CMD    # failures in utils/ are expected"
    echo "$LINK_CMD $(quote "LDFLAGS=$LINK_LDFLAGS")    # decides"
    echo "  executable: $BUILD/mbdyn/.libs/mbdyn.exe, else $BUILD/mbdyn/mbdyn.exe"
    exit 0
fi

# --- environment ------------------------------------------------------------------------------------
[ "${MSYSTEM:-}" = UCRT64 ] || die "run this in an MSYS2 UCRT64 shell (MSYSTEM=${MSYSTEM:-unset})"
[ "${MINGW_PREFIX:-}" = "$PREFIX" ] || die "MINGW_PREFIX is '${MINGW_PREFIX:-unset}', expected $PREFIX"
[ -x "$SRC/configure" ] || die "$SRC/configure not found; run bootstrap.sh in the MBDyn source first"
command -v make >/dev/null || die "make not found; install the packages of docs/BUILDING.md"

SRC_ABS=$(cd "$SRC" && pwd)
mkdir -p "$BUILD"
cd "$BUILD"

# --- configure --------------------------------------------------------------------------------------
echo "== configure"
print_configure "$SRC_ABS"
if ! "$SRC_ABS/configure" "${CONFIGURE_ARGS[@]}" > configure.log 2>&1; then
    tail -n 30 configure.log >&2
    echo "-- config.log, lines about the selected features:" >&2
    grep -n -i -E 'umfpack|klu|suitesparse|lapack|blas' config.log 2>/dev/null | tail -n 30 >&2 || true
    die "configure failed (see $BUILD/configure.log and $BUILD/config.log)"
fi
grep -i -E 'umfpack|klu|lapack|blas' configure.log || true

MBCONFIG=include/mbconfig.h
[ -f "$MBCONFIG" ] || die "$MBCONFIG not found after configure"
defined() { grep -q -E "^#define $1( |$)" "$MBCONFIG"; }
missing=()
for d in "${REQUIRED[@]}"; do defined "$d" || missing+=("$d"); done
present=()
for d in "${FORBIDDEN[@]}"; do ! defined "$d" || present+=("$d"); done
[ ${#missing[@]} -eq 0 ] || die "mbconfig.h lacks: ${missing[*]}"
[ ${#present[@]} -eq 0 ] || die "mbconfig.h defines what must stay out: ${present[*]}"
echo "mbconfig.h: ${REQUIRED[*]} defined; ${FORBIDDEN[*]} not defined"

resolved() { if defined "$1"; then echo "$1 defined"; else echo "$1 not defined"; fi; }
{
    echo "configure command:"
    print_configure "$SRC_ABS" | sed 's/^/  /'
    echo
    echo "USE_* lines of mbconfig.h:"
    grep -E '^#define USE_' "$MBCONFIG" | sed 's/^/  /'
    echo
    echo "auto options, as configure resolved them:"
    echo "  --with-threads=auto: $(resolved HAVE_THREADS)"
    echo "  --enable-override-operator-new=auto: $(resolved OVERRIDE_OPERATOR_NEW)"
} > configure-info.txt

# --- make -------------------------------------------------------------------------------------------
remove_outputs() { rm -f mbdyn/.libs/mbdyn.exe mbdyn/mbdyn.exe mbdyn/mbdyn.map mbdyn-exe.txt mbdyn.map; }
remove_outputs

echo "== $MAKE_CMD"
set +o pipefail
$MAKE_CMD 2>&1 | tee make.log
set -o pipefail

failed=$(grep -E '^make(\[[0-9]+\])?: \*\*\* ' make.log | sort -u || true)
if [ -n "$failed" ]; then
    echo "-- make reported failures (expected in utils/ only):"
    echo "$failed" | sed 's/^/  /'
fi

# --- the deciding link ------------------------------------------------------------------------------
remove_outputs     # whatever the first pass linked does not count
echo "== $LINK_CMD LDFLAGS='$LINK_LDFLAGS'"
if ! $LINK_CMD "LDFLAGS=$LINK_LDFLAGS" > link.log 2>&1; then
    tail -n 40 link.log >&2
    die "linking mbdyn.exe ($LINKAGE) failed (see $BUILD/link.log)"
fi

if [ -f mbdyn/.libs/mbdyn.exe ]; then EXE=mbdyn/.libs/mbdyn.exe
elif [ -f mbdyn/mbdyn.exe ]; then EXE=mbdyn/mbdyn.exe
else die "the link succeeded but no mbdyn.exe was written (see $BUILD/link.log)"
fi
[ -f mbdyn/mbdyn.map ] && mv mbdyn/mbdyn.map mbdyn.map
[ -f mbdyn.map ] || die "the link wrote no linker map (see $BUILD/link.log)"
{
    echo "linkage: $LINKAGE"
    echo "link LDFLAGS: $LINK_LDFLAGS"
    echo "link command (from link.log):"
    grep -E '^libtool: link: ' link.log | tail -n 1 | sed 's/^/  /' || true
} > link-info.txt

EXE_ABS="$(pwd)/$EXE"
echo "$EXE_ABS" > mbdyn-exe.txt
echo "== built ($LINKAGE): $EXE_ABS"
