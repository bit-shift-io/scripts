#!/bin/bash

function main {
    # loop args
    if [[ $# -ne 0 ]] ; then
        for var in "$@" ; do
            $var
        done
        exit 1
    fi

    # menu
    while true; do
    read -n 1 -p "
    server tools
    ===================
    1) Podman Install - Arch
    2) Podman Install - Debian/Armbian/DietPi
    3) Podman Install - Fedora
    i) Podman Install - auto detect
    r) Remove All Containers
    b) Backup podman folder
    u) Update containers
    x) Update containers (root)
    p) Pipe Service
    w) WAN Watchdog Service
    *) Any key to exit
    :" ans;
    reset
    case $ans in
        1) fn_install_arch ;;
        2) fn_install_debian ;;
        3) fn_install_fedora ;;
        i) fn_install_detect ;;
        r) fn_remove_all ;;
        b) fn_backup ;;
        u) fn_update ;;
        x) fn_update_root ;;
        p) fn_pipe ;;
        w) fn_watchdog_wan ;;
        *) $SHELL ;;
    esac
    done
}

function fn_watchdog_wan {

    # Quotes around 'EOL' -> keeps $vars intact inside the generated script!
    sudo tee /usr/local/bin/wan-watchdog.sh > /dev/null << 'EOL'
#!/usr/bin/env bash
set -euo pipefail

STATE_FILE="/tmp/wg_wan_state"
PING_TARGETS=("1.1.1.1" "8.8.8.8")
SERVICE_NAME="tailscale.service"

# Function to test WAN connectivity
check_internet() {
    for target in "${PING_TARGETS[@]}"; do
        if ping -c 1 -W 2 "$target" > /dev/null 2>&1; then
            return 0
        fi
    done
    return 1
}

# Fetch previous state (default to "online" if state file doesn't exist yet)
LAST_STATE="online"
if [[ -f "$STATE_FILE" ]]; then
    LAST_STATE=$(cat "$STATE_FILE")
fi

if check_internet; then
    CURRENT_STATE="online"
    # State transition: OFFLINE -> ONLINE
    if [[ "$LAST_STATE" == "offline" ]]; then
        echo "[$(date)] WAN recovered. Restarting ${SERVICE_NAME}..."
        # Use systemctl --user if running rootless
        systemctl restart "$SERVICE_NAME"
    fi
else
    CURRENT_STATE="offline"
    if [[ "$LAST_STATE" == "online" ]]; then
        echo "[$(date)] WAN connection lost. Marking as offline."
    fi
fi

# Save current state for the next execution cycle
echo "$CURRENT_STATE" > "$STATE_FILE"
EOL

sudo chmod +x /usr/local/bin/wan-watchdog.sh

# systemd service
sudo tee /etc/systemd/system/wan-watchdog.service > /dev/null << EOL
[Unit]
Description=WAN State Change Watchdog
After=network.target

[Service]
Type=oneshot
ExecStart=/usr/local/bin/wan-watchdog.sh
EOL


# systemd timer
sudo tee /etc/systemd/system/wan-watchdog.timer > /dev/null << EOL
[Unit]
Description=Run WAN Watchdog

[Timer]
OnBootSec=30s
OnUnitActiveSec=15s
AccuracySec=1s

[Install]
WantedBy=timers.target
EOL

sudo systemctl daemon-reload
sudo systemctl enable --now wan-watchdog.timer
sudo systemctl start wan-watchdog.service

# status
systemctl list-timers wan-watchdog.timer
echo "current status: "
cat /tmp/wg_wan_state
sudo journalctl -u wan-watchdog.service

echo "done!"
}

function fn_update_root {
    echo "Pulling latest images for all running containers..."
    echo

    # 2. Capture the root container list into a variable first
    # This prevents 'sudo' from getting stuck in a pipe
    local container_data
    container_data=$(sudo podman ps --format "{{.Names}}|{{.Image}}")
    if [[ -z "$container_data" ]]; then
        echo "No running root containers found."
        return 0
    fi
    echo "Containers found. Starting updates..."
    echo "--------------------------------------"

    # 3. Loop through the captured list
    for entry in $container_data; do
        # Split name and image by the '|' character
        local cname="${entry%|*}"
        local img="${entry#*|}"

        # Skip if it's an infra container
        if sudo podman inspect "$cname" --format '{{.IsInfra}}' 2>/dev/null | grep -q 'true'; then
            continue
        fi

        echo "Updating Root Container: $cname"

        # Pull latest image
        sudo podman pull --quiet "$img"

        # Handle systemd service
        local unit_base="${cname#systemd-}"
        echo "Stopping system service: $unit_base"
        sudo systemctl stop "$unit_base"

        # FORCE remove the container (-f is critical here)
        echo "Removing container: $cname"
        sudo podman rm -f "$cname"

        # Restart service
        echo "Starting system service: $unit_base"
        sudo systemctl start "$unit_base"

        echo "Finished $unit_base"
        echo "--------------------------------------"
    done

    echo "All root containers processed."
}


