#Requires -RunAsAdministrator
<#
.SYNOPSIS
Turns on BitLocker for the OS drive (explicit -TpmPin for normal PCs/laptops, or -TpmOnly for
a gaming HTPC) and every internal data drive (auto-unlock), XTS-AES 256-bit.

.DESCRIPTION
Safe to run more than once. USB and SD drives are never touched. For each drive:
  - not encrypted: adds a recovery password, then encrypts the whole drive with XTS-AES 256-bit
    (OS drive: TPM+PIN protector with -TpmPin for normal PCs/laptops, or TPM-only with -TpmOnly
     for a gaming HTPC; data drives: unlocked automatically with the OS drive);
  - already encrypted (for example by Windows' automatic device encryption, which leaves the key
    in the clear on local-account PCs): adds the missing TPM+PIN (or TPM) / recovery password
    protectors and turns protection on. It does not re-encrypt, so the existing method is kept;
    the script warns if that is not XTS-AES 256-bit.

All recovery passwords are written to a restricted-ACL text file on the desktop whenever a new
recovery password is created (or when -ExportRecoveryKeys is passed). Back them up (on paper or
in a password manager such as KeePass/Bitwarden), then delete the file with Remove-Item (not
Explorer Delete, which moves it to the Recycle Bin).

Data drives are only encrypted once the OS drive is protected, so they can unlock automatically.
On a fresh install, run the script a second time after the OS drive has finished encrypting
(check with manage-bde -status). The recovery file then lists every drive.

.EXAMPLE
.\scripts\enable-bitlocker.ps1 -TpmPin

.EXAMPLE
.\scripts\enable-bitlocker.ps1 -TpmOnly
#>
[CmdletBinding()]
param(
    [string]$RecoveryFile = (Join-Path ([Environment]::GetFolderPath('Desktop')) "BitLocker recovery keys - $env:COMPUTERNAME.txt"),
    # Use TPM+PIN (normal PC / laptop)
    [switch]$TpmPin,
    # Use TPM-only (no pre-boot PIN; intended for a gaming HTPC with autologon / controller wake)
    [switch]$TpmOnly,
    # Always write the recovery key file on the desktop even if no new recovery password was created
    [switch]$ExportRecoveryKeys
)

$ErrorActionPreference = 'Stop'

if ($TpmPin -eq $TpmOnly) {
    throw 'Specify exactly one of -TpmPin (normal PC/laptop) or -TpmOnly (gaming HTPC).'
}
$script:recoveryKeyCreated = $false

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
        $script:recoveryKeyCreated = $true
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

function Read-BitLockerPin {
    while ($true) {
        $pin1 = Read-Host -Prompt 'Enter BitLocker startup PIN (6-20 digits)' -AsSecureString
        $pin2 = Read-Host -Prompt 'Confirm BitLocker startup PIN' -AsSecureString
        $b1 = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($pin1)
        $b2 = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($pin2)
        try {
            $s1 = [Runtime.InteropServices.Marshal]::PtrToStringBSTR($b1)
            $s2 = [Runtime.InteropServices.Marshal]::PtrToStringBSTR($b2)
            if ($s1 -cne $s2) {
                Write-Warning 'PINs did not match. Try again.'
                continue
            }
            if ($s1 -notmatch '^\d{6,20}$') {
                Write-Warning 'PIN must be 6 to 20 digits. Try again.'
                continue
            }
            return $pin1
        }
        finally {
            [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($b1)
            [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($b2)
        }
    }
}

function Write-RecoveryFile {
    $lines = @(
        "BitLocker recovery passwords for $env:COMPUTERNAME ($(Get-Date -Format 'yyyy-MM-dd HH:mm'))",
        "Back up these keys (on paper or in KeePass/Bitwarden), then delete this file with:",
        "  Remove-Item -LiteralPath `"$RecoveryFile`" -Force",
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
    # Restrict the recovery key file to SYSTEM, Administrators and the current user
    $currentSid = [System.Security.Principal.WindowsIdentity]::GetCurrent().User.Value
    icacls $RecoveryFile /inheritance:r /grant:r '*S-1-5-18:F' '*S-1-5-32-544:F' "*${currentSid}:F" | Out-Null
    Write-Host "Saved to: $RecoveryFile" -ForegroundColor Yellow
    Write-Host "Back it up, then run: Remove-Item -LiteralPath `"$RecoveryFile`" -Force" -ForegroundColor Yellow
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
        if ($TpmOnly) {
            Enable-BitLocker -MountPoint $osMount -EncryptionMethod XtsAes256 -TpmProtector -SkipHardwareTest | Out-Null
            Write-Host "${osMount} encryption started (XTS-AES 256-bit, full drive, TPM-only)"
        }
        else {
            $pin = Read-BitLockerPin
            Enable-BitLocker -MountPoint $osMount -EncryptionMethod XtsAes256 -TpmAndPinProtector -Pin $pin -SkipHardwareTest | Out-Null
            Write-Host "${osMount} encryption started (XTS-AES 256-bit, full drive, TPM+PIN)"
        }
    }
    elseif ($osStatus -like 'Decryption*') {
        Write-Warning "${osMount} is being decrypted. Run this script again when it has finished."
    }
    else {
        Add-RecoveryPasswordIfMissing $osMount
        $os = Get-BitLockerVolume -MountPoint $osMount
        if ($TpmOnly) {
            if (-not (Test-Protector $os 'Tpm') -and -not (Test-Protector $os 'TpmPin')) {
                Add-BitLockerKeyProtector -MountPoint $osMount -TpmProtector | Out-Null
                Write-Host "${osMount} added a TPM protector"
            }
        }
        else {
            if (-not (Test-Protector $os 'TpmPin')) {
                $pin = Read-BitLockerPin
                # A volume cannot hold both a Tpm and a TpmPin protector at the same time
                foreach ($tpmProtector in $os.KeyProtector | Where-Object { $_.KeyProtectorType -eq 'Tpm' }) {
                    Remove-BitLockerKeyProtector -MountPoint $osMount -KeyProtectorId $tpmProtector.KeyProtectorId | Out-Null
                }
                Add-BitLockerKeyProtector -MountPoint $osMount -TpmAndPinProtector -Pin $pin | Out-Null
                Write-Host "${osMount} added a TPM+PIN protector"
            }
        }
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
                $script:recoveryKeyCreated = $true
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
    if ($script:recoveryKeyCreated -or $ExportRecoveryKeys) {
        Write-RecoveryFile
    }
}

Get-BitLockerVolume | Format-Table MountPoint, VolumeStatus, EncryptionMethod, EncryptionPercentage, ProtectionStatus, AutoUnlockEnabled -AutoSize
