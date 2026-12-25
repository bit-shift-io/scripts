#!/bin/bash
# Install the Zed editor on Fedora (user-local, into ~/.local).
set -euo pipefail

echo "installing dependencies..."
sudo dnf install -y curl vulkan-loader mesa-vulkan-drivers

echo "installing zed..."
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
curl -fsSL https://zed.dev/install.sh -o "$tmp/install.sh"
sh "$tmp/install.sh"

# Zed installs to ~/.local/bin; make sure it's on PATH
if ! grep -q '.local/bin' "$HOME/.bashrc" 2>/dev/null; then
    echo 'export PATH="$HOME/.local/bin:$PATH"' >> "$HOME/.bashrc"
fi

echo "Complete. Run 'zed' (open a new shell if it's not found)."
