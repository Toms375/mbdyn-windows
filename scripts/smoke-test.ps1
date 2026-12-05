# SPDX-License-Identifier: GPL-2.0-or-later
<#
.SYNOPSIS
    Smoke test of a Windows MBDyn build: runs tests/pendulum.mbd once per linear solver.

.DESCRIPTION
    Runs in a plain PowerShell (Windows PowerShell 5.1 or PowerShell 7). The child processes get a PATH
    with only the folder of mbdyn.exe and the Windows system folders, so the DLLs must come from the
    program folder (no MSYS2 or Cygwin on PATH).

    For each solver the placeholder @SOLVER@ in the model is replaced, and the run fails when:
      - the exit code is not 0;
      - MBDyn reports that the solver is not built in ("<Name> solver not available; requested at line");
      - MBDyn does not report the requested solver ("Creating scalar solver with <Name> linear solver");
      - there is no .mov file, or it does not reach the final time;
      - a position of node 2 is not a finite number (nan, inf);
      - the distance from node 2 to the origin differs from 1 m by more than -Tol at any time;
      - the end position of node 2 differs from the reference solver by more than -Tol.
    The reference is the first solver in -Solvers that passed its own checks.

    Before that, "mbdyn.exe --version" must exit with 0 and print the MBDyn banner. Solvers listed in
    -Unavailable must be refused: MBDyn must stop with "<Name> solver not available" (for example y12,
    which this build leaves out on purpose).

    The solvers that pass go into one machine-readable line, written as they are given in
    "linear solver: ...;", separated by "; ":
        LINEAR_SOLVERS: naive, colamd; umfpack; klu

.PARAMETER Exe
    mbdyn.exe to test. Default: mbdyn.exe in the current folder (the unpacked release folder).
.PARAMETER Model
    Model with the placeholder @SOLVER@. Default: tests\pendulum.mbd beside this script's folder, else
    examples\pendulum.mbd in the current folder.
.PARAMETER OutDir
    Folder for the models, logs and results of each run. Default: smoke-out in the current folder.
.PARAMETER Solvers
    Linear solvers to run, as written after "linear solver:". Default: 'naive, colamd', 'umfpack', 'klu'.
    Also accepted as one string separated by ";" (needed with "powershell -File"):
    -Solvers 'naive, colamd; umfpack; klu'.
.PARAMETER Unavailable
    Linear solvers that must be refused as not built in, e.g. 'y12'. Default: none. Separated by ";" like
    -Solvers.
.PARAMETER BuildInfo
    If given, the results, the LINEAR_SOLVERS line and the output of "mbdyn.exe -H" are appended to it.
.PARAMETER Tol
    Tolerance for the pendulum length and for the agreement between solvers [m]. Default 1e-6.
.PARAMETER Steps
    Number of time steps the model takes (final time / time step). Default 1000.

.OUTPUTS
    Exit code 0 when --version works, every solver in -Solvers passed and every solver in -Unavailable
    was refused; 1 otherwise.
#>
param(
    [string]$Exe = (Join-Path (Get-Location) 'mbdyn.exe'),
    [string]$Model = '',
    [string]$OutDir = (Join-Path (Get-Location) 'smoke-out'),
    [string[]]$Solvers = @('naive, colamd', 'umfpack', 'klu'),
    [string[]]$Unavailable = @(),
    [string]$BuildInfo = '',
    [double]$Tol = 1e-6,
    [int]$Steps = 1000
)

Set-StrictMode -Version 2.0
$ErrorActionPreference = 'Stop'
$inv = [Globalization.CultureInfo]::InvariantCulture

# "powershell -File" passes a list as one string; accept "naive, colamd; umfpack; klu" as well.
function Split-List($list) {
    @($list | ForEach-Object { $_ -split ';' } | ForEach-Object { $_.Trim() } | Where-Object { $_ })
}
$Solvers = @(Split-List $Solvers)
$Unavailable = @(Split-List $Unavailable)
if ($Solvers.Count -eq 0) { Write-Host 'smoke-test: no solvers given' -ForegroundColor Red; exit 1 }

# Name that MBDyn prints for each solver keyword (LinSol::solver_t table, libraries/libmbwrap/linsol.cc).
$solverNames = @{ 'naive' = 'Naive'; 'umfpack' = 'Umfpack'; 'klu' = 'KLU'; 'y12' = 'Y12' }
$notAvailable = 'solver not available; requested at line'

