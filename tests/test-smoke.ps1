# SPDX-License-Identifier: GPL-2.0-or-later
<#
.SYNOPSIS
    Tests of scripts/smoke-test.ps1 against a fake mbdyn that writes a given .mov file.

.DESCRIPTION
    Checks that the smoke test fails on positions that are not finite numbers (nan, -nan(ind), inf), on a
    wrong pendulum length and on a missing time step, and passes on a good result. Runs in Windows
    PowerShell 5.1 (the fake is a .cmd file) and in PowerShell 7 on Linux (the fake is a bash script).

    Usage: powershell -File tests\test-smoke.ps1     or     pwsh -File tests/test-smoke.ps1
    Exit code 0 when every test passes.
#>
Set-StrictMode -Version 2.0
$ErrorActionPreference = 'Stop'

$smoke = Join-Path $PSScriptRoot '..\scripts\smoke-test.ps1'
$model = Join-Path $PSScriptRoot 'pendulum.mbd'
$shell = (Get-Process -Id $PID).Path
$work = Join-Path ([IO.Path]::GetTempPath()) ('smoke-test-' + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $work | Out-Null

# The fake: "--version" prints the banner; "-f MODEL -o STEM" copies $env:FAKE_MOV to STEM.mov and reports the
# Naive solver. Only built-in commands: the smoke test gives it a PATH with only its own folder.
if ([Environment]::OSVersion.Platform -eq 'Win32NT') {
    $fake = Join-Path $work 'mbdyn.cmd'
    [IO.File]::WriteAllText($fake, (@(
        '@echo off'
        'if "%~1"=="--version" goto version'
        'if "%~1"=="-f" goto run'
        'exit /b 0'
        ':version'
        'echo MBDyn - MultiBody Dynamics 0.0 fake'
        'exit /b 0'
        ':run'
        'copy /y "%FAKE_MOV%" "%~4.mov" > nul'
        'echo Creating scalar solver with Naive linear solver'
        'exit /b 0') -join "`r`n"))
} else {
    # smoke-test.ps1 builds the child's PATH from %SystemRoot%, which Linux does not have
    $env:SystemRoot = Join-Path $work 'windows'
    New-Item -ItemType Directory -Path $env:SystemRoot | Out-Null
    $fake = Join-Path $work 'mbdyn'
    [IO.File]::WriteAllText($fake, (@(
        '#!/bin/bash'
        'case $1 in'
        '    --version) echo "MBDyn - MultiBody Dynamics 0.0 fake" ;;'
        '    -f) while IFS= read -r l; do printf "%s\n" "$l"; done < "$FAKE_MOV" > "$4.mov"'
        '        echo "Creating scalar solver with Naive linear solver" ;;'
        'esac'
        'exit 0') -join "`n") + "`n")
    & chmod +x $fake
}

$script:npass = 0
$script:nfail = 0
function Test-Smoke([string]$name, [int]$want, [string]$pattern, [string[]]$positions) {
    # runs the smoke test with one solver and 2 steps on a .mov whose node 2 has these positions ("x y z")
    $mov = Join-Path $work 'fake.mov'
    [IO.File]::WriteAllLines($mov, [string[]]@($positions | ForEach-Object { "2 $_ 0 0 0 0 0 0 0 0 0" }))
    $env:FAKE_MOV = $mov
    $out = & $shell -NoProfile -ExecutionPolicy Bypass -File $smoke -Exe $fake -Model $model `
        -OutDir (Join-Path $work 'out') -Solvers 'naive, colamd' -Steps 2 2>&1 | Out-String
    $got = $LASTEXITCODE
    if ($got -eq $want -and $out -match $pattern) {
        $script:npass++; Write-Host "ok   $name"
    } else {
        $script:nfail++; Write-Host "FAIL $name (exit $got, wanted $want; pattern: $pattern)"
        $out -split "`n" | Select-Object -Last 15 | ForEach-Object { Write-Host "     | $_" }
    }
}

try {
    $good = '0.6 -0.8 0'
    Test-Smoke 'good result passes' 0 'all 1 solvers passed' @('0 -1 0', $good, $good)
    Test-Smoke 'nan fails' 1 "'nan' is not a finite number" @('0 -1 0', 'nan -0.8 0', $good)
    Test-Smoke '-nan(ind) fails' 1 "'-nan\(ind\)' is not a finite number" @('0 -1 0', $good, '0.6 -nan(ind) 0')
    Test-Smoke 'NaN fails' 1 "'NaN' is not a finite number" @('0 -1 0', $good, '0.6 -0.8 NaN')
    Test-Smoke 'inf fails' 1 "'inf' is not a finite number" @('0 -1 0', 'inf -0.8 0', $good)
    Test-Smoke 'no LINEAR_SOLVERS after nan' 1 '(?m)^LINEAR_SOLVERS: *\r?$' @('0 -1 0', 'nan -0.8 0', $good)
    Test-Smoke 'wrong length fails' 1 'pendulum length off by 1\.000e-03' @('0 -1 0', '0 -1.001 0', $good)
    Test-Smoke 'missing step fails' 1 'node 2 has 2 rows in \.mov, expected 3' @('0 -1 0', $good)
} finally {
    Remove-Item -LiteralPath $work -Recurse -Force
}

Write-Host ''
Write-Host "$script:npass passed, $script:nfail failed"
if ($script:nfail -ne 0) { exit 1 }
exit 0
