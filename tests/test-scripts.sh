#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-2.0-or-later
#
# test-scripts.sh - tests of the bash scripts in scripts/ against stubs (configure, make, ldd, objdump,
# pacman, gh). Needs only bash 4 or later: no MSYS2, no compiler, no MBDyn, no network.
#
# Usage: bash tests/test-scripts.sh        (exit 0 when every test passes)

set -uo pipefail

ROOT=$(cd "$(dirname "$0")/.." && pwd)
BUILD_SH="$ROOT/scripts/mbdyn-build.sh"
DLLS_SH="$ROOT/scripts/collect-dlls.sh"
T=$(mktemp -d)
trap 'rm -rf "$T"' EXIT
npass=0
nfail=0

# expect NAME EXIT PATTERN [VAR=value...] CMD... : CMD (a command or a function of this file), with the
# VAR=value settings exported, must exit with EXIT and print something matching PATTERN (empty: no check)
expect() {
    local name=$1 want=$2 pattern=$3 got
    shift 3
    (
        while [ $# -gt 0 ] && [[ $1 == [A-Za-z_]*=* ]]; do export "${1?}"; shift; done
        "$@"
    ) > "$T/out" 2>&1
    got=$?
    if [ "$got" -eq "$want" ] && { [ -z "$pattern" ] || grep -q -E -- "$pattern" "$T/out"; }; then
        npass=$((npass + 1)); echo "ok   $name"
    else
        nfail=$((nfail + 1)); echo "FAIL $name (exit $got, wanted $want; pattern: $pattern)"
        sed 's/^/     | /' "$T/out" | tail -n 15
    fi
}

# --- mbdyn-build.sh ---------------------------------------------------------------------------------
B="$T/build"
mkdir -p "$B/src" "$B/bin"
cat > "$B/src/configure" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$@" > configure-args.txt
mkdir -p include
: > include/mbconfig.h
for d in $FAKE_DEFINES; do echo "#define $d 1" >> include/mbconfig.h; done
exit "${FAKE_CONFIGURE_EXIT:-0}"
EOF
# stub make: "make -C mbdyn V=1 mbdyn.exe LDFLAGS=..." is the deciding link; anything else is the first
# pass, which (like the real one) links a dynamic exe and fails in utils/
cat > "$B/bin/make" <<'EOF'
#!/usr/bin/env bash
if [ "${1:-}" = -C ]; then
    printf '%s\n' "$@" > link-args.txt
    echo "libtool: link: g++ -o mbdyn.exe (stub)"
    if [ "${FAKE_LINK_EXIT:-0}" -ne 0 ]; then echo "undefined reference to umfpack_di_symbolic"; exit 2; fi
    case "${FAKE_EXE:-libs}" in
        libs)  mkdir -p mbdyn/.libs; : > mbdyn/.libs/mbdyn.exe; : > mbdyn/mbdyn.exe ;;
        plain) mkdir -p mbdyn; : > mbdyn/mbdyn.exe ;;
    esac
    [ -n "${FAKE_NO_MAP:-}" ] || { mkdir -p mbdyn; : > mbdyn/mbdyn.map; }
    exit 0
fi
mkdir -p mbdyn/.libs; : > mbdyn/.libs/mbdyn.exe; : > mbdyn/mbdyn.exe
echo "make[2]: *** [Makefile:500: s2s.o] Error 1"
exit 2
EOF
chmod +x "$B/src/configure" "$B/bin/make"

build() { # runs mbdyn-build.sh in a UCRT64-like environment with the stubs, in a fresh build folder
    rm -rf "$B/b"
    build_again "$@"
}
build_again() { # the same, keeping what is in the build folder
    (cd "$B" && PATH="$B/bin:$PATH" MSYSTEM=UCRT64 MINGW_PREFIX=/ucrt64 \
        bash "$BUILD_SH" --src src --build b "$@")
}
ALL="USE_LAPACK USE_UMFPACK USE_KLU HAVE_THREADS"

expect "build: dry run prints configure" 0 '--with-umfpack=yes' bash "$BUILD_SH" --dry-run
expect "build: dry run has --with-y12=no" 0 '--with-y12=no' bash "$BUILD_SH" --dry-run
expect "build: dry run requires no USE_Y12" 0 'must not define: USE_Y12' bash "$BUILD_SH" --dry-run
expect "build: dry run --features none" 0 'must not define: USE_UMFPACK' bash "$BUILD_SH" --dry-run --features none
expect "build: dry run static link" 0 'LDFLAGS=.*-all-static -fopenmp -Wl,-Map,mbdyn.map' \
    bash "$BUILD_SH" --dry-run --linkage static
n=$(bash "$BUILD_SH" --dry-run | grep -c -E -- '^ +--(enable|with)-')
expect "build: 54 explicit options (got $n)" 0 '' test "$n" -eq 54
expect "build: unknown feature" 1 "unknown feature 'pardiso'" bash "$BUILD_SH" --dry-run --features pardiso
expect "build: bad --jobs" 1 'must be a number' bash "$BUILD_SH" --jobs x
expect "build: bad --linkage" 1 'must be dynamic or static' bash "$BUILD_SH" --linkage shared
expect "build: outside UCRT64" 1 'MSYS2 UCRT64 shell' MSYSTEM=MINGW64 bash "$BUILD_SH"
expect "build: no configure" 1 'run bootstrap.sh' MSYSTEM=UCRT64 MINGW_PREFIX=/ucrt64 bash "$BUILD_SH" --src "$T/none"

expect "build: ok, exe in .libs" 0 'built \(dynamic\): .*/mbdyn/\.libs/mbdyn\.exe' FAKE_DEFINES="$ALL" build
expect "build: configure-info resolved threads" 0 'HAVE_THREADS defined' cat "$B/b/configure-info.txt"
expect "build: CPPFLAGS is one argument" 0 '^CPPFLAGS=-DWIN32_LEAN_AND_MEAN .*-I/ucrt64/include/suitesparse$' \
    cat "$B/b/configure-args.txt"
expect "build: dynamic link has a map, no -all-static" 0 '^LDFLAGS=-static-libgcc -static-libstdc\+\+ -Wl,-Map,mbdyn\.map$' \
    cat "$B/b/link-args.txt"
expect "build: map moved to the build folder" 0 '' test -f "$B/b/mbdyn.map"
expect "build: link-info records the link command" 0 'libtool: link: ' cat "$B/b/link-info.txt"
expect "build: static build" 0 'built \(static\): .*/b/mbdyn/mbdyn\.exe' FAKE_DEFINES="$ALL" FAKE_EXE=plain \
    build --linkage static
