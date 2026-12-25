#!/bin/bash
# Install Claude Code on Fedora from Anthropic's rpm repo, plus the
# dependencies its Bash sandbox needs on Linux (bubblewrap + socat).
set -euo pipefail

REPO_FILE="/etc/yum.repos.d/claude-code.repo"

if ! grep -qx 'ID=fedora' /etc/os-release 2>/dev/null; then
    echo "Error: This script is designed for Fedora only." >&2
    exit 1
fi

echo "adding anthropic repo..."
sudo tee "$REPO_FILE" > /dev/null << EOL
[claude-code]
name=Claude Code
baseurl=https://downloads.claude.ai/claude-code/rpm/stable
enabled=1
gpgcheck=1
gpgkey=https://downloads.claude.ai/keys/claude-code.asc
EOL

echo "installing claude code and sandbox dependencies..."
sudo dnf install -y claude-code bubblewrap socat

echo "Complete. Run 'claude', then '/sandbox' inside it to turn on the sandbox."
