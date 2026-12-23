#!/bin/bash
set -euo pipefail

# Shared Fedora package cache for the home network (dnf5).
#
# - dnf keeps every rpm it downloads (keepcache).
# - After each transaction, the dnf5 "actions" plugin runs a sync script that
#   moves those rpms into a shared folder and refreshes its repo metadata.
# - That folder is a normal dnf repo on every machine, preferred over the
#   internet mirrors (cost) and skipped when unreachable (skip_if_unavailable).
# The folder lives on the server; other machines mount it over sshfs. Each
# package is downloaded from the internet once, the rest come over the LAN.

DEFAULT_SERVER_USER="server"
DEFAULT_SERVER_HOST="server.lan"
DEFAULT_REPO_DIR="/home/$DEFAULT_SERVER_USER/fedora"
MOUNT_POINT="/srv/fedoraLocalRepo"
REPO="$MOUNT_POINT/repo"
REPO_FILE="/etc/yum.repos.d/lan-cache.repo"
KEEPCACHE_CONF="/etc/dnf/libdnf5.conf.d/90-lan-cache.conf"
ACTIONS_FILE="/etc/dnf/libdnf5-plugins/actions.d/lan-cache.actions"
SYNC_SCRIPT="/usr/local/bin/fedora-lan-cache-sync"
OLD_PLUGIN_CONF="/etc/dnf/libdnf5-plugins/local.conf"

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
echo "  - After every install/update, each machine copies the packages it"
echo "    downloaded into that folder."
echo "  - The folder is added as a repo that dnf prefers over the internet, and"
echo "    skips when it can't be reached (eg a laptop away from home)."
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

common_steps() {
    echo "  - Turn on dnf keepcache ($KEEPCACHE_CONF)"
    echo "  - Install $SYNC_SCRIPT and a dnf action that runs it after each transaction"
    echo "    (copies new downloads to the cache, deletes cached packages older than $prune_days days)"
    echo "  - Add the repo $REPO_FILE (preferred, skipped when unreachable)"
}

# every machine cleans the shared cache after its transactions, so use the
# same number on all of them (the smallest one wins)
ask_prune_days() {
    prune_days=$(ask "Delete cached packages older than how many days (same on every machine)" "180")
    if ! [[ "$prune_days" =~ ^[0-9]+$ ]]; then
        echo "Expected a number of days, got '$prune_days'." >&2
        exit 1
    fi
}

if [[ "$role" == "server" ]]; then
    repo_owner=$(ask "User that owns the cache folder (clients log in as this user)" "$(id -un)")
    repo_dir=$(ask "Folder to store the packages in" "/home/$repo_owner/fedora")
    ask_prune_days
    echo ""
    echo "This will:"
    echo "  - Install libdnf5-plugin-actions, createrepo_c, acl and openssh-server"
    echo "  - Enable sshd so clients can reach the cache"
    echo "  - Create $repo_dir (writable by $repo_owner, even for files added as root)"
    echo "  - Link $MOUNT_POINT -> $repo_dir"
    common_steps
else
    server_user=$(ask "Server user" "$DEFAULT_SERVER_USER")
    server_host=$(ask "Server hostname" "$DEFAULT_SERVER_HOST")
    repo_dir=$(ask "Cache folder on the server" "/home/$server_user/fedora")
    ask_prune_days
    echo ""
    echo "This will:"
    echo "  - Install libdnf5-plugin-actions, createrepo_c, openssh-clients and fuse-sshfs"
    echo "  - Create an SSH key if needed and authorise it on $server_user@$server_host"
    echo "    (asks for $server_user's password once if the key isn't authorised yet)"
    echo "  - Add systemd units that mount $server_user@$server_host:$repo_dir at $MOUNT_POINT"
    common_steps
fi
echo ""
echo "You will be asked for your sudo password."
echo ""
if ! confirm "Continue?"; then
    echo "Cancelled, nothing changed."
    exit 0
fi
echo ""

# leftover from the earlier dnf4-plugin version of this script: dnf5 can't load it
sudo rm -f "$OLD_PLUGIN_CONF" /etc/dnf/plugins/local.conf

if [[ "$role" == "server" ]]; then
    echo "==> Installing packages..."
    sudo dnf install -y libdnf5-plugin-actions createrepo_c acl openssh-server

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

    # weekly timer from an earlier version of this script; cleanup now runs
    # in the dnf action instead
    if [[ -f /etc/systemd/system/fedora-lan-cache-prune.timer ]]; then
        echo "==> Removing old weekly cleanup timer..."
        sudo systemctl disable --now fedora-lan-cache-prune.timer 2> /dev/null || true
        sudo rm -f /etc/systemd/system/fedora-lan-cache-prune.{timer,service} \
            /usr/local/bin/fedora-lan-cache-prune
        sudo systemctl daemon-reload
    fi
