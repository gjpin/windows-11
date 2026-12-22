################################################
##### Optional, manual steps
################################################

# Snippets to run by hand when needed (select the lines and run them, e.g. F8 in VS Code).
# Do not run the whole file: each section is independent. Notes that are not PowerShell
# (bash commands, manual steps) are kept as comments.

################################################
##### Firefox
################################################

# Install Firefox
winget install -e --source winget --id Mozilla.Firefox

# Open Firefox once so it creates its profile, then close it

# Get profile path (first *.default-release profile)
$FirefoxProfilePath = Get-ChildItem -Directory -Path "$env:USERPROFILE\AppData\Roaming\Mozilla\Firefox\Profiles" -Filter "*.default-release" -Name -ErrorAction SilentlyContinue |
    Select-Object -First 1
if (-not $FirefoxProfilePath) {
    throw "No *.default-release Firefox profile found. Launch Firefox once, close it, then re-run."
}

# Import Firefox configs to profile path (local checkout first, fallback to GitHub main)
$firefoxUserJsDest = "$env:USERPROFILE\AppData\Roaming\Mozilla\Firefox\Profiles\$FirefoxProfilePath\user.js"
if ($PSScriptRoot -and (Test-Path -LiteralPath "$PSScriptRoot\configs\firefox\user.js")) {
    Copy-Item -LiteralPath "$PSScriptRoot\configs\firefox\user.js" -Destination $firefoxUserJsDest -Force
}
else {
    Invoke-WebRequest `
        -Uri "https://raw.githubusercontent.com/gjpin/windows-11/main/configs/firefox/user.js" `
        -OutFile $firefoxUserJsDest
}

################################################
##### Firewall
################################################

# List inbound connections blocked by the firewall (outbound traffic is allowed by default).
# Requires an elevated PowerShell (Security log) and the "Filtering Platform Connection" failure
# auditing that setup.ps1 turns on (event 5157).
Get-WinEvent -FilterHashtable @{ LogName = 'Security'; Id = 5157 } -MaxEvents 50 |
    Where-Object -Property Message -Match "Inbound" |
    Select-Object -Unique -ExpandProperty Message