expect "build: static link uses -all-static -fopenmp" 0 '^LDFLAGS=.* -all-static -fopenmp -Wl,-Map,mbdyn\.map$' \
    cat "$B/b/link-args.txt"
expect "build: link-info says static" 0 '^linkage: static$' cat "$B/b/link-info.txt"
expect "build: ok, only mbdyn/mbdyn.exe" 0 'built \(dynamic\): .*/b/mbdyn/mbdyn\.exe' FAKE_DEFINES="$ALL" FAKE_EXE=plain build
expect "build: USE_KLU missing" 1 'lacks: USE_KLU' FAKE_DEFINES="USE_LAPACK USE_UMFPACK" build
expect "build: USE_LAPACK missing" 1 'lacks: USE_LAPACK' FAKE_DEFINES="USE_UMFPACK USE_KLU" build
expect "build: USE_PARDISO present" 1 'must stay out: USE_PARDISO' FAKE_DEFINES="$ALL USE_PARDISO" build
expect "build: USE_Y12 present (patch missing)" 1 'must stay out: USE_Y12' FAKE_DEFINES="$ALL USE_Y12" build
expect "build: configure fails" 1 'configure failed' FAKE_DEFINES="$ALL" FAKE_CONFIGURE_EXIT=1 build
expect "build: none but USE_UMFPACK" 1 'must stay out: USE_UMFPACK USE_KLU' FAKE_DEFINES="$ALL" build --features none
expect "build: link fails although the first pass made an exe" 1 'linking mbdyn.exe \(dynamic\) failed' \
    FAKE_DEFINES="$ALL" FAKE_LINK_EXIT=2 build
expect "build: link ok but no exe written" 1 'no mbdyn.exe was written' FAKE_DEFINES="$ALL" FAKE_EXE=none build
expect "build: link ok but no map" 1 'no linker map' FAKE_DEFINES="$ALL" FAKE_NO_MAP=1 build
# regression: an exe and mbdyn-exe.txt from an earlier run, then a failing link
mkdir -p "$B/b/mbdyn/.libs"; : > "$B/b/mbdyn/.libs/mbdyn.exe"; echo old > "$B/b/mbdyn-exe.txt"
expect "build: old exe + failing link fails" 1 'linking mbdyn.exe \(dynamic\) failed' \
    FAKE_DEFINES="$ALL" FAKE_LINK_EXIT=2 build_again
expect "build: ... and leaves no mbdyn-exe.txt" 0 '' test ! -e "$B/b/mbdyn-exe.txt"
expect "build: ... and no exe" 0 '' test ! -e "$B/b/mbdyn/.libs/mbdyn.exe" -a ! -e "$B/b/mbdyn/mbdyn.exe"

# --- collect-dlls.sh --------------------------------------------------------------------------------
D="$T/dlls"
mkdir -p "$D/bin" "$D/prefix" "$D/build"
# each line: file, then its direct dependencies (SYS: Windows, NF: not found)
cat > "$D/graph.txt" <<'EOF'
mbdyn.exe libopenblas.dll libumfpack.dll libklu.dll libgfortran-5.dll SYS:KERNEL32.DLL SYS:msvcrt.dll
libopenblas.dll libgfortran-5.dll libgomp-1.dll SYS:KERNEL32.DLL
libgfortran-5.dll libquadmath-0.dll libgcc_s_seh-1.dll libwinpthread-1.dll
libquadmath-0.dll libgcc_s_seh-1.dll
libgcc_s_seh-1.dll libwinpthread-1.dll
libwinpthread-1.dll SYS:KERNEL32.DLL
libgomp-1.dll libwinpthread-1.dll libgcc_s_seh-1.dll
libumfpack.dll libamd.dll libcholmod.dll libsuitesparseconfig.dll libopenblas.dll
libklu.dll libamd.dll libcolamd.dll libbtf.dll libsuitesparseconfig.dll
libcholmod.dll libamd.dll libcamd.dll libcolamd.dll libccolamd.dll libsuitesparseconfig.dll libopenblas.dll
libamd.dll libsuitesparseconfig.dll
libcamd.dll libsuitesparseconfig.dll
libcolamd.dll libsuitesparseconfig.dll
libccolamd.dll libsuitesparseconfig.dll
libbtf.dll SYS:KERNEL32.DLL
libsuitesparseconfig.dll libgomp-1.dll
EOF
for f in $(awk '$1 ~ /dll$/ {print $1}' "$D/graph.txt"); do echo "$f" > "$D/prefix/$f"; done
echo exe > "$D/build/mbdyn.exe"
# stub ldd in MSYS2's format; files in a folder named dest resolve their DLLs in that folder (unless LEAK)
cat > "$D/bin/ldd" <<EOF
#!/usr/bin/env bash
b=\$(basename "\$1"); d=\$(cd "\$(dirname "\$1")" && pwd)
line=\$(grep "^\$b " "$D/\${GRAPH:-graph.txt}") || exit 0
where="$D/prefix"; case "\$d" in */dest) [ -n "\${LEAK:-}" ] || where="\$d" ;; esac
for dep in \${line#* }; do
    case "\$dep" in
        SYS:*) printf '\t%s => /c/WINDOWS/SYSTEM32/%s (0x7ffb0000)\n' "\${dep#SYS:}" "\${dep#SYS:}" ;;
        NF:*)  printf '\t%s => not found\n' "\${dep#NF:}" ;;
        *)     printf '\t%s => %s/%s (0x7ffb1000)\n' "\$dep" "\$where" "\$dep" ;;
    esac
done
EOF
chmod +x "$D/bin/ldd"
sed 's/^libklu.dll libamd.dll/libklu.dll msys-2.0.dll libamd.dll/' "$D/graph.txt" > "$D/msys.txt"
sed 's/^mbdyn.exe /mbdyn.exe CYGWIN1.DLL /' "$D/graph.txt" > "$D/cygwin.txt"
sed 's/^libbtf.dll SYS:KERNEL32.DLL/libbtf.dll NF:libmissing.dll/' "$D/graph.txt" > "$D/notfound.txt"

dlls() { # runs collect-dlls.sh with the stub ldd
    rm -rf "$D/dest" "$D"/dll-list*
    (cd "$D" && PATH="$D/bin:$PATH" MBDYN_DLL_PREFIX="$D/prefix" bash "$DLLS_SH" build/mbdyn.exe dest)
}

