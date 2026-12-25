#!/bin/bash
# Set up the extra Fedora repositories (RPM Fusion free + nonfree).
# Standalone: needs nothing but dnf.
set -euo pipefail

if ! grep -qx 'ID=fedora' /etc/os-release 2>/dev/null; then
    echo "Error: This script is designed for Fedora only." >&2
    exit 1
fi

fedora_ver=$(rpm -E %fedora)

echo "Installing RPM Fusion (free + nonfree) for Fedora ${fedora_ver}..."
sudo dnf install -y \
    "https://mirrors.rpmfusion.org/free/fedora/rpmfusion-free-release-${fedora_ver}.noarch.rpm" \
    "https://mirrors.rpmfusion.org/nonfree/fedora/rpmfusion-nonfree-release-${fedora_ver}.noarch.rpm"

# Import the RPM Fusion GPG keys. Ask the installed package where its keys
# are: Fedora 45 moved them from /etc/pki/rpm-gpg to /usr/share/pki/rpm-gpg.
for key in free nonfree; do
    keyfile=$(rpm -ql "rpmfusion-${key}-release" 2>/dev/null \
        | grep -E "/RPM-GPG-KEY-rpmfusion-${key}-fedora-${fedora_ver}$" \
        | head -1 || true)
    if [[ -n "${keyfile}" ]]; then
        sudo rpm --import "${keyfile}" || echo "warning: could not import ${keyfile}" >&2
    else
        echo "warning: RPM Fusion ${key} key not found for Fedora ${fedora_ver}" >&2
    fi
done

sudo dnf config-manager setopt rpmfusion-nonfree.enabled=1

echo "Repositories configured."