else
    echo "==> Installing packages..."
    sudo dnf install -y libdnf5-plugin-actions createrepo_c openssh-clients fuse-sshfs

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

# seed repo metadata so the repo is valid before the first package arrives
echo "==> Seeding repo metadata..."
sudo mkdir -p "$REPO"
[[ -d "$REPO/repodata" ]] || sudo createrepo_c "$REPO"

echo "==> Turning on keepcache..."
sudo mkdir -p "$(dirname "$KEEPCACHE_CONF")"
sudo tee "$KEEPCACHE_CONF" > /dev/null << EOL
[main]
keepcache=True
EOL

echo "==> Installing $SYNC_SCRIPT..."
sudo tee "$SYNC_SCRIPT" > /dev/null << 'EOL'
#!/bin/bash
# Moves rpms dnf downloaded into the shared LAN cache, deletes cached rpms
# older than PRUNE_DAYS, and refreshes the metadata. Run by the dnf5 actions
# plugin after each transaction. Never fails the transaction: if the cache is
# unreachable the rpms stay in dnf's cache and are moved next time.
REPO="/srv/fedoraLocalRepo/repo"
CACHE="/var/cache/libdnf5"
PRUNE_DAYS=__PRUNE_DAYS__

REPO_FILE="/etc/yum.repos.d/lan-cache.repo"

# Write the repo file. Runs first, and works offline, so the key list stays
# current. gpgkey lists every signing key installed on this machine (they come
# from the normal repos' own key packages), so the cache trusts exactly what
# the normal repos trust. cost: preferred over the mirrors (default 1000) when
# both have a package; not priority, which would hide newer versions in the
# normal repos. excludepkgs: packages that install keys or repo files always
# come from their own repo.
keys=""
for key in /etc/pki/rpm-gpg/RPM-GPG-KEY-*; do
    [[ -f "$key" ]] && keys+="file://$key "
done
cat > "$REPO_FILE.tmp" << REPOEOF
[lan-cache]
name=LAN package cache
baseurl=file://$REPO
enabled=1
gpgcheck=1
gpgkey=${keys% }
excludepkgs=*-release *-release-* *-gpg-keys
cost=100
skip_if_unavailable=True
metadata_expire=60
REPOEOF
mv "$REPO_FILE.tmp" "$REPO_FILE"

# a stale sshfs mount can hang; give up quickly when away from home
timeout 15 test -w "$REPO/repodata" 2> /dev/null || exit 0

shopt -s nullglob
moved=0
for rpm in "$CACHE"/*/packages/*.rpm; do
    if [[ -e "$REPO/${rpm##*/}" ]] || cp "$rpm" "$REPO/"; then
        rm -f "$rpm"
        moved=1
    fi
done

# age = time in the cache (the copy sets a fresh mtime). Deleting one still in
# use is harmless: the next machine that needs it downloads and caches it again.
deleted=$(timeout 60 find "$REPO" -maxdepth 1 -name '*.rpm' -type f \
    -mtime +"$PRUNE_DAYS" -print -delete 2> /dev/null | wc -l)

if [[ "$moved" == 1 || "$deleted" -gt 0 ]]; then
    timeout 300 createrepo_c --update --quiet "$REPO" || true
fi
exit 0
EOL
sudo sed -i "s/__PRUNE_DAYS__/$prune_days/" "$SYNC_SCRIPT"
sudo chmod 755 "$SYNC_SCRIPT"

echo "==> Adding dnf action..."
sudo mkdir -p "$(dirname "$ACTIONS_FILE")"
# format: callback:package_filter:direction:options:command
sudo tee "$ACTIONS_FILE" > /dev/null << EOL
post_transaction::::$SYNC_SCRIPT
EOL

echo "==> Adding repo $REPO_FILE..."
# the sync script writes the repo file (it refreshes the signing key list on
# every run); run it once now to create it
sudo "$SYNC_SCRIPT"
if [[ ! -f "$REPO_FILE" ]]; then
    echo "Error: $REPO_FILE was not created." >&2
    exit 1
fi

echo ""
echo "=============================================="
echo " Done: shared cache ready ($role)"
echo "=============================================="
if [[ "$role" == "server" ]]; then
    echo "Packages are stored in $repo_dir/repo."
    echo "Next: run this script on each other Fedora machine and choose 'client'."
else
    echo "$MOUNT_POINT -> $server_user@$server_host:$repo_dir"
    echo "Away from home the cache is skipped (after a short timeout) and dnf"
    echo "downloads from the internet as normal."
fi
echo ""
echo "Test it:"
echo "  sudo dnf upgrade --refresh"
echo "  ls $REPO        # packages appear here after a transaction"