expect "dlls: recursive, 15 DLLs" 0 'DLLs copied from .* \(15\)' dlls
expect "dlls: two levels deep" 0 'libccolamd\.dll' cat "$D/dll-list.txt"
n=$(find "$D/dest" -type f | wc -l)
expect "dlls: exe + 15 DLLs in dest (got $n)" 0 '' test "$n" -eq 16
expect "dlls: msys-2.0.dll" 1 'not native: .*libklu\.dll depends on msys-2\.0\.dll' GRAPH=msys.txt dlls
expect "dlls: CYGWIN1.DLL" 1 'not native: .*depends on CYGWIN1\.DLL' GRAPH=cygwin.txt dlls
expect "dlls: not found" 1 'dependency libmissing\.dll not found' GRAPH=notfound.txt dlls
expect "dlls: copy loads from prefix" 1 'still loads from' LEAK=1 dlls
expect "dlls: usage" 1 'usage:' bash "$DLLS_SH"
echo "mbdyn.exe SYS:KERNEL32.DLL SYS:ucrtbase.dll SYS:WS2_32.dll" > "$D/static.txt"
dlls_none() { # collect-dlls.sh --expect-none with the stub ldd
    rm -rf "$D/dest" "$D"/dll-list*
    (cd "$D" && PATH="$D/bin:$PATH" MBDYN_DLL_PREFIX="$D/prefix" bash "$DLLS_SH" --expect-none build/mbdyn.exe dest)
}
expect "dlls: --expect-none, static exe" 0 'DLLs copied from .* \(0\)' GRAPH=static.txt dlls_none
n=$(find "$D/dest" -type f | wc -l)
expect "dlls: --expect-none copies the exe only (got $n)" 0 '' test "$n" -eq 1
expect "dlls: --expect-none, DLLs needed" 1 'static build still needs DLLs from .*libopenblas\.dll' dlls_none

# --- check-imports.sh -------------------------------------------------------------------------------
I="$T/imports"
mkdir -p "$I/bin" "$I/sys" "$I/prefix"
for f in KERNEL32.dll ucrtbase.dll WS2_32.dll msvcrt.dll; do : > "$I/sys/$f"; done
for f in libopenblas.dll libgfortran-5.dll; do : > "$I/prefix/$f"; done
# stub objdump -p: the import tables as binutils prints them; IMPORTS / DELAY name the DLLs
cat > "$I/bin/objdump" <<'EOF'
#!/usr/bin/env bash
echo "The Import Tables (interpreted .idata section contents)"
for d in $IMPORTS; do printf '\n\tDLL Name: %s\n\tvma:  Hint/Ord Member-Name Bound-To\n' "$d"; done
if [ -n "${DELAY:-}" ]; then
    echo; echo "The Delay Import Tables (interpreted .didat section contents)"
    for d in $DELAY; do printf '\n\tDLL Name: %s\n' "$d"; done
fi
EOF
chmod +x "$I/bin/objdump"
: > "$I/mbdyn.exe"
imports() { # runs check-imports.sh with the stub objdump
    (cd "$I" && PATH="$I/bin:$PATH" MBDYN_DLL_PREFIX="$I/prefix" MBDYN_SYSTEM_DIR="$I/sys" \
        bash "$ROOT/scripts/check-imports.sh" "$@")
}
SYS_ONLY="KERNEL32.dll api-ms-win-crt-runtime-l1-1-0.dll ucrtbase.dll"
expect "imports: static, Windows only" 0 'only Windows system DLLs' IMPORTS="$SYS_ONLY" DELAY="WS2_32.dll" \
    imports --static mbdyn.exe list.txt
expect "imports: delay-load listed" 0 '^  delay +WS2_32\.dll +Windows system' cat "$I/list.txt"
expect "imports: API set accepted" 0 'api-ms-win-crt-runtime-l1-1-0\.dll +Windows API set' cat "$I/list.txt"
expect "imports: static with libopenblas.dll" 1 'libopenblas\.dll \(third-party DLL\)' \
    IMPORTS="$SYS_ONLY libopenblas.dll" imports --static mbdyn.exe
expect "imports: static with delay-loaded libgfortran" 1 'libgfortran-5\.dll \(third-party DLL\)' \
    IMPORTS="$SYS_ONLY" DELAY="libgfortran-5.dll" imports --static mbdyn.exe
expect "imports: static with an unknown DLL" 1 'libmystery\.dll \(not in ' \
    IMPORTS="$SYS_ONLY libmystery.dll" imports --static mbdyn.exe
expect "imports: dynamic with libopenblas.dll" 0 'native' IMPORTS="$SYS_ONLY libopenblas.dll" imports mbdyn.exe
expect "imports: msys-2.0.dll" 1 'msys-2\.0\.dll \(MSYS/Cygwin runtime\)' IMPORTS="$SYS_ONLY msys-2.0.dll" imports mbdyn.exe
expect "imports: no imports at all" 1 'no imports found' IMPORTS="" imports mbdyn.exe

# --- linked-archives.sh -----------------------------------------------------------------------------
M="$T/map"
mkdir -p "$M"
cat > "$M/ok.map" <<'EOF'
Archive member included to satisfy reference by file (symbol)

D:/a/_temp/msys64/ucrt64/lib/libumfpack.a(umfpack_di_symbolic.o)
                              ../libraries/libmbwrap/.libs/libmbwrap.a(umfpackwrap.o) (umfpack_di_symbolic)
D:/a/_temp/msys64/ucrt64/lib/libumfpack.a(umfpack_di_numeric.o)
                              ../libraries/libmbwrap/.libs/libmbwrap.a(umfpackwrap.o) (umfpack_di_numeric)
D:/a/_temp/msys64/ucrt64/lib/libklu.a(klu_analyze.o)   ../libraries/libmbwrap/.libs/libmbwrap.a(kluwrap.o) (klu_analyze)
D:/a/_temp/msys64/ucrt64/lib/libkernel32.a(d000123.o)
                              crt2.o (GetLastError)

Discarded input sections

 .text          0x0000000000000000        0x0 crt2.o
