#Requires -RunAsAdministrator
<#
.SYNOPSIS
Turns on BitLocker for the OS drive (TPM) and every internal data drive (auto-unlock), XTS-AES 256-bit.

.DESCRIPTION
Safe to run more than once. USB and SD drives are never touched. For each drive:
  - not encrypted: adds a recovery password, then encrypts the whole drive with XTS-AES 256-bit
    (OS drive: TPM protector; data drives: unlocked automatically with the OS drive);
  - already encrypted (for example by Windows' automatic device encryption, which leaves the key
    in the clear on local-account PCs): adds the missing TPM / recovery password protectors and
    turns protection on. It does not re-encrypt, so the existing method is kept; the script warns
    if that is not XTS-AES 256-bit.

All recovery passwords are written to a text file on the desktop. Print it, store the paper
somewhere safe, then delete the file. There is no Microsoft account backup on this PC.

Data drives are only encrypted once the OS drive is protected, so they can unlock automatically.
On a fresh install, run the script a second time after the OS drive has finished encrypting
(check with manage-bde -status). The recovery file then lists every drive.

.EXAMPLE
.\scripts\enable-bitlocker.ps1
#>
[CmdletBinding()]
param(
    [string]$RecoveryFile = (Join-Path ([Environment]::GetFolderPath('Desktop')) "BitLocker recovery keys - $env:COMPUTERNAME.txt")
)

$ErrorActionPreference = 'Stop'

$tpm = Get-Tpm
if (-not $tpm.TpmPresent -or -not $tpm.TpmReady) {
    throw "No ready TPM. Enable the TPM (fTPM/PTT) in the firmware settings, then run this script again."
}

function Test-Protector {
    param($Volume, [string]$Type)
    return [bool]($Volume.KeyProtector | Where-Object { $_.KeyProtectorType -eq $Type })
}

function Add-RecoveryPasswordIfMissing {
    param([string]$MountPoint)
    $volume = Get-BitLockerVolume -MountPoint $MountPoint
    if (-not (Test-Protector $volume 'RecoveryPassword')) {
        Add-BitLockerKeyProtector -MountPoint $MountPoint -RecoveryPasswordProtector | Out-Null
        Write-Host "${MountPoint} added a recovery password"
    }
}

function Write-MethodWarning {
    param($Volume)
    if ([string]$Volume.EncryptionMethod -ne 'XtsAes256') {
        Write-Warning ("$($Volume.MountPoint) is encrypted with $($Volume.EncryptionMethod), not XtsAes256. " +
            "To change it: manage-bde -off $($Volume.MountPoint), wait until it is fully decrypted, then run this script again.")
    }
}

function Write-RecoveryFile {
    $lines = @(
        "BitLocker recovery passwords for $env:COMPUTERNAME ($(Get-Date -Format 'yyyy-MM-dd HH:mm'))",
        "Print this file, keep the paper somewhere safe, then delete this file.",
        ""
    )
    foreach ($volume in Get-BitLockerVolume | Where-Object { [string]$_.VolumeStatus -ne 'FullyDecrypted' } | Sort-Object MountPoint) {
        foreach ($protector in $volume.KeyProtector | Where-Object { $_.KeyProtectorType -eq 'RecoveryPassword' }) {
            $lines += "Drive $($volume.MountPoint)"
            $lines += "  Key ID:            $($protector.KeyProtectorId)"
            $lines += "  Recovery password: $($protector.RecoveryPassword)"
            $lines += ""
        }
    }
    $lines | Set-Content -LiteralPath $RecoveryFile -Encoding UTF8
    $lines | ForEach-Object { Write-Host $_ }
    Write-Host "Saved to: $RecoveryFile" -ForegroundColor Yellow
    Write-Host "Print it, then delete the file." -ForegroundColor Yellow
}

$osMount = $env:SystemDrive

