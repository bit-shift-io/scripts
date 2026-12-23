#!/bin/bash
# First-run Fedora setup: password, hostname, extra repos, then a system update.
# The shared LAN package cache is separate: see fab/fedora-lan-cache-install.sh
set -euo pipefail

# allow shorter password
read -rsp "Set a new password (press Enter to skip): " new_pass
echo
if [[ -n "$new_pass" ]]; then
  echo "$USER:$new_pass" | sudo chpasswd
  unset new_pass
  echo "Password updated."
fi

read -rp "Enter a new hostname (press Enter to skip): " new_hostname
if [[ -n "$new_hostname" ]]; then
  sudo hostnamectl set-hostname "$new_hostname"
fi

echo "Configuring repositories..."
fedora_ver=$(rpm -E %fedora)
sudo dnf install -y \
  "https://mirrors.rpmfusion.org/free/fedora/rpmfusion-free-release-${fedora_ver}.noarch.rpm" \
  "https://mirrors.rpmfusion.org/nonfree/fedora/rpmfusion-nonfree-release-${fedora_ver}.noarch.rpm"
sudo dnf config-manager setopt rpmfusion-nonfree.enabled=1
sudo dnf copr enable -y pgdev/zed     # zed editor
sudo dnf copr enable -y ilyaz/LACT    # AMD GPU gui tool

# ssh client/keys and sshfs mounts
sudo dnf install -y openssh-clients fuse-sshfs

echo
echo "Recommended: do a full system update before installing any apps."
echo "  1) Download now, install during reboot (dnf offline-upgrade) [default]"
echo "  2) Update now, then reboot"
echo "  3) Skip"
read -rp "Choice [1-3]: " choice
case "${choice:-1}" in
  1)
    sudo dnf offline-upgrade download --refresh -y
    echo "Rebooting in 15s to install. Ctrl+C to cancel."
    sleep 15
    sudo dnf offline-upgrade reboot
    ;;
  2)
    sudo dnf upgrade --refresh -y
    echo "Rebooting in 15s. Ctrl+C to cancel."
    sleep 15
    sudo reboot
    ;;
  *) echo "Skipped. Run 'sudo dnf upgrade' before installing apps." ;;
esac
