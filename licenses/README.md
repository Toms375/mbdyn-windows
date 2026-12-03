# licenses/

`scripts/collect-licenses.sh` takes every licence text for a release from the MSYS2 packages that own the
archives in the linker map, from the source of SuiteSparse (built here without CHOLMOD by
`scripts/build-suitesparse.sh`), and MBDyn's from its source; nothing is assumed about a licence. This folder
holds what does not come from there:

- `accepted.txt`: licence points the script would reject, accepted after review, each with a status
  (`APPROVED` with date, or `PROPOSED`) and a reason. A release that relies on a `PROPOSED` point may only
  be a draft.
- `<package>/`: a fixed licence text for a package that installs none (none needed so far). Each such text
  gets a note in `docs/DECISIONS.md` saying where it comes from.
