#!/bin/bash
# Systemd mounts: SMB, NFS, SSHFS, by label, plus USB auto-mount.
# Run with no args for a menu, or name functions: ./config_mounts.sh fn_sshfs
set -euo pipefail

# Shared SSH key management
function ensure_ssh_key {
    local dest=$1
    local key="$HOME/.ssh/id_ed25519"

    if [[ ! -f "$key" ]]; then
        mkdir -p "$HOME/.ssh"
        chmod 700 "$HOME/.ssh"
        ssh-keygen -t ed25519 -N "" -f "$key"
    fi

    if ! ssh -o BatchMode=yes -o IdentitiesOnly=yes -i "$key" -o ConnectTimeout=5 \
            "$dest" true 2> /dev/null; then
        echo "key not authorised on $dest yet, enter password when prompted:"
        ssh-copy-id -i "$key.pub" "$dest"
    fi
}

# Network mounts are only set up while a link is up. An idle systemd automount
# is still a real entry in the mount table, and file managers (cosmic-files)
# stat every entry when they start: offline, that stat blocks until the doomed
# mount attempt times out and the app never gets to draw its window. The
# dispatcher below removes the automounts when the link drops and re-creates
# them when it comes back.
NETWORK_MOUNT_LIST=/etc/systemd/network-mounts.list
MOUNT_DISPATCHER=/etc/NetworkManager/dispatcher.d/50-network-mounts

# systemd unit name for a mount point (/mnt/media -> mnt-media)
function mount_unit_name {
    systemd-escape --path "$1"
}

function install_network_mount_dispatcher {
    sudo tee "$MOUNT_DISPATCHER" > /dev/null << 'EOF'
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
EOF
    sudo chmod 755 "$MOUNT_DISPATCHER"
    sudo touch "$NETWORK_MOUNT_LIST"
    sudo chmod 644 "$NETWORK_MOUNT_LIST"
}

function register_network_mount {
    local unit=$1
    install_network_mount_dispatcher
    if ! sudo grep -qxF "$unit" "$NETWORK_MOUNT_LIST"; then
        echo "$unit" | sudo tee -a "$NETWORK_MOUNT_LIST" > /dev/null
    fi
}

# Start the automount now, but do not enable it at boot: the dispatcher starts
# it on the next link-up instead, so an offline boot has no network automount
# in the mount table for file managers to trip over.
function start_network_automount {
    local unit=$1
    sudo systemctl daemon-reload
    sudo systemctl disable "$unit" > /dev/null 2>&1 || true
    sudo systemctl start "$unit"
    register_network_mount "$unit"
}

# SMB mount - interactive prompts + systemd units
function add_mount_smb {
    local local_path="$1"
    local remote_path="$2"
    local smb_username="$3"
    local smb_password="$4"
    local use_current_user_ids="$5"

    local smb_path_name=$(mount_unit_name "$local_path")
    echo "Configuring: $local_path as $smb_path_name"

    local id_options=""
    if [ "$use_current_user_ids" = true ]; then
        sudo mkdir -p "$local_path"
        id_options="uid=$(id -u),gid=$(id -g),"
    fi

    sudo mkdir -p /etc/samba
    sudo tee /etc/samba/smbcreds > /dev/null << EOL
username=$smb_username
password=$smb_password
EOL
    sudo chmod 600 /etc/samba/smbcreds

    sudo tee "/etc/systemd/system/$smb_path_name.mount" > /dev/null << EOL
[Unit]
Description=SMB Mount for $local_path
After=network-online.target

[Mount]
What=$remote_path
Where=$local_path
Type=cifs
TimeoutSec=3
ForceUnmount=true
Options=uid=1000,gid=1000,forceuid,forcegid,credentials=/etc/samba/smbcreds,rw,file_mode=0755,dir_mode=0755,iocharset=utf8,_netdev

[Install]
WantedBy=multi-user.target
EOL

    sudo tee "/etc/systemd/system/$smb_path_name.automount" > /dev/null << EOL
[Unit]
Description=Automount for $local_path

[Automount]
Where=$local_path
TimeoutIdleSec=600s

[Install]
WantedBy=multi-user.target
EOL

    start_network_automount "$smb_path_name.automount"
}

