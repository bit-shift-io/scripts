#!/bin/bash
set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/../util.sh"

CEC_TARGET="${CEC_TARGET:-0}"
SCRIPT_PATH="$(readlink -f "$(dirname "${BASH_SOURCE[0]}")/cosmic-cec-watch.sh")"


echo "installing..."
"$UTIL" -i swayidle libcec

# Serial access to the Pulse-Eight adapter (/dev/ttyACM*).
# Done here so the service itself never needs sudo.
if ! id -nG "$USER" | grep -qw dialout; then
  echo "Adding $USER to the 'dialout' group..."
  sudo usermod -aG dialout "$USER"
  echo "Note: log out and back in (or reboot) for the group change to apply."
fi

chmod +x "$SCRIPT_PATH"


echo "cosmic-cec-watch config..."

mkdir -p $HOME/.config/systemd/user/

tee $HOME/.config/systemd/user/cosmic-cec-watch.service > /dev/null << EOL

[Unit]
Description=Turn the TV off/on over HDMI-CEC when the session goes idle
# Needs the Wayland session, so tie it to the graphical session
PartOf=graphical-session.target
After=graphical-session.target
Requisite=graphical-session.target

[Service]
Environment="CEC_TARGET=${CEC_TARGET}"
ExecStart=${SCRIPT_PATH}
Restart=on-failure
RestartSec=5

[Install]
WantedBy=graphical-session.target

EOL

# Restart the watcher whenever the timeout is changed in COSMIC Settings
tee $HOME/.config/systemd/user/cosmic-cec-watch.path > /dev/null << EOL

[Unit]
Description=Restart cosmic-cec-watch when the COSMIC screen-off setting changes

[Path]
PathChanged=%h/.config/cosmic/com.system76.CosmicIdle/v1/screen_off_time
Unit=cosmic-cec-restart.service

[Install]
WantedBy=default.target

EOL

tee $HOME/.config/systemd/user/cosmic-cec-restart.service > /dev/null << EOL

[Unit]
Description=Restart cosmic-cec-watch

[Service]
Type=oneshot
ExecStart=systemctl --user restart cosmic-cec-watch.service

EOL

systemctl --user daemon-reload
systemctl --user enable --now cosmic-cec-watch.path
systemctl --user enable cosmic-cec-watch.service
systemctl --user restart cosmic-cec-watch.service || echo "Not started now (no graphical session?) - it will start at next login."

echo "Complete"