EOF
sed 's|libklu.a(klu_analyze.o)|libspex.a(spex_util.o)|' "$M/ok.map" > "$M/spex.map"
# ld also writes paths with a backslash before the archive name (seen on the runner: ...\lib\libstdc++.a)
sed 's|ucrt64/lib/libklu.a(klu_analyze.o)|ucrt64/lib\\libspex.a(spex_util.o)|' "$M/ok.map" > "$M/spex-backslash.map"
expect "archives: counts members" 0 '^ +2  libumfpack\.a ' bash "$ROOT/scripts/linked-archives.sh" "$M/ok.map"
expect "archives: one-line entries too" 0 '^ +1  libklu\.a ' bash "$ROOT/scripts/linked-archives.sh" "$M/ok.map"
expect "archives: stops at the next heading" 0 'no SPEX' bash "$ROOT/scripts/linked-archives.sh" "$M/ok.map"
expect "archives: SPEX linked in" 1 'may not go into a GPL-2.0-only program: libspex\.a' \
    bash "$ROOT/scripts/linked-archives.sh" "$M/spex.map"
expect "archives: SPEX behind a backslash" 1 'may not go into a GPL-2.0-only program: libspex\.a' \
    bash "$ROOT/scripts/linked-archives.sh" "$M/spex-backslash.map"
sed 's|libklu.a(klu_analyze.o)|libcholmod.a(cholmod_l_common.o)|' "$M/ok.map" > "$M/cholmod.map"
expect "archives: CHOLMOD linked in (Apache-2.0 headers)" 1 'may not go into a GPL-2.0-only program: libcholmod\.a' \
    bash "$ROOT/scripts/linked-archives.sh" "$M/cholmod.map"
expect "archives: missing map" 1 'linker map not found' bash "$ROOT/scripts/linked-archives.sh" "$M/none.map"
printf 'nothing\n' > "$M/empty.map"
expect "archives: map without the section" 1 "no 'Archive member included' section" \
    bash "$ROOT/scripts/linked-archives.sh" "$M/empty.map"

# --- collect-licenses.sh ----------------------------------------------------------------------------
L="$T/lic"
R="$L/ucrt64"
mkdir -p "$L/bin" "$L/db" "$L/mbdyn" "$R/lib" "$R/include/suitesparse"
echo "GPL-2 text" > "$L/mbdyn/COPYING"
# packages: name|version|base|licence field|url|files (lib + licence files, space-separated)
cat > "$L/packages.txt" <<'EOF'
mingw-w64-ucrt-x86_64-suitesparse|7.14.1-1|mingw-w64-suitesparse|spdx:LGPL-3.0-or-later AND BSD-3-Clause AND Apache-2.0|https://suitesparse|lib/libumfpack.a lib/libklu.a lib/libcholmod.a lib/libamd.a lib/libsuitesparseconfig.a share/licenses/suitesparse/LICENSE
mingw-w64-ucrt-x86_64-gcc|16.2.0-7|mingw-w64-gcc|spdx:GPL-3.0-or-later WITH GCC-exception-3.1 AND GFDL-1.3-or-later|https://gcc|lib/libquadmath.a lib/libstdc++.a share/licenses/gcc/COPYING3 share/licenses/gcc/COPYING.RUNTIME
mingw-w64-ucrt-x86_64-libquadmath|16.2.0-7|mingw-w64-gcc|spdx:LGPL-2.1-or-later|https://gcc|share/licenses/libquadmath/COPYING.LIB
mingw-w64-ucrt-x86_64-libgfortran|16.2.0-7|mingw-w64-gcc|spdx:GPL-3.0-or-later WITH GCC-exception-3.1|https://gcc|lib/libgfortran.a share/licenses/libgfortran/COPYING.RUNTIME
mingw-w64-ucrt-x86_64-openblas|0.3.34-1|mingw-w64-openblas|spdx:BSD-3-Clause|https://openblas|lib/libopenblas.a share/licenses/OpenBLAS/LICENSE share/licenses/OpenBLAS/LICENSE-lapack
mingw-w64-ucrt-x86_64-badlib|1.0-1|mingw-w64-badlib|spdx:GPL-3.0-only|https://bad|lib/libbad.a share/licenses/badlib/COPYING
mingw-w64-ucrt-x86_64-nolic|1.0-1|mingw-w64-nolic|spdx:MIT|https://nolic|lib/libnolic.a
mingw-w64-ucrt-x86_64-oddlib|1.0-1|mingw-w64-oddlib|spdx:LicenseRef-Custom|https://odd|lib/liboddlib.a share/licenses/oddlib/LICENSE
mingw-w64-ucrt-x86_64-oldlib|1.0-1|mingw-w64-oldlib|custom|https://old|lib/liboldlib.a share/licenses/oldlib/LICENSE
mingw-w64-ucrt-x86_64-orlib|1.0-1|mingw-w64-orlib|spdx:LGPL-3.0-or-later OR GPL-2.0-or-later|https://or|lib/liborlib.a share/licenses/orlib/COPYING
mingw-w64-ucrt-x86_64-dual|1.0-1|mingw-w64-dual|spdx:(MIT OR Apache-2.0) AND ZPL-2.1|https://dual|lib/libdual.a share/licenses/dual/COPYING
mingw-w64-ucrt-x86_64-apache|1.0-1|mingw-w64-apache|spdx:Apache-2.0 OR LicenseRef-Other|https://ap|lib/libapache.a share/licenses/apache/LICENSE
EOF
while IFS='|' read -r name ver base lic url files; do
    mkdir -p "$L/db/$name-$ver"
    printf '%%NAME%%\n%s\n\n%%BASE%%\n%s\n' "$name" "$base" > "$L/db/$name-$ver/desc"
    for f in $files; do mkdir -p "$(dirname "$R/$f")"; echo "$f" > "$R/$f"; done
done < "$L/packages.txt"
cat > "$R/share/licenses/suitesparse/LICENSE" <<'EOF'
This file lists all licenses for all packages in SuiteSparse.
==> AMD/Doc/License.txt <==
AMD License: BSD 3-clause:
==> CHOLMOD/Doc/License.txt <==
        --------------------------------------------------------------------------------
        ==> Check/License.txt <==
        --------------------------------------------------------------------------------
            GNU Lesser General Public License, version 2.1 of the License, or (at your option) any later version.
        --------------------------------------------------------------------------------
        ==> Supernodal/License.txt <==
        --------------------------------------------------------------------------------
            modify it under the terms of the GNU General Public License
            as published by the Free Software Foundation; either version 2
            of the License, or (at your option) any later version.
        --------------------------------------------------------------------------------
        ==> Include/License.txt <==
        --------------------------------------------------------------------------------
            CHOLMOD/Include/cholmod.h            SPDX-License-Identifier: Apache-2.0
