#!/bin/bash
# Create /swapfile (btrfs-safe) and enable it as a systemd swap unit.
set -euo pipefail

SWAPFILE=/swapfile
UNIT=swapfile.swap # systemd names swap units after the path

read -rp "How much swap in GB (eg 16 = 16GB): " swap_size

sudo swapoff -a

# btrfs: no CoW and no compression on the swapfile
sudo truncate -s 0 "$SWAPFILE"
sudo chattr +C "$SWAPFILE" 2> /dev/null || true
if command -v btrfs > /dev/null; then
  sudo btrfs property set "$SWAPFILE" compression none || true
fi

sudo fallocate -l "${swap_size}G" "$SWAPFILE"
sudo chmod 0600 "$SWAPFILE"
sudo mkswap "$SWAPFILE"
sudo swapon "$SWAPFILE"

sudo tee "/etc/systemd/system/$UNIT" > /dev/null << EOL
[Unit]
Description=mount swap

[Swap]
What=$SWAPFILE

[Install]
WantedBy=multi-user.target
EOL

sudo systemctl daemon-reload
sudo systemctl enable "$UNIT"

free -m
echo "Complete."
