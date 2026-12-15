#!/bin/bash
set -euo pipefail

source "$(dirname "${BASH_SOURCE[0]}")/../util.sh"
source "$(dirname "${BASH_SOURCE[0]}")/config_mounts.sh"

CURRENT_DISTRO=$(distro)

if [[ "$CURRENT_DISTRO" != "fedora" ]]; then
    echo "Error: This script is designed for Fedora only (detected: $CURRENT_DISTRO)." >&2
    exit 1
fi

# allow shorter password
read -rsp "Set a new password (press Enter to skip): " new_pass
echo

if [[ -n "$new_pass" ]]; then
  echo "$USER:$new_pass" | sudo chpasswd
  unset new_pass
  echo "Password updated."
else
  echo "No password entered; skipping password change."
fi

# hostname
read -rp "Enter a new hostname (press Enter to skip): " new_hostname
if [[ -n "$new_hostname" ]]; then
  sudo hostnamectl set-hostname "$new_hostname"
else
  echo "No hostname entered; leaving current hostname unchanged."
fi

# GPG keys and repos
echo "Configuring repositories and keys..."
"$UTIL" -i rpmfusion-fedora
# zed editor
"$UTIL" -i enablerepo:pgdev/zed
# AMD GPU gui tool
"$UTIL" -i enablerepo:ilyaz/LACT
# steam
#"$UTIL" -i enablerepo:rpmfusion-nonfree-steam
"$UTIL" -i enablerepo:rpmfusion-nonfree

# Required for SSH client keys/auth, SSHFS mounts, and DNF5 local repo cache
"$UTIL" -i openssh-clients
"$UTIL" -i fuse-sshfs

# fedora cache: one shared dnf download cache for the whole LAN.
# python3-dnf-plugin-local saves every downloaded rpm into repodir and
# serves it as a repo, so only the first machine fetches each package
# from the internet, everyone else gets it over the LAN.
# https://blog.holtzweb.com/posts/fedora-repository-local-mirror-over-LAN/



# where the shared repo lives (sftp share gets mounted here)
MOUNT_POINT="/srv/fedoraLocalRepo"
path_name="${MOUNT_POINT#/}"
path_name="${path_name//\//-}"

# Reuse an existing mount instead of asking for the sftp details again: it may
# be the sshfs mount from an earlier run, or an NFS/SMB share mounted by hand.
# An installed systemd automount also shows up here, but as an "autofs" entry
# that is configured rather than mounted, so it is handled separately.
live_mount=$(active_mount_at "$MOUNT_POINT")

if [[ -n "${live_mount}" ]]; then
    echo "LAN repo mount already active:"
    echo "  ${live_mount}"
elif has_automount_at "$MOUNT_POINT"; then
    echo "LAN repo automount is configured; mounting ${MOUNT_POINT}..."
else
    echo "Enter sftp user (eg: admin):"
    read -r SFTP_USER

    echo "Enter sftp host (eg media.lan):"
    read -r SFTP_HOST

    SFTP_PATH="/home/$SFTP_USER/fedora"

    # ensure the ssh key the mount uses exists and is authorised on the remote
    # box (only asks for the password if the key isn't authorised yet)
    ensure_ssh_key "$SFTP_USER@$SFTP_HOST"

    sudo mkdir -p "$MOUNT_POINT"

    # reuse the sshfs module to create the mount + automount units
    add_mount_sshfs "$MOUNT_POINT" "$SFTP_USER" "$SFTP_HOST" "$SFTP_PATH"
fi

# dnf5 native local plugin + createrepo_c (required for metadata generation)
"$UTIL" -i python3-dnf-plugin-local
"$UTIL" -i createrepo_c


# trigger the automount and wait for a real mount (not the autofs stub)
ls "$MOUNT_POINT" > /dev/null 2>&1 || true
mounted=false
for _ in {1..15}; do
    if [[ -n "$(active_mount_at "$MOUNT_POINT")" ]]; then
        mounted=true
        break
    fi
    sleep 2
done
if [[ "$mounted" != true ]]; then
    echo "mount failed: $MOUNT_POINT"
    journalctl -u "$path_name.mount" --no-pager -n 5 || true
    exit 1
fi

mount_source=$(active_mount_at "$MOUNT_POINT" | head -1 | awk '{print $2}')
echo "LAN repo ready: ${mount_source:-unknown} at ${MOUNT_POINT}"

# seed repo metadata so the plugin repos are valid from first use,
# otherwise dnf aborts with "Could not read a file:// file" until the
# plugin writes its first package
for repo_dir in "$MOUNT_POINT" "$MOUNT_POINT-nogpgcheck"; do
    sudo mkdir -p "$repo_dir"
    if [[ ! -d "$repo_dir/repodata" ]]; then
        sudo createrepo_c "$repo_dir"
    fi
done

# configure the dnf5 local plugin (dnf4 used /etc/dnf/plugins/local.conf,
# dnf5 reads /etc/dnf/libdnf5-plugins/local.conf with a different format)
sudo rm -f /etc/dnf/plugins/local.conf
sudo tee /etc/dnf/libdnf5-plugins/local.conf > /dev/null << EOL
[main]
name = local
enabled = true
repodir = $MOUNT_POINT
repodir_nogpgcheck = $MOUNT_POINT-nogpgcheck

[createrepo]
enabled = true
EOL

echo "fedora cache ready: $MOUNT_POINT -> ${mount_source:-unknown}"
echo "fedora cache configured at $MOUNT_POINT"

# UPDATE system prompt
echo
echo "Recommended: do a full system update before installing any apps."
echo "  1) Download now, reboot, install during boot (dnf offline-upgrade) [default]"
echo "  2) Update now, then reboot (dnf upgrade)"
echo "  3) Skip for now (I will update manually)"

choice=""
if [[ -r /dev/tty ]]; then
    read -r -p "Choice [1-3, default 1]: " choice < /dev/tty || choice="3"
else
    choice="3"
fi
choice="${choice:-1}"

case "${choice}" in
    1)
        sudo dnf offline-upgrade download --refresh -y
        if sudo dnf offline-upgrade status > /dev/null 2>&1; then
            echo "Update staged. Rebooting; it installs during boot."
            echo "Check the result after boot with: sudo dnf offline-upgrade log"
            reboot_countdown
            sudo dnf offline-upgrade reboot
        else
            echo "System is already up to date; nothing staged for reboot."
        fi
        ;;
    2)
        sudo dnf upgrade --refresh -y
        echo "Update finished. Rebooting to load the new Qt/KDE stack."
        reboot_countdown
        sudo reboot
        ;;
    *)
        echo "Skipped (choice: '${choice}'). Run 'sudo dnf upgrade' before installing apps."
        ;;
esac
