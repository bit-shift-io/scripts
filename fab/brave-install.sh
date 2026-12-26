#!/bin/bash
# Install the Brave browser on Fedora from Brave's rpm repo.
# Used mainly for the Betaflight web configurator (app.betaflight.com), which
# needs a Chromium browser for Web Serial / WebUSB. Also sets up USB access
# to flight controllers and adds a "Betaflight" app launcher.
set -euo pipefail

BRAVE_REPO_URL="https://brave-browser-rpm-release.s3.brave.com/brave-browser.repo"
BETAFLIGHT_URL="https://app.betaflight.com"
UDEV_RULE="/etc/udev/rules.d/45-betaflight.rules"

if ! grep -qx 'ID=fedora' /etc/os-release 2>/dev/null; then
    echo "Error: This script is designed for Fedora only." >&2
    exit 1
fi

echo "adding brave repo..."
sudo dnf install -y dnf-plugins-core
sudo dnf config-manager addrepo --overwrite --from-repofile="$BRAVE_REPO_URL"

echo "installing brave..."
sudo dnf install -y brave-browser

# Flight controllers show up as /dev/ttyACM* (owned by 'dialout'), and in
# bootloader mode as an STM32/AT32 DFU device. uaccess gives the logged-in
# user access straight away; ID_MM_DEVICE_IGNORE stops ModemManager from
# grabbing the serial port and blocking the configurator.
echo "adding flight controller udev rules..."
sudo tee "$UDEV_RULE" > /dev/null << 'EOL'
# STM32 virtual COM port + DFU bootloader
ATTRS{idVendor}=="0483", ATTRS{idProduct}=="5740", ENV{ID_MM_DEVICE_IGNORE}="1", TAG+="uaccess"
ATTRS{idVendor}=="0483", ATTRS{idProduct}=="df11", TAG+="uaccess"
# AT32 virtual COM port + DFU bootloader
ATTRS{idVendor}=="2e3c", ATTRS{idProduct}=="5740", ENV{ID_MM_DEVICE_IGNORE}="1", TAG+="uaccess"
ATTRS{idVendor}=="2e3c", ATTRS{idProduct}=="df11", TAG+="uaccess"
EOL
sudo udevadm control --reload-rules
sudo udevadm trigger

# Fallback for flight controllers using other USB-serial chips.
if ! id -nG "$USER" | grep -qw dialout; then
    echo "Adding $USER to the 'dialout' group..."
    sudo usermod -aG dialout "$USER"
    echo "Note: log out and back in (or reboot) for the group change to apply."
fi

echo "creating betaflight launcher..."
APPS_DIR="$HOME/.local/share/applications"
mkdir -p "$APPS_DIR"
tee "$APPS_DIR/betaflight.desktop" > /dev/null << EOL
[Desktop Entry]
Type=Application
Name=Betaflight
Comment=Betaflight Configurator (in Brave)
Exec=brave-browser --app=${BETAFLIGHT_URL}
Icon=brave-browser
Terminal=false
Categories=Utility;
EOL
update-desktop-database "$APPS_DIR" 2> /dev/null || true

echo "Complete. Launch 'Betaflight' from the app menu, or run 'brave-browser'."
