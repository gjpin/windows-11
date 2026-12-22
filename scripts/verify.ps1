#Requires -RunAsAdministrator
<#
.SYNOPSIS
Checks that the configuration is actually applied, and shows what drifted.

.DESCRIPTION
Run it in an elevated PowerShell as the user you sign in with (HKCU values are read for that user).
  1. Every value in policies\machine.txt (HKLM) and policies\user.txt (HKCU) is compared with the
     live registry. DWORD and SZ values are compared, DELETE means the value must be absent.
  2. Group Policy errors in the System log (last 7 days).
  3. Firewall: whether local rules are ignored, and which inbound allow rules are in effect.
  4. Last result of the scheduled task \windows-11\Enforce.
  5. BitLocker state of every volume.
Exit code 0 = no mismatches, 1 = at least one mismatch.

.EXAMPLE
& "C:\ProgramData\windows-11\scripts\verify.ps1"
#>
[CmdletBinding()]
param(
    [string]$MachinePath = (Join-Path $PSScriptRoot '..\policies\machine.txt'),
    [string]$UserPath = (Join-Path $PSScriptRoot '..\policies\user.txt')
)

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'policy-file.ps1')

function Get-LiveValue {
    param([string]$Hive, $Entry)
    $item = Get-Item -LiteralPath "Registry::$Hive\$($Entry.Key)" -ErrorAction SilentlyContinue
    if (-not $item) { return $null }
    $value = $item.GetValue($Entry.Name, $null, 'DoNotExpandEnvironmentNames')
    if ($null -eq $value) { return $null }
    return [pscustomobject]@{
        Value = $value
        Kind  = [string]$item.GetValueKind($Entry.Name)
    }
}

function Test-Entry {
    param($Entry, $Actual)
    switch ($Entry.Type) {
        'DWORD' {
            if ($null -eq $Actual -or $Actual.Kind -ne 'DWord') { return $false }
            try {
                $unsigned = [BitConverter]::ToUInt32([BitConverter]::GetBytes([int32]$Actual.Value), 0)
                return $unsigned -eq [uint32]$Entry.Data
            }
            catch { return $false }
        }
        'QWORD' {
            if ($null -eq $Actual -or $Actual.Kind -ne 'QWord') { return $false }
            try {
                $unsigned = [BitConverter]::ToUInt64([BitConverter]::GetBytes([int64]$Actual.Value), 0)
                return $unsigned -eq [uint64]$Entry.Data
            }
            catch { return $false }
        }
        'SZ' {
            if ($null -eq $Actual -or $Actual.Kind -ne 'String') { return $false }
            return [string]$Actual.Value -ceq (ConvertFrom-LgpoString $Entry.Data)
        }
        'EXSZ' {
            if ($null -eq $Actual -or $Actual.Kind -ne 'ExpandString') { return $false }
            return [string]$Actual.Value -ceq (ConvertFrom-LgpoString $Entry.Data)
        }
        'MULTISZ' {
            if ($null -eq $Actual -or $Actual.Kind -ne 'MultiString') { return $false }
            $expectedParts = @($Entry.Data -split '\\0' | ForEach-Object { ConvertFrom-LgpoString $_ })
            $actualParts = @($Actual.Value)
            if ($expectedParts.Count -ne $actualParts.Count) { return $false }
            for ($idx = 0; $idx -lt $expectedParts.Count; $idx++) {
                if ([string]$actualParts[$idx] -cne [string]$expectedParts[$idx]) { return $false }
            }
            return $true
        }
        'DELETE' { return $null -eq $Actual }
        default { return $null }   # not checked
    }
}