# NFS mount
function add_mount_nfs {
    local local_path="$1"
    local host="$2"
    local remote_path="$3"

    local path_name=$(mount_unit_name "$local_path")

    echo "Creating systemd units for: $local_path as $path_name.mount"

    sudo tee /etc/systemd/system/"$path_name".mount > /dev/null << EOL
[Unit]
Description=NFS mount for $path_name
After=network-online.target
Wants=network-online.target

[Mount]
What=$host:$remote_path
Where=$local_path
Type=nfs
Options=_netdev,rw,soft,timeo=14,retrans=2,tcp,exec,nconnect=8,vers=4.2
TimeoutSec=3
ForceUnmount=true

[Install]
WantedBy=multi-user.target
EOL

    sudo tee /etc/systemd/system/"$path_name".automount > /dev/null << EOL
[Unit]
Description=NFS automount for $path_name

[Automount]
Where=$local_path
TimeoutIdleSec=60

[Install]
WantedBy=multi-user.target
EOL

    sudo systemctl daemon-reload
    start_network_automount "$path_name.automount"
}

# Mount by label
function add_mount_label {
    local drive_label="$1"

    sudo tee /etc/systemd/system/mnt-${drive_label}.mount > /dev/null << EOL
[Unit]
Description=automount of ${drive_label}

[Mount]
What=LABEL=${drive_label}
Where=/mnt/${drive_label}/
Options=noauto,nofail
TimeoutSec=2
ForceUnmount=true

[Install]
WantedBy=multi-user.target
EOL

    sudo tee /etc/systemd/system/mnt-${drive_label}.automount > /dev/null << EOL
[Unit]
Description=automount of ${drive_label}

[Automount]
Where=/mnt/${drive_label}/
TimeoutIdleSec=1800

[Install]
WantedBy=multi-user.target
EOL

    sudo systemctl daemon-reload
    sudo systemctl enable mnt-${drive_label}.automount
    sudo systemctl restart mnt-${drive_label}.automount
}

# SSHFS mount
# describe an active (already mounted) filesystem at <path>. An installed
# systemd automount also appears in the mount table, but as "autofs" while it
# is idle and not usable yet, so that entry is filtered out.
function active_mount_at {
    findmnt -n -o TARGET,SOURCE,FSTYPE -M "$1" 2>/dev/null \
        | grep -v '[[:space:]]autofs$' || true
}

# true when an automount (mounted or idle) is configured for <path>
function has_automount_at {
    findmnt -n -o FSTYPE -M "$1" 2>/dev/null | grep -qx autofs
}

function add_mount_sshfs {
    local local_path="$1"
    local user="$2"
    local host="$3"
    local remote_path="$4"

    local uid=$(id -u)
    local gid=$(id -g)

    local path_name=$(mount_unit_name "$local_path")
    echo "Mounting: $local_path as $path_name"

    sudo tee /etc/systemd/system/$path_name.mount > /dev/null << EOL
[Unit]
Description=sshfs mount
Before=remote-fs.target

[Mount]
What=$user@$host:$remote_path
Where=$local_path
Type=fuse.sshfs
Options=_netdev,rw,nosuid,allow_other,uid=$uid,gid=$gid,default_permissions,follow_symlinks,idmap=user,reconnect,ServerAliveInterval=15,ConnectTimeout=5,identityfile=$HOME/.ssh/id_ed25519,IdentitiesOnly=yes,UserKnownHostsFile=$HOME/.ssh/known_hosts,StrictHostKeyChecking=accept-new
TimeoutSec=10
ForceUnmount=true

[Install]
WantedBy=remote-fs.target
WantedBy=multi-user.target
EOL

    sudo tee /etc/systemd/system/$path_name.automount > /dev/null << EOL
[Unit]
Description=sshfs mount

[Automount]
Where=$local_path
TimeoutIdleSec=0

[Install]
WantedBy=multi-user.target
EOL

    sudo systemctl daemon-reload
    start_network_automount "$path_name.automount"
}

