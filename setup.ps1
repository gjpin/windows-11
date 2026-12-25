#Requires -RunAsAdministrator
[CmdletBinding()]
param(
    # Normal PC / laptop: encrypt OS drive with TPM + pre-boot PIN
    [switch]$BitLockerTpmPin,
    # Gaming HTPC: encrypt OS drive with TPM only (no pre-boot PIN)
    [switch]$BitLockerTpmOnly
)

$ErrorActionPreference = 'Stop'

if ($BitLockerTpmPin -eq $BitLockerTpmOnly) {
    throw 'Specify exactly one of -BitLockerTpmPin (normal PC/laptop) or -BitLockerTpmOnly (gaming HTPC).'
}
$script:SetupFailures = New-Object System.Collections.Generic.List[string]

function Assert-FileSha256 {
    param(
        [Parameter(Mandatory = $true)][string]$Path,
        [Parameter(Mandatory = $true)][string]$ExpectedSha256
    )
    $actual = (Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash
    if ($actual -ine $ExpectedSha256) {
        Remove-Item -LiteralPath $Path -Force -ErrorAction SilentlyContinue
        throw "SHA-256 verification failed for $Path (expected $ExpectedSha256, got $actual)"
    }
}

function Invoke-WingetInstall {
    param(
        [Parameter(Mandatory = $true)][string]$Id,
        [string]$Source = 'winget',
        [string]$Scope
    )
    $wingetArgs = @('install', '-e')
    if ($Source) { $wingetArgs += @('--source', $Source) }
    if ($Scope) { $wingetArgs += @('--scope', $Scope) }
    $wingetArgs += @('--id', $Id, '--accept-source-agreements', '--accept-package-agreements')
    & winget @wingetArgs
    # 0 = installed, 0x8A15002B = UPDATE_NOT_APPLICABLE, 0x8A15004F = UPGRADE_VERSION_NOT_NEWER,
    # 0x8A150061 = PACKAGE_ALREADY_INSTALLED, 0x8A150109 = INSTALL_REBOOT_REQUIRED_TO_FINISH,
    # 0x8A15010D = INSTALL_ALREADY_INSTALLED
    $okExitCodes = @(0, 0x8A15002B, 0x8A15004F, 0x8A150061, 0x8A150109, 0x8A15010D)
    if ($LASTEXITCODE -eq 0x8A150109) {
        Write-Host "winget install $Id requires a reboot to finish" -ForegroundColor Yellow
    }
    elseif ($LASTEXITCODE -notin $okExitCodes) {
        $msg = "winget install $Id failed (exit code $LASTEXITCODE)"
        Write-Warning $msg
        $script:SetupFailures.Add($msg)
    }
}

################################################
##### General
################################################

# Disable PowerShell, .NET and winget telemetry before running any package installs
[Environment]::SetEnvironmentVariable('POWERSHELL_TELEMETRY_OPTOUT', 'true', 'Machine')
[Environment]::SetEnvironmentVariable('DOTNET_CLI_TELEMETRY_OPTOUT', 'true', 'Machine')
$env:POWERSHELL_TELEMETRY_OPTOUT = 'true'
$env:DOTNET_CLI_TELEMETRY_OPTOUT = 'true'

# Disable winget telemetry (only when winget has no settings file yet, to keep existing settings)
$wingetSettings = "$env:LOCALAPPDATA\Packages\Microsoft.DesktopAppInstaller_8wekyb3d8bbwe\LocalState\settings.json"
if (-not (Test-Path -LiteralPath $wingetSettings)) {
    New-Item -Path (Split-Path -Parent $wingetSettings) -ItemType Directory -Force | Out-Null
    [IO.File]::WriteAllText($wingetSettings, '{ "telemetry": { "disable": true } }')   # UTF-8 without BOM
}
elseif ((Get-Content -LiteralPath $wingetSettings -Raw) -notmatch '"telemetry"') {
    Write-Warning "Add `"telemetry`": { `"disable`": true } to $wingetSettings (winget settings)"
}

