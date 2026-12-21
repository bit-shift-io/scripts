#!/bin/bash
# NetworkManager dispatcher hook, installed by config_mounts.sh as
# /etc/NetworkManager/dispatcher.d/50-network-mounts
#
# Network mounts (NFS/CIFS/sshfs) are only set up while a link is up. An idle
# systemd automount is still a real entry in the mount table, and file managers
# (cosmic-files) stat every entry when they start. With no network that stat
# blocks until the doomed mount attempt times out, so the app never gets to
# draw its window. Dropping the automounts when the link goes down keeps them
# out of the mount table entirely; starting them on link-up makes them work as
# usual again.

LIST=${NETWORK_MOUNT_LIST:-/etc/systemd/network-mounts.list}

[[ -r "$LIST" ]] || exit 0

IFACE=$1
ACTION=$2

# ignore local and virtual interfaces
case "$IFACE" in
    lo|veth*|docker*|virbr*|br-*|tun*|tap*|wg*|tailscale*) exit 0 ;;
esac

mapfile -t units < <(grep -vE '^[[:space:]]*(#|$)' "$LIST")
(( ${#units[@]} )) || exit 0

case "$ACTION" in
    up|dhcp4-change|dhcp6-change|vpn-up)
        systemctl start --no-block "${units[@]}"
        ;;
    down|vpn-down)
        # another interface may still be connected (wifi + ethernet)
        if nmcli -t -f DEVICE,STATE device status 2> /dev/null \
                | grep -qE '^[^:]+:connected$'; then
            exit 0
        fi
        systemctl stop --no-block "${units[@]}"
        ;;
esac

exit 0
