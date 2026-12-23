#!/bin/bash
# Install the base apps on Fedora and enable ssh and bluetooth.
# Disables firewalld (home network box). Office apps: see install_office_apps.sh
set -euo pipefail

echo "installing..."
sudo dnf install -y @development-tools openssh-server openssh-clients firefox keepassxc git \
  rustup mesa-vulkan-drivers fuse-sshfs qbittorrent PackageKit-command-not-found

# let command-not-found suggestions work straight away
pkcon refresh || echo "warning: PackageKit refresh failed"

# opt-in: these pull from third party repos and can cause conflicts
read -rp "Install zed (pgdev/zed COPR)? [y/N] " ans
if [[ "${ans,,}" == y* ]]; then
  sudo dnf copr enable -y pgdev/zed
  sudo dnf install -y zed
fi

# RPM Fusion's ffmpeg conflicts with ffmpeg-free, so it has to replace it
read -rp "Install ffmpeg (RPM Fusion, replaces ffmpeg-free)? [y/N] " ans
if [[ "${ans,,}" == y* ]]; then
  sudo dnf install -y --allowerasing ffmpeg
fi

sudo systemctl enable --now sshd.service
sudo systemctl enable bluetooth.service
sudo systemctl disable --now firewalld.service

echo "Complete."