# Disallow wake timers
powercfg /setdcvalueindex scheme_current 238c9fa8-0aad-41ed-83f4-97be242c8f20 bd3b718a-0680-4d9d-8ab2-e1d2b4ac806d 0
if ($LASTEXITCODE -ne 0) {
    $msg = "powercfg /setdcvalueindex failed (exit code $LASTEXITCODE)"
    Write-Warning $msg
    $script:SetupFailures.Add($msg)
}
powercfg /setacvalueindex scheme_current 238c9fa8-0aad-41ed-83f4-97be242c8f20 bd3b718a-0680-4d9d-8ab2-e1d2b4ac806d 0
if ($LASTEXITCODE -ne 0) {
    $msg = "powercfg /setacvalueindex failed (exit code $LASTEXITCODE)"
    Write-Warning $msg
    $script:SetupFailures.Add($msg)
}

# Audit blocked connections (event 5157), used to troubleshoot the firewall
# https://learn.microsoft.com/en-us/windows/win32/fwp/auditing-and-logging
# {0CCE9226-...} = "Filtering Platform Connection" (the GUID works in every display language)
auditpol /set /subcategory:"{0CCE9226-69AE-11D9-BED3-505054503030}" /success:disable /failure:enable
if ($LASTEXITCODE -ne 0) {
    $msg = "auditpol /set failed (exit code $LASTEXITCODE)"
    Write-Warning $msg
    $script:SetupFailures.Add($msg)
}

################################################
##### Tweaks
################################################

# References:
# https://github.com/ChrisTitusTech/winutil/blob/main/config/tweaks.json

# Gray out the memory integrity UI and display the message This setting is managed by your administrator
$prevErrorAction = $ErrorActionPreference
$ErrorActionPreference = 'Continue'
try {
    & reg.exe delete HKLM\SYSTEM\CurrentControlSet\Control\DeviceGuard\Scenarios\HypervisorEnforcedCodeIntegrity /v "WasEnabledBy" /f 2>&1 | Out-Null
    $regExit = $LASTEXITCODE
}
finally {
    $ErrorActionPreference = $prevErrorAction
}
# Ignore exit code 1 when WasEnabledBy is already absent
if ($regExit -notin 0, 1) {
    $msg = "reg delete WasEnabledBy failed (exit code $regExit)"
    Write-Warning $msg
    $script:SetupFailures.Add($msg)
}

################################################
##### WSL
################################################

# Enable WSL features without installing a distro yet (distro install requires a reboot first;
# see the optional post-reboot WSL step in README.md)
wsl --install --no-distribution

################################################
##### Powershell
################################################

# References:
# https://learn.microsoft.com/en-us/powershell/module/microsoft.powershell.security/set-executionpolicy?view=powershell-7.4
# https://learn.microsoft.com/en-us/windows/terminal/tutorials/custom-prompt-setup

# Change powershell execution policy to RemoteSigned (already done by autounattend install)
# Set-ExecutionPolicy -ExecutionPolicy 'RemoteSigned'

# Install Oh My Posh machine-wide (PowerShell profiles are created by setup-user.ps1)
Invoke-WingetInstall -Id 'JanDeDobbeleer.OhMyPosh' -Scope 'machine'

################################################
##### Nerd Fonts (CaskaydiaMono Nerd Font)
################################################

# Download pinned Nerd Fonts release and verify SHA-256 checksum
$nerdFontVersion = 'v3.5.1'
$nerdFontSha256 = 'de0cf0969685720f958788400cce5a065d6bb49ff1f865c964341a604b01cbd8'
$filename = 'CascadiaMono.zip'
$downloadUrl = "https://github.com/ryanoasis/nerd-fonts/releases/download/$nerdFontVersion/$filename"
Invoke-WebRequest `
    -Uri $downloadUrl `
    -OutFile "$env:TEMP\$filename"
Assert-FileSha256 -Path "$env:TEMP\$filename" -ExpectedSha256 $nerdFontSha256

