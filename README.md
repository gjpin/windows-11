# Windows 11 setup

## How to:
0. Install Windows in unattended mode - see [unattend-generator](https://schneegans.de/windows/unattend-generator/). Upload autounattend.xml as a basis and modify settings according to your needs
   - At least "mycomputer, VK7JG-NPHTM-C97JM-9MPGT-3V66T, myuser, mypassword", location/region and wi-fi
1. Update system
2. Reboot
3. Apply setup.ps1 (elevated). It also applies the policies and inbound firewall rules, installs the scheduled task that keeps them applied, and turns on BitLocker
   - It can run on its own: it downloads everything else from this repository's `main` branch (push changes first)
   - Download it with PowerShell, so Windows does not mark it as downloaded from the internet (a browser download is blocked by the RemoteSigned policy until `Unblock-File .\setup.ps1`):
     `Invoke-WebRequest https://raw.githubusercontent.com/gjpin/windows-11/main/setup.ps1 -OutFile setup.ps1`
4. Print the BitLocker recovery keys (file on the desktop), then delete the file. After C: has finished encrypting (`manage-bde -status`), run `%USERPROFILE%\scripts\enable-bitlocker.ps1` again (elevated) to encrypt the data drives, and print the new page
5. Set home network as Private
6. Reboot
7. Connect to WireGuard network
8. Set WireGuard network as Private: ```Set-NetConnectionProfile -InterfaceAlias 'wg0' -NetworkCategory 'Private'```
9. Enable HDR and Auto HDR (System -> Display -> HDR)
10. Run Windows HDR Calibration

## Keeping the settings applied
- Group Policy re-applies every value in `policies\machine.txt` and `policies\user.txt` at each refresh (boot, logon, every 90-120 minutes), also when nothing changed (`NoGPOListChanges=0`).
- The scheduled task `\windows-11\Enforce` (SYSTEM, at startup and daily) runs `C:\ProgramData\windows-11\scripts\enforce.ps1`: it re-imports the policies and inbound firewall rules when they changed, disables telemetry scheduled tasks again and removes apps that updates brought back. Log: `C:\ProgramData\windows-11\enforce.log`.
- After changing the policies or scripts, run `scripts\install-enforce.ps1` (elevated) from a clone of the repository, or on its own to take them from GitHub `main`, to install and apply the new versions. The task never downloads anything itself.
- `C:\ProgramData\windows-11\scripts\verify.ps1` (elevated) compares every policy value with the registry and shows Group Policy errors, the effective firewall rules, the task result and BitLocker state.
- `scripts\lint-policies.ps1` checks the policy files before a commit (also runs on macOS/Linux with `pwsh`).
- Deleting a line from a policy file does not undo it on an installed PC: the import adds to the local Group Policy, it does not replace it. To undo a setting, change it to its default value (or use the `DELETE` action) instead of deleting the line.

## Console-like features
```powershell
# Wake PC with controller
powercfg /devicequery wake_programmable
powercfg /deviceenablewake "device name"

# Autologin
# Sysinternals Autologon stores the password as an encrypted LSA secret instead of
# plain text in the registry (Winlogon\DefaultPassword)
# https://learn.microsoft.com/en-us/sysinternals/downloads/autologon
winget install -e --source winget --id Microsoft.Sysinternals.Autologon
autologon -accepteula "username" "$env:COMPUTERNAME" "password"

# If autologon was set up with reg add before, remove the plain-text password
reg delete "HKLM\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Winlogon" /v DefaultPassword /f

# Don't require password after sleep
# Settings -> Accounts -> Sign-in options -> If you've been away, when should Windows require you to sign in again? -> Never

# Disable Xbox Game Bar
# Settings -> Gaming -> Game Bar -> Alloy your controller to open Game Bar -> Off
```

## Custom resolutions (AMD Radeon)
Create custom resolutions in Adrenalin:
```
Settings -> Display -> Create new custom resolution
2560x1440
Timing Standard: CVT - Reduced Blanking
```

## Debug
- If winget is failing:
```powershell
Add-AppxPackage -Path https://cdn.winget.microsoft.com/cache/source.msix
```

## Others
### DLNA
Windows search needs to be enabled, since it's a dependency
```
; Windows Search (indexing) service
Computer
SYSTEM\CurrentControlSet\Services\WSearch
Start
DWORD:2
```

### No connection in WSL
```bash
sudo tee /etc/wsl.conf << EOF
[boot]
systemd=true

[network]
generateResolvConf=false
EOF

sudo tee /etc/resolv.conf << EOF
nameserver 1.1.1.1
EOF

sudo chattr +i /etc/resolv.conf
```

### Android Emulator - Disable Vulkan
```powershell
# Create Android directory
New-Item -Path $env:USERPROFILE\.android -ItemType directory

# Create Android config file
New-Item -type file -path $env:USERPROFILE\.android\advancedFeatures.ini -force

Set-Content $env:USERPROFILE\.android\advancedFeatures.ini "Vulkan = off`nGLDirectMem = on"
```

### Compare registry snapshots
```powershell
cd "$env:USERPROFILE\Documents"

# take snapshot
dir -rec -erroraction ignore HKLM:\ | % name > Base-HKLM.txt
dir -rec -erroraction ignore HKCU:\ | % name > Base-HKCU.txt

# make registry change

# take new snapshot
dir -rec -erroraction ignore HKLM:\ | % name > Current-HKLM-$(get-date -f yyyy-MM-dd).txt
dir -rec -erroraction ignore HKCU:\ | % name > Current-HKCU-$(get-date -f yyyy-MM-dd).txt

# compare snapshots
```

### Disable turbo boost when running on battery
```powershell
# References:
# https://docs.microsoft.com/en-us/windows/win32/cimwin32prov/win32-computersystem
# https://learn.microsoft.com/en-us/windows-server/administration/performance-tuning/hardware/power/power-performance-tuning#processor-performance-boost-mode
# https://learn.microsoft.com/en-us/windows-hardware/design/device-experiences/powercfg-command-line-options

# Get hardware type
$HardwareType = (Get-WmiObject -Class Win32_ComputerSystem -Property PCSystemType).PCSystemType

# If device is mobile, disable turbo boost when running on battery
if ($HardwareType -eq 2) {
    Powercfg -setdcvalueindex scheme_current sub_processor PERFBOOSTMODE 0
    Powercfg -setactive scheme_current
}
```