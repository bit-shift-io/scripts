#!/bin/bash
set -euo pipefail

# Shared Fedora package cache for the home network.
#
# The dnf5 "local" plugin copies every rpm dnf downloads into a folder and
# serves that folder back to dnf as a repo. Point every machine's plugin at the
# same folder (hosted on the server, mounted over sshfs on the others) and each
# package is downloaded from the internet once; every other machine gets it
# over the LAN.
# https://blog.holtzweb.com/posts/fedora-repository-local-mirror-over-LAN/

DEFAULT_SERVER_USER="server"
DEFAULT_SERVER_HOST="server.lan"
DEFAULT_REPO_DIR="/home/$DEFAULT_SERVER_USER/fedora"
MOUNT_POINT="/srv/fedoraLocalRepo"
PLUGIN_CONF="/etc/dnf/libdnf5-plugins/local.conf"
# both repos live inside the share, so server and clients use the same paths
REPO="$MOUNT_POINT/repo"
REPO_NOGPG="$MOUNT_POINT/repo-nogpgcheck"

# ask "<question>" "<default>" -> prints the answer, or the default on Enter
ask() {
    local answer
    read -rp "$1 [$2]: " answer
    echo "${answer:-$2}"
}

confirm() {
    local answer
    read -rp "$1 [Y/n]: " answer
    [[ -z "$answer" || "$answer" =~ ^[Yy] ]]
}

# active (real) mount at <path>; an idle automount shows as "autofs" and is skipped
active_mount_at() {
    findmnt -n -o TARGET,SOURCE,FSTYPE -M "$1" 2> /dev/null \
        | grep -v '[[:space:]]autofs$' || true
}

if [[ ! -f /etc/fedora-release ]]; then
    echo "Error: this script is for Fedora only." >&2
    exit 1
fi

echo "=============================================="
echo " Fedora shared update cache (LAN)"
echo "=============================================="
echo ""
echo "This sets up one shared package cache for every Fedora machine at home,"
echo "so each update is downloaded from the internet once and every other"
echo "machine fetches it from the server over the LAN."
echo ""
echo "How it works:"
echo "  - The server ($DEFAULT_SERVER_USER@$DEFAULT_SERVER_HOST) stores the packages in a folder"
echo "    (default: $DEFAULT_REPO_DIR)."
echo "  - Other machines mount that folder over SSH (sshfs) at $MOUNT_POINT."
echo "  - The dnf 'local' plugin on every machine saves each downloaded rpm there"
echo "    and uses the folder as a repo, so dnf checks it before the internet."
echo ""
echo "Run this on the server first, then on each other machine."
echo ""

# guess the role: the server box is the one with the server user/hostname
default_role="client"
if [[ "$(id -un)" == "$DEFAULT_SERVER_USER" || "$(hostname)" == "$DEFAULT_SERVER_HOST" \
        || "$(hostname)" == "${DEFAULT_SERVER_HOST%%.*}" ]]; then
    default_role="server"
fi

echo "Is this machine:"
echo "  server) the box that HOSTS the shared cache"
echo "  client) a machine that USES the cache on the server"
role=$(ask "Role (server/client)" "$default_role")
case "$role" in
    s|server) role="server" ;;
    c|client) role="client" ;;
    *) echo "Unknown role '$role', expected server or client." >&2; exit 1 ;;
esac
echo ""

if [[ "$role" == "server" ]]; then
    repo_owner=$(ask "User that owns the cache folder (clients log in as this user)" "$(id -un)")
    repo_dir=$(ask "Folder to store the packages in" "/home/$repo_owner/fedora")
    echo ""
    echo "This will:"
    echo "  1. Install python3-dnf-plugin-local, createrepo_c, acl and openssh-server"
    echo "  2. Enable sshd so clients can reach the cache"
    echo "  3. Create $repo_dir (writable by $repo_owner, even for files dnf adds as root)"
    echo "  4. Link $MOUNT_POINT -> $repo_dir"
    echo "  5. Write $PLUGIN_CONF to cache every download in $MOUNT_POINT"
else
    server_user=$(ask "Server user" "$DEFAULT_SERVER_USER")
    server_host=$(ask "Server hostname" "$DEFAULT_SERVER_HOST")
    repo_dir=$(ask "Cache folder on the server" "/home/$server_user/fedora")
    echo ""
    echo "This will:"
    echo "  1. Install python3-dnf-plugin-local, createrepo_c, openssh-clients and fuse-sshfs"
    echo "  2. Create an SSH key if needed and authorise it on $server_user@$server_host"
    echo "     (asks for $server_user's password once if the key isn't authorised yet)"
    echo "  3. Add systemd units that mount $server_user@$server_host:$repo_dir at $MOUNT_POINT"
    echo "  4. Write $PLUGIN_CONF to cache every download in $MOUNT_POINT"
fi
echo ""
echo "You will be asked for your sudo password."
echo ""
if ! confirm "Continue?"; then
    echo "Cancelled, nothing changed."
    exit 0
fi
echo ""