function fn_pipe {
    # pipe
    mkdir $HOME/Containers/pipe
    mkfifo $HOME/Containers/pipe/pipe_in
    mkfifo $HOME/Containers/pipe/pipe_out

# create script
sudo tee $HOME/Containers/pipe/start_pipe.sh > /dev/null << EOL
#!/bin/bash
while true; do eval "\$(cat pipe_in)" > pipe_out; done
EOL

# mount as /pipe in docker
sudo tee $HOME/Containers/pipe/run.sh > /dev/null << EOL
#!/bin/bash

# Get the directory this script is in
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# Paths relative to the script directory
PIPE_IN="$SCRIPT_DIR/pipe_in"
PIPE_OUT="$SCRIPT_DIR/pipe_out"

# Show script directory
echo "$SCRIPT_DIR"

# Echo arguments
echo "$@"

# Send to pipe_in
echo "$@" > "$PIPE_IN"

# Read from pipe_out
cat "$PIPE_OUT"
EOL

    sudo chmod +x $HOME/Containers/pipe/start_pipe.sh
    sudo chmod +x $HOME/Containers/pipe/run.sh

    # create service
sudo tee /etc/systemd/system/pipe.service > /dev/null << EOL
    [Unit]
    Description=container pipe
    After=sound.target

    [Service]
    ExecStart=$HOME/Containers/pipe/start_pipe.sh
    WorkingDirectory=$HOME/Containers/pipe/
    StandardOutput=inherit
    StandardError=inherit
    Restart=always
    User=$USER
    Environment="PULSE_RUNTIME_PATH=/run/user/1000/pulse/"

    [Install]
    WantedBy=default.target
EOL

    sudo systemctl reset-failed pipe
    sudo systemctl enable pipe
    sudo systemctl start --now pipe
    systemctl status pipe.service
}


function fn_update {
    echo "Pulling latest images for all running containers..."
    echo

    # Get all running container names and their images
    while read -r cname img; do
        # Skip containers with no image (e.g., infra containers)
        if [[ -z "$img" ]]; then
            echo "Skipping container '$cname' (no image; likely infra)"
            echo
            continue
        fi

        # Skip if it's an infra container
        if podman inspect "$cname" --format '{{.IsInfra}}' 2>/dev/null | grep -q 'true'; then
            echo "Skipping infra container '$cname'"
            echo
            continue
        fi

        echo "Processing container: $cname with image: $img"

        # Pull latest image
        podman pull --quiet "$img"

        # Stop the container's systemd service by removing systemd- prefix if present
        unit_base="${cname#systemd-}"
        echo "Stopping systemd service: $unit_base"
        systemctl --user stop "$unit_base"

        # Force remove the container
        echo "Removing container: $cname"
        podman rm -f "$cname"

        # Start the systemd service to recreate the container from updated image
        echo "Starting systemd service: $unit_base"
        systemctl --user start "$unit_base"

        echo "Updated and restarted $unit_base"
        echo
    done < <(podman ps --format "{{.Names}} {{.Image}}")

    echo "All running containers have been force updated."
}



function fn_backup {
    echo "backup docker folder..."
    hostname=$(hostname)
    archive=$HOME/Backups/podman-${hostname}.tar.gz
    backup=$HOME/Containers

    #echo "listing containers"
    #containers=$(docker container list -qa)
    #echo $containers

    mkdir $HOME/Backups

    echo "stop containers"
    podman pause --all

    echo "create backup..."
    echo ${archive}
    sudo tar -czvf "${archive}" "${backup}" > /dev/null

    echo "restart containers"
    podman unpause --all

    echo "done!"
}


function fn_install_debian {
    # dietpit doesnt have dbus and other depends for user access, which we need
    sudo apt install -y podman dbus-user-session uidmap catatonit passt

    # enable logind and bus access
    sudo systemctl unmask systemd-logind.service
    sudo systemctl unmask dbus.service
    sudo systemctl daemon-reload
    sudo loginctl enable-linger $USER

    # systemd env variables
    USER_ID=$(id -u)
    mkdir -p $HOME/.config/environment.d/

tee $HOME/.config/environment.d/60-bus-fix.conf > /dev/null << EOL
XDG_RUNTIME_DIR=/run/user/$USER_ID
DBUS_SESSION_BUS_ADDRESS=unix:path=/run/user/$USER_ID/bus
EOL

    sudo systemctl start podman --now
    echo "If your using dietpi with dropbear, use dietpi-software to change to openssh!"
    echo "complete!"
    #echo "reboot now and run again"
}


function fn_install_arch {
    sudo pacman -S --noconfirm --needed podman crun

    # podlet: need rust to compile, until a bin version is released
    #rustup default stable
    #yay -S podlet

    sudo systemctl start podman --now
}


function fn_install_fedora {
    sudo dnf install -y podman crun catatonit

    sudo systemctl start podman --now
}


function fn_install_detect {
    . /etc/os-release
    case "${ID_LIKE:-} ${ID}" in
        *arch*)   fn_install_arch ;;
        *debian*|*ubuntu*) fn_install_debian ;;
        *fedora*) fn_install_fedora ;;
        *)      echo "unknown distro, install manually" ;;
    esac
}


function fn_remove_all {
    podman rm --all
    podman ps --all
}


# pass all args
main "$@"
