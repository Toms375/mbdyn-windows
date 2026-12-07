# Build decisions

Why this build is made the way it is. The scripts and `.github/workflows/build.yml` are the authority on
*how*; this page records *why*, and what was measured to support it.

## MBDyn commit

- **"Latest release" follows MBDyn `develop`** (maintainer's decision, 07/12/2026: automatic, with the
  workbench tests as the gate). The nightly check builds `develop` when its commit
  has no published release yet and publishes it as the latest release when it passed every check of the
  build and the solver tests of the workbench (job `workbench`, see Releases).
- A run started by hand without `mbdyn_ref` builds the pinned commit
  **`192cc159596389ff2d811df9a0c418055229578f`** (MBDyn `develop` of 09/10/2026, `MBDYN_COMMIT` in the
  workflow), the first release; pull requests build it too.
- The MBDyn GitLab refuses connections for minutes at a time, from the GitHub runners too. The workflow
  tries 20 times and caches the checkout per commit, so a commit is fetched once.

## What is built in

| Solver | From | Licence |
|---|---|---|
| `naive, colamd` | MBDyn itself | GPL-2.0-only |
| `umfpack` | SuiteSparse 7.14.1, built from source | GPL-2.0-or-later |
| `klu` | SuiteSparse 7.14.1, built from source | LGPL-2.1-or-later |

BLAS and LAPACK come from OpenBLAS (MSYS2). Every configure option is set explicitly in
`scripts/mbdyn-build.sh`, so nothing is built in just because it is installed on the runner; the script
checks `mbconfig.h` afterwards (UMFPACK, KLU, LAPACK present; PARDISO, Y12 absent).

`mbdyn.exe -H` prints the symbol table, not the solvers. `BUILD-INFO.txt` of a release therefore has one
machine-readable line, written only for the solvers that passed the smoke test, in the form MBDyn reads
after `linear solver:`:

```
LINEAR_SOLVERS: naive, colamd; umfpack; klu
```

A solver that is not built in stops the run (`... solver not available; requested at line ...`, exit code
1); MBDyn never falls back to another solver silently.

## What is left out, and why

### CHOLMOD (and CAMD, CCOLAMD)

CHOLMOD's public headers (`cholmod.h` and three more) are Apache-2.0. MBDyn is GPL-2.0-only (888 of its
source files say "version 2 of the License", without "or any later version"), and the FSF regards
Apache-2.0 as incompatible with version 2 of the GPL. MSYS2's `suitesparse` package builds UMFPACK and KLU
with CHOLMOD, so it is not used.

`scripts/build-suitesparse.sh` builds SuiteSparse 7.14.1 from the upstream tarball (pinned by SHA256) with
the official switches `UMFPACK_USE_CHOLMOD=OFF` and `KLU_USE_CHOLMOD=OFF`, and only the projects
SuiteSparse_config, AMD, COLAMD, BTF, KLU and UMFPACK. Nothing is lost:

- UMFPACK needs CHOLMOD only for the orderings `CHOLMOD`, `METIS` and `BEST`. Its default ordering is AMD
  with or without CHOLMOD, and MBDyn sets no ordering.
- KLU needs CHOLMOD only for the separate `klu_cholmod` user ordering, which MBDyn does not use.
- MBDyn uses CHOLMOD itself only for SuiteSparseQR, which is not built (`--with-suitesparseqr=no`).

Measured: the build without CHOLMOD gives the same pendulum end position, to all 9 printed decimals, as the
earlier build with it. The only Apache-2.0 file in the six projects built is a CMake helper of the build
(`SuiteSparse__thread.cmake`), which is not compiled into the exe.

The build stops if CHOLMOD gets in anyway: `build-suitesparse.sh` checks the CMake output, the install
manifest and the undefined symbols of `libumfpack.a` and `libklu.a`; `linked-archives.sh` fails on any
`libcholmod` in the linker map.

### Y12

