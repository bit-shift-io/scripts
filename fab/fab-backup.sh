#!/bin/bash
#
# Mirror backup of $HOME to an external drive.
#
#   $DEST_DIR/current   full mirror of the latest backup
#   $DEST_DIR/previous  old versions of files that the latest run changed or deleted
#
# Setup: label the external drive 'offsite' so it mounts at /run/media/server/offsite

set -euo pipefail

MOUNT_POINT="/run/media/server/offsite"
DEST_DIR="$MOUNT_POINT/backups/fabian"

if ! command -v rsync > /dev/null; then
    echo "Installing rsync...."
    sudo dnf install -y rsync
fi

# Refuse to run unless the drive is really mounted, otherwise we'd fill up the root filesystem
if ! mountpoint -q "$MOUNT_POINT"; then
    echo "Backup drive is not mounted at '$MOUNT_POINT'." >&2
    exit 1
fi

FILTER_FILE="$(mktemp)"
trap 'rm -f "$FILTER_FILE"' EXIT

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

echo "Backup complete."
