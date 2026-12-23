#!/bin/bash
# Install RetroArch on Fedora.
set -euo pipefail

echo "installing..."
sudo dnf install -y retroarch retroarch-assets

echo "Complete."
