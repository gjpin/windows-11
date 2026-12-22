<#
.SYNOPSIS
Inbound allow rules, stored in the local Group Policy object.

.DESCRIPTION
policies\machine.txt blocks inbound traffic by default and ignores firewall rules in the local
store (AllowLocalPolicyMerge=0), so every inbound exception has to live in the local GPO
(-PolicyStore <computer name>). Application rules are scoped to -Profile Private, so Public and
Domain networks only allow the explicit Core Networking rules (DHCP, DHCPv6, ICMPv6, PMTUD).
Running the script again replaces the inbound rules it created: the new rules are created first
and the previous ones removed last, so a failure halfway never leaves the PC without its allow
rules (at worst some rules exist twice until the next run).
scripts\enforce.ps1 runs it after every policy import, as SYSTEM, with the user's profile path.

.EXAMPLE
.\firewall-rules-inbound.ps1
#>
[CmdletBinding()]
param(
    # Profile of the user whose apps live under %USERPROFILE% (enforce.ps1 runs as SYSTEM)
    [string]$UserProfile = $env:USERPROFILE,
    # Skip gpupdate (the caller refreshes policy itself)
    [switch]$NoRefresh
)

$ErrorActionPreference = 'Stop'

# Inbound rules created by a previous run (outbound rules are left alone); removed at the end
$ruleGroups = @("Core Networking (repo)", "User Applications")
$previousRules = @(Get-NetFirewallRule -PolicyStore "$env:COMPUTERNAME" -Direction Inbound -ErrorAction SilentlyContinue |
    Where-Object { $ruleGroups -contains $_.Group } | ForEach-Object { $_.Name })

# Core networking
# Windows' own "Core Networking" rules live in the local store, which machine.txt ignores
# (AllowLocalPolicyMerge=0). These are the inbound ones IPv6 and DHCP need, copied from them.
New-NetFirewallRule -DisplayName "Core Networking - ICMPv6 errors and PMTUD" -Group "Core Networking (repo)" `
    -Protocol ICMPv6 -IcmpType 1, 2, 3, 4 `
    -Enabled True -Action Allow -Direction Inbound -PolicyStore "$env:COMPUTERNAME"

New-NetFirewallRule -DisplayName "Core Networking - Neighbor Discovery (ICMPv6)" -Group "Core Networking (repo)" `
    -Protocol ICMPv6 -IcmpType 135, 136 -RemoteAddress LocalSubnet6 `
    -Enabled True -Action Allow -Direction Inbound -PolicyStore "$env:COMPUTERNAME"

New-NetFirewallRule -DisplayName "Core Networking - Router Advertisement (ICMPv6)" -Group "Core Networking (repo)" `
    -Protocol ICMPv6 -IcmpType 134 -RemoteAddress LocalSubnet6 `
    -Enabled True -Action Allow -Direction Inbound -PolicyStore "$env:COMPUTERNAME"

New-NetFirewallRule -DisplayName "Core Networking - Multicast Listener Discovery (ICMPv6)" -Group "Core Networking (repo)" `
    -Protocol ICMPv6 -IcmpType 130, 131, 132, 143 -RemoteAddress LocalSubnet6 `
    -Enabled True -Action Allow -Direction Inbound -PolicyStore "$env:COMPUTERNAME"

New-NetFirewallRule -DisplayName "Core Networking - IGMP" -Group "Core Networking (repo)" `
    -Protocol 2 -RemoteAddress LocalSubnet `
    -Enabled True -Action Allow -Direction Inbound -PolicyStore "$env:COMPUTERNAME"

New-NetFirewallRule -DisplayName "Core Networking - Fragmentation Needed (ICMPv4)" -Group "Core Networking (repo)" `
    -Protocol ICMPv4 -IcmpType "3:4" `
    -Enabled True -Action Allow -Direction Inbound -PolicyStore "$env:COMPUTERNAME"

New-NetFirewallRule -DisplayName "Core Networking - DHCP" -Group "Core Networking (repo)" `
    -Protocol UDP -LocalPort 68 -RemotePort 67 -Service dhcp `
    -Enabled True -Action Allow -Direction Inbound -PolicyStore "$env:COMPUTERNAME"

New-NetFirewallRule -DisplayName "Core Networking - DHCPv6" -Group "Core Networking (repo)" `
    -Protocol UDP -LocalPort 546 -RemotePort 547 -Service dhcp `
    -Enabled True -Action Allow -Direction Inbound -PolicyStore "$env:COMPUTERNAME"

