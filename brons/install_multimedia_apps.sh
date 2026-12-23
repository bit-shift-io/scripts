#!/bin/bash
# Install media creation apps on Fedora.
# HandBrake comes from RPM Fusion free (see fab/fedora-repos.sh).
set -euo pipefail

echo "installing..."
sudo dnf install -y blender audacity krita obs-studio inkscape HandBrake-gui

echo "Complete."