function Fail([string]$msg) {
    Write-Host "smoke-test: $msg" -ForegroundColor Red
    exit 1
}

# --- inputs -----------------------------------------------------------------------------------------
if (-not (Test-Path -LiteralPath $Exe -PathType Leaf)) { Fail "mbdyn.exe not found: $Exe" }
$Exe = (Resolve-Path -LiteralPath $Exe).Path
$exeDir = Split-Path -Parent $Exe

if (-not $Model) {
    $candidates = @((Join-Path $PSScriptRoot '..\tests\pendulum.mbd'),
                    (Join-Path (Get-Location) 'examples\pendulum.mbd'))
    $Model = $candidates | Where-Object { Test-Path -LiteralPath $_ } | Select-Object -First 1
    if (-not $Model) { Fail "no model found; pass -Model" }
}
if (-not (Test-Path -LiteralPath $Model -PathType Leaf)) { Fail "model not found: $Model" }
$template = [IO.File]::ReadAllText((Resolve-Path -LiteralPath $Model).Path)
$placeholder = '(?m)^(\s*linear solver:\s*)@SOLVER@(\s*;)'
if (([regex]::Matches($template, $placeholder)).Count -ne 1) {
    Fail "model must contain exactly one 'linear solver: @SOLVER@;': $Model"
}

New-Item -ItemType Directory -Force -Path $OutDir | Out-Null
$OutDir = (Resolve-Path -LiteralPath $OutDir).Path

# --- environment of the child processes -------------------------------------------------------------
# Only the program folder and the Windows folders; set while MBDyn starts, then the caller's values return.
$sysRoot = $env:SystemRoot
$childPath = @($exeDir, "$sysRoot\System32", $sysRoot, "$sysRoot\System32\Wbem") -join ';'
foreach ($dir in $childPath.Split(';')) {
    foreach ($dll in 'msys-2.0.dll', 'cygwin1.dll') {
        if (Test-Path -LiteralPath (Join-Path $dir $dll)) { Fail "$dll found on PATH in $dir" }
    }
}

