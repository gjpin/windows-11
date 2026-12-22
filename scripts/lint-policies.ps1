<#
.SYNOPSIS
Checks policies\machine.txt and policies\user.txt before LGPO.exe imports them.

.DESCRIPTION
LGPO.exe /r stops at the first malformed entry and writes a registry.pol that only
holds the entries before it. This script fails on anything that would cause that,
and on mistakes LGPO.exe accepts silently (duplicates, wrong scope, 'SZ:""').
With -LgpoPath it also builds each file with LGPO.exe and checks the exit code.

Runs on Windows PowerShell 5.1 and PowerShell 7 (also on macOS/Linux without -LgpoPath).
Exit code 0 = clean, 1 = problems found.

.EXAMPLE
pwsh scripts/lint-policies.ps1

.EXAMPLE
.\scripts\lint-policies.ps1 -LgpoPath "$env:USERPROFILE\lgpo\LGPO.exe"
#>
[CmdletBinding()]
param(
    [string]$MachinePath = (Join-Path $PSScriptRoot '..\policies\machine.txt'),
    [string]$UserPath = (Join-Path $PSScriptRoot '..\policies\user.txt'),
    [string]$LgpoPath
)

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'policy-file.ps1')

$failed = $false
$checks = @(
    @{ Path = $MachinePath; Scope = 'Computer' },
    @{ Path = $UserPath; Scope = 'User' }
)

foreach ($check in $checks) {
    $result = Test-PolicyFile -Path $check.Path -ExpectedScope $check.Scope
    if ($result.Problems.Count -gt 0) {
        $failed = $true
        foreach ($problem in $result.Problems) { Write-Host "ERROR $problem" -ForegroundColor Red }
    }
    else {
        Write-Host "OK    $(Split-Path -Leaf $check.Path): $($result.Entries.Count) entries"
    }

    if ($LgpoPath) {
        $pol = Join-Path ([System.IO.Path]::GetTempPath()) ("lint-" + [guid]::NewGuid().ToString() + ".pol")
        $lgpoOutput = & $LgpoPath /r $check.Path /w $pol 2>&1
        $exitCode = $LASTEXITCODE
        Remove-Item -LiteralPath $pol -ErrorAction SilentlyContinue
        if ($exitCode -ne 0) {
            $failed = $true
            Write-Host "ERROR LGPO.exe /r failed for $(Split-Path -Leaf $check.Path) (exit code $exitCode)" -ForegroundColor Red
            if ($lgpoOutput) { $lgpoOutput | ForEach-Object { Write-Host "      $_" -ForegroundColor Red } }
        }
    }
}

if ($failed) { exit 1 }
exit 0
