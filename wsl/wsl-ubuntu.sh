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

# Install fnm and load it directly in this non-interactive script
# (Ubuntu's ~/.bashrc returns early when non-interactive)
curl -fsSL https://fnm.vercel.app/install | bash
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
