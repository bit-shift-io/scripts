#!/bin/bash
# Install Steam on Fedora (from RPM Fusion nonfree).
set -euo pipefail

if ! rpm -q rpmfusion-nonfree-release >/dev/null 2>&1; then
    echo "RPM Fusion nonfree not found, setting up repos..."
    bash "$(dirname "${BASH_SOURCE[0]}")/fedora-repos.sh"
fi

echo "installing steam..."
sudo dnf install -y steam

echo "Complete. Launch Steam from the app menu or run 'steam'."
