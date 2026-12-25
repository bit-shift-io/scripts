#!/bin/bash
# Install git on Fedora.
set -euo pipefail

echo "installing git..."
sudo dnf install -y git

echo "Complete. $(git --version)"