==> KLU/Doc/License.txt <==
KLU: GNU Lesser General Public License, version 2.1 of the License, or (at your option) any later version.
==> UMFPACK/Doc/License.txt <==
UMFPACK: GNU General Public License, version 2 of the License, or (at your option) any later version.
==> GraphBLAS/LICENSE <==
Apache License 2.0
EOF
printf '// SuiteSparse_config.h\n// SPDX-License-Identifier: BSD-3-clause\n#ifndef X\n' > "$R/include/suitesparse/SuiteSparse_config.h"
cat > "$L/bin/pacman" <<EOF
#!/usr/bin/env bash
P="$L/packages.txt"; R="$R"
case "\$1" in
    -Qqo) f=\${2#"\$R/"}; awk -F'|' -v f="\$f" '{ n = split(\$6, a, " "); for (i = 1; i <= n; i++) if (a[i] == f) { print \$1; exit 0 } }' "\$P" | grep . || exit 1 ;;
    -Q)   awk -F'|' -v p="\$2" '\$1 == p { print \$1, \$2 }' "\$P" ;;
    -Qi)  awk -F'|' -v p="\$2" '\$1 == p { print "Name            : " \$1; print "Licenses        : " \$4; print "URL             : " \$5 }' "\$P" ;;
    -Qql) awk -F'|' -v p="\$2" -v r="\$R" '\$1 == p { n = split(\$6, a, " "); for (i = 1; i <= n; i++) print r "/" a[i] }' "\$P" ;;
esac
EOF
chmod +x "$L/bin/pacman"
archives() { # an archives.txt as linked-archives.sh writes it, from archive names
    echo "Archives linked into the executable (members, archive, path):"
    echo "   86  libbase.a                      ../mbdyn/base/.libs/libbase.a"
    for a in "$@"; do printf '   %d  %-30s %s\n' 3 "$a" "$R/lib/$a"; done
}
GOOD="libumfpack.a libklu.a libcholmod.a libamd.a libsuitesparseconfig.a libquadmath.a libstdc++.a libgfortran.a libopenblas.a"
archives $GOOD > "$L/good.txt"
archives $GOOD libbad.a > "$L/bad.txt"
archives $GOOD libnolic.a > "$L/nolic.txt"
printf 'SuiteSparse/CHOLMOD/Include/License.txt\tApache-2.0\tAPPROVED test\treason\n' > "$L/accepted.txt"
printf 'SuiteSparse/CHOLMOD/Include/License.txt\tApache-2.0\tPROPOSED test\treason\n' > "$L/proposed.txt"
: > "$L/none.txt"
lic() { # collect-licenses.sh with the stub pacman; $1 archives, $2 accepted file
    rm -rf "$L/out"
    PATH="$L/bin:$PATH" MBDYN_ROOT="$R" MBDYN_PACMAN_DB="$L/db" MBDYN_ACCEPTED="$2" \
        bash "$ROOT/scripts/collect-licenses.sh" "$1" "$L/mbdyn" "$L/out" "$L/sources.tsv"
}
expect "licences: all fine with the Apache point approved" 0 'none conflicts with GPL-2.0-only' \
    lic "$L/good.txt" "$L/accepted.txt"
expect "licences: MBDyn COPYING copied" 0 '' test -f "$L/out/licenses/MBDyn/COPYING.txt"
expect "licences: LAPACK text of OpenBLAS" 0 '' test -f "$L/out/licenses/OpenBLAS/LICENSE-lapack"
expect "licences: libquadmath LGPL from its sibling package" 0 '' test -f "$L/out/licenses/libquadmath/COPYING.LIB"
expect "licences: SuiteSparse judged per component" 0 'KLU: KLU/Doc/License.txt: LGPL-2.1-or-later' \
    cat "$L/out/THIRD-PARTY-NOTICES.txt"
expect "licences: SuiteSparse_config from its header" 0 'SuiteSparse_config: no LICENSE section; header SuiteSparse_config.h: SPDX BSD-3-clause' \
    cat "$L/out/THIRD-PARTY-NOTICES.txt"
expect "licences: GraphBLAS section not judged (not linked)" 1 '' grep -q GraphBLAS "$L/out/THIRD-PARTY-NOTICES.txt"
expect "licences: accepted point listed" 0 'CHOLMOD/Include/License.txt \(Apache-2.0\) - APPROVED' cat "$L/out/THIRD-PARTY-NOTICES.txt"
expect "licences: one source package per base" 0 '^mingw-w64-gcc	16\.2\.0-7	https://mirror\.msys2\.org/mingw/sources/mingw-w64-gcc-16\.2\.0-7\.src\.tar\.zst	gcc libgfortran	mingw-w64-gcc-16\.2\.0-7\.src\.tar\.zst	$' \
    cat "$L/sources.tsv"
n=$(wc -l < "$L/sources.tsv")
expect "licences: three source packages (got $n)" 0 '' test "$n" -eq 3
expect "licences: CHOLMOD/Include Apache without approval" 1 'SuiteSparse/CHOLMOD/Include/License.txt: Apache-2.0' \
    lic "$L/good.txt" "$L/none.txt"
expect "licences: PROPOSED point passes, marked" 0 'PROPOSED test' lic "$L/good.txt" "$L/proposed.txt"
expect "licences: GPL-3.0-only package" 1 'badlib: GPL-3.0-only' lic "$L/bad.txt" "$L/accepted.txt"
expect "licences: package without licence text" 1 'nolic.* installs no licence text' lic "$L/nolic.txt" "$L/accepted.txt"

# only licences on the list pass; anything else needs a review in accepted.txt
archives $GOOD liboddlib.a > "$L/odd.txt"
expect "licences: unknown licence needs a review" 1 'oddlib: LicenseRef-Custom \(not on the list of known licences' \
    lic "$L/odd.txt" "$L/accepted.txt"
{ cat "$L/accepted.txt"; printf 'oddlib\tLicenseRef-Custom\tAPPROVED test\treviewed\n'; } > "$L/acc-odd.txt"
expect "licences: unknown licence accepted after review" 0 'oddlib \(LicenseRef-Custom\) - APPROVED test' \
    lic "$L/odd.txt" "$L/acc-odd.txt"
archives $GOOD liboldlib.a > "$L/old.txt"
expect "licences: licence field without SPDX needs a review" 1 'oldlib: custom \(not on the list' \
    lic "$L/old.txt" "$L/accepted.txt"
archives $GOOD liborlib.a libdual.a > "$L/or.txt"
expect "licences: OR with a GPL-2.0-compatible choice, ZPL-2.1" 0 'none conflicts with GPL-2.0-only' \
    lic "$L/or.txt" "$L/accepted.txt"