# Add Get-FwEvents to the PowerShell profiles (Windows PowerShell 5.1 and PowerShell 7)
$fwEventsFn = "function Get-FwEvents { Get-WinEvent -FilterHashtable @{LogName = 'Security'; Id = 5157 } -MaxEvents 50 | Where-Object -Property Message -Match `"Inbound`" | Select-Object -Unique -ExpandProperty Message }"
foreach ($profilePath in "$env:USERPROFILE\Documents\WindowsPowerShell\Microsoft.PowerShell_profile.ps1", "$env:USERPROFILE\Documents\PowerShell\Profile.ps1") {
    New-Item -Path (Split-Path -Parent $profilePath) -ItemType Directory -Force | Out-Null
    if (-not (Test-Path -LiteralPath $profilePath)) { New-Item -Path $profilePath -ItemType File -Force | Out-Null }
    if ((Get-Content -LiteralPath $profilePath -Raw -ErrorAction SilentlyContinue) -notmatch 'function Get-FwEvents') {
        Add-Content -LiteralPath $profilePath -Value $fwEventsFn
    }
}

################################################
##### Arch Linux WSL (manual)
################################################

# Generate newer Arch Linux images (run in a Linux shell, e.g. an existing WSL distro):
#   curl -LO https://archive.archlinux.org/iso/2025.06.01/archlinux-bootstrap-x86_64.tar.zst
#   sudo apt install -y zstd
#   sudo su
#   zstd -d archlinux-bootstrap-x86_64.tar.zst
#   tar -xvf archlinux-bootstrap-x86_64.tar
#   tar -zcvf arch_bootstrap.tar.gz -C root.x86_64 .
#   Move arch_bootstrap.tar.gz to $env:USERPROFILE\Downloads

# 1. Download Arch Linux: https://github.com/gjpin/windows-11/releases/download/archlinux-2025.02.01/arch_bootstrap.tar.gz
# 2. Install Arch Linux in WSL:
New-Item -Path $env:USERPROFILE\WSL\ArchLinux -ItemType directory
wsl --import ArchLinux $env:USERPROFILE\WSL\ArchLinux $env:USERPROFILE\Downloads\arch_bootstrap.tar.gz

# 3. Make sure WSL runs ArchLinux with the new user:
#    Windows Terminal -> Settings -> ArchLinux -> Command line: C:\Windows\system32\wsl.exe -d ArchLinux -u wsl
# 4. Run in PowerShell: wsl -d ArchLinux
# 5. Configure Arch Linux (see wsl\wsl-arch-linux.sh)
# 6. Copy the SSH key to /home/wsl/.ssh and set its permissions (in Arch Linux):
#      chmod 600 /home/wsl/.ssh/id_ecdsa
#      chmod 644 /home/wsl/.ssh/id_ecdsa.pub
# 7. Add the SSH private key to ssh-agent (in Arch Linux): ssh-add ~/.ssh/id_ecdsa

################################################
##### Development
################################################

# Install Python 3.12
winget install -e --id Python.Python.3.12

# VS Code: C# Dev Kit (installed as the normal user, not the elevated one)
$credential = Get-Credential -credential "$env:USERNAME"
$commands = @'
& code --install-extension ms-dotnettools.csdevkit
'@
Start-Process -FilePath Powershell -LoadUserProfile -Credential $credential -ArgumentList '-Command', $commands

# Install Ollama (local models only)
winget install -e --source winget --id Ollama.Ollama

################################################
##### Update winget-cli
################################################

# Download latest stable winget-cli version
$url = 'https://github.com/microsoft/winget-cli/releases/latest'
$request = [System.Net.WebRequest]::Create($url)
$response = $request.GetResponse()
$realTagUrl = $response.ResponseUri.OriginalString
$response.Dispose()
$filename = "Microsoft.DesktopAppInstaller_8wekyb3d8bbwe.msixbundle"
$downloadUrl = $realTagUrl.Replace('tag', 'download') + '/' + $filename
Invoke-WebRequest `
    -Uri "$downloadUrl" `
    -OutFile "$env:USERPROFILE\Downloads\$filename"

# Install winget-cli
Add-AppxPackage -Path "$env:USERPROFILE\Downloads\$filename"

# Remove bundle file
Remove-Item "$env:USERPROFILE\Downloads\$filename"

################################################
##### steamcmd
################################################

# References:
# https://developer.valvesoftware.com/wiki/SteamCMD#Windows

# Create steamcmd directory
New-Item -Path $env:USERPROFILE\apps\steamcmd -ItemType directory

# Download steamcmd
Invoke-WebRequest `
    -Uri "https://steamcdn-a.akamaihd.net/client/installer/steamcmd.zip" `
    -OutFile "$env:USERPROFILE\apps\steamcmd\steamcmd.zip"

# Extract zip
Expand-Archive `
    -LiteralPath "$env:USERPROFILE\apps\steamcmd\steamcmd.zip" `
    -DestinationPath "$env:USERPROFILE\apps\steamcmd"

# Remove steamcmd zip
Remove-Item "$env:USERPROFILE\apps\steamcmd\steamcmd.zip"

# Add steamcmd to User PATH (never Machine PATH for user-writable directories; preserve REG_EXPAND_SZ)
$userEnvKey = "HKCU:\Environment"
$userPath = (Get-Item -Path $userEnvKey).GetValue("Path", "", "DoNotExpandEnvironmentNames")
$steamcmdDir = "$env:USERPROFILE\apps\steamcmd"
if (($userPath -split ';') -notcontains $steamcmdDir) {
    $newUserPath = if ([string]::IsNullOrWhiteSpace($userPath)) { $steamcmdDir } else { $userPath.TrimEnd(';') + ";$steamcmdDir" }
    Set-ItemProperty -Path $userEnvKey -Name "Path" -Type ExpandString -Value $newUserPath
}

# Update steamcmd
& "$env:USERPROFILE\apps\steamcmd\steamcmd.exe" "+@ShutdownOnFailedCommand 1" "+quit"
