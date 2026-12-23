#!/bin/bash
# Install GPU/fan control tools on Fedora (LACT from COPR, CoreCtrl).
# coolercontrol was Arch-only (AUR) in the old script and is skipped here.
set -euo pipefail

echo "installing..."
sudo dnf copr enable -y ilyaz/LACT
sudo dnf install -y lact corectrl

echo "Complete."
