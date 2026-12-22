#!/usr/bin/bash
set -euo pipefail

# Configure mirrorlist
tee /etc/pacman.d/mirrorlist << 'EOF'
Server = https://mirror.rackspace.com/archlinux/$repo/os/$arch
Server = https://geo.mirror.pkgbuild.com/$repo/os/$arch
EOF

# Init and populate keyring
pacman-key --init
pacman-key --populate

# Configure Pacman
sed -i "s|^#Color|Color|g" /etc/pacman.conf
sed -i "s|^#VerbosePkgLists|VerbosePkgLists|g" /etc/pacman.conf
sed -i "s|^#ParallelDownloads.*|ParallelDownloads = 5|g" /etc/pacman.conf
grep -qxF 'ILoveCandy' /etc/pacman.conf || sed -i "/ParallelDownloads = 5/a ILoveCandy" /etc/pacman.conf

# Update packages
pacman -Syu --noconfirm

# Install base packages
pacman -S --noconfirm base base-devel bash

# Set locale
echo "en_US.UTF-8 UTF-8" > /etc/locale.gen
echo 'LANG="en_US.UTF-8"' > /etc/locale.conf
locale-gen

# Set keymap
echo "KEYMAP=us" > /etc/vconsole.conf

# Set hostname
echo archlinux > /etc/hostname

# Set /etc/hosts
tee /etc/hosts << 'EOF'
127.0.0.1 localhost
::1 localhost
127.0.1.1 archlinux.localdomain archlinux
EOF

# Install common applications (bare-metal packages like fwupd/lm_sensors/upower/gptfdisk/cpupower omitted in WSL)
pacman -S --noconfirm \
    coreutils \
    curl \
    htop \
    git \
    p7zip \
    unzip \
    unrar \
    nano \
    wget \
    openssh \
    zstd \
    lzop \
    man-db \
    man-pages \
    e2fsprogs \
    util-linux \
    rsync \
    jq \
    yq \
    lazygit \
    ripgrep \
    fd \
    bc \
    procps-ng \
    gawk \
    fzf \
    findutils \
    net-tools \
    bind

# Change root password
passwd

# Setup user BEFORE populating /home/wsl so useradd -m copies /etc/skel (.bash_profile, .bashrc)
id -u wsl >/dev/null 2>&1 || useradd -m -G wheel -s /usr/bin/bash wsl
passwd wsl

# Grant wheel sudo access via a validated drop-in instead of appending to /etc/sudoers
echo "%wheel ALL=(ALL:ALL) ALL" > /etc/sudoers.d/wheel
chmod 0440 /etc/sudoers.d/wheel
visudo -cf /etc/sudoers.d/wheel

# Create local bin and bash configs directories
mkdir -p /home/wsl/.local/bin /home/wsl/.bashrc.d

# Configure bash
if ! grep -qF '.bashrc.d' /home/wsl/.bashrc; then
    tee -a /home/wsl/.bashrc << 'EOF'

# Add .local/bin to PATH
export PATH="$HOME/.local/bin:$PATH"

# Source .bashrc.d files
if [ -d ~/.bashrc.d ]; then
        for rc in ~/.bashrc.d/*; do
                if [ -f "$rc" ]; then
                        . "$rc"
                fi
        done
fi
EOF
fi

# Configure WSL
# https://learn.microsoft.com/en-us/windows/wsl/wsl-config#change-the-default-user-for-a-distribution
tee /etc/wsl.conf << 'EOF'
[boot]
systemd=true

[user]
default=wsl

# [automount]
# enabled=false
EOF

# Create SSH directory and config file with strict permissions
mkdir -p /home/wsl/.ssh
chmod 700 /home/wsl/.ssh
tee /home/wsl/.ssh/config << 'EOF'
Host *
    ServerAliveInterval 60
EOF
chmod 600 /home/wsl/.ssh/config

# Install cloud related packages
pacman -S --noconfirm kubectl krew helm k9s kubectx cilium-cli talosctl opentofu

# Install JS, Python and Go toolchains
pacman -S --noconfirm nodejs npm deno uv go go-tools gopls

# Create dev tools directories
mkdir -p /home/wsl/.devtools/npm-global /home/wsl/.devtools/go

# Configure npm PATH
tee /home/wsl/.bashrc.d/npm << 'EOF'
export PATH="$HOME/.devtools/npm-global/bin:$PATH"
EOF

# Configure uv bash completions
tee /home/wsl/.bashrc.d/python << 'EOF'
# uv shell autocompletion (bash)
eval "$(uv generate-shell-completion bash)"
eval "$(uvx --generate-shell-completion bash)"
EOF

# Configure Go environment
tee /home/wsl/.bashrc.d/go << 'EOF'
export GOPATH="$HOME/.devtools/go"
export PATH="$GOPATH/bin:$PATH"
EOF

# Configure ssh-agent (separate file; use -S to test Unix socket)
# https://wiki.archlinux.org/title/SSH_keys#SSH_agents
tee /home/wsl/.bashrc.d/ssh-agent << 'EOF'
_ssh_env="${XDG_RUNTIME_DIR:-/tmp}/ssh-agent-${USER}.env"
if ! pgrep -u "$USER" ssh-agent > /dev/null; then
    ssh-agent -t 1h > "$_ssh_env"
fi
if [[ ! -S "${SSH_AUTH_SOCK:-}" && -f "$_ssh_env" ]]; then
    # shellcheck disable=SC1090
    source "$_ssh_env" >/dev/null
fi
unset _ssh_env
EOF

# Ensure ownership before running user-scoped installs and configs
chown -R wsl:wsl /home/wsl

# Install oh-my-posh as user wsl (not root) and download theme
su - wsl -c 'curl -fsSL https://ohmyposh.dev/install.sh | bash -s -- -d /home/wsl/.local/bin'
mkdir -p /etc/oh-my-posh/themes
curl -fsSL https://raw.githubusercontent.com/JanDeDobbeleer/oh-my-posh/refs/heads/main/themes/powerlevel10k_lean.omp.json -o /etc/oh-my-posh/themes/powerlevel10k_lean.omp.json
tee /home/wsl/.bashrc.d/oh-my-posh << 'EOF'
eval "$(oh-my-posh init bash --config /etc/oh-my-posh/themes/powerlevel10k_lean.omp.json)"
EOF
chown wsl:wsl /home/wsl/.bashrc.d/oh-my-posh

# Configure git and npm for user wsl (not root)
su - wsl -c 'git config --global init.defaultBranch main'
su - wsl -c 'npm config set prefix /home/wsl/.devtools/npm-global'