if [[ "$role" == "server" ]]; then
    echo "==> Installing packages..."
    sudo dnf install -y python3-dnf-plugin-local createrepo_c acl openssh-server

    echo "==> Enabling sshd..."
    sudo systemctl enable --now sshd

    echo "==> Preparing $repo_dir..."
    sudo mkdir -p "$repo_dir"
    sudo chown "$repo_owner:" "$repo_dir"
    # dnf writes the rpms as root; default ACLs keep them writable by the owner,
    # which is the user clients write as over sshfs
    sudo setfacl -R -m "u:$repo_owner:rwX" "$repo_dir"
    sudo setfacl -R -d -m "u:$repo_owner:rwX" "$repo_dir"

    echo "==> Linking $MOUNT_POINT -> $repo_dir..."
    if [[ -e "$MOUNT_POINT" && ! -L "$MOUNT_POINT" ]]; then
        if [[ -n "$(ls -A "$MOUNT_POINT" 2> /dev/null)" ]]; then
            echo "Error: $MOUNT_POINT exists and is not empty; move it aside and rerun." >&2
            exit 1
        fi
        sudo rmdir "$MOUNT_POINT"
    fi
    sudo mkdir -p "$(dirname "$MOUNT_POINT")"
    sudo ln -sfn "$repo_dir" "$MOUNT_POINT"
else
    echo "==> Installing packages..."
    sudo dnf install -y python3-dnf-plugin-local createrepo_c openssh-clients fuse-sshfs

    echo "==> Checking SSH access to $server_user@$server_host..."
    key="$HOME/.ssh/id_ed25519"
    if [[ ! -f "$key" ]]; then
        mkdir -p "$HOME/.ssh"
        ssh-keygen -t ed25519 -N "" -f "$key"
    fi
    if ! ssh -o BatchMode=yes -o IdentitiesOnly=yes -i "$key" -o ConnectTimeout=5 \
            -o StrictHostKeyChecking=accept-new "$server_user@$server_host" true 2> /dev/null; then
        echo "Key not authorised on $server_host yet, enter $server_user's password when prompted:"
        ssh-copy-id -i "$key.pub" "$server_user@$server_host"
    fi
    if ! ssh -o BatchMode=yes -i "$key" "$server_user@$server_host" test -d "$repo_dir"; then
        echo "Error: $repo_dir does not exist on $server_host. Run this script there first (role: server)." >&2
        exit 1
    fi

    echo "==> Creating mount units for $MOUNT_POINT..."
    unit=$(systemd-escape --path "$MOUNT_POINT")
    sudo mkdir -p "$MOUNT_POINT"
    sudo tee "/etc/systemd/system/$unit.mount" > /dev/null << EOL
[Unit]
Description=Shared Fedora package cache on $server_host
After=network-online.target
Wants=network-online.target

[Mount]
What=$server_user@$server_host:$repo_dir
Where=$MOUNT_POINT
Type=fuse.sshfs
Options=_netdev,rw,nosuid,allow_other,default_permissions,follow_symlinks,reconnect,ServerAliveInterval=15,ConnectTimeout=5,identityfile=$key,IdentitiesOnly=yes,UserKnownHostsFile=$HOME/.ssh/known_hosts,StrictHostKeyChecking=accept-new
TimeoutSec=10
ForceUnmount=true
EOL
    sudo tee "/etc/systemd/system/$unit.automount" > /dev/null << EOL
[Unit]
Description=Automount shared Fedora package cache

[Automount]
Where=$MOUNT_POINT
TimeoutIdleSec=600

[Install]
WantedBy=multi-user.target
EOL
    sudo systemctl daemon-reload
    sudo systemctl enable --now "$unit.automount"

    echo "==> Waiting for the mount..."
    ls "$MOUNT_POINT" > /dev/null 2>&1 || true
    for _ in {1..15}; do
        [[ -n "$(active_mount_at "$MOUNT_POINT")" ]] && break
        sleep 2
    done
    if [[ -z "$(active_mount_at "$MOUNT_POINT")" ]]; then
        echo "Error: mount failed at $MOUNT_POINT. Recent log:" >&2
        journalctl -u "$unit.mount" --no-pager -n 10 || true
        exit 1
    fi
fi

# seed repo metadata so dnf doesn't fail with "Could not read a file:// file"
# before the plugin has saved its first package
echo "==> Seeding repo metadata..."
for dir in "$REPO" "$REPO_NOGPG"; do
    sudo mkdir -p "$dir"
    [[ -d "$dir/repodata" ]] || sudo createrepo_c "$dir"
done

echo "==> Writing $PLUGIN_CONF..."
sudo rm -f /etc/dnf/plugins/local.conf   # old dnf4 location
sudo mkdir -p "$(dirname "$PLUGIN_CONF")"
sudo tee "$PLUGIN_CONF" > /dev/null << EOL
[main]
name = local
enabled = true
repodir = $REPO
repodir_nogpgcheck = $REPO_NOGPG

[createrepo]
enabled = true
EOL

echo ""
echo "=============================================="
echo " Done: shared cache ready ($role)"
echo "=============================================="
if [[ "$role" == "server" ]]; then
    echo "Packages are stored in $repo_dir."
    echo "Next: run this script on each other Fedora machine and choose 'client'."
else
    echo "$MOUNT_POINT -> $server_user@$server_host:$repo_dir"
    echo "Updates downloaded by any machine are now shared with the rest."
    echo "Note: away from home the server is unreachable and dnf may complain about"
    echo "the local repo; disable it with: sudo sed -i 's/^enabled = true/enabled = false/' $PLUGIN_CONF"
fi
echo ""
echo "Test it: sudo dnf upgrade --refresh"