# mDNS on private networks only (Moonlight finds Sunshine automatically; adding the host by IP works without it)
New-NetFirewallRule -DisplayName "Core Networking - mDNS (private networks)" -Group "Core Networking (repo)" `
    -Protocol UDP -LocalPort 5353 -RemoteAddress LocalSubnet -Service dnscache -Profile Private `
    -Enabled True -Action Allow -Direction Inbound -PolicyStore "$env:COMPUTERNAME"

# References:
# https://github.com/metablaster/WindowsFirewallRuleset

# Steam (Private networks only)
New-NetFirewallRule -DisplayName "Steam - Remote Play (UDP)" -Group "User Applications" `
    -Program "C:\Program Files (x86)\Steam\Steam.exe" `
    -Protocol UDP -LocalPort 27031-27036 -Profile Private `
    -Enabled True -Action Allow -Direction Inbound -PolicyStore "$env:COMPUTERNAME"

New-NetFirewallRule -DisplayName "Steam - Remote Play (TCP)" -Group "User Applications" `
    -Program "C:\Program Files (x86)\Steam\Steam.exe" `
    -Protocol TCP -LocalPort 27036 -Profile Private `
    -Enabled True -Action Allow -Direction Inbound -PolicyStore "$env:COMPUTERNAME"

# Steam VR uses dynamic local/LAN ports for streaming and overlay IPC (scoped to Private networks)
New-NetFirewallRule -DisplayName "Steam - VR (32 bit)" -Group "User Applications" `
    -Program "C:\Program Files (x86)\Steam\steamapps\common\SteamVR\bin\win32\vrstartup.exe" `
    -Profile Private `
    -Enabled True -Action Allow -Direction Inbound -PolicyStore "$env:COMPUTERNAME"

New-NetFirewallRule -DisplayName "Steam - VR (64 bit)" -Group "User Applications" `
    -Program "C:\Program Files (x86)\Steam\steamapps\common\SteamVR\bin\win64\vrstartup.exe" `
    -Profile Private `
    -Enabled True -Action Allow -Direction Inbound -PolicyStore "$env:COMPUTERNAME"

New-NetFirewallRule -DisplayName "Steam - VR Home" -Group "User Applications" `
    -Program "C:\Program Files (x86)\Steam\steamapps\common\SteamVR\tools\steamvr_environments\game\bin\win64\steamtours.exe" `
    -Profile Private `
    -Enabled True -Action Allow -Direction Inbound -PolicyStore "$env:COMPUTERNAME"

New-NetFirewallRule -DisplayName "Steam - VR Home Tools" -Group "User Applications" `
    -Program "C:\Program Files (x86)\Steam\steamapps\common\SteamVR\tools\steamvr_environments\game\bin\win64\steamtourscfg.exe" `
    -Profile Private `
    -Enabled True -Action Allow -Direction Inbound -PolicyStore "$env:COMPUTERNAME"

New-NetFirewallRule -DisplayName "Steam - VR Server (32 bit)" -Group "User Applications" `
    -Program "C:\Program Files (x86)\Steam\steamapps\common\SteamVR\bin\win32\vrserver.exe" `
    -Profile Private `
    -Enabled True -Action Allow -Direction Inbound -PolicyStore "$env:COMPUTERNAME"

New-NetFirewallRule -DisplayName "Steam - VR Server (64 bit)" -Group "User Applications" `
    -Program "C:\Program Files (x86)\Steam\steamapps\common\SteamVR\bin\win64\vrserver.exe" `
    -Profile Private `
    -Enabled True -Action Allow -Direction Inbound -PolicyStore "$env:COMPUTERNAME"

# Syncthing (update -Program path if installed via winget instead of %USERPROFILE%\apps\syncthing)
New-NetFirewallRule -DisplayName "Syncthing - TCP" -Group "User Applications" `
    -Program "$UserProfile\apps\syncthing\syncthing.exe" `
    -Protocol TCP -LocalPort 22000 -Profile Private `
    -Enabled True -Action Allow -Direction Inbound -PolicyStore "$env:COMPUTERNAME"

New-NetFirewallRule -DisplayName "Syncthing - UDP" -Group "User Applications" `
    -Program "$UserProfile\apps\syncthing\syncthing.exe" `
    -Protocol UDP -LocalPort 22000, 21027 -Profile Private `
    -Enabled True -Action Allow -Direction Inbound -PolicyStore "$env:COMPUTERNAME"

