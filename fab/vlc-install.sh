#!/bin/bash
# Install VLC on Fedora with full codec support (H.265/HEVC etc.), by
# swapping Fedora's patent-stripped ffmpeg-free for RPM Fusion's ffmpeg.
# Needed for DJI / fpvDROID recordings, which are H.265.
set -euo pipefail

if ! grep -qx 'ID=fedora' /etc/os-release 2>/dev/null; then
    echo "Error: This script is designed for Fedora only." >&2
    exit 1
fi

if ! rpm -q rpmfusion-free-release >/dev/null 2>&1; then
    echo "RPM Fusion not found, setting up repos..."
    bash "$(dirname "${BASH_SOURCE[0]}")/fedora-repos.sh"
fi

# Do the codec swap before installing VLC, so VLC is linked against the
# full ffmpeg libraries rather than pulling in the -free ones.
echo "installing full ffmpeg codecs..."
if rpm -q ffmpeg >/dev/null 2>&1; then
    echo "full ffmpeg already installed, skipping."
elif rpm -q ffmpeg-free >/dev/null 2>&1; then
    sudo dnf swap -y ffmpeg-free ffmpeg --allowerasing
else
    sudo dnf install -y ffmpeg --allowerasing
fi

echo "installing vlc..."
sudo dnf install -y vlc

echo "Complete. Open H.265 files with 'vlc <file>' or from the app menu."
