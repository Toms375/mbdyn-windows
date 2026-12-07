# MBDyn for Windows

[![build](https://github.com/Toms375/mbdyn-windows/actions/workflows/build.yml/badge.svg)](https://github.com/Toms375/mbdyn-windows/actions/workflows/build.yml)
[![release](https://img.shields.io/github/v/release/Toms375/mbdyn-windows?label=release&sort=date)](https://github.com/Toms375/mbdyn-windows/releases/latest)
[![MBDyn](https://img.shields.io/badge/MBDyn-develop-informational)](https://public.gitlab.polimi.it/DAER/mbdyn/-/tree/develop)
![platform](https://img.shields.io/badge/platform-Windows%20x64-lightgrey)
[![licence](https://img.shields.io/badge/licence-GPL--2.0-blue)](#licence)

An unofficial, native Windows build of [MBDyn](https://www.mbdyn.org/), the multibody dynamics solver of
Politecnico di Milano. It is built from the original source by GitHub Actions, tested on every build, and
published with its licences and the complete corresponding source.

- **One file.** `mbdyn.exe` needs no DLLs beside it, no MSYS2 and no Cygwin: only DLLs that are part of
  Windows.
- **Three sparse linear solvers.** UMFPACK, KLU and MBDyn's own `naive` solver, each checked on every build.
- **Traceable.** Every release names the exact MBDyn commit, the patch, the compiler and every library
  version, and carries the sources of all of them.

## Contents

- [Download](#download)
- [Quick start](#quick-start)
- [Linear solvers](#linear-solvers)
- [What is not included](#what-is-not-included)
- [How the build works](#how-the-build-works)
- [Releases and versions](#releases-and-versions)
- [Licence](#licence)
- [Support](#support)

## Download

### [Download MBDyn for Windows (64-bit)](https://github.com/Toms375/mbdyn-windows/releases/latest)

On the release page, under **Assets**, take **`mbdyn-windows-x64-<tag>.zip`** (recommended): `mbdyn.exe`
with its licence texts, the list of what is in it and an example. Unzip it wherever you like.

Only the program, without the rest:
[`mbdyn.exe`](https://github.com/Toms375/mbdyn-windows/releases/latest/download/mbdyn.exe). If you pass it on, pass the zip's `licenses/`
folder and `THIRD-PARTY-NOTICES.txt` with it. Older releases are on the [Releases](https://github.com/Toms375/mbdyn-windows/releases) page.

Windows SmartScreen may warn about a new, unsigned download ("Windows protected your PC"); whether it does
depends on the file's reputation and your system's policy. Check that you have the published file by
comparing its SHA256 with the one on the release page (also in `SHA256SUMS.txt` there):

```powershell
Get-FileHash -Algorithm SHA256 .\mbdyn.exe
```

The zip holds the same `mbdyn.exe` (byte for byte) plus `README.txt`, `BUILD-INFO.txt` (exactly how it was
built and tested), `THIRD-PARTY-NOTICES.txt`, the licence texts and an example model.

## Quick start

`mbdyn.exe` is a command-line program. In PowerShell, from the folder with `mbdyn.exe` and your model:

```powershell
.\mbdyn.exe --version
.\mbdyn.exe -f .\model.mbd -o .\result
```

The results are written next to the `-o` name (`result.mov`, `result.out`, ...). The zip contains a small
example, a pendulum on a revolute hinge:

```powershell
.\mbdyn.exe -f .\examples\pendulum.mbd -o .\pendulum
```

The input language is described in the MBDyn input manual, on [mbdyn.org](https://www.mbdyn.org/) under
Documentation.

**Folder names:** spaces and accented letters (`é`, `ü`) are fine. Characters outside your Windows code
page, such as Chinese or Japanese, are not: MBDyn turns them into `??` and cannot find its files. Use a
folder whose path has only letters of your own language, or plain ASCII.

## Linear solvers

Chosen in `begin: initial value;` with `linear solver: ...;`. Every release is tested with all three.

| Solver | Source | Licence | Use |
|---|---|---|---|
| `umfpack` | SuiteSparse 7.14 | GPL-2.0-or-later | recommended; MBDyn's default in this build |
| `naive, colamd` | built into MBDyn | GPL-2.0-only | MBDyn's own solver; always use `naive` with `colamd` |
| `klu` | SuiteSparse 7.14 | LGPL-2.1-or-later | often faster |

`mbdyn.exe -H` does not list the solvers; `BUILD-INFO.txt` of a release does (`LINEAR_SOLVERS:`).

UMFPACK and KLU are built from the SuiteSparse source **without CHOLMOD**: CHOLMOD's public headers are
Apache-2.0, which cannot be combined with MBDyn's GPL-2.0-only. They use CHOLMOD only for optional orderings
that MBDyn never asks for; UMFPACK's default ordering is AMD either way, so the results are the same.

## What is not included

| Left out | Why |
|---|---|
| `pardiso` | the Intel MKL version; its licence cannot be combined with a GPL program |
| `y12` | MBDyn's configure enables it even when told not to; a small patch ([`patches/`](patches/)) leaves it out |
| MPI and the Schur solver | no MPI in this build |
| runtime loading of modules | every module that is built is linked in |
| the `utils/` socket tools (`s2s`, `socket2stream`, `stream2socket`) | they need Unix sockets |
| Python, Octave and NetCDF output | not built |

## How the build works

The workflow builds MBDyn under [MSYS2](https://www.msys2.org/) in the UCRT64 environment (GCC for the
Windows Universal C Runtime) and links everything statically: SuiteSparse, OpenBLAS (with LAPACK) and the
GCC runtime libraries go into the exe. SuiteSparse is compiled from its upstream source (pinned by SHA256)
without CHOLMOD; everything else comes from MSYS2 packages. Every configure option is set explicitly, so
nothing is built in just because it happens to be installed on the runner.

Each build is checked before anything is published:

| Check | Fails the build when |
|---|---|
| configuration | MBDyn's `mbconfig.h` lacks a solver it should have, or has one it must not have |
| PE imports | the exe imports anything but Windows system DLLs |
| linker map | a library is linked in that the release does not account for, or any CHOLMOD code |
| smoke test | a solver does not reproduce the pendulum, or a left-out solver is not refused |
| dynamic reference | the static exe and a dynamically linked build of the same source give different results |
| licences | a component linked in has a licence that cannot be combined with GPL-2.0-only |
| release files | the exe in the release is not, byte for byte, the exe that was tested |
| workbench tests | a solver test of the FreeCAD MBDyn workbench fails with the new exe (the build stays a draft) |

Building it yourself, and relinking it: [`docs/BUILDING.md`](docs/BUILDING.md). Why the build is made this
way (what is left out, the licence rules): [`docs/DECISIONS.md`](docs/DECISIONS.md).

## Releases and versions

The *latest* release is the newest MBDyn `develop` that passed every check. Each night the workflow looks
at MBDyn `develop`; when it has a commit without a published release, it builds it, runs the checks above
and then the solver tests of the FreeCAD MBDyn workbench against the new `mbdyn.exe`. When all of them
pass, the build is published at once as the latest release. When the workbench tests fail, the build stays
a draft for the maintainer and the next night tries that commit again. A build started by hand (another
commit, such as the earlier pinned one,
[`192cc159`](https://public.gitlab.polimi.it/DAER/mbdyn/-/commit/192cc159596389ff2d811df9a0c418055229578f))
always ends as a draft.

Release tags read `mbdyn-<commit>-<yyyymmdd>`: the first eight characters of the MBDyn commit and the build
date. Published releases are immutable: a release is never changed afterwards; a fix is a new release.

A maintainer starts a build from the **Actions** tab, workflow *build*, **Run workflow**, with `mbdyn_ref`
set to an MBDyn commit, tag or branch (empty: the pinned commit), or with *nightly* set to do what the
nightly run does (build `develop` when needed, publish it when the tests pass). GitHub disables scheduled workflows in a
public repository after 60 days without activity; the nightly check then stops until it is re-enabled in
the Actions tab.

## Licence

- **MBDyn** is licensed under the GNU General Public License, version 2 only (GPL-2.0-only).
- **`mbdyn.exe`** also contains code of SuiteSparse, OpenBLAS, the GCC runtime libraries and the MinGW-w64
  runtime. `THIRD-PARTY-NOTICES.txt` in the zip lists every component the linker put in, with its licence;
  the list is made from the linker map of that very build.
- **Each release** has, as assets of the same release: the exact MBDyn source it was built from, the build
  files (this repository at that commit, with the patch), the SuiteSparse source, and the MSYS2 source
  package of every other third-party library linked in.
- **The scripts in this repository** are licensed under the GPL, version 2 or (at your option) any later
  version (GPL-2.0-or-later); see [`LICENSE`](LICENSE).

## Support

This is an independent build of the original MBDyn source, **not a release of the MBDyn team**.

- Problems with this build (it does not start, a solver is missing, a release file is wrong):
  [open an issue](https://github.com/Toms375/mbdyn-windows/issues/new/choose) here.
- Questions about MBDyn itself, its input language or its results: [mbdyn.org](https://www.mbdyn.org/) and
  its source on [GitLab](https://public.gitlab.polimi.it/DAER/mbdyn). Please do not report problems of this
  build to the MBDyn developers.
- Security issues: see [`SECURITY.md`](SECURITY.md).
- Contributing: see [`CONTRIBUTING.md`](CONTRIBUTING.md).

The FreeCAD MBDyn workbench downloads the latest release of this build (Preferences > MBDyn > Download
latest MBDyn).
