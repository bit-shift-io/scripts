#!/bin/bash
# Install KDE Connect on Fedora, to pair an Android phone over wifi for
# notifications, clipboard sharing, file sending and media control.
# The phone needs the KDE Connect app (Play Store / F-Droid) and must be on
# the same network.
set -euo pipefail

if ! grep -qx 'ID=fedora' /etc/os-release 2>/dev/null; then
    echo "Error: This script is designed for Fedora only." >&2
    exit 1
fi

echo "installing kde connect..."
sudo dnf install -y kde-connect

# KDE Connect discovers and talks to the phone on ports 1714-1764 tcp/udp.
# firewalld ships a 'kdeconnect' service for exactly these ports.
if systemctl is-active --quiet firewalld; then
    echo "opening firewall ports..."
    sudo firewall-cmd --permanent --add-service=kdeconnect
    sudo firewall-cmd --reload
fi

# Start the daemon now (it's D-Bus activated) rather than waiting for a relogin.
echo "starting kde connect daemon..."
kdeconnect-cli --refresh > /dev/null 2>&1 || true

echo "Complete. Install the KDE Connect app on the phone, then pair from the"
echo "phone or by opening 'KDE Connect' from the app menu."
echo "List devices with: kdeconnect-cli --list-available"
