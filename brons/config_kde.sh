#!/bin/bash
# KDE setup on Fedora: extra apps, fullscreen spaces script, and a
# "Run in Yakuake" right-click action.
set -euo pipefail

echo "installing..."
sudo dnf install -y kde-partitionmanager skanlite filelight kio-extras plasma-browser-integration \
  isoimagewriter okular skanpage krdc krdp yakuake qt6-qttools

# kde fullscreen spaces
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
git clone https://github.com/geodro/kde-fullscreen-spaces.git "$tmp/kde-fullscreen-spaces"
(cd "$tmp/kde-fullscreen-spaces" && ./install.sh)

# yakuake: "Run in Yakuake" service menu
mkdir -p "$HOME/.local/share/kio/servicemenus"
tee "$HOME/.local/share/kio/servicemenus/yakuake_run.desktop" > /dev/null << 'EOL'
[Desktop Entry]
Type=Service
X-KDE-ServiceTypes=KonqPopupMenu/Plugin
MimeType=application/x-executable;
Actions=runInYakuake;
X-KDE-AuthorizeAction=shell_access

[Desktop Action runInYakuake]
Name=Run in Yakuake
Icon=yakuake
Exec=sh -c "qdbus-qt6 org.kde.yakuake /yakuake/window toggleWindowState && qdbus-qt6 org.kde.yakuake /yakuake/sessions runCommand 'clear && %f'"
EOL
chmod +x "$HOME/.local/share/kio/servicemenus/yakuake_run.desktop"
kbuildsycoca6 --noincremental

echo "Complete."
