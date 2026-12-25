<#
.SYNOPSIS
Re-applies the parts of this configuration that Windows updates can undo.

.DESCRIPTION
Installed to C:\ProgramData\windows-11\scripts by scripts\install-enforce.ps1 and run by the
scheduled task \windows-11\Enforce as SYSTEM, at startup and once a day. Every step is safe
to repeat; one failing step does not stop the others.

  1. Policies: when policies\machine.txt, policies\user.txt, firewall-rules-inbound.ps1 or
     config.json changed since the last run (or with -Force, or if the local Machine
     registry.pol is missing): lint, build both files with LGPO.exe, import them, re-create
     the inbound firewall rules, refresh computer policy. Group Policy itself re-applies the
     imported values at every refresh (NoGPOListChanges=0 in machine.txt), so this is not
     needed on every run.
  2. Scheduled tasks: disables telemetry tasks that servicing re-enables.
  3. Apps: removes the listed Appx packages for all users and from the image, so feature
     updates and the Store do not bring them back.
  4. Reports the Copilot desktop app if Edge Update installed it.

Changes are logged to C:\ProgramData\windows-11\enforce.log.
To keep an app, delete it from $RemoveApps below and run install-enforce.ps1 again.

.EXAMPLE
& "C:\ProgramData\windows-11\scripts\enforce.ps1" -Force
#>
[CmdletBinding()]
param(
    [switch]$Force
)

$ErrorActionPreference = 'Stop'
$Root = Split-Path -Parent $PSScriptRoot
$LogPath = Join-Path $Root 'enforce.log'
$StatePath = Join-Path $Root 'state\applied.sha256'
$script:failed = $false

# ------------------------------------------------------------------ Lists

