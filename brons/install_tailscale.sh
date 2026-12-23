#!/bin/bash
# Install Tailscale on Fedora, join the tailnet and set the current user as operator.
set -euo pipefail

echo "installing..."
sudo dnf install -y tailscale
sudo systemctl enable --now tailscaled

sudo tailscale up --accept-routes
sudo tailscale set --operator="$USER"

echo "Complete."
