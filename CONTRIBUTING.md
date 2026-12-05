# Contributing

Thank you for helping. This repository only builds and packages MBDyn for Windows; changes to MBDyn itself
go to the [MBDyn project](https://public.gitlab.polimi.it/DAER/mbdyn).

## Reporting a problem

Use the [issue forms](https://github.com/Toms375/mbdyn-windows/issues/new/choose). For a problem with a
release, please give the release tag (e.g. `mbdyn-192cc159-20261203`), your Windows version, the command
you ran and its full output, and if possible a small `.mbd` model that shows it. First check whether the
same model behaves the same way with an MBDyn build on Linux: if it does, the problem is in MBDyn and
belongs upstream.

## Changing the build

1. Fork the repository and make a branch.
2. Keep the change small and explain *why* in the commit message.
3. Run the script tests. They need only bash (Git Bash on Windows is fine) and PowerShell:

   ```bash
   bash tests/test-scripts.sh
   powershell -File tests/test-smoke.ps1      # or: pwsh -File tests/test-smoke.ps1
   ```

4. Open a pull request. The workflow builds MBDyn, statically and dynamically, and runs every check on it;
   a pull request never creates a release.

### Conventions

- Shell scripts: `bash` with `set -euo pipefail`; a script states at the top what it reads, what it writes
  and when it fails. Every new check gets a test in `tests/test-scripts.sh` (or `tests/test-smoke.ps1` for
  the smoke test), including the case where it must fail.
- Every configure option is set explicitly in `scripts/mbdyn-build.sh`; nothing may be enabled because it
  happens to be installed.
- Patches to the MBDyn source go into `patches/` as `NNNN-short-description.patch`, made with `git diff`
  against the pinned commit, with a header that says why the patch is needed.
- A new library linked into `mbdyn.exe` needs its licence classified in `scripts/collect-licenses.sh`. A
  licence point that needs a human decision goes into `licenses/accepted.txt` as `PROPOSED`; only the
  maintainer marks it `APPROVED`.
- Text files use LF line endings (`.gitattributes` enforces it). Prose and comments wrap at 110
  characters; URLs, table rows, long commands and test fixtures may be longer.
- Repository files contain no local paths and no personal details.

## Licence of contributions

The scripts in this repository are licensed GPL-2.0-or-later. By submitting a pull request you agree that
your contribution is licensed under the same terms.
