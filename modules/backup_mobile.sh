#!/bin/bash
# Back up (or restore) the phone's /home over SSH.
# USB is used when the phone answers over a USB network link, otherwise Wi-Fi.

WIFI_HOST="${PHONE_WIFI_HOST:-GooglePixel5a}"
PHONE_USER="root"
PHONE_DIR="/home"
DEFAULT_LOCAL_DIR="$HOME/backups/pixel5a-home"
# Droidloom's own backup of Android's storage (a .tar.zst that keeps owners
# and xattrs), written into the home folder so the sync carries it.
ANDROID_BACKUP="/home/bronson/droidloom-backup.tar.zst"

# Skip caches and build junk.
RCLONE_FILTERS=(
  --filter "- **/.cache/**"
  --filter "- **/Cache/**"
  --filter "- **/node_modules/**"
  --filter "- **/target/**"
  --filter "- **/.venv/**"
  --filter "- **/__pycache__/**"
)

# The phone's address on a USB network link (a phone in USB gadget mode
# shows up as a cdc_ether, cdc_ncm or rndis_host interface here). Tries the
# link's known neighbours, then the other end of each point-to-point
# (/30, /31) address and the .1 of each other subnet.
find_usb_phone() {
  local dev drv cidr ip prefix a b c d n peer
  for dev in /sys/class/net/*; do
    drv=$(basename "$(readlink -f "$dev/device/driver" 2>/dev/null)" 2>/dev/null)
    case $drv in cdc_ether|cdc_ncm|rndis_host) ;; *) continue ;; esac
    dev=${dev##*/}
    {
      ip -4 neigh show dev "$dev" | awk '{print $1}'
      for cidr in $(ip -4 -o addr show dev "$dev" | awk '{print $4}'); do
        ip=${cidr%/*} prefix=${cidr#*/}
        IFS=. read -r a b c d <<<"$ip"
        n=$(( (a << 24) | (b << 16) | (c << 8) | d ))
        case $prefix in
          30) peer=$(( (n & ~3) | (3 - (n & 3)) )) ;;
          31) peer=$(( n ^ 1 )) ;;
          *)  peer=$(( (n & ~255) | 1 )) ;;
        esac
        [ "$peer" -eq "$n" ] && continue
        echo "$(( peer >> 24 & 255 )).$(( peer >> 16 & 255 )).$(( peer >> 8 & 255 )).$(( peer & 255 ))"
      done
    } | while read -r peer; do
      ping -c1 -W1 -I "$dev" "$peer" >/dev/null 2>&1 && { echo "$peer"; break; }
    done | head -1
  done | head -1
}

# Pick the connection: USB first, then Wi-Fi.
if HOST=$(find_usb_phone) && [ -n "$HOST" ]; then
  LINK="USB"
elif ping -c1 -W2 "$WIFI_HOST" >/dev/null 2>&1; then
  HOST="$WIFI_HOST"; LINK="Wi-Fi"
else
  echo "Phone not reachable over USB or on Wi-Fi ($WIFI_HOST)."
  echo "Set PHONE_WIFI_HOST=<name or ip> to use a different Wi-Fi address."
  exit 1
fi

# rclone drives the system ssh, so ~/.ssh/config and your keys apply.
PHONE=":sftp,ssh='ssh $PHONE_USER@$HOST',known_hosts_file='$HOME/.ssh/known_hosts':$PHONE_DIR"

read -p "Enter local backup path [$DEFAULT_LOCAL_DIR]: " INPUT_LOCAL
LOCAL_DIR="${INPUT_LOCAL:-$DEFAULT_LOCAL_DIR}"

echo "b) Backup  (Phone -> Local)"
echo "r) Restore (Local -> Phone)"
read -p "Enter choice: " choice

case $choice in
b) MODE="BACKUP";  SRC="$PHONE";     DST="$LOCAL_DIR"; CMD=(sync --delete-excluded) ;;
r) MODE="RESTORE"; SRC="$LOCAL_DIR"; DST="$PHONE";     CMD=(copy) ;;
*) echo "Invalid option. Exiting."; exit 1 ;;
esac

echo "------------------------------------------------"
echo "Action: $MODE over $LINK ($HOST)"
echo "Source: $SRC"
echo "Destination: $DST"
echo "------------------------------------------------"
read -n 1 -r -s -p "Press any key to continue..."
echo

if [ "$MODE" = BACKUP ]; then
  echo "Backing up Android to $ANDROID_BACKUP (Android stops while it runs)..."
  # droidloomctl never overwrites a file, so the previous backup goes first.
  ssh "$PHONE_USER@$HOST" "rm -f '$ANDROID_BACKUP' && droidloomctl backup '$ANDROID_BACKUP'" ||
    echo "WARNING: the Android backup failed; carrying on with the home folder."
fi

mkdir -p "$LOCAL_DIR"
rclone "${CMD[@]}" -vP --transfers 8 "${RCLONE_FILTERS[@]}" "$SRC" "$DST"

if [ "$MODE" = RESTORE ]; then
  read -p "Also restore Android from $ANDROID_BACKUP? [y/N] " android
  if [ "$android" = y ]; then
    ssh "$PHONE_USER@$HOST" "droidloomctl restore '$ANDROID_BACKUP'"
  fi
fi
echo "--- Finished $MODE $(date) ---"