archives $GOOD libapache.a > "$L/apache.txt"
expect "licences: OR without a compatible choice" 1 'apache: Apache-2.0 OR LicenseRef-Other$' \
    lic "$L/apache.txt" "$L/accepted.txt"

# SuiteSparse 7.14 nests CHOLMOD's module sections, indented, under CHOLMOD/Doc/License.txt
lic "$L/good.txt" "$L/accepted.txt" > /dev/null 2>&1
expect "licences: nested CHOLMOD module gets its component" 0 'CHOLMOD: CHOLMOD/Supernodal/License.txt: GPL-2.0-or-later' \
    cat "$L/out/THIRD-PARTY-NOTICES.txt"
expect "licences: nested LGPL module" 0 'CHOLMOD: CHOLMOD/Check/License.txt: LGPL-2.1-or-later' \
    cat "$L/out/THIRD-PARTY-NOTICES.txt"
expect "licences: CHOLMOD heading without text noted, not judged" 0 'CHOLMOD: CHOLMOD/Doc/License.txt: heading only' \
    cat "$L/out/THIRD-PARTY-NOTICES.txt"
expect "licences: nested section not taken as a component of its own" 1 '' \
    grep -q -E '^    (Check|Supernodal|Include):' "$L/out/THIRD-PARTY-NOTICES.txt"
SSL="$R/share/licenses/suitesparse/LICENSE"
cp "$SSL" "$L/LICENSE.nested"
# the older form, nested markers that already carry the component
sed -i -E 's/^( +)==> (Check|Supernodal|Include)\//\1==> CHOLMOD\/\2\//' "$SSL"
expect "licences: nested markers with the component in front" 1 'Apache-2.0' \
    lic "$L/good.txt" "$L/none.txt"
expect "licences: ... named once, not twice" 1 '' grep -q 'CHOLMOD/CHOLMOD' "$L/out/THIRD-PARTY-NOTICES.txt"
# a CHOLMOD heading with neither text nor module sections must not pass
printf '==> AMD/Doc/License.txt <==\nBSD\n==> CHOLMOD/Doc/License.txt <==\n------\n==> KLU/Doc/License.txt <==\nGNU Lesser General Public License, version 2.1 of the License\n==> UMFPACK/Doc/License.txt <==\nGNU General Public License, version 2 of the License\n' > "$SSL"
expect "licences: empty CHOLMOD section alone fails" 1 'SuiteSparse/CHOLMOD/Doc/License.txt: unclassified' \
    lic "$L/good.txt" "$L/accepted.txt"
cp "$L/LICENSE.nested" "$SSL"

# SuiteSparse built from source (build-suitesparse.sh): archives in its install manifest, not in a package
LBD="$L/lb"
mkdir -p "$LBD/src/UMFPACK/Doc" "$LBD/src/KLU/Doc" "$LBD/src/AMD/Doc" "$R/local/lib"
cp "$L/LICENSE.nested" "$LBD/src/LICENSE.txt"
echo "UMFPACK: GNU General Public License, version 2 of the License, or (at your option) any later version." \
    > "$LBD/src/UMFPACK/Doc/License.txt"
echo "KLU: GNU Lesser General Public License, version 2.1 of the License" > "$LBD/src/KLU/Doc/License.txt"
echo "AMD License: BSD 3-clause" > "$LBD/src/AMD/Doc/License.txt"
echo "tarball" > "$LBD/SuiteSparse-7.14.1.tar.gz"
: > "$LBD/install-manifest.txt"
for a in libumfpack.a libklu.a libamd.a libsuitesparseconfig.a; do
    echo "$a" > "$R/local/lib/$a"; echo "$R/local/lib/$a" >> "$LBD/install-manifest.txt"
done
printf 'name\tSuiteSparse\nversion\t7.14.1\nurl\thttps://example/v7.14.1.tar.gz\nupstream\thttps://example\nasset\tSuiteSparse-7.14.1.tar.gz\ntarball\t%s\nsource\t%s\nmanifest\t%s\n' \
    "$LBD/SuiteSparse-7.14.1.tar.gz" "$LBD/src" "$LBD/install-manifest.txt" > "$LBD/suitesparse.local"
{
    archives libquadmath.a libstdc++.a libgfortran.a libopenblas.a
    for a in libumfpack.a libklu.a libamd.a libsuitesparseconfig.a; do printf '   %d  %-30s %s\n' 4 "$a" "$R/local/lib/$a"; done
} > "$L/local.txt"
llic() { # lic with the local build
    rm -rf "$L/out"
    PATH="$L/bin:$PATH" MBDYN_ROOT="$R" MBDYN_PACMAN_DB="$L/db" MBDYN_ACCEPTED="$2" MBDYN_LOCAL_BUILD="$3" \
        bash "$ROOT/scripts/collect-licenses.sh" "$1" "$L/mbdyn" "$L/out" "$L/sources.tsv"
}
expect "local build: passes without any accepted point (no CHOLMOD)" 0 'none conflicts with GPL-2.0-only' \
    llic "$L/local.txt" "$L/none.txt" "$LBD/suitesparse.local"
expect "local build: named as built from source" 0 'SuiteSparse 7\.14\.1  \(built from the upstream source' \
    cat "$L/out/THIRD-PARTY-NOTICES.txt"
expect "local build: components judged from its LICENSE.txt" 0 'UMFPACK: UMFPACK/Doc/License.txt: GPL-2\.0-or-later' \
    cat "$L/out/THIRD-PARTY-NOTICES.txt"
expect "local build: no CHOLMOD section judged" 1 '' grep -q -E '^ +CHOLMOD:|CHOLMOD/' "$L/out/THIRD-PARTY-NOTICES.txt"
expect "local build: LICENSE.txt and component licences copied" 0 '' \
    test -f "$L/out/licenses/suitesparse/LICENSE.txt" -a -f "$L/out/licenses/suitesparse/UMFPACK/License.txt"
expect "local build: source line with the local tarball" 0 \
    "^SuiteSparse	7\.14\.1	https://example/v7\.14\.1\.tar\.gz	suitesparse-from-source	SuiteSparse-7\.14\.1\.tar\.gz	$LBD/SuiteSparse-7\.14\.1\.tar\.gz$" \
    cat "$L/sources.tsv"
echo "$R/local/lib/libextra.a" > "$R/local/lib/libextra.a"
{ cat "$L/local.txt"; printf '   %d  %-30s %s\n' 1 libextra.a "$R/local/lib/libextra.a"; } > "$L/local-extra.txt"
expect "local build: archive in neither a package nor the manifest" 1 'nor a local build' \
    llic "$L/local-extra.txt" "$L/none.txt" "$LBD/suitesparse.local"
