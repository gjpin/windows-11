#Requires -RunAsAdministrator
<#
.SYNOPSIS
Installs the policies and scripts to C:\ProgramData\windows-11, registers the scheduled task
\windows-11\Enforce and runs it once.

.DESCRIPTION
- Copies policies\*.txt, firewall-rules-inbound.ps1 and scripts\{enforce,policy-file,lint-policies,verify}.ps1
  from this repository checkout, or downloads them from GitHub (main) when run on its own.
- Copies LGPO.exe from -LgpoPath (default: %USERPROFILE%\lgpo\LGPO.exe) or downloads it from Microsoft.
- Locks the folder down to SYSTEM and Administrators (Users can read): a task that runs as SYSTEM
  must never run a file a standard user can change.
- Registers \windows-11\Enforce (SYSTEM, at startup + 5 min and daily at 12:00, catches up if missed).
- Runs scripts\enforce.ps1 -Force now.

Run it again after changing the policies or scripts, to install the new versions. The task does
not download anything by itself.

.EXAMPLE
.\scripts\install-enforce.ps1
#>
[CmdletBinding()]
param(
    [string]$LgpoPath = "$env:USERPROFILE\lgpo\LGPO.exe",
    # Profile whose apps the inbound firewall rules point to (e.g. Syncthing under %USERPROFILE%)
    [string]$UserProfile = $env:USERPROFILE
)

$ErrorActionPreference = 'Stop'
$Root = Join-Path $env:ProgramData 'windows-11'
$RepoUrl = 'https://raw.githubusercontent.com/gjpin/windows-11/main'
$RepoRoot = Split-Path -Parent $PSScriptRoot

$Files = @(
    'policies\machine.txt',
    'policies\user.txt',
    'firewall-rules-inbound.ps1',
    'scripts\enable-bitlocker.ps1',
    'scripts\enforce.ps1',
    'scripts\policy-file.ps1',
    'scripts\lint-policies.ps1',
    'scripts\verify.ps1'
)

function Assert-LgpoSignature {
    param(
        [Parameter(Mandatory = $true)][string]$Path,
        [switch]$RemoveOnFailure
    )
    $sig = Get-AuthenticodeSignature -LiteralPath $Path
    if ($sig.Status -ne 'Valid' -or $sig.SignerCertificate.Subject -notlike '*CN=Microsoft Corporation*') {
        if ($RemoveOnFailure) { Remove-Item -LiteralPath $Path -Force -ErrorAction SilentlyContinue }
        throw "Refusing to install $Path`: Authenticode signature check failed (Status=$($sig.Status), Signer=$($sig.SignerCertificate.Subject))"
    }
}

# ------------------------------------------------------------------ Folder and permissions
if (Test-Path -LiteralPath $Root) {
    $rootItem = Get-Item -LiteralPath $Root -Force
    if ($rootItem.Attributes -band [System.IO.FileAttributes]::ReparsePoint) {
        throw "Refusing to use $Root because it is a reparse point / junction."
    }
}
New-Item -ItemType Directory -Force -Path $Root, (Join-Path $Root 'policies'), (Join-Path $Root 'scripts') | Out-Null

# Set owner to Administrators first so a folder pre-created by a standard user with restrictive
# ACLs cannot block /reset, then drop every existing permission and grant SYSTEM + Administrators
# full control and Users read/execute (well-known SIDs), with nothing inherited.
icacls $Root /setowner '*S-1-5-32-544' /T /C | Out-Null
if ($LASTEXITCODE -ne 0) { throw "icacls could not set the owner of $Root (exit code $LASTEXITCODE)" }
icacls $Root /reset /T /C | Out-Null
if ($LASTEXITCODE -ne 0) { throw "icacls could not reset permissions on $Root (exit code $LASTEXITCODE)" }
icacls $Root /inheritance:r /grant:r '*S-1-5-18:(OI)(CI)F' '*S-1-5-32-544:(OI)(CI)F' '*S-1-5-32-545:(OI)(CI)RX' | Out-Null
if ($LASTEXITCODE -ne 0) { throw "icacls could not set permissions on $Root (exit code $LASTEXITCODE)" }

