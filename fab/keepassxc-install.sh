#!/bin/bash
# Install KeePassXC on Fedora.
set -euo pipefail

echo "installing keepassxc..."
sudo dnf install -y keepassxc

echo "Complete. Run 'keepassxc' or launch it from the app menu."
