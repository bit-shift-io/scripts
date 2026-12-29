#!/bin/bash
#
# To setup your hard drive as a backup:
# 1) make a directory called backup on your backup drive, which should also be labelled 'backup' and mounted at: /run/media/server/backup
# 2) mkdir -p -- "/run/media/server/backup/backup" ; touch "/run/media/server/backup/backup/backup.marker"
# 3) then you can run this script to perform a backup

set -e

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
RTB_DIR="$SCRIPT_DIR/rsync-time-backup"

if [ ! -d "$RTB_DIR" ]; then
    if ! command -v git > /dev/null; then
        echo "git is required to download rsync-time-backup. Install it with: sudo dnf install git" >&2
        exit 1
    fi
    echo "Downloading rsync-time-backup...."
    git clone https://github.com/laurent22/rsync-time-backup "$RTB_DIR"
elif [ ! -x "$RTB_DIR/rsync_tmbackup.sh" ]; then
    echo "$RTB_DIR exists but has no rsync_tmbackup.sh. Delete it and run this script again." >&2
    exit 1
fi


DEST_DIR_1="/run/media/server/offsite/backups/fabian" # external hdd backup

cd "$RTB_DIR"

sudo tee fabian_backup_excludes.txt > /dev/null << EOL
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
+ /Projects/
+ /Projects/onebee/
+ /Projects/onebee/data/
+ /Projects/onebee/data/**
+ /factorio/
- /*
EOL

echo "Performing external backup up from '$HOME' to '$DEST_DIR_1'...."
./rsync_tmbackup.sh $HOME $DEST_DIR_1 fabian_backup_excludes.txt --dry-run

echo "Backup complete."