# Sunshine (includes TCP 47990 for Web UI on LAN/WireGuard Private networks and UDP 48010 for RTSP)
New-NetFirewallRule -DisplayName "Sunshine - TCP" -Group "User Applications" `
    -Program "C:\Program Files\Sunshine\sunshine.exe" `
    -Protocol TCP -LocalPort 47984, 47989, 47990, 48010 -Profile Private `
    -Enabled True -Action Allow -Direction Inbound -PolicyStore "$env:COMPUTERNAME"

New-NetFirewallRule -DisplayName "Sunshine - UDP" -Group "User Applications" `
    -Program "C:\Program Files\Sunshine\sunshine.exe" `
    -Protocol UDP -LocalPort 47998, 47999, 48000, 48002, 48010 -Profile Private `
    -Enabled True -Action Allow -Direction Inbound -PolicyStore "$env:COMPUTERNAME"

# Oculus (Air Link / runtime uses dynamic LAN ports; scoped to Private networks)
New-NetFirewallRule -DisplayName "Oculus - Client" -Group "User Applications" `
    -Program "C:\Program Files\Oculus\Support\oculus-client\OculusClient.exe" `
    -Profile Private `
    -Enabled True -Action Allow -Direction Inbound -PolicyStore "$env:COMPUTERNAME"

New-NetFirewallRule -DisplayName "Oculus - Redir" -Group "User Applications" `
    -Program "C:\Program Files\Oculus\Support\oculus-runtime\OVRRedir.exe" `
    -Profile Private `
    -Enabled True -Action Allow -Direction Inbound -PolicyStore "$env:COMPUTERNAME"

New-NetFirewallRule -DisplayName "Oculus - Server" -Group "User Applications" `
    -Program "C:\Program Files\Oculus\Support\oculus-runtime\OVRServer_x64.exe" `
    -Profile Private `
    -Enabled True -Action Allow -Direction Inbound -PolicyStore "$env:COMPUTERNAME"

New-NetFirewallRule -DisplayName "Oculus - Service Launcher" -Group "User Applications" `
    -Program "C:\Program Files\Oculus\Support\oculus-runtime\OVRServiceLauncher.exe" `
    -Profile Private `
    -Enabled True -Action Allow -Direction Inbound -PolicyStore "$env:COMPUTERNAME"

New-NetFirewallRule -DisplayName "Oculus - Dash" -Group "User Applications" `
    -Program "C:\Program Files\Oculus\Support\oculus-dash\dash\bin\OculusDash.exe" `
    -Profile Private `
    -Enabled True -Action Allow -Direction Inbound -PolicyStore "$env:COMPUTERNAME"

# Virtual Desktop (TCP 38810, 38820, 38830, 38840 and UDP 38810-38840 on Private networks)
New-NetFirewallRule -DisplayName "Virtual Desktop - Streamer (TCP)" -Group "User Applications" `
    -Program "C:\Program Files\virtual desktop streamer\VirtualDesktop.Streamer.exe" `
    -Protocol TCP -LocalPort 38810, 38820, 38830, 38840 -Profile Private `
    -Enabled True -Action Allow -Direction Inbound -PolicyStore "$env:COMPUTERNAME"

New-NetFirewallRule -DisplayName "Virtual Desktop - Streamer (UDP)" -Group "User Applications" `
    -Program "C:\Program Files\virtual desktop streamer\VirtualDesktop.Streamer.exe" `
    -Protocol UDP -LocalPort 38810-38840 -Profile Private `
    -Enabled True -Action Allow -Direction Inbound -PolicyStore "$env:COMPUTERNAME"

# Podman
New-NetFirewallRule -DisplayName "Podman" -Group "User Applications" `
    -Program "C:\Program Files\redhat\podman\podman.exe" `
    -Profile Private `
    -Enabled True -Action Allow -Direction Inbound -PolicyStore "$env:COMPUTERNAME"

# Tailscale
New-NetFirewallRule -DisplayName "Tailscale - Wireguard" -Group "User Applications" `
    -Program "C:\Program Files\Tailscale\tailscaled.exe" `
    -Profile Private `
    -Enabled True -Action Allow -Direction Inbound -PolicyStore "$env:COMPUTERNAME"

# All rules were created: remove the ones from the previous run
if ($previousRules.Count -gt 0) {
    Remove-NetFirewallRule -PolicyStore "$env:COMPUTERNAME" -Name $previousRules
}

# Update group policy settings
if (-not $NoRefresh) {
    gpupdate /target:computer /force
}
