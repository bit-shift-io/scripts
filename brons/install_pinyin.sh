#!/bin/bash
# Install Chinese (pinyin) input and fonts on Fedora using fcitx5.
set -euo pipefail

echo "installing..."
sudo dnf install -y \
  adobe-source-han-sans-cn-fonts adobe-source-han-serif-cn-fonts \
  fcitx5 fcitx5-gtk fcitx5-qt fcitx5-configtool fcitx5-chinese-addons

echo "Complete. Log out and in, then add Pinyin in fcitx5-configtool."
