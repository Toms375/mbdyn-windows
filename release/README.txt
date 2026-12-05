MBDyn for Windows (x64)                                                  release @TAG@
=======================

WHAT THIS IS
  A native Windows build of MBDyn, the multibody dynamics solver of Politecnico di Milano
  (https://www.mbdyn.org/), MBDyn commit @COMMIT@.
  mbdyn.exe is one file: it needs no DLLs beside it, no MSYS2 and no Cygwin. It uses only DLLs that
  are part of Windows itself.

USE
  Put mbdyn.exe anywhere, e.g. in the folder of your model, and run in PowerShell or cmd:

    .\mbdyn.exe --version
    .\mbdyn.exe -f .\model.mbd -o .\result

  The example in examples\ is a pendulum on a revolute hinge:

    .\mbdyn.exe -f .\examples\pendulum.mbd -o .\pendulum

  The results are written next to -o (pendulum.mov, pendulum.out, ...).

LINEAR SOLVERS
  Chosen in "begin: initial value;" with "linear solver: ...;". Built in and tested on this exe:

    linear solver: umfpack;          recommended (SuiteSparse UMFPACK); also MBDyn's default here
    linear solver: naive, colamd;    MBDyn's own solver; always use naive with colamd
    linear solver: klu;              SuiteSparse KLU, often faster

WHAT IS NOT INCLUDED
  - pardiso (Intel MKL; its licence cannot be combined with the GPL)
  - y12 (left out on purpose; "linear solver: y12;" stops with "Y12 solver not available")
  - CHOLMOD (its headers are Apache-2.0, not combinable with GPL-2.0-only); UMFPACK and KLU are built
    without it and use their default AMD ordering, which MBDyn uses anyway
  - MPI and the Schur solver
  - modules loaded at run time (runtime loading)
  - the utils/ socket tools (s2s, socket2stream, stream2socket)
  - Python, Octave and NetCDF output

GOOD TO KNOW
  - Windows SmartScreen may warn about a new, unsigned download ("Windows protected your PC"). That
    depends on the file's reputation and your system's policy. Compare the file's hash with the one on
    the release page before you run it:
      Get-FileHash -Algorithm SHA256 .\mbdyn.exe
  - Running many models at the same time: set OPENBLAS_NUM_THREADS=1 first.
  - Folder names: spaces and accented letters are fine; characters outside your Windows code page (for
    example Chinese or Japanese) are not: MBDyn cannot find its files there. Use another folder.
  - If you pass mbdyn.exe on, pass licenses\ and THIRD-PARTY-NOTICES.txt with it.

LICENCE
  MBDyn is free software under the GNU General Public License, version 2 only (licenses\MBDyn\).
  mbdyn.exe also contains code of SuiteSparse, OpenBLAS (with LAPACK), the GCC runtime libraries and the
  MinGW-w64 runtime; THIRD-PARTY-NOTICES.txt lists every component with its licence, and licenses\ has
  the texts. The source of MBDyn, the build files and the sources of all third-party code in this exe are
  assets of the same GitHub release:
    https://github.com/Toms375/mbdyn-windows/releases/tag/@TAG@
  BUILD-INFO.txt records exactly how this exe was built and tested.

NOT AN OFFICIAL MBDYN RELEASE
  This is an independent build of the original MBDyn source (https://public.gitlab.polimi.it/DAER/mbdyn).
  Report problems with this build at https://github.com/Toms375/mbdyn-windows/issues, not to the MBDyn
  developers.