# The recovery file is written in "finally", so a failure halfway never leaves a new
# recovery password unrecorded.
try {
    # -------------------------------------------------------------- OS drive
    $os = Get-BitLockerVolume -MountPoint $osMount
    $osStatus = [string]$os.VolumeStatus
    if ($osStatus -eq 'FullyDecrypted') {
        Add-RecoveryPasswordIfMissing $osMount
        Enable-BitLocker -MountPoint $osMount -EncryptionMethod XtsAes256 -TpmProtector -SkipHardwareTest | Out-Null
        Write-Host "${osMount} encryption started (XTS-AES 256-bit, full drive, TPM)"
    }
    elseif ($osStatus -like 'Decryption*') {
        Write-Warning "${osMount} is being decrypted. Run this script again when it has finished."
    }
    else {
        if (-not (Test-Protector $os 'Tpm')) {
            Add-BitLockerKeyProtector -MountPoint $osMount -TpmProtector | Out-Null
            Write-Host "${osMount} added a TPM protector"
        }
        Add-RecoveryPasswordIfMissing $osMount
        $os = Get-BitLockerVolume -MountPoint $osMount
        if ([string]$os.ProtectionStatus -eq 'Off') {
            Resume-BitLocker -MountPoint $osMount | Out-Null
            Write-Host "${osMount} protection turned on"
        }
        Write-MethodWarning $os
    }

    # -------------------------------------------------------------- Internal data drives
    # Only internal drives: USB/SD drives (backup disks, sticks) also report DriveType Fixed
    # and are left alone.
    $internalLetters = foreach ($volume in Get-Volume | Where-Object { $_.DriveType -eq 'Fixed' -and $_.DriveLetter }) {
        $disk = Get-Partition -DriveLetter $volume.DriveLetter -ErrorAction SilentlyContinue | Get-Disk -ErrorAction SilentlyContinue
        if ($disk -and [string]$disk.BusType -notin 'USB', 'SD', 'MMC') { "$($volume.DriveLetter):" }
    }

    $dataVolumes = Get-BitLockerVolume | Where-Object {
        $_.VolumeType -eq 'Data' -and $internalLetters -contains $_.MountPoint
    }

    # Data drives are only unlocked automatically once the OS drive is protected; until then a
    # newly encrypted data drive would ask for its recovery password at every boot.
    $osProtected = [string](Get-BitLockerVolume -MountPoint $osMount).ProtectionStatus -eq 'On'
    $waitMessage = "Run this script again after ${osMount} has finished encrypting (check with manage-bde -status)."

    foreach ($data in $dataVolumes) {
        $mount = $data.MountPoint
        $status = [string]$data.VolumeStatus

        if ([string]$data.LockStatus -eq 'Locked') {
            Write-Warning "${mount} is locked. Unlock it with its recovery password, then run this script again."
            continue
        }
        if ($status -like 'Decryption*') {
            Write-Warning "${mount} is being decrypted. Run this script again when it has finished."
            continue
        }
        if (-not $data.AutoUnlockEnabled -and -not $osProtected) {
            Write-Warning "${mount} skipped for now. $waitMessage"
            continue
        }

        # One drive failing does not stop the others
        try {
            if ($status -eq 'FullyDecrypted') {
                Enable-BitLocker -MountPoint $mount -EncryptionMethod XtsAes256 -RecoveryPasswordProtector | Out-Null
                Write-Host "${mount} encryption started (XTS-AES 256-bit, full drive)"
            }
            else {
                Add-RecoveryPasswordIfMissing $mount
            }

            $data = Get-BitLockerVolume -MountPoint $mount
            if (-not $data.AutoUnlockEnabled) {
                Enable-BitLockerAutoUnlock -MountPoint $mount | Out-Null
                Write-Host "${mount} unlocks automatically with ${osMount}"
            }

            $data = Get-BitLockerVolume -MountPoint $mount
            if ($status -ne 'FullyDecrypted') {
                if ([string]$data.ProtectionStatus -eq 'Off') {
                    Resume-BitLocker -MountPoint $mount | Out-Null
                    Write-Host "${mount} protection turned on"
                }
                Write-MethodWarning $data
            }
        }
        catch {
            Write-Warning "${mount} failed: $($_.Exception.Message). Its recovery password (if one was created) is in the recovery file; run this script again."
        }
    }
}
finally {
    Write-RecoveryFile
}

Get-BitLockerVolume | Format-Table MountPoint, VolumeStatus, EncryptionMethod, EncryptionPercentage, ProtectionStatus, AutoUnlockEnabled -AutoSize
