#Requires -RunAsAdministrator
[CmdletBinding()]
param(
    # Pass -BitLockerTpmOnly on a gaming HTPC (TPM without pre-boot PIN); normal PCs/laptops use TPM+PIN
    [switch]$BitLockerTpmOnly
)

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

# Create user directories
New-Item -Path $env:USERPROFILE\apps -ItemType Directory -Force | Out-Null
New-Item -Path $env:USERPROFILE\scripts -ItemType Directory -Force | Out-Null
New-Item -Path $env:USERPROFILE\src -ItemType Directory -Force | Out-Null
New-Item -Path $env:USERPROFILE\.ssh -ItemType Directory -Force | Out-Null

# Disallow wake timers
powercfg /setdcvalueindex scheme_current 238c9fa8-0aad-41ed-83f4-97be242c8f20 bd3b718a-0680-4d9d-8ab2-e1d2b4ac806d 0
powercfg /setacvalueindex scheme_current 238c9fa8-0aad-41ed-83f4-97be242c8f20 bd3b718a-0680-4d9d-8ab2-e1d2b4ac806d 0

# Audit blocked connections (event 5157), used to troubleshoot the firewall
# https://learn.microsoft.com/en-us/windows/win32/fwp/auditing-and-logging
# {0CCE9226-...} = "Filtering Platform Connection" (the GUID works in every display language)
auditpol /set /subcategory:"{0CCE9226-69AE-11D9-BED3-505054503030}" /success:disable /failure:enable

################################################
##### Tweaks
################################################

# References:
# https://github.com/ChrisTitusTech/winutil/blob/main/config/tweaks.json

# Gray out the memory integrity UI and display the message This setting is managed by your administrator
reg delete HKLM\SYSTEM\CurrentControlSet\Control\DeviceGuard\Scenarios\HypervisorEnforcedCodeIntegrity /v "WasEnabledBy" /f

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

# Install Oh My Posh (note: setup.ps1 runs elevated, so user-scoped installers target this account)
winget install -e --source winget --id JanDeDobbeleer.OhMyPosh --accept-source-agreements --accept-package-agreements

# Create PowerShell profiles (Windows PowerShell 5.1 and PowerShell 7) without clobbering existing content
$ohMyPoshInit = 'oh-my-posh init pwsh --config "$env:POSH_THEMES_PATH\powerlevel10k_lean.omp.json" | Invoke-Expression'
$profilePaths = @(
    "$env:USERPROFILE\Documents\WindowsPowerShell\Microsoft.PowerShell_profile.ps1",
    "$env:USERPROFILE\Documents\PowerShell\Profile.ps1"
)
foreach ($profilePath in $profilePaths) {
    New-Item -Path (Split-Path -Parent $profilePath) -ItemType Directory -Force | Out-Null
    if (-not (Test-Path -LiteralPath $profilePath)) {
        New-Item -Path $profilePath -ItemType File -Force | Out-Null
    }
    if ((Get-Content -LiteralPath $profilePath -Raw -ErrorAction SilentlyContinue) -notmatch [regex]::Escape($ohMyPoshInit)) {
        Add-Content -LiteralPath $profilePath -Value $ohMyPoshInit
    }
}

################################################
##### Nerd Fonts (CaskaydiaMono Nerd Font)
################################################

# Download latest Nerd Fonts version
$url = 'https://github.com/ryanoasis/nerd-fonts/releases/latest'
$request = [System.Net.WebRequest]::Create($url)
$response = $request.GetResponse()
$realTagUrl = $response.ResponseUri.OriginalString
$response.Dispose()
$filename = "CascadiaMono.zip"
$downloadUrl = $realTagUrl.Replace('tag', 'download') + '/' + $filename
Invoke-WebRequest `
    -Uri "$downloadUrl" `
    -OutFile "$env:TEMP\$filename"