# USB auto-mount enable
function fn_usb_enable {
    sudo tee /usr/local/bin/usb-mount.sh > /dev/null << 'EOF'
#!/bin/bash

ACTION=$1
DEVBASE=$2
DEVICE="/dev/${DEVBASE}"
MOUNT_DIR="/mnt"

# See if this drive is already mounted
MOUNT_POINT=$(/bin/mount | /bin/grep ${DEVICE} | /usr/bin/awk '{ print $3 }')

do_mount()
{
    if [[ -n ${MOUNT_POINT} ]]; then
        # Already mounted, exit
        exit 1
    fi
	
    # Get info for this drive: $ID_FS_LABEL, $ID_FS_UUID, and $ID_FS_TYPE
    eval $(/sbin/blkid -o udev ${DEVICE})

    # Figure out a mount point to use
    LABEL=${ID_FS_LABEL}
    if [[ -z "${LABEL}" ]]; then
        LABEL=${DEVBASE}
    elif /bin/grep -q " ${MOUNT_DIR}/${LABEL} " /etc/mtab; then
        # Already in use, make a unique one
        LABEL+="-${DEVBASE}"
    fi
    
    # create dir
    MOUNT_POINT="${MOUNT_DIR}/${LABEL}"
    /bin/mkdir -p ${MOUNT_POINT}
    
    # Global mount options
    # see fstab settings for what can be used here
    OPTS="defaults"
  
    # File system mount options:
    
    # vat = fat32
    if [[ ${ID_FS_TYPE} == "vfat" ]]; then
        OPTS+=",uid=1000,gid=1000"
        #OPTS+=",users,uid=1000,gid=1000,umask=000,shortname=mixed,utf8=1,flush"
    fi
    
    # exfat
    if [[ ${ID_FS_TYPE} == "exfat" ]]; then
        OPTS+=",uid=1000,gid=1000"
    fi
    
    # ext4
    sudo chmod 777 ${MOUNT_POINT}
    
    
    # remove dir on error
    if ! /bin/mount -o ${OPTS} ${DEVICE} ${MOUNT_POINT}; then
        /bin/rmdir ${MOUNT_POINT}
        exit 1
    fi
	
    # send desktop notification to user
    # sudo -u 1000 DISPLAY=:0 DBUS_SESSION_BUS_ADDRESS=unix:path=/run/user/1000/bus notify-send "Device ${DEVICE} mounted at ${MOUNT_POINT}"
}

do_unmount()
{
    if [[ -n ${MOUNT_POINT} ]]; then
        /bin/umount -l ${DEVICE}
    fi

    # Delete all empty dirs in /mount_dir that aren't being used as mount points. 
    for f in ${MOUNT_DIR}/* ; do
        if [[ -n $(/usr/bin/find "$f" -maxdepth 0 -type d -empty) ]]; then
            if ! /bin/grep -q " $f " /etc/mtab; then
                /bin/rmdir "$f"
            fi
        fi
    done
}
case "${ACTION}" in
    add)
        do_mount
        ;;
    remove)
        do_unmount
        ;;
esac
EOF
    sudo chmod +x /usr/local/bin/usb-mount.sh

    sudo tee /etc/systemd/system/usb-mount@.service > /dev/null << EOL
[Unit]
Description=Mount USB Drive %i

[Service]
Type=oneshot
RemainAfterExit=true
ExecStart=/usr/local/bin/usb-mount.sh add %i
ExecStop=/usr/local/bin/usb-mount.sh remove %i
EOL

    sudo tee /etc/udev/rules.d/99-local.rules > /dev/null << EOL
KERNEL=="sd[a-z][0-9]", SUBSYSTEMS=="usb", ACTION=="add", RUN+="/bin/systemctl start usb-mount@%k.service"
KERNEL=="sd[a-z][0-9]", SUBSYSTEMS=="usb", ACTION=="remove", RUN+="/bin/systemctl stop usb-mount@%k.service"
EOL

    sudo udevadm control --reload-rules
    sudo systemctl daemon-reload

    echo "Mount service installed"
}

# USB auto-mount disable
function fn_usb_disable {
    sudo systemctl stop usb-mount@*.service
    sudo systemctl disable usb-mount@.service
    sudo rm /etc/systemd/system/usb-mount@.service
    sudo rm /etc/udev/rules.d/99-local.rules
    sudo systemctl daemon-reload
    sudo udevadm control --reload-rules
}

# Main menu
function main {
    if [[ $# -ne 0 ]]; then
        for var in "$@"; do
            $var
        done
        exit 0
    fi

    while true; do
        read -n 1 -p "
        mounts
        ===================
        s) SMB mount
        n) NFS mount
        l) Mount by label
        f) SSHFS mount
        g) Gate existing network mounts (offline-safe)
        u) USB auto-mount enable
        d) USB auto-mount disable

        *) Any key to exit
        :" ans;
        reset
        case $ans in
            s) fn_smb ;;
            n) fn_nfs ;;
            l) fn_label ;;
            f) fn_sshfs ;;
            g) fn_gate_existing ;;
            u) fn_usb_enable ;;
            d) fn_usb_disable ;;
            *) exit 0 ;;
        esac
    done
}

function fn_smb {
    read -p "Enter host (e.g., media.lan): " remote_host
    read -p "Enter remote path on NAS (e.g., /media): " remote_dir
    read -p "Enter local mount point (e.g., /mnt/media): " local_path
    read -p "Enter smb username: " smb_user
    read -s -p "Enter smb password: " smb_pass
    echo ""
    local remote_dir_clean=$(echo "$remote_dir" | sed 's|^/||')
    local full_remote_path="//$remote_host/$remote_dir_clean"
    add_mount_smb "$local_path" "$full_remote_path" "$smb_user" "$smb_pass" true
    echo "--- Current Automounts ---"
    systemctl list-units --type=automount --state=active
}

function fn_nfs {
    echo "Enter NFS host (e.g., media.lan or ip):"
    read remote_host
    echo "Enter remote path on NAS (e.g., /mnt):"
    read remote_path
    echo "Enter local mount point (e.g., /mnt/nas):"
    read local_path
    add_mount_nfs "$local_path" "$remote_host" "$remote_path"
    echo "--- Current Automounts ---"
    systemctl list-units --type=automount --state=active
    findmnt -t nfs,nfs4
}

function fn_label {
    echo "Enter drive label to automount: "
    read -r drive_label || true
    if [[ -z "${drive_label}" ]]; then
        echo "No label entered, aborting"
        return 1
    fi
    add_mount_label "$drive_label"
}

function fn_sshfs {
    echo "Enter sftp user: "
    read remote_user
    echo "Enter sftp host eg host.lan: "
    read remote_host
    ensure_ssh_key "$remote_user@$remote_host"
    echo "Enter sftp path eg: /home/s/dir: "
    read remote_path
    echo "Enter local path eg: ${HOME}/path: "
    read local_path
    add_mount_sshfs "$local_path" "$remote_user" "$remote_host" "$remote_path"
    echo "--- Current Automounts ---"
    systemctl list-units --type=automount
    systemctl list-units --type=mount
}

# Adopt network automounts installed before the dispatcher existed: register
# them and stop them being set up at boot, so an offline boot has no automount
# in the mount table.
function fn_gate_existing {
    local found=false
    local unit_dir=${SYSTEMD_UNIT_DIR:-/etc/systemd/system}
    local unit_file unit mount_file
    local -a gated=()
    for unit_file in "$unit_dir"/*.automount; do
        [[ -e "$unit_file" ]] || continue
        unit=$(basename "$unit_file")
        mount_file="${unit_file%.automount}.mount"
        [[ -r "$mount_file" ]] || continue
        grep -qE '^Type=(nfs|cifs|fuse\.sshfs)$' "$mount_file" || continue
        echo "gating: $unit"
        sudo systemctl disable "$unit" > /dev/null 2>&1 || true
        register_network_mount "$unit"
        gated+=("$unit")
        found=true
    done
    if [[ "$found" != true ]]; then
        echo "network automounts found: none in $unit_dir"
        return 0
    fi
    sudo systemctl daemon-reload
    # already offline: drop the live automounts now instead of waiting for the
    # next link-down event
    if command -v nmcli > /dev/null 2>&1; then
        local devices
        if devices=$(nmcli -t -f DEVICE,STATE device status 2> /dev/null) \
                && ! grep -qE '^[^:]+:connected$' <<< "$devices"; then
            sudo systemctl stop --no-block "${gated[@]}"
        fi
    fi
    echo "network automounts now follow the link state (dispatcher installed)"
}

main "$@"
