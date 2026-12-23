#!/bin/bash
set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/../util.sh"

# install software
echo -e '\n\nInstalling packages...'
"$UTIL" -i base-devel openssh libreoffice firefox keepassxc git rustup vulkan-drivers sshfs qbittorrent PackageKit-command-not-found

# Refresh PackageKit so command-not-found suggestions work immediately.
if command -v pkcon > /dev/null 2>&1; then
    echo "Refreshing PackageKit cache..."
    pkcon refresh || echo "Warning: PackageKit refresh failed"
fi

# packages that pull from (or need) a third-party repo. These are opt-in
# because enabling/using an extra repo can drag in package conflicts.
# Default is No (confirm() lives in util.sh).
#   zed    -> enables the pgdev/zed COPR on Fedora
#   ffmpeg -> comes from RPM Fusion on Fedora. It hard-conflicts with Fedora's
#             ffmpeg-free libs, so it is installed with --allowerasing via the
#             allowerasing: token (that removes the ffmpeg-free packages).
if confirm "Install zed (pgdev/zed COPR on Fedora)?"; then
    "$UTIL" -i zed
fi
if confirm "Install ffmpeg (RPM Fusion, replaces the ffmpeg-free libs)?"; then
    "$UTIL" -i allowerasing:ffmpeg
fi

# printer support
"$UTIL" -i cups system-config-printer avahi
# cups-pdf is in the AUR on Arch
"$UTIL" -i cups-pdf
sudo systemctl enable --now cups.service

# enable ssh (sshd on arch/fedora, ssh on debian)
ssh_service=sshd
if [[ -e /usr/lib/systemd/system/ssh.service ]] ; then
    ssh_service=ssh
fi
sudo systemctl enable "${ssh_service}.service"
sudo systemctl start "${ssh_service}.service"

# enable bluetooth
if [[ -e /usr/lib/systemd/system/bluetooth.service ]] ; then
    sudo systemctl enable bluetooth
fi

# disable firewall - if present (endevour)
if [[ -e /usr/lib/systemd/system/firewalld.service ]] ; then
    sudo systemctl stop firewalld
    sudo systemctl disable --now firewalld
fi

echo -e '\n\ninstall complete'
notify 'Applications' 'Install completed'