# Extract zip into its own folder, so only these fonts get installed
$FontFolder = "$env:TEMP\CascadiaMonoNerdFont"
Expand-Archive `
    -LiteralPath "$env:TEMP\$filename" `
    -DestinationPath $FontFolder `
    -Force

# Install Nerd fonts
$FontList = Get-ChildItem -Path "$FontFolder\*" -Include ('*.fon', '*.otf', '*.ttc', '*.ttf')

foreach ($Font in $FontList) {
    Write-Host 'Installing font -' $Font.BaseName
    Copy-Item -LiteralPath $Font.FullName -Destination "C:\Windows\Fonts" -Force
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
winget uninstall -e --id Microsoft.OneDrive --silent

# Delete OneDrive folder if present
Remove-Item -LiteralPath "$env:USERPROFILE\OneDrive" -Recurse -Force -ErrorAction SilentlyContinue

# Uninstall Edge
# winget uninstall Microsoft.Edge

################################################
##### Install applications
################################################

# Applications with --force are only used in packages whose URL is not versioned
# and the hash may not match.
# Note: setup.ps1 runs elevated; user-scoped installers target this elevated user account.
winget install -e --source winget --id Microsoft.PowerShell --accept-source-agreements --accept-package-agreements
winget install -e --source winget --id Microsoft.VCRedist.2013.x64 --accept-source-agreements --accept-package-agreements
winget install -e --source winget --id Microsoft.VCRedist.2015+.x64 --accept-source-agreements --accept-package-agreements
winget install -e --source winget --id WireGuard.WireGuard --accept-source-agreements --accept-package-agreements
winget install -e --source winget --id Discord.Discord --accept-source-agreements --accept-package-agreements
winget install -e --source winget --id 7zip.7zip --accept-source-agreements --accept-package-agreements
winget install -e --source winget --id Obsidian.Obsidian --accept-source-agreements --accept-package-agreements
winget install -e --source winget --id Spotify.Spotify --accept-source-agreements --accept-package-agreements
winget install -e --source winget --id Brave.Brave --accept-source-agreements --accept-package-agreements
# winget install -e --source winget --id DominikReichl.KeePass --accept-source-agreements --accept-package-agreements
# winget install -e --source winget --id VideoLAN.VLC --accept-source-agreements --accept-package-agreements
# winget install -e --source winget --id TheDocumentFoundation.LibreOffice --accept-source-agreements --accept-package-agreements

# Git and Github Desktop
winget install -e --source winget --id Git.Git --accept-source-agreements --accept-package-agreements
winget install -e --source winget --id GitHub.GitHubDesktop --accept-source-agreements --accept-package-agreements
# Read and write the raw value, so %SystemRoot%-style entries and the REG_EXPAND_SZ type are kept
$environmentKey = "HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager\Environment"
$machinePath = (Get-Item -Path $environmentKey).GetValue("Path", "", "DoNotExpandEnvironmentNames")
if ($machinePath -notlike "*C:\Program Files\Git\bin*") {
    Set-ItemProperty -Path $environmentKey -Name "Path" -Type ExpandString -Value ($machinePath.TrimEnd(';') + ";C:\Program Files\Git\bin")
}

# Gaming
winget install -e --source winget --id Valve.Steam --accept-source-agreements --accept-package-agreements
winget install -e --source winget --id EpicGames.EpicGamesLauncher --accept-source-agreements --accept-package-agreements
winget install -e --source winget --id GOG.Galaxy --accept-source-agreements --accept-package-agreements
# winget install -e --source winget --id Playnite.Playnite --accept-source-agreements --accept-package-agreements

# Playstation
# winget install -e --source winget --id PlayStation.PSRemotePlay --accept-source-agreements --accept-package-agreements
# winget install -e --source winget --id PlayStation.PSPlus --accept-source-agreements --accept-package-agreements

# Emulators
# winget install -e --source winget --id Stenzek.DuckStation --accept-source-agreements --accept-package-agreements
# winget install -e --source winget --id PCSX2Team.PCSX2 --accept-source-agreements --accept-package-agreements

# VR
winget install -e --source winget --id VirtualDesktop.Streamer --accept-source-agreements --accept-package-agreements
winget install -e --source winget --id Zagrios.BSManager --accept-source-agreements --accept-package-agreements
winget install -e --source winget --id Meta.Oculus --accept-source-agreements --accept-package-agreements
# winget install 9PCNZPD0ZW44 --accept-source-agreements --accept-package-agreements # Mixed Reality Link
winget install -e --source winget --id SideQuestVR.SideQuest --accept-source-agreements --accept-package-agreements
# Download ADB drivers: https://developer.oculus.com/downloads/package/oculus-adb-drivers/

# Hardware support
# winget install -e --source winget --id SteelSeries.GG --accept-source-agreements --accept-package-agreements

# Install Windows HDR Calibration
winget install 9N7F2SM5D1LR --accept-source-agreements --accept-package-agreements

# Game Dev
# winget install -e --source winget --id Unity.UnityHub --accept-source-agreements --accept-package-agreements
# winget install -e --source winget --id Microsoft.VisualStudio.2022.Community --accept-source-agreements --accept-package-agreements

################################################
##### VSCode
################################################

# Install VSCode
winget install -e --source winget --id Microsoft.VisualStudioCode --accept-source-agreements --accept-package-agreements

# Create VSCode settings directory
New-Item -Path $env:USERPROFILE\AppData\Roaming\Code\User -ItemType Directory -Force | Out-Null

# Import VSCode settings (local checkout first, fallback to GitHub main)
$vscodeSettingsDest = "$env:USERPROFILE\AppData\Roaming\Code\User\settings.json"
if ($PSScriptRoot -and (Test-Path -LiteralPath "$PSScriptRoot\configs\vscode\settings.json")) {
    Copy-Item -LiteralPath "$PSScriptRoot\configs\vscode\settings.json" -Destination $vscodeSettingsDest -Force
}
else {
    Invoke-WebRequest `
        -Uri "https://raw.githubusercontent.com/gjpin/windows-11/main/configs/vscode/settings.json" `
        -OutFile $vscodeSettingsDest
}

# Install VSCode extensions
$credential = Get-Credential -credential "$env:USERNAME"
$commands = @'
& code --install-extension ms-vscode-remote.remote-wsl
& code --install-extension ms-vscode.powershell
'@
Start-Process -FilePath Powershell -LoadUserProfile -Credential $credential -ArgumentList '-Command', $commands

################################################
##### Development
################################################

# References:
# https://learn.microsoft.com/en-us/dotnet/core/tools/telemetry#how-to-opt-out
# https://learn.microsoft.com/en-us/aspnet/core/security/enforcing-ssl?view=aspnetcore-7.0&tabs=visual-studio#trust-the-aspnet-core-https-development-certificate-on-windows-and-macos

# Install .NET SDK/Runtimes (LTS)
winget install -e --source winget --id Microsoft.DotNet.SDK.10 --accept-source-agreements --accept-package-agreements
winget install -e --source winget --id Microsoft.DotNet.Runtime.10 --accept-source-agreements --accept-package-agreements
winget install -e --source winget --id Microsoft.DotNet.DesktopRuntime.10 --accept-source-agreements --accept-package-agreements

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

# Download and install WindowsDisplayManager powershell module
# GitHub archive wraps files in a top-level WindowsDisplayManager-main\ folder, so flatten it
# into the module directory for PowerShell auto-discovery (Import-Module WindowsDisplayManager)
$wdmZip = "$env:TEMP\WindowsDisplayManager.zip"
$wdmExtract = "$env:TEMP\WindowsDisplayManager-extract"
$wdmModuleDir = "C:\Program Files\WindowsPowerShell\Modules\WindowsDisplayManager"
Invoke-WebRequest -Uri "https://github.com/gjpin/WindowsDisplayManager/archive/refs/heads/main.zip" -OutFile $wdmZip
Remove-Item -LiteralPath $wdmExtract -Recurse -Force -ErrorAction SilentlyContinue
Expand-Archive -LiteralPath $wdmZip -DestinationPath $wdmExtract -Force
$wdmInner = Get-ChildItem -LiteralPath $wdmExtract -Directory | Select-Object -First 1
New-Item -Path $wdmModuleDir -ItemType Directory -Force | Out-Null
Copy-Item -Path "$($wdmInner.FullName)\*" -Destination $wdmModuleDir -Recurse -Force
Remove-Item -LiteralPath $wdmZip, $wdmExtract -Recurse -Force -ErrorAction SilentlyContinue

# Install Sunshine
winget install -e --source winget --id LizardByte.Sunshine --accept-source-agreements --accept-package-agreements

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
##### Disable grouping by date in Downloads directory
################################################

# References:
# https://answers.microsoft.com/en-us/windows/forum/all/completely-disable-file-grouping-always-everywhere/ac31a227-f585-4b0a-ab2e-a557828eaec5

$RegExe = "$env:SystemRoot\System32\Reg.exe" 
$File = "$env:Temp\Temp.reg" 
$Key = 'HKLM\Software\Microsoft\Windows\CurrentVersion\Explorer\FolderTypes\{885a186e-a440-4ada-812b-db871b942259}' 
& $RegExe Export $Key $File /y 
$Data = Get-Content $File 
$Data = $Data -Replace 'HKEY_LOCAL_MACHINE', 'HKEY_CURRENT_USER' 
$Data = $Data -Replace '"GroupBy"="System.DateModified"', '"GroupBy"=""' 
$Data | Out-File $File 
& $RegExe Import $File 
Remove-Item -LiteralPath $File -Force -ErrorAction SilentlyContinue
$Key = 'HKCU\SOFTWARE\Classes\Local Settings\Software\Microsoft\Windows\Shell' 
& $RegExe Delete "$Key\BagMRU" /f 
& $RegExe Delete "$Key\Bags" /f

################################################
##### Disable Explorer Automatic Folder Discovery
################################################

# Runs after the Downloads block above, which deletes the same Bags key

# Previously detected folders
$bags = "HKCU:\Software\Classes\Local Settings\Software\Microsoft\Windows\Shell\Bags"

# Folder types lookup table
$bagMRU = "HKCU:\Software\Classes\Local Settings\Software\Microsoft\Windows\Shell\BagMRU"

# Flush Explorer view database
Remove-Item -Path $bags -Recurse -Force -ErrorAction SilentlyContinue
Write-Host "Removed $bags"

Remove-Item -Path $bagMRU -Recurse -Force -ErrorAction SilentlyContinue
Write-Host "Removed $bagMRU"

# Every folder
$allFolders = "HKCU:\Software\Classes\Local Settings\Software\Microsoft\Windows\Shell\Bags\AllFolders\Shell"

if (!(Test-Path $allFolders)) {
    New-Item -Path $allFolders -Force
    Write-Host "Created $allFolders"
}

# Generic view
New-ItemProperty -Path $allFolders -Name "FolderType" -Value "NotSpecified" -PropertyType String -Force
Write-Host "Set FolderType to NotSpecified"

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

# Install the policies, the inbound firewall rules and the scheduled task \windows-11\Enforce
# to C:\ProgramData\windows-11, then apply everything once (LGPO import, firewall rules,
# scheduled tasks, app removal). The task re-applies it at every startup and daily.
# Uses the files of this checkout when setup.ps1 runs from one, otherwise downloads them.
$installEnforce = if ($PSScriptRoot -and (Test-Path "$PSScriptRoot\scripts\install-enforce.ps1")) {
    "$PSScriptRoot\scripts\install-enforce.ps1"
}
else {
    Invoke-WebRequest `
        -Uri "https://raw.githubusercontent.com/gjpin/windows-11/main/scripts/install-enforce.ps1" `
        -OutFile "$env:USERPROFILE\scripts\install-enforce.ps1"
    "$env:USERPROFILE\scripts\install-enforce.ps1"
}
& $installEnforce -LgpoPath "$env:USERPROFILE\lgpo\LGPO.exe"

# Update user policies (computer policies were refreshed by enforce.ps1)
gpupdate /target:user /force

################################################
##### BitLocker (XTS-AES 256-bit, TPM+PIN by default or -BitLockerTpmOnly for HTPC)
################################################

# The BitLocker policies above must be applied first.
# Run C:\ProgramData\windows-11\scripts\enable-bitlocker.ps1 a second time once C: has finished
# encrypting, so the data drives get encrypted with auto-unlock too.
$enableBitLocker = "C:\ProgramData\windows-11\scripts\enable-bitlocker.ps1"
if (-not (Test-Path -LiteralPath $enableBitLocker)) {
    $enableBitLocker = if ($PSScriptRoot -and (Test-Path -LiteralPath "$PSScriptRoot\scripts\enable-bitlocker.ps1")) {
        "$PSScriptRoot\scripts\enable-bitlocker.ps1"
    }
    else {
        Invoke-WebRequest `
            -Uri "https://raw.githubusercontent.com/gjpin/windows-11/main/scripts/enable-bitlocker.ps1" `
            -OutFile "$env:USERPROFILE\scripts\enable-bitlocker.ps1"
        "$env:USERPROFILE\scripts\enable-bitlocker.ps1"
    }
}
& $enableBitLocker -TpmOnly:$BitLockerTpmOnly