# Extract zip into its own folder, so only these fonts get installed
$FontFolder = "$env:TEMP\CascadiaMonoNerdFont"
Expand-Archive `
    -LiteralPath "$env:TEMP\$filename" `
    -DestinationPath $FontFolder `
    -Force

# Install Nerd fonts
$FontList = Get-ChildItem -Path "$FontFolder\*" -Include ('*.fon', '*.otf', '*.ttc', '*.ttf')

foreach ($Font in $FontList) {
    $destFont = Join-Path 'C:\Windows\Fonts' $Font.Name
    if (-not (Test-Path -LiteralPath $destFont)) {
        Write-Host 'Installing font -' $Font.BaseName
        Copy-Item -LiteralPath $Font.FullName -Destination $destFont -Force
    }
    $fontRegName = switch ($Font.Extension.ToLowerInvariant()) {
        '.ttf' { "$($Font.BaseName) (TrueType)" }
        '.ttc' { "$($Font.BaseName) (TrueType)" }
        '.otf' { "$($Font.BaseName) (OpenType)" }
        default { $Font.BaseName }
    }
    New-ItemProperty -Name $fontRegName -Path "HKLM:\Software\Microsoft\Windows NT\CurrentVersion\Fonts" -PropertyType String -Value $Font.Name -Force | Out-Null
}

Remove-Item -LiteralPath "$env:TEMP\$filename", $FontFolder -Recurse -Force -ErrorAction SilentlyContinue

################################################
##### Install LGPO
################################################

# Create LGPO folder
New-Item -Path $env:USERPROFILE\lgpo -ItemType Directory -Force | Out-Null

# Download LGPO
Invoke-WebRequest `
    -Uri "https://download.microsoft.com/download/8/5/C/85C25433-A1B0-4FFA-9429-7E023E7DA8D8/LGPO.zip" `
    -OutFile "$env:USERPROFILE\lgpo\LGPO.zip"

# Extract LGPO
Add-Type -Assembly System.IO.Compression.FileSystem
$zip = [IO.Compression.ZipFile]::OpenRead("$env:USERPROFILE\lgpo\LGPO.zip")
try {
    $zip.Entries | Where-Object { $_.Name -like 'LGPO.exe' } | ForEach-Object { [System.IO.Compression.ZipFileExtensions]::ExtractToFile($_, "$env:USERPROFILE\lgpo\LGPO.exe", $true) }
}
finally {
    $zip.Dispose()
}

# Remove LGPO zip
Remove-Item -LiteralPath "$env:USERPROFILE\lgpo\LGPO.zip" -Force -ErrorAction SilentlyContinue

# Verify Microsoft Authenticode signature before running LGPO.exe
$lgpoSig = Get-AuthenticodeSignature -LiteralPath "$env:USERPROFILE\lgpo\LGPO.exe"
if ($lgpoSig.Status -ne 'Valid' -or $lgpoSig.SignerCertificate.Subject -notlike '*CN=Microsoft Corporation*') {
    Remove-Item -LiteralPath "$env:USERPROFILE\lgpo\LGPO.exe" -Force -ErrorAction SilentlyContinue
    throw "LGPO.exe Authenticode signature check failed (Status=$($lgpoSig.Status), Signer=$($lgpoSig.SignerCertificate.Subject))"
}

################################################
##### Remove preinstalled apps
################################################

# Preinstalled Store apps (and widgets) are removed by scripts\enforce.ps1, which runs at the end
# of this script and again at every startup, so apps that updates bring back are removed again.
# Edit $RemoveApps in scripts\enforce.ps1 to change the list.

# Uninstall OneDrive if still present (autounattend.xml already removes OneDrive and Cortana)
# Non-zero exit code is allowed here when OneDrive is already absent
& winget uninstall -e --id Microsoft.OneDrive --silent

# Delete OneDrive folder if present
Remove-Item -LiteralPath "$env:USERPROFILE\OneDrive" -Recurse -Force -ErrorAction SilentlyContinue

# Uninstall Edge
# winget uninstall Microsoft.Edge

################################################
##### Install applications
################################################

# Applications with --force are only used in packages whose URL is not versioned
# and the hash may not match.
# User-scoped apps (Spotify, Discord, BSManager, Windows HDR Calibration) are installed by
# setup-user.ps1 in a standard (non-elevated) PowerShell window.
Invoke-WingetInstall -Id 'Microsoft.PowerShell'
Invoke-WingetInstall -Id 'Microsoft.VCRedist.2013.x64'
Invoke-WingetInstall -Id 'Microsoft.VCRedist.2015+.x64'
Invoke-WingetInstall -Id 'WireGuard.WireGuard'
Invoke-WingetInstall -Id '7zip.7zip'
Invoke-WingetInstall -Id 'Obsidian.Obsidian' -Scope 'machine'
Invoke-WingetInstall -Id 'Brave.Brave'
# winget install -e --source winget --id DominikReichl.KeePass --accept-source-agreements --accept-package-agreements
# winget install -e --source winget --id VideoLAN.VLC --accept-source-agreements --accept-package-agreements
# winget install -e --source winget --id TheDocumentFoundation.LibreOffice --accept-source-agreements --accept-package-agreements

# Git and Github Desktop
Invoke-WingetInstall -Id 'Git.Git' -Scope 'machine'
Invoke-WingetInstall -Id 'GitHub.GitHubDesktop' -Scope 'machine'
# Read and write the raw value, so %SystemRoot%-style entries and the REG_EXPAND_SZ type are kept
$environmentKey = "HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager\Environment"
$machinePath = (Get-Item -Path $environmentKey).GetValue("Path", "", "DoNotExpandEnvironmentNames")
if ($machinePath -notlike "*C:\Program Files\Git\bin*") {
    Set-ItemProperty -Path $environmentKey -Name "Path" -Type ExpandString -Value ($machinePath.TrimEnd(';') + ";C:\Program Files\Git\bin")
}

# Gaming
Invoke-WingetInstall -Id 'Valve.Steam'
Invoke-WingetInstall -Id 'EpicGames.EpicGamesLauncher'
Invoke-WingetInstall -Id 'GOG.Galaxy'
# winget install -e --source winget --id Playnite.Playnite --accept-source-agreements --accept-package-agreements

# Playstation
# winget install -e --source winget --id PlayStation.PSRemotePlay --accept-source-agreements --accept-package-agreements
# winget install -e --source winget --id PlayStation.PSPlus --accept-source-agreements --accept-package-agreements

# Emulators
# winget install -e --source winget --id Stenzek.DuckStation --accept-source-agreements --accept-package-agreements
# winget install -e --source winget --id PCSX2Team.PCSX2 --accept-source-agreements --accept-package-agreements

# VR
Invoke-WingetInstall -Id 'VirtualDesktop.Streamer'
Invoke-WingetInstall -Id 'Meta.Oculus'
# winget install 9PCNZPD0ZW44 --accept-source-agreements --accept-package-agreements # Mixed Reality Link
Invoke-WingetInstall -Id 'SideQuestVR.SideQuest' -Scope 'machine'
# Download ADB drivers: https://developer.oculus.com/downloads/package/oculus-adb-drivers/

# Hardware support
# winget install -e --source winget --id SteelSeries.GG --accept-source-agreements --accept-package-agreements

# Game Dev
# winget install -e --source winget --id Unity.UnityHub --accept-source-agreements --accept-package-agreements
# winget install -e --source winget --id Microsoft.VisualStudio.2022.Community --accept-source-agreements --accept-package-agreements

################################################
##### VSCode
################################################

# Install VSCode machine-wide (user settings and extensions are configured by setup-user.ps1)
Invoke-WingetInstall -Id 'Microsoft.VisualStudioCode' -Scope 'machine'

################################################
##### Development
################################################

# References:
# https://learn.microsoft.com/en-us/dotnet/core/tools/telemetry#how-to-opt-out
# https://learn.microsoft.com/en-us/aspnet/core/security/enforcing-ssl?view=aspnetcore-7.0&tabs=visual-studio#trust-the-aspnet-core-https-development-certificate-on-windows-and-macos

# Install .NET SDK/Runtimes (LTS)
Invoke-WingetInstall -Id 'Microsoft.DotNet.SDK.10'
Invoke-WingetInstall -Id 'Microsoft.DotNet.Runtime.10'
Invoke-WingetInstall -Id 'Microsoft.DotNet.DesktopRuntime.10'

# Install Ollama
# winget install -e --source winget --id Ollama.Ollama

# Install Beekeper Studio
# winget install -e --source winget --id beekeeper-studio.beekeeper-studio

# Install Python and uv
# Settings -> Apps -> Advanced app settings -> App Execution Aliases -> Disabled python/python3
# winget install -e --source winget --id Python.Python.3.13
# winget install -e --id astral-sh.uv
# & "$env:USERPROFILE\AppData\Local\Microsoft\WinGet\Packages\astral-sh.uv_Microsoft.Winget.Source_8wekyb3d8bbwe\uv.exe" python install 3.13

#
# Trust ASP.NET Core HTTPS certificate
# MUST BE DONE IN A NEW SHELL AFTER SDK IS INSTALLED
#
# dotnet --info
# dotnet dev-certs https --trust

# Install Go
# winget install -e --source winget --id GoLang.Go

# Install Docker
# winget install -e --source winget --id Docker.DockerDesktop
# winget install -e --source winget --id RedHat.Podman
# winget install -e --source winget --id RedHat.Podman-Desktop

# Install Kubernetes CLIs
# winget install -e --source winget --id Kubernetes.kubectl
# winget install -e --source winget --id ahmetb.kubectx
# winget install -e --source winget --id Derailed.k9s

# Install Kind
# winget install -e --source winget --id Kubernetes.kind

# Install JDK Temurin LTS
# winget install -e --id EclipseAdoptium.Temurin.25.JDK

# Install Android Studio
# winget install -e --id Google.AndroidStudio

# Add Android platform tools and emulator to User PATH (never Machine PATH for user-writable directories)
# [Environment]::SetEnvironmentVariable("Path", ([Environment]::GetEnvironmentVariable("Path", "User") + ";$env:USERPROFILE\AppData\Local\Android\Sdk\platform-tools"), "User")
# [Environment]::SetEnvironmentVariable("Path", ([Environment]::GetEnvironmentVariable("Path", "User") + ";$env:USERPROFILE\AppData\Local\Android\Sdk\emulator"), "User")

# Install miniconda
# winget install -e --id Anaconda.Miniconda3
# [Environment]::SetEnvironmentVariable("Path", $env:Path + ";$env:USERPROFILE\miniconda3", "User")
# [Environment]::SetEnvironmentVariable("Path", $env:Path + ";$env:USERPROFILE\miniconda3\Scripts", "User")
# [Environment]::SetEnvironmentVariable("Path", $env:Path + ";$env:USERPROFILE\miniconda3\Library\bin", "User")

# Install databases GUIs
# winget install -e --id beekeeper-studio.beekeeper-studio
# winget install -e --id DBBrowserForSQLite.DBBrowserForSQLite

################################################
##### Syncthing (installation + autostart + autoupdate)
################################################

# Install Syncthing
# winget install -e --id Syncthing.Syncthing

# Autostart syncthing
# $action = New-ScheduledTaskAction -Execute "$env:USERPROFILE\apps\syncthing\syncthing.exe" -Argument "--no-console --no-browser"
# $trigger = New-ScheduledTaskTrigger -AtLogon -User "$env:USERNAME"
# $settings = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -DontStopOnIdleEnd -ExecutionTimeLimit 0
# $principal = New-ScheduledTaskPrincipal -UserID "$env:USERNAME" -LogonType S4U
# $task = New-ScheduledTask -Action $action -Trigger $trigger -Settings $settings -Principal $principal
# Register-ScheduledTask -TaskName "Syncthing" -InputObject $task

################################################
##### Virtualization
################################################

# References:
# https://learn.microsoft.com/en-us/virtualization/hyper-v-on-windows/quick-start/enable-hyper-v
# https://learn.microsoft.com/en-us/powershell/module/dism/enable-windowsoptionalfeature?view=windowsserver2022-ps
# https://learn.microsoft.com/en-us/windows/security/application-security/application-isolation/windows-sandbox/windows-sandbox-overview

# Enable Hyper-V
Enable-WindowsOptionalFeature -Online -FeatureName Microsoft-Hyper-V -All -NoRestart

# Enable Windows Hypervisor Platform
Enable-WindowsOptionalFeature -Online -FeatureName HypervisorPlatform -NoRestart

# Enable Windows Sandbox 
# Enable-WindowsOptionalFeature -FeatureName "Containers-DisposableClientVM" -All -Online -NoRestart

################################################
##### Sunshine
################################################

# Helper to set resolution/frequency/HDR
# Install-Module -Name WindowsDisplayManager -RequiredVersion 1.1.1 -Scope AllUsers

# Download and install pinned WindowsDisplayManager powershell module (SHA-256 verified)
# GitHub archive wraps files in a top-level WindowsDisplayManager-<sha>\ folder, so flatten it
# into the module directory for PowerShell auto-discovery (Import-Module WindowsDisplayManager)
$wdmCommit = 'ca9ba7b85f80ab1175860c401729fd7767d9e1ae'
$wdmSha256 = 'b13ac75f461d9094d449015bd7c950b2b28df59c63545c97e1394cf3d852179c'
$wdmZip = "$env:TEMP\WindowsDisplayManager.zip"
$wdmExtract = "$env:TEMP\WindowsDisplayManager-extract"
$wdmModuleDir = "C:\Program Files\WindowsPowerShell\Modules\WindowsDisplayManager"
Invoke-WebRequest -Uri "https://github.com/gjpin/WindowsDisplayManager/archive/$wdmCommit.zip" -OutFile $wdmZip
Assert-FileSha256 -Path $wdmZip -ExpectedSha256 $wdmSha256
Remove-Item -LiteralPath $wdmExtract -Recurse -Force -ErrorAction SilentlyContinue
Expand-Archive -LiteralPath $wdmZip -DestinationPath $wdmExtract -Force
$wdmInner = Get-ChildItem -LiteralPath $wdmExtract -Directory | Select-Object -First 1
New-Item -Path $wdmModuleDir -ItemType Directory -Force | Out-Null
Copy-Item -Path "$($wdmInner.FullName)\*" -Destination $wdmModuleDir -Recurse -Force
Remove-Item -LiteralPath $wdmZip, $wdmExtract -Recurse -Force -ErrorAction SilentlyContinue

# Install Sunshine
Invoke-WingetInstall -Id 'LizardByte.Sunshine'

# Import Sunshine configurations (local checkout first, fallback to GitHub main)
New-Item -Path "C:\Program Files\Sunshine\config" -ItemType Directory -Force | Out-Null

foreach ($sunshineFile in 'apps.json', 'sunshine.conf') {
    $sunshineDest = "C:\Program Files\Sunshine\config\$sunshineFile"
    if ($PSScriptRoot -and (Test-Path -LiteralPath "$PSScriptRoot\configs\sunshine\$sunshineFile")) {
        Copy-Item -LiteralPath "$PSScriptRoot\configs\sunshine\$sunshineFile" -Destination $sunshineDest -Force
    }
    else {
        Invoke-WebRequest `
            -Uri "https://raw.githubusercontent.com/gjpin/windows-11/main/configs/sunshine/$sunshineFile" `
            -OutFile $sunshineDest
    }
}

################################################
##### Apply local group policies
################################################

# References:
# https://learn.microsoft.com/en-us/windows/privacy/manage-connections-from-windows-operating-system-components-to-microsoft-services
# https://learn.microsoft.com/en-us/deployedge/microsoft-edge-policies
# https://learn.microsoft.com/en-us/windows/security/threat-protection/windows-security-configuration-framework/windows-security-baselines
# https://learn.microsoft.com/en-us/windows/security/threat-protection/device-guard/enable-virtualization-based-protection-of-code-integrity

# Create a backup of the policies
New-Item -Path $env:USERPROFILE\lgpo\backup -ItemType Directory -Force | Out-Null
& "$env:USERPROFILE\lgpo\LGPO.exe" /b "$env:USERPROFILE\lgpo\backup"
if ($LASTEXITCODE -ne 0) {
    $msg = "LGPO.exe backup failed (exit code $LASTEXITCODE)"
    Write-Warning $msg
    $script:SetupFailures.Add($msg)
}

# Install the policies, the inbound firewall rules and the scheduled task \windows-11\Enforce
# to C:\ProgramData\windows-11, then apply everything once (LGPO import, firewall rules,
# scheduled tasks, app removal). The task re-applies it at every startup and daily.
# Uses the files of this checkout when setup.ps1 runs from one, otherwise downloads them.
$installEnforce = if ($PSScriptRoot -and (Test-Path "$PSScriptRoot\scripts\install-enforce.ps1")) {
    "$PSScriptRoot\scripts\install-enforce.ps1"
}
else {
    New-Item -Path "$env:USERPROFILE\scripts" -ItemType Directory -Force | Out-Null
    Invoke-WebRequest `
        -Uri "https://raw.githubusercontent.com/gjpin/windows-11/main/scripts/install-enforce.ps1" `
        -OutFile "$env:USERPROFILE\scripts\install-enforce.ps1"
    "$env:USERPROFILE\scripts\install-enforce.ps1"
}
& $installEnforce -LgpoPath "$env:USERPROFILE\lgpo\LGPO.exe"

# Update user policies (computer policies were refreshed by enforce.ps1)
gpupdate /target:user /force
if ($LASTEXITCODE -ne 0) {
    $msg = "gpupdate /target:user /force failed (exit code $LASTEXITCODE)"
    Write-Warning $msg
    $script:SetupFailures.Add($msg)
}

################################################
##### BitLocker (XTS-AES 256-bit, -BitLockerTpmPin or -BitLockerTpmOnly)
################################################

# The BitLocker policies above must be applied first.
# Run C:\ProgramData\windows-11\scripts\enable-bitlocker.ps1 (-TpmPin or -TpmOnly) a second time
# once C: has finished encrypting, so the data drives get encrypted with auto-unlock too.
$enableBitLocker = "C:\ProgramData\windows-11\scripts\enable-bitlocker.ps1"
if (-not (Test-Path -LiteralPath $enableBitLocker)) {
    $enableBitLocker = if ($PSScriptRoot -and (Test-Path -LiteralPath "$PSScriptRoot\scripts\enable-bitlocker.ps1")) {
        "$PSScriptRoot\scripts\enable-bitlocker.ps1"
    }
    else {
        New-Item -Path "$env:USERPROFILE\scripts" -ItemType Directory -Force | Out-Null
        Invoke-WebRequest `
            -Uri "https://raw.githubusercontent.com/gjpin/windows-11/main/scripts/enable-bitlocker.ps1" `
            -OutFile "$env:USERPROFILE\scripts\enable-bitlocker.ps1"
        "$env:USERPROFILE\scripts\enable-bitlocker.ps1"
    }
}
if ($BitLockerTpmOnly) {
    & $enableBitLocker -TpmOnly
}
else {
    & $enableBitLocker -TpmPin
}

if ($script:SetupFailures.Count -gt 0) {
    Write-Warning "setup.ps1 completed with $($script:SetupFailures.Count) failure(s):"
    foreach ($failure in $script:SetupFailures) {
        Write-Warning "  - $failure"
    }
    exit 1
}
