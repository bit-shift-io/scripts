#!/bin/bash
# Let an Android phone plugged in over USB show up as a drive in COSMIC Files.
# Fedora ships without MTP support for the file manager, so plugging in a phone
# set to "File transfer" does nothing until these are installed:
#   gvfs-mtp     - MTP backend for gvfs/gio (what COSMIC Files uses)
#   gvfs-gphoto2 - PTP backend, for when the phone is set to "Transfer photos"
#   libmtp       - MTP library + udev rules that recognise phones
#   jmtpfs       - command-line fallback: mount the phone as a normal folder
set -euo pipefail

if ! grep -qx 'ID=fedora' /etc/os-release 2>/dev/null; then
    echo "Error: This script is designed for Fedora only." >&2
    exit 1
fi

echo "installing mtp support..."
sudo dnf install -y gvfs-mtp gvfs-gphoto2 libmtp jmtpfs

# Pick up libmtp's udev rules for a phone that's already plugged in.
sudo udevadm control --reload-rules
sudo udevadm trigger --subsystem-match=usb

# The gvfs volume monitors start with the session, so a newly installed MTP
# monitor isn't running yet. Restart gvfs so no logout is needed.
echo "restarting gvfs..."
systemctl --user restart gvfs-daemon.service 2>/dev/null || true
pkill -u "$USER" -f gvfs-mtp-volume-monitor 2>/dev/null || true
pkill -u "$USER" -f gvfs-gphoto2-volume-monitor 2>/dev/null || true

echo "Complete. Plug in the phone, unlock it, and choose 'File transfer' in the"
echo "USB notification. It should appear in COSMIC Files' sidebar."
echo "If it doesn't, replug it or log out and back in."
echo "Command-line fallback: mkdir -p ~/phone && jmtpfs ~/phone  (unmount: fusermount -u ~/phone)"
