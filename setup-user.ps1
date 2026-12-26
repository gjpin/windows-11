[CmdletBinding()]
param(
    # Optional software groups to install (omitted groups are skipped; already-installed apps are not removed)
    [ValidateSet('gaming', 'streaming', 'vr', 'all')]
    [string[]]$Groups = @()
)

$ErrorActionPreference = 'Stop'

$principal = New-Object Security.Principal.WindowsPrincipal([Security.Principal.WindowsIdentity]::GetCurrent())
if ($principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
    throw 'Run setup-user.ps1 in a standard (non-elevated) PowerShell window, not as Administrator.'
}

$selectedGroups = if ($Groups -contains 'all') {
    @('gaming', 'streaming', 'vr')
}
else {
    @($Groups | Select-Object -Unique)
}
$script:SetupFailures = New-Object System.Collections.Generic.List[string]

function Invoke-WingetInstall {
    param(
        [Parameter(Mandatory = $true)][string]$Id,
        [string]$Source = 'winget'
    )
    $wingetArgs = @('install', '-e')
    if ($Source) { $wingetArgs += @('--source', $Source) }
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

################################################
##### PowerShell
################################################

# References:
# https://learn.microsoft.com/en-us/windows/terminal/tutorials/custom-prompt-setup

# Install Oh My Posh (latest manifest is AppX/MSIX with no machine scope)
Invoke-WingetInstall -Id 'JanDeDobbeleer.OhMyPosh'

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
##### User-scoped applications
################################################

# These packages install per-user (Spotify.Spotify explicitly sets ElevationRequirement: elevationProhibited)
Invoke-WingetInstall -Id 'Spotify.Spotify'

# Install Windows HDR Calibration (Microsoft Store)
Invoke-WingetInstall -Id '9N7F2SM5D1LR' -Source 'msstore'

# Gaming (optional: -Groups gaming)
if ($selectedGroups -contains 'gaming') {
    Invoke-WingetInstall -Id 'Discord.Discord'
}

# VR (optional: -Groups vr)
if ($selectedGroups -contains 'vr') {
    Invoke-WingetInstall -Id 'Zagrios.BSManager'
}

################################################
##### VS Code
################################################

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

# Install VSCode extensions directly via code.cmd (works even before PATH refreshes)
$codeCmd = @(
    "$env:ProgramFiles\Microsoft VS Code\bin\code.cmd",
    "$env:LOCALAPPDATA\Programs\Microsoft VS Code\bin\code.cmd",
    (Get-Command code -ErrorAction SilentlyContinue).Source
) | Where-Object { $_ -and (Test-Path -LiteralPath $_) } | Select-Object -First 1

if ($codeCmd) {
    foreach ($ext in 'ms-vscode-remote.remote-wsl', 'ms-vscode.powershell') {
        & $codeCmd --install-extension $ext
        if ($LASTEXITCODE -ne 0) {
            $msg = "VS Code extension install failed: $ext (exit code $LASTEXITCODE)"
            Write-Warning $msg
            $script:SetupFailures.Add($msg)
        }
    }
}
else {
    $msg = 'Could not locate code.cmd; skipped VS Code extension installation'
    Write-Warning $msg
    $script:SetupFailures.Add($msg)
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

################################################
##### Disable Explorer Automatic Folder Discovery
################################################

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
##### Refresh user group policy
################################################

gpupdate /target:user /force
if ($LASTEXITCODE -ne 0) {
    $msg = "gpupdate /target:user /force failed (exit code $LASTEXITCODE)"
    Write-Warning $msg
    $script:SetupFailures.Add($msg)
}

if ($script:SetupFailures.Count -gt 0) {
    Write-Warning "setup-user.ps1 completed with $($script:SetupFailures.Count) failure(s):"
    foreach ($failure in $script:SetupFailures) {
        Write-Warning "  - $failure"
    }
    exit 1
}
