# Windows 11 setup

## Features
- Unattended Windows 11 Pro installation (`autounattend.xml`) with local account and preinstalled bloatware removal
- Privacy and telemetry lockdown across Windows, Edge, WebView2, Brave, Firefox, VS Code, PowerShell, .NET, and winget
- AI features disabled across Windows (Recall, Copilot, Click to Do, Paint, Notepad) and browsers
- Windows security baseline (VBS/HVCI/ShadowStack, LSA protection, Defender ASR rules, SMB/RPC/UAC hardening)
- Inbound-only GPO firewall (default-block inbound, Private-scoped app rules, Core Networking rules)
- Full-drive BitLocker encryption (XTS-AES 256-bit, `-BitLockerTpmPin` / `-TpmPin` for normal PCs or `-BitLockerTpmOnly` / `-TpmOnly` for HTPC)
- Continuous enforcement: Group Policy refresh re-applies imported policies and GPO firewall rules, and a daily/startup `SYSTEM` task (`\windows-11\Enforce`) re-imports policies and firewall rules when files change and re-checks telemetry tasks and removed apps
- Policy linting (`scripts\lint-policies.ps1`) and live drift verification (`C:\ProgramData\windows-11\scripts\verify.ps1`)
- Automated setup for apps, Nerd Fonts, Oh My Posh, VS Code, optional app groups (`gaming`, `streaming`, `vr`), and optional WSL (Arch / Ubuntu)

