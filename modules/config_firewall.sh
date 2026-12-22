#!/usr/bin/env bash

# Open local service ports to the LAN only, using firewalld (Fedora) or ufw (CachyOS)
#
# KDE Connect on CachyOS:
# https://www.reddit.com/r/cachyos/comments/1rta90c/kde_connect_phone_and_laptop_not_connecting/

set -euo pipefail

# Override for another network: LAN=10.0.0.0/24 ./config_firewall.sh
LAN="${LAN:-192.168.1.0/24}"

PORTS=(
    1714-1764/udp # KDE Connect
    1714-1764/tcp # KDE Connect
    1880/tcp      # Node red home
    9129/tcp      # Pacoloco
    22/tcp        # ssh
    8080/tcp      # llama-server
    4096/tcp      # opencode serve
    49374/tcp     # opencode background service
    8000/tcp      # ttyd terminal
    3000/tcp      # krust
    2000/tcp      # tally
)

if systemctl is-active --quiet firewalld; then
    add=()
    remove=()
    for port in "${PORTS[@]}"; do
        add+=("--add-rich-rule=rule family=\"ipv4\" source address=\"$LAN\" port port=\"${port%/*}\" protocol=\"${port#*/}\" accept")
        remove+=("--remove-port=$port") # open-to-anyone rules from earlier runs
    done
    sudo firewall-cmd --permanent "${add[@]}"
    sudo firewall-cmd --permanent "${remove[@]}"
    sudo firewall-cmd --permanent --remove-service=ssh # on by default in Fedora, open to anyone
    sudo firewall-cmd --reload
elif command -v ufw >/dev/null; then
    for port in "${PORTS[@]}"; do
        number=${port%/*}
        number=${number/-/:} # ufw writes ranges as 1714:1764
        sudo ufw allow from "$LAN" to any port "$number" proto "${port#*/}"
        sudo ufw delete allow "$number/${port#*/}" # open-to-anyone rule from earlier runs
    done
    sudo ufw delete allow ssh # open-to-anyone rule from earlier runs
    sudo ufw reload
else
    echo "No supported firewall: firewalld is not running and ufw is not installed" >&2
    exit 1
fi

echo "Done!"