# ------------------------------------------------------------------ Files
$useCheckout = Test-Path -LiteralPath (Join-Path $RepoRoot 'policies\machine.txt')
foreach ($file in $Files) {
    $destination = Join-Path $Root $file
    if ($useCheckout) {
        Copy-Item -LiteralPath (Join-Path $RepoRoot $file) -Destination $destination -Force
    }
    else {
        Invoke-WebRequest -UseBasicParsing -Uri "$RepoUrl/$($file -replace '\\', '/')" -OutFile $destination
    }
}
Write-Host "Installed files from $(if ($useCheckout) { $RepoRoot } else { $RepoUrl })"

$lgpoDestination = Join-Path $Root 'LGPO.exe'
if (Test-Path -LiteralPath $LgpoPath) {
    Assert-LgpoSignature -Path $LgpoPath
    Copy-Item -LiteralPath $LgpoPath -Destination $lgpoDestination -Force
}
elseif (-not (Test-Path -LiteralPath $lgpoDestination)) {
    $zip = Join-Path $env:TEMP 'LGPO.zip'
    Invoke-WebRequest -UseBasicParsing `
        -Uri 'https://download.microsoft.com/download/8/5/C/85C25433-A1B0-4FFA-9429-7E023E7DA8D8/LGPO.zip' `
        -OutFile $zip
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    $archive = [IO.Compression.ZipFile]::OpenRead($zip)
    try {
        $entry = $archive.Entries | Where-Object { $_.Name -eq 'LGPO.exe' } | Select-Object -First 1
        [IO.Compression.ZipFileExtensions]::ExtractToFile($entry, $lgpoDestination, $true)
    }
    finally {
        $archive.Dispose()
        Remove-Item -LiteralPath $zip -ErrorAction SilentlyContinue
    }
}
Assert-LgpoSignature -Path $lgpoDestination -RemoveOnFailure

@{ UserProfile = $UserProfile } | ConvertTo-Json | Set-Content -LiteralPath (Join-Path $Root 'config.json') -Encoding UTF8

# Force a full policy import on the next run
Remove-Item -LiteralPath (Join-Path $Root 'state\applied.sha256') -ErrorAction SilentlyContinue

# ------------------------------------------------------------------ Scheduled task
$powershell = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
$action = New-ScheduledTaskAction -Execute $powershell `
    -Argument "-NoProfile -NonInteractive -ExecutionPolicy Bypass -File `"$Root\scripts\enforce.ps1`""
$atStartup = New-ScheduledTaskTrigger -AtStartup
$atStartup.Delay = 'PT5M'
$daily = New-ScheduledTaskTrigger -Daily -At '12:00'
$principal = New-ScheduledTaskPrincipal -UserId 'SYSTEM' -LogonType ServiceAccount -RunLevel Highest
$settings = New-ScheduledTaskSettingsSet -StartWhenAvailable -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries `
    -ExecutionTimeLimit (New-TimeSpan -Hours 1) -MultipleInstances IgnoreNew

Register-ScheduledTask -TaskPath '\windows-11\' -TaskName 'Enforce' -Action $action `
    -Trigger $atStartup, $daily -Principal $principal -Settings $settings `
    -Description 'Re-applies the windows-11 repository configuration (policies, firewall rules, tasks, apps).' `
    -Force | Out-Null
Write-Host 'Registered scheduled task \windows-11\Enforce'

# ------------------------------------------------------------------ First run (as SYSTEM, like every later run)
Start-ScheduledTask -TaskPath '\windows-11\' -TaskName 'Enforce'
Write-Host 'Running \windows-11\Enforce as SYSTEM (policies, firewall rules, tasks, apps)...'
$deadline = (Get-Date).AddMinutes(30)
do {
    Start-Sleep -Seconds 5
    $state = (Get-ScheduledTask -TaskPath '\windows-11\' -TaskName 'Enforce').State
} while (([string]$state -eq 'Running' -or [string]$state -eq 'Queued') -and (Get-Date) -lt $deadline)

$result = (Get-ScheduledTaskInfo -TaskPath '\windows-11\' -TaskName 'Enforce').LastTaskResult
$log = Join-Path $Root 'enforce.log'
if (Test-Path -LiteralPath $log) { Get-Content -LiteralPath $log -Tail 20 }
if ($result -ne 0) {
    Write-Warning "enforce.ps1 finished with result $result, see $log"
}
