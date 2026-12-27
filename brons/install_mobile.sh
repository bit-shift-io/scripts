#!/bin/bash
# Install OpenCode on the Denial WM phone (Arch Linux).
set -euo pipefail

echo "installing..."
if sudo pacman -Syu --needed --noconfirm opencode; then
  :
else
  # not in the repos for this arch/mirror, use the official installer instead
  curl -fsSL https://opencode.ai/install | bash
fi

echo "Complete."