grep -v '^manifest' "$LBD/suitesparse.local" > "$LBD/broken.local"
expect "local build: descriptor without manifest" 1 "no 'manifest'" \
    llic "$L/local.txt" "$L/none.txt" "$LBD/broken.local"

# --- build-suitesparse.sh ---------------------------------------------------------------------------
B="$T/ssb"
mkdir -p "$B"
printf '%s\n' /ucrt64/include/suitesparse/umfpack.h /ucrt64/lib/libsuitesparseconfig.a /ucrt64/lib/libamd.a \
    /ucrt64/lib/libcolamd.a /ucrt64/lib/libbtf.a /ucrt64/lib/libklu.a /ucrt64/lib/libumfpack.a \
    /ucrt64/bin/libumfpack.dll > "$B/good.txt"
expect "suitesparse: manifest of the six projects" 0 'only suitesparse_config;amd;colamd;btf;klu;umfpack' \
    bash "$ROOT/scripts/build-suitesparse.sh" --check-manifest "$B/good.txt"
{ cat "$B/good.txt"; echo /ucrt64/lib/libcholmod.a; } > "$B/cholmod.txt"
expect "suitesparse: CHOLMOD installed" 1 'must not be there.*libcholmod' \
    bash "$ROOT/scripts/build-suitesparse.sh" --check-manifest "$B/cholmod.txt"
{ cat "$B/good.txt"; echo 'D:/a/_temp/msys64/ucrt64/include/suitesparse/camd.h'; } > "$B/camd.txt"
expect "suitesparse: CAMD installed (Windows path)" 1 'must not be there.*camd' \
    bash "$ROOT/scripts/build-suitesparse.sh" --check-manifest "$B/camd.txt"
grep -v libklu.a "$B/good.txt" > "$B/noklu.txt"
expect "suitesparse: KLU missing" 1 'libklu\.a not installed' \
    bash "$ROOT/scripts/build-suitesparse.sh" --check-manifest "$B/noklu.txt"
printf '#!/usr/bin/env bash\nexit 0\n' > "$B/pacman-has"; printf '#!/usr/bin/env bash\nexit 1\n' > "$B/pacman-not"
chmod +x "$B/pacman-has" "$B/pacman-not"
expect "suitesparse: refuses next to MSYS2's package" 1 'mingw-w64-ucrt-x86_64-suitesparse is installed' \
    MBDYN_PACMAN="$B/pacman-has" bash "$ROOT/scripts/build-suitesparse.sh" --work "$B/w1"
echo "not the real source" > "$B/fake.tar.gz"
fake=$B/fake.tar.gz; command -v cygpath >/dev/null && fake=$(cygpath -m "$fake")
expect "suitesparse: wrong SHA256 of the source" 1 'SHA256 of .* is [0-9a-f]{64}, expected 0{64}' \
    MBDYN_PACMAN="$B/pacman-not" MBDYN_SS_URL="file:///${fake#/}" MBDYN_SS_SHA256="$(printf '0%.0s' {1..64})" \
    bash "$ROOT/scripts/build-suitesparse.sh" --work "$B/w2"
expect "suitesparse: --jobs must be a number" 1 'must be a number' \
    bash "$ROOT/scripts/build-suitesparse.sh" --jobs x

# --- draft-release.sh -------------------------------------------------------------------------------
# stub gh: the releases in $GH_STATE/releases.tsv (tag TAB draft TAB title), the uploaded assets of a tag in
# $GH_STATE/<tag>.assets, every change in $GH_STATE/log. FAKE_LOST: an asset whose upload is lost;
# FAKE_CREATE_FAIL: "release create" fails like the HTTP 403 of a changed workflow; FAKE_PUBLISH_FAIL: so does
# publishing ("release edit --draft=false").
G="$T/gh"
mkdir -p "$G/bin" "$G/files" "$G/bad"
cat > "$G/bin/gh" <<'EOF'
#!/usr/bin/env bash
s=$GH_STATE
[ "$1" = release ] || { echo "stub gh: unexpected $*" >&2; exit 2; }
cmd=$2; tag=${3:-}; shift 3
title=; draft=false; publish=no; files=()
while [ $# -gt 0 ]; do
    case $1 in
        --title) title=$2; shift 2 ;;
        --repo|--target|--notes-file|--limit|--json|--jq) shift 2 ;;
        --draft) draft=true; shift ;;
        --draft=false) publish=yes; shift ;;
        --prerelease|--prerelease=false|--latest|--yes) shift ;;
        *) files+=("$1"); shift ;;
    esac
done
case $cmd in
    list) cat "$s/releases.tsv" ;;
    delete)
        echo "delete $tag" >> "$s/log"
        awk -F '\t' -v t="$tag" '!d && $1 == t { d = 1; next } 1' "$s/releases.tsv" > "$s/r"
        mv "$s/r" "$s/releases.tsv" ;;
    create)
        [ -z "${FAKE_CREATE_FAIL:-}" ] || { echo "HTTP 403: Resource not accessible by integration" >&2; exit 1; }
        printf '%s\t%s\t%s\n' "$tag" "$draft" "$title" >> "$s/releases.tsv"
        printf '%s\n' "${files[@]}" | grep -v -x -F "${FAKE_LOST:-//none//}" > "$s/$tag.assets"
        echo "create $tag" >> "$s/log"
        echo "https://github.com/x/y/releases/tag/untagged-1" ;;
    view) cat "$s/$tag.assets" ;;
    edit)
        if [ "$publish" = yes ]; then
            [ -z "${FAKE_PUBLISH_FAIL:-}" ] || { echo "HTTP 403: Resource not accessible by integration" >&2; exit 1; }
            awk -F '	' -v OFS='	' -v t="$tag" '$1 == t { $2 = "false" } 1' "$s/releases.tsv" > "$s/r"
            mv "$s/r" "$s/releases.tsv"
            echo "publish $tag" >> "$s/log"
            exit 0
        fi
        awk -F '\t' -v OFS='\t' -v t="$tag" -v n="$title" '$1 == t && $2 == "true" { $3 = n } 1' \
            "$s/releases.tsv" > "$s/r"
        mv "$s/r" "$s/releases.tsv" ;;
    *) echo "stub gh: unexpected release $cmd" >&2; exit 2 ;;
