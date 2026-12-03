# Security policy

## Supported versions

Only the most recent normal release (marked *Latest* on the
[Releases](https://github.com/Toms375/mbdyn-windows/releases) page) is supported. Prereleases are nightly
builds of MBDyn `develop` and are meant for testing.

## What this repository is responsible for

This repository builds and packages MBDyn; it does not develop it. In scope:

- the build scripts and the GitHub Actions workflow;
- the release files: a published `mbdyn.exe` or zip that does not match its `SHA256SUMS.txt`, or that was not
  produced by this repository's workflow;
- a third-party library in `mbdyn.exe` with a known vulnerability that a rebuild against a newer MSYS2
  package would fix.

A vulnerability in MBDyn's own code belongs to the MBDyn developers
([GitLab](https://public.gitlab.polimi.it/DAER/mbdyn)); a release here follows once it is fixed there.

## Reporting a vulnerability

Please do not open a public issue. Use GitHub's private reporting instead:
[Report a vulnerability](https://github.com/Toms375/mbdyn-windows/security/advisories/new) (the
*Security* tab, *Report a vulnerability*). You will get an answer within two weeks. When a report is
confirmed, the affected release is withdrawn or replaced and the advisory is published with the fix.

## Verifying a download

Every release lists the SHA256 of each file in `SHA256SUMS.txt` and on the release page. In PowerShell:

```powershell
Get-FileHash -Algorithm SHA256 .\mbdyn.exe
```

`BUILD-INFO.txt` in the zip links the workflow run that built the release and the exact commit of this
repository it ran.
