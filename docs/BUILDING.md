# Building MBDyn for Windows yourself

The same steps as the CI (`.github/workflows/build.yml`), by hand under MSYS2. This page describes the
scripts; it does not repeat them. Why the build is made this way: [`DECISIONS.md`](DECISIONS.md).

## 1. Install MSYS2

Install MSYS2 from <https://www.msys2.org/> and open the **MSYS2 UCRT64** shell (not MSYS or MINGW64; the
build script refuses to run elsewhere).

## 2. Packages

```bash
pacman -S --needed git make zip unzip curl \
    mingw-w64-ucrt-x86_64-toolchain mingw-w64-ucrt-x86_64-gcc-fortran \
    mingw-w64-ucrt-x86_64-autotools \
    mingw-w64-ucrt-x86_64-openblas mingw-w64-ucrt-x86_64-lapack \
    mingw-w64-ucrt-x86_64-cmake mingw-w64-ucrt-x86_64-ninja
```

Do **not** install `mingw-w64-ucrt-x86_64-suitesparse` (remove it with `pacman -R` if you have it): it is
built with CHOLMOD, whose Apache-2.0 headers cannot go into a GPL-2.0-only program. Build SuiteSparse
without CHOLMOD instead, from the root of this repository:

```bash
scripts/build-suitesparse.sh --work suitesparse-build
```

It downloads the SuiteSparse source (pinned by SHA256), builds SuiteSparse_config, AMD, COLAMD, BTF, KLU
and UMFPACK, installs them into `/ucrt64`, and stops if anything of CHOLMOD gets in.

The release's `BUILD-INFO.txt` lists the exact package versions of that build (`pacman -Q`) and how
SuiteSparse was built; the sources of the libraries linked in are assets of the release.

## 3. MBDyn source at the commit

```bash
git clone https://public.gitlab.polimi.it/DAER/mbdyn.git mbdyn-src
git -C mbdyn-src checkout 192cc159596389ff2d811df9a0c418055229578f
```

Or unpack `mbdyn-source-<commit>.tar.gz` from the release (then `git init` it, or apply the patch with
`patch -p1` instead of `git apply`). The MBDyn GitLab sometimes refuses connections for a few minutes; try
again.

## 4. Patch and bootstrap

```bash
git -C mbdyn-src apply ../patches/0001-configure-honour-with-y12-no.patch
(cd mbdyn-src && sh bootstrap.sh)
```

The patch makes `--with-y12=no` effective (MBDyn's configure otherwise enables Y12 whenever a Fortran
compiler exists); without it `mbdyn-build.sh` stops because `USE_Y12` is defined.

## 5. Configure and build

```bash
scripts/mbdyn-build.sh --src mbdyn-src --build build-static --linkage static
```

- `--dry-run` prints the full configure command, the `mbconfig.h` checks and the make commands without
  running anything.
- `--linkage dynamic` (the default) builds the reference that needs the DLLs beside it.
- The script checks `include/mbconfig.h` (UMFPACK, KLU, LAPACK present; PARDISO and Y12 absent), runs
  `make -j4 -k`, then links `mbdyn.exe` once more on its own: that link decides. For the static build it
  adds `-all-static -fopenmp` to that link only. It writes `link.log`, `link-info.txt` and the linker map
  `mbdyn.map` in the build folder, and the path of the exe in `mbdyn-exe.txt`.

## 6. Expected errors

`make -k` fails in `utils/` on `s2s`, `socket2stream` and `stream2socket` (they need Unix sockets). That is
expected and does not affect `mbdyn.exe`; only the final link decides.

## 7. Check and test

```bash
EXE=$(cat build-static/mbdyn-exe.txt)
scripts/check-imports.sh --static "$EXE"                    # Windows system DLLs only
scripts/linked-archives.sh build-static/mbdyn.map            # what the linker put in
scripts/collect-dlls.sh --expect-none "$EXE" dist/mbdyn      # copies the exe alone into dist/mbdyn
```

Then, in a plain PowerShell (not the MSYS2 shell):

```powershell
.\scripts\smoke-test.ps1 -Exe .\dist\mbdyn\mbdyn.exe -Unavailable y12
```

It runs `tests/pendulum.mbd` with `naive, colamd`, `umfpack` and `klu`, checks the pendulum length and that
the three agree, checks that `y12` is refused, and prints the `LINEAR_SOLVERS` line.

## Relinking with a modified library

`mbdyn.exe` is statically linked. To use a modified version of one of the libraries in it (for example a
patched KLU, which is LGPL-2.1-or-later):

1. Build and install the modified library as a static archive under `/ucrt64/lib`. For KLU, UMFPACK or
   another part of SuiteSparse: change the source in `SuiteSparse-<version>.tar.gz` from the release and
   build it as `scripts/build-suitesparse.sh` does (its CMake options are in `BUILD-INFO.txt`). For an
   MSYS2 package: unpack its source package from the release, change it, `makepkg-mingw`, install it with
   `pacman -U`.
2. Run step 5 again in a fresh build folder; the final link picks up the new archive. The linker map shows
   which archive members went in.

The release's `mbdyn-source-<commit>.tar.gz`, `mbdyn-windows-build-<tag>.tar.gz` (these scripts and the
patch) and the third-party source packages are everything needed for that.