esac
EOF
chmod +x "$G/bin/gh"
for f in mbdyn.exe mbdyn-windows-x64-t.zip SuiteSparse-7.14.1.tar.gz; do echo "$f" > "$G/files/$f"; done
echo "notes" > "$G/files/release-notes.md"
(cd "$G/files" && sha256sum mbdyn.exe mbdyn-windows-x64-t.zip SuiteSparse-7.14.1.tar.gz > SHA256SUMS.txt)
cp "$G/files"/* "$G/bad/"; echo "changed" > "$G/bad/mbdyn.exe"
RT=mbdyn-abcdef12-20261205
RM="MBDyn abcdef12 for Windows x64 (20261205)"
RN="MBDyn abcdef12 for Windows x64 (20261205, nightly develop)"
RMre='MBDyn abcdef12 for Windows x64 \(20261205\)'
RNre='MBDyn abcdef12 for Windows x64 \(20261205, nightly develop\)'
rel() { # rel NIGHTLY "releases before, one 'tag|draft|title' per line": draft-release.sh with the stub gh;
        # prints the script's output, then the changes and the releases after it ('|' for TAB)
    rm -rf "$G/s"; mkdir -p "$G/s"; : > "$G/s/log"; : > "$G/s/releases.tsv"
    [ -z "$2" ] || printf '%s\n' "$2" | tr '|' '\t' > "$G/s/releases.tsv"
    local code=0
    PATH="$G/bin:$PATH" GH_STATE="$G/s" TAG=$RT KIND=prerelease NIGHTLY=$1 GITHUB_REPOSITORY=x/y \
        GITHUB_SHA=0123abc GITHUB_STEP_SUMMARY='' bash "$ROOT/scripts/draft-release.sh" "${FILES:-$G/files}" ||
        code=$?
    echo "--- changes: $(tr '\n' ',' < "$G/s/log")"
    echo "--- drafts of $RT: $(grep -c "^$RT	" "$G/s/releases.tsv")"
    tr '\t' '|' < "$G/s/releases.tsv"
    return $code
}
expect "release: by hand, new draft gets its title" 0 "^$RT\|true\|$RMre$" rel no ""
expect "release: ... with every file" 0 "" \
    diff "$G/s/$RT.assets" <(printf '%s\n' SHA256SUMS.txt SuiteSparse-7.14.1.tar.gz mbdyn-windows-x64-t.zip mbdyn.exe)
expect "release: nightly, new draft titled nightly develop" 0 "^$RT\|true\|$RNre$" rel yes ""
expect "release: no '(incomplete)' left on a complete draft" 1 "" grep -q incomplete "$G/s/releases.tsv"
expect "release: nightly replaces a nightly draft of its tag" 0 "changes: delete $RT,create $RT,$" \
    rel yes "$RT|true|$RN"
expect "release: nightly leaves a draft started by hand" 0 "the nightly run leaves it" rel yes "$RT|true|$RM"
expect "release: ... and creates and deletes nothing" 0 "changes: $" rel yes "$RT|true|$RM"
expect "release: ... also an incomplete one" 0 "changes: $" rel yes "$RT|true|$RM (incomplete)"
expect "release: by hand replaces a draft started by hand" 0 "drafts of $RT: 1$" rel no "$RT|true|$RM"
expect "release: by hand replaces a nightly draft" 0 "^$RT\|true\|$RMre$" rel no "$RT|true|$RN"
expect "release: by hand replaces two drafts of its tag" 0 "changes: delete $RT,delete $RT,create $RT,$" \
    rel no "$RT|true|$RN
$RT|true|$RM"
expect "release: a published release is never touched" 1 "published already" rel no "$RT|false|$RM"
expect "release: ... not by a nightly run either" 1 "changes: $" rel yes "$RT|false|$RN"
OLDN="mbdyn-11111111-20261204|true|MBDyn 11111111 for Windows x64 (20261204, nightly develop)"
OLDI="mbdyn-22222222-20261203|true|MBDyn 22222222 for Windows x64 (20261203, nightly develop) (incomplete)"
OLDM="mbdyn-33333333-20261204|true|MBDyn 33333333 for Windows x64 (20261204)"
OLDP="mbdyn-192cc159-20261203|false|MBDyn 192cc159 for Windows x64 (20261203)"
expect "release: nightly removes the older nightly drafts" 0 \
    "changes: create $RT,delete mbdyn-11111111-20261204,delete mbdyn-22222222-20261203,$" \
    rel yes "$OLDN
$OLDI
$OLDM
$OLDP"
expect "release: ... keeps drafts by hand" 0 "^mbdyn-33333333-20261204\|true" rel yes "$OLDM"
expect "release: ... keeps published releases" 0 "^mbdyn-192cc159-20261203\|false" rel yes "$OLDP"
expect "release: by hand removes no other draft" 0 "changes: create $RT,$" rel no "$OLDN
$OLDM"
expect "release: a lost upload fails the run" 1 "lacks files" FAKE_LOST=SuiteSparse-7.14.1.tar.gz rel no ""
expect "release: ... names the file" 1 "< SuiteSparse-7\.14\.1\.tar\.gz" FAKE_LOST=SuiteSparse-7.14.1.tar.gz rel no ""
expect "release: ... removes the draft" 1 "changes: create $RT,delete $RT,$" \
    FAKE_LOST=SuiteSparse-7.14.1.tar.gz rel no ""
expect "release: creating fails (HTTP 403)" 1 "start the build again from the current branch" \
    FAKE_CREATE_FAIL=1 rel no ""
expect "release: files that differ from SHA256SUMS.txt" 1 "changes: $" FILES="$G/bad" rel no ""
expect "release: PUBLISH publishes the nightly build" 0 "^$RT\|false\|$RNre$" PUBLISH=yes rel yes ""
expect "release: ... after the complete draft" 0 "changes: create $RT,publish $RT,$" PUBLISH=yes rel yes ""
expect "release: ... then removes the older nightly drafts" 0     "changes: create $RT,publish $RT,delete mbdyn-11111111-20261204,$" PUBLISH=yes rel yes "$OLDN
$OLDP"
expect "release: ... not over a draft started by hand" 0 "changes: $" PUBLISH=yes rel yes "$RT|true|$RM"
expect "release: publishing fails (HTTP 403)" 1 "the complete draft stays" PUBLISH=yes FAKE_PUBLISH_FAIL=1 rel yes ""
expect "release: ... and the draft stays" 1 "^$RT\|true\|$RNre$" PUBLISH=yes FAKE_PUBLISH_FAIL=1 rel yes ""

echo
echo "$npass passed, $nfail failed"
[ "$nfail" -eq 0 ]