MBDyn's `configure.ac` has two Y12 blocks. The second one enables Y12 whenever a Fortran compiler is
found, ignoring `--with-y12=no`. `patches/0001-configure-honour-with-y12-no.patch` makes it honour the
option. Y12 is left out because:

- it was not among the solvers this build promises and tests;
- the bundled Y12M (`libraries/liby12/` in the MBDyn source) states "no copyright or license";
- UMFPACK and KLU cover its use.

The smoke test checks that `linear solver: y12;` is refused.

### Other

| Left out | Why |
|---|---|
| `pardiso` | the Intel MKL version; its licence cannot be combined with the GPL |
| MPI and the Schur solver | not needed for a desktop build |
| runtime loading of modules | every module that is built is linked in |
| `utils/` socket tools | they need Unix sockets; `make -k` fails on them, which does not affect `mbdyn.exe` |
| Python, Octave and NetCDF output | not needed |

## One static exe

`mbdyn.exe` is linked statically: libtool's `-all-static -fopenmp` on the final link of `mbdyn.exe` only.
Without `-fopenmp` that link misses the OpenMP symbols of `libopenblas.a`. The result imports only Windows
system DLLs (the UCRT API sets `api-ms-win-crt-*`, `KERNEL32.dll`, `WS2_32.dll`); `check-imports.sh`
enforces that.

Every run also builds the same source dynamically, as a reference. The `compare` job requires the static
and the dynamic exe to give the same results (tolerance 1e-6 m; they agree exactly).

## Smoke test

`scripts/smoke-test.ps1` runs `tests/pendulum.mbd` in plain PowerShell, with a PATH that has only the exe's
folder and Windows' folders, with each solver. It requires:

- MBDyn's line `Creating scalar solver with <Solver> linear solver`, so a run passes only with the solver
  asked for;
