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
$FirefoxProfilePath = Get-ChildItem -Directory -Path "$env:USERPROFILE\AppData\Roaming\Mozilla\Firefox\Profiles" -Filter "*.default-release" -Name |
    Select-Object -First 1

# Import Firefox configs to profile path
Invoke-WebRequest `
    -Uri "https://raw.githubusercontent.com/gjpin/windows-11/main/configs/firefox/user.js" `
    -OutFile "$env:USERPROFILE\AppData\Roaming\Mozilla\Firefox\Profiles\$FirefoxProfilePath\user.js"

################################################
##### Firewall
################################################

# List inbound connections blocked by the firewall (outbound traffic is allowed by default).
# Needs the "Filtering Platform Connection" failure auditing that setup.ps1 turns on (event 5157).
Get-WinEvent -FilterHashtable @{ LogName = 'Security'; Id = 5157 } -MaxEvents 50 |
    Where-Object -Property Message -Match "Inbound" |
    Select-Object -Unique -ExpandProperty Message

# Add Get-FwEvents to the PowerShell profiles (Windows PowerShell and PowerShell 7)
Add-Content -Path $profile -Value "function Get-FwEvents { Get-WinEvent -FilterHashtable @{LogName = 'Security'; Id = 5157 } -MaxEvents 50 | Where-Object -Property Message -Match `"Inbound`" | Select-Object -Unique -ExpandProperty Message }"
Add-Content -Path "$env:USERPROFILE\Documents\PowerShell\Profile.ps1" -Value "function Get-FwEvents { Get-WinEvent -FilterHashtable @{LogName = 'Security'; Id = 5157 } -MaxEvents 50 | Where-Object -Property Message -Match `"Inbound`" | Select-Object -Unique -ExpandProperty Message }"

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
    "& code --install-extension ms-dotnettools.csdevkit"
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

# Add steamcmd to path (raw value, so %SystemRoot%-style entries and the REG_EXPAND_SZ type are kept)
$environmentKey = "HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager\Environment"
$machinePath = (Get-Item -Path $environmentKey).GetValue("Path", "", "DoNotExpandEnvironmentNames")
Set-ItemProperty -Path $environmentKey -Name "Path" -Type ExpandString -Value ($machinePath.TrimEnd(';') + ";$env:USERPROFILE\apps\steamcmd")

# Update steamcmd
& "$env:USERPROFILE\apps\steamcmd\steamcmd.exe" "+@ShutdownOnFailedCommand 1" "+quit"

################################################
##### WindowsSpyBlocker
################################################

# References:
# https://github.com/crazy-max/WindowsSpyBlocker/

# Add WindowsSpyBlocker hosts
# Defender flags edited hosts files, so the hosts file is excluded first (UAC prompt)
Add-MpPreference -ExclusionPath "$env:WINDIR\system32\Drivers\etc\hosts"

$hosts_ipv4 = (Invoke-WebRequest -URI "https://raw.githubusercontent.com/crazy-max/WindowsSpyBlocker/master/data/hosts/spy.txt").Content
Add-Content $env:WINDIR\system32\Drivers\etc\hosts "`n`n$hosts_ipv4"

$hosts_ipv6 = (Invoke-WebRequest -URI "https://raw.githubusercontent.com/crazy-max/WindowsSpyBlocker/master/data/hosts/spy_v6.txt").Content
Add-Content $env:WINDIR\system32\Drivers\etc\hosts "`n`n$hosts_ipv6"

# Block the WindowsSpyBlocker IPs (outbound block rule in the local GPO; works with outbound allowed by default)
$ips = ((Invoke-WebRequest -URI "https://raw.githubusercontent.com/crazy-max/WindowsSpyBlocker/master/data/firewall/spy.txt").Content -split '\r?\n').Trim()
$ips = $ips | Where-Object { $_ -match "^(?:[0-9]{1,3}\.){3}[0-9]{1,3}$" }
New-NetFirewallRule -DisplayName "WindowsSpyBlocker" -Group "WindowsSpyBlocker" `
    -LocalAddress Any -RemoteAddress $ips `
    -Enabled True -Action Block -Direction Outbound -PolicyStore "$env:COMPUTERNAME"

# Update group policy settings
gpupdate /force
