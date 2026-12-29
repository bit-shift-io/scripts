#!/bin/bash
#
# Mirror backup of $HOME to an external drive.
#
#   $DEST_DIR/current   full mirror of the latest backup
#   $DEST_DIR/previous  old versions of files that the latest run changed or deleted
#
# Drive setup: a LUKS2 partition labelled 'offsite' containing an ext4 filesystem also
# labelled 'offsite'. If the drive is locked, this script asks for the passphrase,
# mounts it, and unmounts + locks it again when the backup finishes.
#   sudo cryptsetup luksFormat --type luks2 --label offsite /dev/sdX1
#   sudo cryptsetup open /dev/sdX1 offsite
#   sudo mkfs.ext4 -L offsite -m 0 /dev/mapper/offsite
# Existing drive without a LUKS label: sudo cryptsetup config /dev/sdX1 --label offsite

set -euo pipefail

LABEL="offsite"
BACKUP_SUBDIR="backups/fabian"

if ! command -v rsync > /dev/null; then
    echo "Installing rsync...."
    sudo dnf install -y rsync
fi

FILTER_FILE="$(mktemp)"
LUKS_DEV=""   # set only if this script unlocked the drive
FS_DEV=""     # set only if this script mounted the drive

cleanup() {
    rm -f "$FILTER_FILE"
    if [ -n "$FS_DEV" ]; then
        echo "Unmounting backup drive...."
        udisksctl unmount -b "$FS_DEV" > /dev/null || echo "Could not unmount $FS_DEV" >&2
    fi
    if [ -n "$LUKS_DEV" ]; then
        echo "Locking backup drive...."
        udisksctl lock -b "$LUKS_DEV" > /dev/null || echo "Could not lock $LUKS_DEV" >&2
    fi
}
trap cleanup EXIT

# Mount point of the unlocked 'offsite' filesystem, empty if not mounted
find_mount() {
    findmnt -rno TARGET -S "LABEL=$LABEL" | head -n 1 || true
}

MOUNT_POINT="$(find_mount)"

if [ -z "$MOUNT_POINT" ]; then
    # Unlocked but not mounted?
    fs="$(lsblk -rno PATH,FSTYPE,LABEL | awk -v l="$LABEL" '$2 != "crypto_LUKS" && $3 == l { print $1; exit }')"

    if [ -z "$fs" ]; then
        luks="$(lsblk -rno PATH,FSTYPE,LABEL | awk -v l="$LABEL" '$2 == "crypto_LUKS" && $3 == l { print $1; exit }')"
        if [ -z "$luks" ]; then
            echo "Backup drive '$LABEL' not found. Is it plugged in?" >&2
            echo "(If it is, its LUKS partition may be unlabelled: sudo cryptsetup config /dev/sdX1 --label $LABEL)" >&2
            exit 1
        fi
        echo "Unlocking backup drive $luks...."
        out="$(udisksctl unlock -b "$luks")"
        LUKS_DEV="$luks"
        # Output looks like: "Unlocked /dev/sda1 as /dev/dm-3."
        fs="$(sed -n 's/.* as \(\/dev\/[^ ]*\)\.$/\1/p' <<< "$out")"
        if [ -z "$fs" ]; then
            echo "Could not work out the unlocked device from: $out" >&2
            exit 1
        fi
    fi

    echo "Mounting backup drive...."
    udisksctl mount -b "$fs" > /dev/null
    FS_DEV="$fs"
    MOUNT_POINT="$(find_mount)"
fi

# Refuse to run unless the drive is really mounted, otherwise we'd fill up the root filesystem
if [ -z "$MOUNT_POINT" ] || ! mountpoint -q "$MOUNT_POINT"; then
    echo "Backup drive '$LABEL' is not mounted." >&2
    exit 1
fi

DEST_DIR="$MOUNT_POINT/$BACKUP_SUBDIR"

cat > "$FILTER_FILE" << 'EOL'
# dev/build junk anywhere
- node_modules/
- .venv/
- target/
- __pycache__/
+ /.config/
+ /.config/mozilla/
- /.config/*
- /.local/state/syncthing/index-*
+ /.local/
+ /.local/state/
+ /.local/state/syncthing/
- /.local/state/*
- /.local/*
+ /Fabian/
+ /Melissa/
+ /Pictures/
# onebee zigbee data: device pairings, network key, gate log (not in git)
# only Projects/onebee/data is backed up; the parent dirs must be included so rsync can reach it
+ /Projects/
+ /Projects/onebee/
+ /Projects/onebee/data/
+ /Projects/onebee/data/**
- /Projects/onebee/*
- /Projects/*
+ /factorio/
- /*
EOL

cat << EOM
This will back up '$HOME' to '$DEST_DIR/current'.

'$DEST_DIR/previous' currently holds the old versions of files that the last
backup changed or deleted. It will be DELETED now, then filled with the files
that this run changes or deletes.

EOM
read -r -p "Continue? [y/N] " answer
if [[ ! "$answer" =~ ^[Yy]$ ]]; then
    echo "Backup cancelled."
    exit 0
fi

mkdir -p "$DEST_DIR/current"

echo "Clearing previous backup's changed files...."
rm -rf -- "$DEST_DIR/previous"

echo "Backing up '$HOME' to '$DEST_DIR/current'...."
rsync -a --delete --delete-excluded \
    --backup --backup-dir="$DEST_DIR/previous" \
    --filter="merge $FILTER_FILE" \
    --info=progress2 \
    "$HOME/" "$DEST_DIR/current/"

sync
echo "Backup complete."