- the pendulum length 1 m to 1e-6 m over the whole run, which is why the model sets `output precision: 16`
  (MBDyn's default of 6 digits is too coarse for that check);
- every position to be a finite number: `nan` or `inf` fails the run. Every comparison with NaN is false,
  so without this check a NaN would pass the length and agreement checks; the checks are also written as
  "pass only if within tolerance";
- all solvers to agree;
- every left-out solver (`y12`) to be refused.

## Licences

- **MBDyn** is GPL-2.0-only. The scripts in this repository are GPL-2.0-or-later, which is compatible.
- **The licence check fails the build** instead of only reporting. It judges every component the linker
  put in, from the linker map, by its own licence, not by its package. Only licences on a fixed list of
  GPL-2.0-compatible ones pass on their own (GPL-2.0, LGPL-2.x, BSD, MIT, ISC, Zlib, ZPL, the GCC Runtime
  Library Exception that libgcc, libstdc++, libgfortran and libgomp carry, ...; `classify_one` in
  `scripts/collect-licenses.sh`). A licence known to conflict (GPL-3.0 or LGPL-3.0 only, Apache-2.0, ...)
  fails; so does any licence not on the list, until it has been reviewed. An `A OR B` licence passes when
  one of its choices does.
- A point that needs a human decision goes into `licenses/accepted.txt`. While it is `PROPOSED`,
  `make-release.sh` marks the release draft-only. The file is empty: nothing needs a decision.
- **Every release carries the corresponding source** as assets of the same release: the MBDyn source at
  the commit, this repository at the commit of the build (scripts and patch), the SuiteSparse tarball,
  and the MSYS2 source package of every other library linked in.

## Releases

- **When a new normal release is made:** when the pinned MBDyn commit changes, or when the exe changes in
  a way that matters to its users (a solver, a fix, a library update with a reason). A change to the
  documentation or to the build scripts alone gets no release; it goes out with the next one.
- **MBDyn `develop`:** the nightly check builds `develop` when its commit has no published release and no
  complete draft started by hand. The result is a draft titled "..., nightly develop)". When the job
  `workbench` passed, the release job publishes it at once as the latest release (not a prerelease;
  `PUBLISH=yes` in `draft-release.sh`). When it failed, the draft stays (a prerelease draft) and the run
  fails, so the maintainer gets GitHub's mail; a nightly draft does not stop the next night from building
  and testing that commit again (a fix to the workbench then publishes it). A nightly run removes the older
  unpublished nightly drafts, so at most one waits. Drafts of builds started by hand are never removed by
  a nightly run, not even one with the same tag (same MBDyn commit, same UTC day): the nightly run then
  leaves it and stops, since that commit is built already. A run started by hand replaces any draft of
  its own tag. A build started by hand is never published by the workflow: a maintainer publishes it.
- **The job `workbench`** checks out `Toms375/freecad-mbdyn` (`main`, a private repository) with a
  read-only deploy key, the secret `FREECAD_MBDYN_DEPLOY_KEY` (pull requests from forks get no secrets),
  and runs its `pytest` on a Windows runner with `MBDYN` set to the `mbdyn.exe` of the release files: the
  core tests and every test that runs MBDyn; the FreeCAD tests skip (no FreeCAD on the runner). Without
  the secret the job fails and nothing is published. The workbench stays private: the secret is never
  shown, the key only reads that repository, and the public log and summary get the test counts only (no
  test names, tracebacks or source lines; no artifacts of that job). Before 07/12/2026 a maintainer tested every build in
  Windows Sandbox and published it by hand; for nightly builds this job replaces that.
- Every build ends as a **draft** release, made from exactly the exe the smoke test ran (`make-release.sh`
  checks it byte for byte). The job that creates it runs only when both builds and the static-versus-dynamic
  comparison passed; it is the only job that creates, publishes or deletes releases (`scripts/draft-release.sh`,
  tested against a stub `gh` in `tests/test-scripts.sh`). Only one release job runs at a time in the
  repository, whatever started it (a job-level concurrency group): it reads the release list and then acts
  on it, so two runs must not interleave. GitHub keeps one waiting job per group; a third run that arrives
  meanwhile replaces the waiting one, which then shows as cancelled (start it again).
- **A draft counts only when complete.** The release job creates it as "(incomplete)", checks that every
  file arrived, and only then gives it its title; a draft that lacks files is removed and the run fails.
  The nightly check ignores "(incomplete)" drafts and drafts without `mbdyn.exe` or `SHA256SUMS.txt`, so
  an interrupted upload never blocks a commit.
- **Immutable releases** are on (repository setting, since 05/12/2026): once published, a release's assets
  and tag cannot change. A fix is a new release; drafts stay editable until they are published. The
  setting covers releases published after it was turned on: the first release (`mbdyn-192cc159-20261203`)
  can still be changed by the maintainer. Its `mbdyn.exe` is the one tested in Windows Sandbox; the SHA256
  in its release notes identifies it.
- **Do not push a change to `.github/workflows/` while a release build runs.** Creating the release
  creates its tag at the commit of the run. When that commit's workflow files differ from those on the
  default branch, GitHub wants the `workflows` permission, which `GITHUB_TOKEN` never has: HTTP 403
  "Resource not accessible by integration". Start the build again from the current branch.
- GitHub disables scheduled workflows in a public repository after 60 days without activity; the nightly
  check then stops until it is re-enabled in the Actions tab.

## Known limitation: folder names

MBDyn uses the narrow (ANSI) Windows file functions, so a path may hold only characters of the Windows
code page: spaces and accented letters work, Chinese or Japanese characters on a Western system do not
(MBDyn sees `??`). This comes from MBDyn's source (`char` paths), not from how it is built here. A UTF-8
code page in the exe's manifest would probably lift it; that is not done yet
([issue #1](https://github.com/Toms375/mbdyn-windows/issues/1)).

## Notes and open points

- GitHub lists draft releases only to a token that can write. The jobs that look at the release list
  (`resolve`, `release`) therefore have `contents: write`; `resolve` creates nothing. Checked 05/12/2026: in
  nightly mode `resolve` saw the existing `develop` draft and did not build again.
- ccache, to shorten the build (about 25 minutes now).
