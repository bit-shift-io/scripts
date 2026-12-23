#!/bin/bash
# Install office apps on Fedora: LibreOffice and printing support (CUPS, PDF printer).
set -euo pipefail

echo "installing..."
sudo dnf install -y libreoffice cups cups-pdf system-config-printer avahi
sudo systemctl enable --now cups.service

echo "Complete."
