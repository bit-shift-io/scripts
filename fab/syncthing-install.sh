#!/bin/bash
set -euo pipefail

echo "installing..."
sudo dnf install -y syncthing


echo "syncthing config..."

mkdir -p $HOME/.config/systemd/user/

tee $HOME/.config/systemd/user/syncthing.service > /dev/null << EOL

[Unit]
Description=Syncthing - Open Source Continuous File Synchronization
Documentation=man:syncthing(1)
StartLimitIntervalSec=60
StartLimitBurst=4

[Service]
Environment="STLOGFORMATTIMESTAMP="
Environment="STLOGFORMATLEVELSTRING=false"
Environment="STLOGFORMATLEVELSYSLOG=true"
ExecStart=/usr/bin/syncthing serve --no-browser --no-restart
Restart=on-failure
RestartSec=1
SuccessExitStatus=3 4
RestartForceExitStatus=3 4

# Hardening
SystemCallArchitectures=native
MemoryDenyWriteExecute=true
NoNewPrivileges=true

# Elevated permissions to sync ownership (disabled by default),
# see https://docs.syncthing.net/advanced/folder-sync-ownership
#AmbientCapabilities=CAP_CHOWN CAP_FOWNER

[Install]
WantedBy=default.target

EOL

systemctl --user enable syncthing.service
systemctl --user start syncthing.service

echo "Complete"
echo ""
echo "NOTE: If Syncthing was previously installed on this server, restore its state"
echo "from backup into ~/.local/state/syncthing/ (stop the service first):"
echo "  systemctl --user stop syncthing.service"
echo "  # restore backup into ~/.local/state/syncthing/"
echo "  systemctl --user start syncthing.service"