## How to:
0. Prepare `autounattend.xml` using [unattend-generator](https://schneegans.de/windows/unattend-generator/): download `autounattend.xml` from this repository, load it into unattend-generator as a basis, adjust your settings, download the generated `autounattend.xml`, and place it in the root of your Windows installation USB drive (next to `setup.exe`)
   - At least "mycomputer, VK7JG-NPHTM-C97JM-9MPGT-3V66T, myuser, mypassword", location/region and wi-fi
   - **Multi-NVMe caution:** `autounattend.xml` wipes `Disk 0`; verify disk numbering (or disconnect secondary drives) before installing
   - **Manual reboots:** `autounattend.xml` installs `MoveActiveHours` so Windows Update will not auto-reboot; reboot manually after Patch Tuesday / security updates so pending updates finish installing
1. Update system
2. Reboot
3. Open an **elevated PowerShell** (Run as Administrator), download `setup.ps1` (using PowerShell avoids the browser Mark of the Web so `RemoteSigned` allows running it), and run it:
   ```powershell
   Invoke-WebRequest https://raw.githubusercontent.com/gjpin/windows-11/main/setup.ps1 -OutFile setup.ps1

   # Normal PC / laptop (TPM + PIN BitLocker) with all optional groups:
   .\setup.ps1 -BitLockerTpmPin -Groups gaming, streaming, vr

   # Gaming HTPC (TPM-only BitLocker, no pre-boot PIN) with all optional groups:
   .\setup.ps1 -BitLockerTpmOnly -Groups gaming, streaming, vr

   # Omit -Groups to install core apps only (or use -Groups all as shorthand)
   ```
   - `setup.ps1` can run on its own: it downloads everything else from this repository's `main` branch (push any changes first, or run it from a local clone)
   - Optional `-Groups` values are opt-in and additive; omitting a group skips it without touching already-installed apps:
     - `gaming`: Steam, Epic Games Launcher, GOG Galaxy (`setup.ps1`) + Discord (`setup-user.ps1`)
     - `streaming`: Sunshine and Sunshine configs (`setup.ps1`)
     - `vr`: Virtual Desktop Streamer, Meta Quest Link, SideQuest (`setup.ps1`) + BSManager (`setup-user.ps1`)
     - `all`: installs all optional groups (`gaming`, `streaming`, `vr`)
4. Open a **standard (non-elevated) PowerShell** (not Run as Administrator), download `setup-user.ps1`, and run it (pass the same `-Groups` you used in Step 3):
   ```powershell
   Invoke-WebRequest https://raw.githubusercontent.com/gjpin/windows-11/main/setup-user.ps1 -OutFile setup-user.ps1

   # With all optional groups (omit -Groups for core user apps only, or use -Groups all):
   .\setup-user.ps1 -Groups gaming, streaming, vr
   ```
   - Installs user-scoped apps (`Oh My Posh`, `Spotify`, `Windows HDR Calibration`, plus `Discord` with `gaming` and `BSManager` with `vr`), PowerShell profiles, VS Code settings/extensions, and per-user Explorer tweaks (`setup-user.ps1` refuses to run elevated; works from a local clone or standalone)
5. Back up the BitLocker recovery keys (file on the desktop — print or store in KeePass/Bitwarden), then delete the file without using the Recycle Bin:
   `Remove-Item -LiteralPath "$env:USERPROFILE\Desktop\BitLocker recovery keys - $env:COMPUTERNAME.txt" -Force`
   - After `C:` has finished encrypting (`manage-bde -status`), run `C:\ProgramData\windows-11\scripts\enable-bitlocker.ps1 -TpmPin` again (elevated) to encrypt the data drives (`-TpmOnly` on a gaming HTPC), and back up / delete the updated file
6. Set home network as Private
7. Reboot
8. *(Optional)* Install a WSL distro now that WSL features are active after the reboot, then configure it with the matching script in `wsl/`:
   - Arch Linux: `wsl --install archlinux`, then run `wsl/wsl-arch-linux.sh` inside the distro (as `root`; creates user `wsl`, installs dev/cloud packages, and configures `/etc/wsl.conf`)
   - Ubuntu: `wsl --install Ubuntu-26.04`, then run `wsl/wsl-ubuntu.sh` inside the distro (as your normal WSL user; installs `fnm`/Node LTS and Docker)
9. Connect to WireGuard network
10. Set WireGuard network as Private: ```Set-NetConnectionProfile -InterfaceAlias 'wg0' -NetworkCategory 'Private'```
11. Enable HDR and Auto HDR (System -> Display -> HDR)
12. Run Windows HDR Calibration

## Gaming HTPC / Console-like features
> Only apply these steps on a dedicated gaming HTPC (not on laptops or machines storing sensitive credentials): combining TPM-only BitLocker with Autologon removes authentication on physical theft.

```powershell
# 1. During initial setup (Step 3 & Step 5), use TPM-only BitLocker instead of TPM+PIN:
.\setup.ps1 -BitLockerTpmOnly -Groups gaming, streaming, vr
# After C: finishes encrypting:
C:\ProgramData\windows-11\scripts\enable-bitlocker.ps1 -TpmOnly

# 2. Wake PC with controller
powercfg /devicequery wake_programmable
powercfg /deviceenablewake "device name"

# 3. Autologin
# Sysinternals Autologon stores the password as an encrypted LSA secret instead of
# plain text in the registry (Winlogon\DefaultPassword).
# Run without password arguments so the password is entered in the GUI dialog and never
# recorded in Event 4688 (command-line audit), PowerShell Event 4104, or PSReadLine history.
# https://learn.microsoft.com/en-us/sysinternals/downloads/autologon
winget install -e --source winget --id Microsoft.Sysinternals.Autologon --accept-source-agreements --accept-package-agreements
autologon -accepteula

# 4. Don't require password after sleep
# Settings -> Accounts -> Sign-in options -> If you've been away, when should Windows require you to sign in again? -> Never (may not work)
powercfg /SETACVALUEINDEX SCHEME_CURRENT SUB_NONE CONSOLELOCK 0
powercfg /SETDCVALUEINDEX SCHEME_CURRENT SUB_NONE CONSOLELOCK 0
powercfg /SETACTIVE SCHEME_CURRENT
# Note: on Modern Standby (S0) systems (check with `powercfg /a`), CONSOLELOCK may be ignored;
# set HKCU\Control Panel\Desktop\DelayLockInterval (REG_DWORD) to 0xffffffff instead.

# 5. Disable Xbox Game Bar
# Settings -> Gaming -> Game Bar -> Allow your controller to open Game Bar -> Off
```

## Custom resolutions (AMD Radeon)
Create custom resolutions in Adrenalin (needed for Sunshine's built-in Display Device switching if a client resolution like `1280x800` or `2560x1440` isn't advertised by the TV's EDID):
```
Settings -> Display -> Create new custom resolution
1280x800 (60 Hz)
2560x1440 (60 Hz)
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
First try enabling Windows 11 WSL DNS tunneling in `%USERPROFILE%\.wslconfig` (works cleanly with WireGuard / VPNs without overriding `/etc/resolv.conf`):
```ini
[wsl2]
dnsTunneling=true
```

If manual DNS is still needed inside WSL:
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
$HardwareType = (Get-CimInstance -ClassName Win32_ComputerSystem -Property PCSystemType).PCSystemType

# If device is mobile, disable turbo boost when running on battery
if ($HardwareType -eq 2) {
    Powercfg -setdcvalueindex scheme_current sub_processor PERFBOOSTMODE 0
    Powercfg -setactive scheme_current
}
```