# ------------------------------------------------------------------ 1. Registry values
$mismatches = New-Object System.Collections.Generic.List[object]
$checked = 0
$skipped = 0
foreach ($file in @(@{ Path = $MachinePath; Hive = 'HKEY_LOCAL_MACHINE' }, @{ Path = $UserPath; Hive = 'HKEY_CURRENT_USER' })) {
    $parsed = Read-PolicyFile -Path $file.Path
    foreach ($problem in $parsed.Problems) { Write-Warning $problem }
    foreach ($entry in $parsed.Entries) {
        $actual = Get-LiveValue -Hive $file.Hive -Entry $entry
        $ok = Test-Entry -Entry $entry -Actual $actual
        if ($null -eq $ok) { $skipped++; continue }
        $checked++
        if (-not $ok) {
            $mismatches.Add([pscustomobject]@{
                Where    = "$($entry.File):$($entry.Line)"
                Value    = "$($file.Hive -replace 'HKEY_LOCAL_MACHINE','HKLM' -replace 'HKEY_CURRENT_USER','HKCU')\$($entry.Key)\$($entry.Name)"
                Expected = $entry.Action
                Actual   = if ($null -eq $actual) { '<missing>' } else { "$($actual.Kind):$($actual.Value)" }
            })
        }
    }
}

Write-Host "`n== Registry: $checked values checked, $($mismatches.Count) mismatches, $skipped not checked" -ForegroundColor Cyan
if ($mismatches.Count -gt 0) {
    $mismatches | Format-Table -AutoSize -Wrap
    Write-Host 'Run gpupdate /force and check again. Values that stay wrong are blocked (ACL/UCPD) or not' -ForegroundColor Yellow
    Write-Host 'applied by Group Policy on this edition; see the Group Policy errors below.' -ForegroundColor Yellow
}

# ------------------------------------------------------------------ 2. Group Policy errors
Write-Host "`n== Group Policy errors and warnings (System log, last 7 days)" -ForegroundColor Cyan
$gpEvents = Get-WinEvent -FilterHashtable @{
    LogName = 'System'; ProviderName = 'Microsoft-Windows-GroupPolicy'; Level = 2, 3; StartTime = (Get-Date).AddDays(-7)
} -ErrorAction SilentlyContinue
if ($gpEvents) {
    $gpEvents | Select-Object -First 10 TimeCreated, Id, LevelDisplayName, Message | Format-List
}
else {
    Write-Host 'none'
}

# ------------------------------------------------------------------ 3. Firewall
Write-Host "`n== Firewall profiles (effective)" -ForegroundColor Cyan
Get-NetFirewallProfile -PolicyStore ActiveStore |
    Format-Table Name, Enabled, DefaultInboundAction, DefaultOutboundAction, AllowLocalFirewallRules, AllowInboundRules, LogBlocked -AutoSize

Write-Host '== Inbound allow rules from Group Policy (local rules are ignored when AllowLocalFirewallRules is False)' -ForegroundColor Cyan
Get-NetFirewallRule -PolicyStore RSOP -Direction Inbound -Action Allow -ErrorAction SilentlyContinue |
    Sort-Object Group, DisplayName | Format-Table Group, DisplayName, Enabled, Profile -AutoSize

# ------------------------------------------------------------------ 4. Enforce task
Write-Host '== Scheduled task \windows-11\Enforce' -ForegroundColor Cyan
$taskInfo = Get-ScheduledTaskInfo -TaskPath '\windows-11\' -TaskName 'Enforce' -ErrorAction SilentlyContinue
if ($taskInfo) {
    $taskInfo | Format-List LastRunTime, LastTaskResult, NextRunTime
    $log = Join-Path $env:ProgramData 'windows-11\enforce.log'
    if (Test-Path -LiteralPath $log) {
        Write-Host "Last lines of ${log}:"
        Get-Content -LiteralPath $log -Tail 15
    }
}
else {
    Write-Host 'not installed (run scripts\install-enforce.ps1)' -ForegroundColor Yellow
}

# ------------------------------------------------------------------ 5. BitLocker
Write-Host "`n== BitLocker" -ForegroundColor Cyan
Get-BitLockerVolume -ErrorAction SilentlyContinue |
    Format-Table MountPoint, VolumeType, VolumeStatus, EncryptionMethod, ProtectionStatus, AutoUnlockEnabled,
    @{ Name = 'Protectors'; Expression = { ($_.KeyProtector.KeyProtectorType | Sort-Object -Unique) -join ', ' } } -AutoSize

if ($mismatches.Count -gt 0) { exit 1 }
exit 0