function Invoke-MBDyn([string]$arguments, [string]$stem) {
    $savedPath = $env:PATH
    $savedThreads = $env:OPENBLAS_NUM_THREADS
    try {
        $env:PATH = $childPath
        $env:OPENBLAS_NUM_THREADS = '1'
        $p = Start-Process -FilePath $Exe -ArgumentList $arguments -NoNewWindow -Wait -PassThru `
            -RedirectStandardOutput "$stem.stdout.txt" -RedirectStandardError "$stem.stderr.txt"
        return $p.ExitCode
    } finally {
        $env:PATH = $savedPath
        $env:OPENBLAS_NUM_THREADS = $savedThreads
    }
}

function Read-Node2([string]$movFile) {
    # rows of node 2 in the .mov file: label, x, y, z, ... (positions in m). Throws on a position that is not
    # a finite number ("nan", "-nan(ind)", "inf", ...): every comparison with NaN is false, so a NaN that got
    # through would pass the length and agreement checks below.
    $rows = New-Object System.Collections.Generic.List[double[]]
    $n = 0
    foreach ($line in [IO.File]::ReadLines($movFile)) {
        $n++
        $f = $line.Trim() -split '\s+'
        if ($f.Count -ge 4 -and $f[0] -eq '2') {
            $xyz = New-Object double[] 3
            for ($i = 0; $i -lt 3; $i++) {
                $v = 0.0
                if (-not [double]::TryParse($f[$i + 1], [Globalization.NumberStyles]::Float, $inv, [ref]$v) -or
                        [double]::IsNaN($v) -or [double]::IsInfinity($v)) {
                    throw "node 2 at line $n of the .mov file: '$($f[$i + 1])' is not a finite number"
                }
                $xyz[$i] = $v
            }
            $rows.Add($xyz)
        }
    }
    return ,$rows
}

function Invoke-Model([string]$solver) {
    # writes the model with this solver and runs it; returns the stem, exit code, log and solver name
    $tag = ($solver.ToLowerInvariant() -replace '[^a-z0-9]+', '-').Trim('-')
    $stem = Join-Path $OutDir $tag
    $keyword = ($solver -split '[,\s]+')[0].ToLowerInvariant()
    foreach ($old in Get-ChildItem -Path $OutDir -Filter "$tag.*" -ErrorAction SilentlyContinue) {
        Remove-Item -LiteralPath $old.FullName -Force
    }
    [IO.File]::WriteAllText("$stem.mbd", [regex]::Replace($template, $placeholder, {
        param($m) $m.Groups[1].Value + $solver + $m.Groups[2].Value }))
    $code = Invoke-MBDyn "-f `"$stem.mbd`" -o `"$stem`"" $stem
    $log = [IO.File]::ReadAllText("$stem.stdout.txt") + [IO.File]::ReadAllText("$stem.stderr.txt")
    $name = if ($solverNames.ContainsKey($keyword)) { $solverNames[$keyword] } else { $null }
    return @{ Tag = $tag; Stem = $stem; Keyword = $keyword; Code = $code; Log = $log; Name = $name }
}

# --- mbdyn.exe --version ----------------------------------------------------------------------------
$vcode = Invoke-MBDyn '--version' (Join-Path $OutDir 'version')
$vout = [IO.File]::ReadAllText((Join-Path $OutDir 'version.stdout.txt'))
$banner = [regex]::Match($vout, '(?m)^MBDyn - MultiBody Dynamics.*$')
$configured = [regex]::Match($vout, '(?m)^configured on .*$')
if ($vcode -ne 0 -or -not $banner.Success) {
    Fail "mbdyn.exe --version failed (exit $vcode; see version.stdout.txt and version.stderr.txt)"
}
$versionLine = "--version: $($banner.Value.Trim())"
if ($configured.Success) { $versionLine += ", $($configured.Value.Trim())" }

# --- one run per solver -----------------------------------------------------------------------------
$results = @()
foreach ($solver in $Solvers) {
    $r = [ordered]@{ Solver = $solver; Pass = $false; Reason = ''; MaxLengthError = $null; End = $null }
    $run = Invoke-Model $solver
    $tag = $run.Tag; $stem = $run.Stem; $keyword = $run.Keyword; $code = $run.Code; $log = $run.Log
    $expected = $run.Name
    $nav = [regex]::Match($log, "^.*$([regex]::Escape($notAvailable)).*$", 'Multiline')

    if ($nav.Success) {
        $r.Reason = "not built in: $($nav.Value.Trim() -replace ', file <.*$', '') (exit $code)"
    } elseif ($code -ne 0) {
        $r.Reason = "exit code $code (see $tag.stderr.txt)"
    } elseif ($null -eq $expected) {
        $r.Reason = "unknown solver keyword '$keyword' for this test"
    } elseif ($log -notmatch "Creating scalar solver with $([regex]::Escape($expected)) linear solver") {
        $r.Reason = "MBDyn did not report the $expected linear solver"
    } elseif (-not (Test-Path -LiteralPath "$stem.mov")) {
        $r.Reason = "no .mov file"
    } else {
        try { $rows = Read-Node2 "$stem.mov" } catch { $rows = $null; $r.Reason = $_.Exception.Message }
        if ($null -eq $rows) {
            # Reason set by Read-Node2
        } elseif ($rows.Count -ne $Steps + 1) {
            $r.Reason = "node 2 has $($rows.Count) rows in .mov, expected $($Steps + 1)"
        } else {
            $maxErr = 0.0
            foreach ($p in $rows) {
                $e = [math]::Abs([math]::Sqrt($p[0] * $p[0] + $p[1] * $p[1] + $p[2] * $p[2]) - 1.0)
                if ($e -gt $maxErr) { $maxErr = $e }
            }
            $r.MaxLengthError = $maxErr
            $r.End = $rows[$rows.Count - 1]
            if (-not ($maxErr -le $Tol)) {                  # written so that NaN fails as well
                $r.Reason = "pendulum length off by {0:0.000e+00} m (tol {1:0.0e+00})" -f $maxErr, $Tol
            } else {
                $r.Pass = $true
            }
        }
    }
    $results += New-Object PSObject -Property $r
}

# --- agreement between solvers ----------------------------------------------------------------------
$ref = $results | Where-Object { $_.Pass } | Select-Object -First 1
if ($ref) {
    foreach ($r in $results | Where-Object { $_.Pass -and $_ -ne $ref }) {
        $d = 0.0
        for ($i = 0; $i -lt 3; $i++) { $d = [math]::Max($d, [math]::Abs($r.End[$i] - $ref.End[$i])) }
        if (-not ($d -le $Tol)) {                           # written so that NaN fails as well
            $r.Pass = $false
            $r.Reason = "end position differs from '{0}' by {1:0.000e+00} m (tol {2:0.0e+00})" -f `
                $ref.Solver, $d, $Tol
        }
    }
}

# --- solvers that must be refused -------------------------------------------------------------------
$refusals = @()
foreach ($solver in $Unavailable) {
    $run = Invoke-Model $solver
    $r = [ordered]@{ Solver = $solver; Pass = $false; Reason = '' }
    if ($null -eq $run.Name) {
        $r.Reason = "unknown solver keyword '$($run.Keyword)' for this test"
    } else {
        $pattern = "(?m)^$([regex]::Escape($run.Name)) $([regex]::Escape($notAvailable)).*$"
        $m = [regex]::Match($run.Log, $pattern)
        if ($run.Code -ne 0 -and $m.Success) {
            $r.Pass = $true
            $r.Reason = "$($m.Value.Trim() -replace ', file <.*$', '') (exit $($run.Code))"
        } elseif ($run.Code -eq 0) {
            $r.Reason = "MBDyn accepted it (exit 0): the solver is built in"
        } else {
            $r.Reason = "exit $($run.Code) without '$($run.Name) $notAvailable' (see $($run.Tag).stderr.txt)"
        }
    }
    $refusals += New-Object PSObject -Property $r
}

# --- report -----------------------------------------------------------------------------------------
$passed = @($results | Where-Object { $_.Pass } | ForEach-Object { $_.Solver })
$refused = @($refusals | Where-Object { $_.Pass })
$lines = @("Smoke test: $(Split-Path -Leaf $Model), $Steps steps, tol $($Tol.ToString('0.0e+00', $inv)) m",
           "mbdyn.exe: $Exe", $versionLine, '')
foreach ($r in $results) {
    if ($r.Pass) {
        $end = ($r.End | ForEach-Object { $_.ToString('F9', $inv) }) -join ', '
        $lines += "  PASS  {0,-15} max |r - 1| = {1} m, end ({2})" -f $r.Solver,
                  $r.MaxLengthError.ToString('0.00e+00', $inv), $end
    } else {
        $lines += "  FAIL  {0,-15} {1}" -f $r.Solver, $r.Reason
    }
}
foreach ($r in $refusals) {
    $word = if ($r.Pass) { 'REFUSED' } else { 'FAIL' }
    $lines += "  {0,-7} {1,-15} {2}" -f $word, $r.Solver, $r.Reason
}
$lines += ''
$lines += "LINEAR_SOLVERS: $($passed -join '; ')"
$lines | ForEach-Object { Write-Host $_ }
[IO.File]::WriteAllLines((Join-Path $OutDir 'smoke-summary.txt'), [string[]]$lines)

if ($BuildInfo) {
    $null = Invoke-MBDyn '-H' (Join-Path $OutDir 'symbol-table')
    $info = @('', '== Smoke test ==') + $lines + @('',
              '== mbdyn.exe -H (prints the symbol table; it does not list the linear solvers) ==')
    $info += [IO.File]::ReadAllLines((Join-Path $OutDir 'symbol-table.stdout.txt'))
    [IO.File]::AppendAllText($BuildInfo, (($info -join "`n") + "`n"))
}

$problems = @()
if ($passed.Count -ne $Solvers.Count) {
    $problems += "$($Solvers.Count - $passed.Count) of $($Solvers.Count) solvers failed"
}
if ($refused.Count -ne $Unavailable.Count) {
    $problems += "$($Unavailable.Count - $refused.Count) of $($Unavailable.Count) solvers were not refused"
}
if ($problems) {
    Write-Host "smoke-test: $($problems -join '; ')" -ForegroundColor Red
    exit 1
}
$extra = if ($Unavailable.Count) { ", $($Unavailable.Count) refused as expected" } else { '' }
Write-Host "smoke-test: all $($Solvers.Count) solvers passed$extra" -ForegroundColor Green
exit 0