$DisableTasks = @(
    @('\Microsoft\Windows\Application Experience\', 'ProgramDataUpdater'),
    @('\Microsoft\Windows\Application Experience\', 'MareBackup'),
    @('\Microsoft\Windows\Application Experience\', 'StartupAppTask'),
    @('\Microsoft\Windows\Application Experience\', 'PcaPatchDbTask'),
    @('\Microsoft\Windows\Autochk\', 'Proxy'),
    @('\Microsoft\Windows\Customer Experience Improvement Program\', 'Consolidator'),
    @('\Microsoft\Windows\Customer Experience Improvement Program\', 'UsbCeip'),
    @('\Microsoft\Windows\Device Information\', 'Device'),
    @('\Microsoft\Windows\Device Information\', 'Device User'),
    @('\Microsoft\Windows\DiskDiagnostic\', 'Microsoft-Windows-DiskDiagnosticDataCollector'),
    @('\Microsoft\Windows\DiskFootprint\', 'Diagnostics'),
    @('\Microsoft\Windows\Feedback\Siuf\', 'DmClient'),
    @('\Microsoft\Windows\Feedback\Siuf\', 'DmClientOnScenarioDownload'),
    @('\Microsoft\Windows\Flighting\FeatureConfig\', 'UsageDataFlushing'),
    @('\Microsoft\Windows\Flighting\FeatureConfig\', 'UsageDataReporting'),
    @('\Microsoft\Windows\Flighting\OneSettings\', 'RefreshCache'),
    @('\Microsoft\Windows\Maps\', 'MapsUpdateTask'),
    @('\Microsoft\Windows\Maps\', 'MapsToastTask'),
    @('\Microsoft\Windows\PI\', 'Sqm-Tasks'),
    @('\Microsoft\Windows\Shell\', 'FamilySafetyMonitor'),
    @('\Microsoft\Windows\Shell\', 'FamilySafetyRefreshTask'),
    @('\Microsoft\Windows\Windows Error Reporting\', 'QueueReporting'),
    @('\Microsoft\Windows\WindowsAI\Recall\', 'InitialConfiguration'),
    @('\Microsoft\Windows\WindowsAI\Recall\', 'PolicyConfiguration'),
    # Cloud sync and account features this PC does not use
    @('\Microsoft\Windows\SettingSync\', 'BackgroundUploadTask'),
    @('\Microsoft\Windows\SettingSync\', 'NetworkStateChangeTask'),
    @('\Microsoft\Windows\International\', 'Synchronize Language Settings'),
    @('\Microsoft\Windows\Work Folders\', 'Work Folders Logon Synchronization'),
    @('\Microsoft\Windows\Work Folders\', 'Work Folders Maintenance Work'),
    @('\Microsoft\Windows\Workplace Join\', 'Automatic-Device-Join'),
    @('\Microsoft\Windows\Location\', 'Notifications'),
    @('\Microsoft\Windows\Location\', 'WindowsActionDialog'),
    @('\Microsoft\Windows\PushToInstall\', 'LoginCheck'),
    @('\Microsoft\Windows\PushToInstall\', 'Registration'),
    @('\Microsoft\Windows\Diagnosis\', 'RecommendedTroubleshootingScanner'),
    @('\Microsoft\Windows\NetTrace\', 'GatherNetworkInfo'),
    @('\Microsoft\Windows\CloudExperienceHost\', 'CreateObjectTask')
)

# Package names (Appx Name / provisioned DisplayName). Names that are not installed are skipped.
$RemoveApps = @(
    'Microsoft.BingNews',
    'Microsoft.BingWeather',
    'Microsoft.BingFinance',
    'Microsoft.BingSports',
    'Microsoft.BingSearch',
    '9E2F88E3.Twitter',
    'Microsoft.Office.Sway',
    'Microsoft.Office.OneNote',
    'Microsoft.MicrosoftOfficeHub',
    'Microsoft.Copilot',
    'Microsoft.Windows.Ai.Copilot.Provider',
    'Microsoft.SkypeApp',
    'Microsoft.MicrosoftStickyNotes',
    'SpotifyAB.SpotifyMusic',
    'Microsoft.MicrosoftSolitaireCollection',
    'Disney.37853FC22B2CE',
    'Clipchamp.Clipchamp',
    'Microsoft.Getstarted',
    'Microsoft.GetHelp',
    'Microsoft.WindowsMaps',
    'Microsoft.YourPhone',
    'MicrosoftTeams',
    'Microsoft.Teams',
    'MSTeams',
    'Microsoft.WindowsFeedbackHub',
    'MicrosoftCorporationII.QuickAssist',
    'Microsoft.WindowsCamera',
    'Microsoft.Todos',
    'Microsoft.ZuneMusic',
    'Microsoft.ZuneVideo',
    'Microsoft.PowerAutomateDesktop',
    'Microsoft.People',
    'Microsoft.WindowsAlarms',
    'Microsoft.windowscommunicationsapps',
    'Microsoft.WindowsSoundRecorder',
    'Microsoft.OutlookForWindows',
    'Microsoft.Edge.GameAssist',
    'Microsoft.549981C3F5F10',
    'MicrosoftCorporationII.MicrosoftFamily',
    'Microsoft.Windows.DevHome',
    'Microsoft.MSPaint',
    'Microsoft.Microsoft3DViewer',
    'Microsoft.MixedReality.Portal',
    'Microsoft.Wallet',
    'MicrosoftWindows.Client.WebExperience',
    'Microsoft.WidgetsPlatformRuntime'   # after WebExperience, which depends on it
)

# ------------------------------------------------------------------ Helpers

function Write-Log {
    param([string]$Message, [string]$Level = 'INFO')
    $line = '{0} {1,-5} {2}' -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'), $Level, $Message
    Write-Host $line
    if ((Test-Path -LiteralPath $LogPath) -and (Get-Item -LiteralPath $LogPath).Length -gt 1MB) {
        Move-Item -LiteralPath $LogPath -Destination "$LogPath.old" -Force
    }
    Add-Content -LiteralPath $LogPath -Value $line -Encoding UTF8
}

function Invoke-Step {
    param([string]$Name, [scriptblock]$Action)
    try {
        & $Action
    }
    catch {
        $script:failed = $true
        Write-Log "$Name failed: $($_.Exception.Message)" 'ERROR'
    }
}

function Get-InputHash {
    $files = @(
        (Join-Path $Root 'policies\machine.txt'),
        (Join-Path $Root 'policies\user.txt'),
        (Join-Path $Root 'firewall-rules-inbound.ps1')
    )
    $configPath = Join-Path $Root 'config.json'
    if (Test-Path -LiteralPath $configPath) {
        $files += $configPath
    }
    ($files | ForEach-Object { (Get-FileHash -LiteralPath $_ -Algorithm SHA256).Hash }) -join ','
}

# ------------------------------------------------------------------ 1. Policies

Invoke-Step 'Policies' {
    $lgpo = Join-Path $Root 'LGPO.exe'
    $machineTxt = Join-Path $Root 'policies\machine.txt'
    $userTxt = Join-Path $Root 'policies\user.txt'
    $machinePol = Join-Path $env:SystemRoot 'System32\GroupPolicy\Machine\Registry.pol'
    $userPol = Join-Path $env:SystemRoot 'System32\GroupPolicy\User\Registry.pol'

    $hash = Get-InputHash
    $lastHash = if (Test-Path -LiteralPath $StatePath) { (Get-Content -LiteralPath $StatePath -Raw).Trim() } else { '' }
    if (-not $Force -and $hash -eq $lastHash -and (Test-Path -LiteralPath $machinePol) -and (Test-Path -LiteralPath $userPol)) {
        Write-Log 'Policies: unchanged since the last import; Group Policy keeps re-applying them'
        return
    }

    . (Join-Path $PSScriptRoot 'policy-file.ps1')
    $problems = @()
    $problems += (Test-PolicyFile -Path $machineTxt -ExpectedScope Computer).Problems
    $problems += (Test-PolicyFile -Path $userTxt -ExpectedScope User).Problems
    if ($problems.Count -gt 0) {
        $problems | ForEach-Object { Write-Log $_ 'ERROR' }
        throw 'policy files have errors; nothing imported'
    }

    $gpoDir = Join-Path $Root 'gpo'
    New-Item -ItemType Directory -Force -Path (Join-Path $gpoDir 'Machine'), (Join-Path $gpoDir 'User') | Out-Null

    & $lgpo /r $machineTxt /w (Join-Path $gpoDir 'Machine\registry.pol') | Out-Null
    if ($LASTEXITCODE -ne 0) { throw "LGPO.exe could not build machine.txt (exit code $LASTEXITCODE)" }
    & $lgpo /r $userTxt /w (Join-Path $gpoDir 'User\registry.pol') | Out-Null
    if ($LASTEXITCODE -ne 0) { throw "LGPO.exe could not build user.txt (exit code $LASTEXITCODE)" }
    & $lgpo /g $gpoDir | Out-Null
    if ($LASTEXITCODE -ne 0) { throw "LGPO.exe could not import the policies (exit code $LASTEXITCODE)" }
    Write-Log 'Policies: imported machine.txt and user.txt'

    # The inbound allow rules live in the same local GPO; write them again after the import
    $config = Get-Content -LiteralPath (Join-Path $Root 'config.json') -Raw | ConvertFrom-Json
    & (Join-Path $Root 'firewall-rules-inbound.ps1') -UserProfile $config.UserProfile -NoRefresh
    Write-Log 'Firewall: inbound rules re-created in the local GPO'

    gpupdate /target:computer /force | Out-Null
    if ($LASTEXITCODE -ne 0) { throw "gpupdate /target:computer /force failed (exit code $LASTEXITCODE)" }
    New-Item -ItemType Directory -Force -Path (Split-Path -Parent $StatePath) | Out-Null
    Set-Content -LiteralPath $StatePath -Value $hash -Encoding ASCII
}

# ------------------------------------------------------------------ 2. Scheduled tasks

Invoke-Step 'Scheduled tasks' {
    foreach ($task in $DisableTasks) {
        $found = Get-ScheduledTask -TaskPath $task[0] -TaskName $task[1] -ErrorAction SilentlyContinue
        if ($found -and $found.State -ne 'Disabled') {
            try {
                $found | Disable-ScheduledTask | Out-Null
                Write-Log "Task disabled: $($task[0])$($task[1])" 'FIX'
            }
            catch {
                Write-Log "Could not disable task $($task[0])$($task[1]): $($_.Exception.Message)" 'WARN'
            }
        }
    }
}

# ------------------------------------------------------------------ 3. Apps

Invoke-Step 'Apps' {
    # Widgets keeps running while its package is removed
    Get-Process -Name 'Widgets', 'WidgetService' -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
    $provisioned = Get-AppxProvisionedPackage -Online
    $installed = Get-AppxPackage -AllUsers
    foreach ($app in $RemoveApps) {
        foreach ($package in $provisioned | Where-Object { $_.DisplayName -eq $app }) {
            try {
                Remove-AppxProvisionedPackage -Online -PackageName $package.PackageName -AllUsers | Out-Null
                Write-Log "Provisioned package removed: $($package.PackageName)" 'FIX'
            }
            catch {
                Write-Log "Could not remove provisioned package $($package.PackageName): $($_.Exception.Message)" 'WARN'
            }
        }
        foreach ($package in $installed | Where-Object { $_.Name -eq $app }) {
            try {
                Remove-AppxPackage -Package $package.PackageFullName -AllUsers
                Write-Log "Package removed: $($package.PackageFullName)" 'FIX'
            }
            catch {
                Write-Log "Could not remove package $($package.PackageFullName): $($_.Exception.Message)" 'WARN'
            }
        }
    }
}

# ------------------------------------------------------------------ 4. Copilot desktop app

Invoke-Step 'Copilot app' {
    $copilotDir = Join-Path ${env:ProgramFiles(x86)} 'Microsoft\Copilot'
    if (Test-Path -LiteralPath $copilotDir) {
        Write-Log "The Copilot desktop app is installed ($copilotDir). Uninstall it in Settings > Apps > Installed apps." 'WARN'
    }
}

if ($script:failed) {
    Write-Log 'Finished with errors' 'ERROR'
    exit 1
}
Write-Log 'Finished'
exit 0
