#!/usr/bin/bash
set -euo pipefail

# SSH Agent
# eval $(ssh-agent)
# ssh-add

# Create ssh directory
mkdir -p "$HOME/.ssh"
chmod 700 "$HOME/.ssh"

# Sync repos and update packages
sudo apt update
sudo apt full-upgrade -y

# Install base packages and curl before downloading remote tools
sudo apt install -y \
    ca-certificates \
    curl \
    zstd \
    unzip \
    python3-venv

# Install pinned fnm release with SHA-256 verification and load it directly
# (Ubuntu's ~/.bashrc returns early when non-interactive)
fnm_version="v1.39.0"
case "$(uname -m)" in
    x86_64)
        fnm_asset="fnm-linux.zip"
        fnm_sha256="7807664f39d39fc518da1c35ba0181e4b3267603c4b1dedeb4b5fc6ae440a224"
        ;;
    aarch64)
        fnm_asset="fnm-arm64.zip"
        fnm_sha256="4eaff58b2c5bf30d0934027572dd0b5bbb60d2a1af309230b53662d4b1d45599"
        ;;
    *)
        echo "Unsupported architecture for fnm: $(uname -m)" >&2
        exit 1
        ;;
esac
fnm_zip="$(mktemp --suffix=.zip)"
curl -fsSL "https://github.com/Schniz/fnm/releases/download/${fnm_version}/${fnm_asset}" -o "$fnm_zip"
printf '%s  %s\n' "$fnm_sha256" "$fnm_zip" | sha256sum -c -
mkdir -p "$HOME/.local/share/fnm"
unzip -oq "$fnm_zip" fnm -d "$HOME/.local/share/fnm"
chmod 0755 "$HOME/.local/share/fnm/fnm"
rm -f "$fnm_zip"

if ! grep -qF '.local/share/fnm' "$HOME/.bashrc"; then
    tee -a "$HOME/.bashrc" > /dev/null << 'EOF'

# fnm
FNM_PATH="$HOME/.local/share/fnm"
if [ -d "$FNM_PATH" ]; then
    export PATH="$FNM_PATH:$PATH"
    eval "$(fnm env)"
fi
EOF
fi
export PATH="$HOME/.local/share/fnm:$PATH"
eval "$(fnm env)"

# Install latest Node LTS
fnm install --lts

# Install podman
# sudo apt install -y podman podman-compose
# tee -a "$HOME/.bashrc" << 'EOF'
#
# # Podman
# alias docker=podman
# EOF

################################################
##### Docker
################################################

# References:
# https://docs.docker.com/engine/install/ubuntu/#install-using-the-repository

# Configure keyring
sudo install -m 0755 -d /etc/apt/keyrings
sudo curl -fsSL https://download.docker.com/linux/ubuntu/gpg -o /etc/apt/keyrings/docker.asc
sudo chmod a+r /etc/apt/keyrings/docker.asc

# Add the repository to Apt sources:
# shellcheck disable=SC1091
CODENAME="$(. /etc/os-release && echo "${UBUNTU_CODENAME:-$VERSION_CODENAME}")"
echo \
  "deb [arch=$(dpkg --print-architecture) signed-by=/etc/apt/keyrings/docker.asc] https://download.docker.com/linux/ubuntu \
  $CODENAME stable" | \
  sudo tee /etc/apt/sources.list.d/docker.list > /dev/null
sudo apt update

# Install Docker
sudo apt install -y docker-ce docker-ce-cli containerd.io docker-buildx-plugin docker-compose-plugin

# Ensure docker group exists and add user to it
sudo groupadd -f docker
sudo usermod -aG docker "$USER"

echo "Docker installed. Restart your WSL shell (or run 'newgrp docker') for docker group membership to take effect."
