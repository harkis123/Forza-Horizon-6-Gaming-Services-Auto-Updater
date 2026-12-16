$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$exe = Join-Path $root 'Update-GamingServices.exe'
$check = Start-Process -FilePath $exe -WindowStyle Hidden -PassThru -ArgumentList @(
    '-CheckOnly','-NoPause','-PackageName','Forza.Tests.AbsentPackage','-MinimumVersion','9999.1')
if (-not $check.WaitForExit(20000)) { $check.Kill(); throw 'Check-only mode timed out.' }
if ($check.ExitCode -ne 1) { throw "Expected missing package exit code 1, got $($check.ExitCode)." }
Write-Host 'PASS  EXE read-only check, no UAC, missing test package'
