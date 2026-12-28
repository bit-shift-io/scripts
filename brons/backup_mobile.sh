#!/bin/bash
# Back up (or restore) the phone's /home over SSH.
# USB is used when the phone answers over a USB network link, otherwise Wi-Fi.

# rclone does the copying; install it on Fedora if missing.
command -v rclone >/dev/null || sudo dnf install -y rclone

WIFI_HOST="${PHONE_WIFI_HOST:-GooglePixel5a}"
PHONE_DIR="/home"
DEFAULT_LOCAL_DIR="$HOME/backups/pixel5a-home"

# Skip caches and build junk.
RCLONE_FILTERS=(
  --filter "- **/.cache/**"
  --filter "- **/Cache/**"
  --filter "- **/node_modules/**"
  --filter "- **/target/**"
  --filter "- **/.venv/**"
  --filter "- **/__pycache__/**"
  --filter "- **/.rustup/**"
  --filter "- **/.pub-cache/**"
  --filter "- **/.cargo/**"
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
read -p "Phone SSH user: " PHONE_USER
[ -n "$PHONE_USER" ] || { echo "A phone SSH user is required."; exit 1; }

# Droidloom's own backup of Android's storage (a .tar.zst that keeps owners
# and xattrs), written into the user's home so the sync carries it.
ANDROID_BACKUP="/home/$PHONE_USER/droidloom-backup.tar.zst"
PHONE=":sftp,ssh='ssh $PHONE_USER@$HOST',known_hosts_file='$HOME/.ssh/known_hosts':$PHONE_DIR"

read -p "Enter local backup path [$DEFAULT_LOCAL_DIR]: " INPUT_LOCAL
LOCAL_DIR="${INPUT_LOCAL:-$DEFAULT_LOCAL_DIR}"

# Standalone Android copy: the tar's path under /home, mirrored locally.
ANDROID_REL="${ANDROID_BACKUP#/home}"
LOCAL_ANDROID_BACKUP="$LOCAL_DIR$ANDROID_REL"
LOCAL_ANDROID_DIR="${LOCAL_ANDROID_BACKUP%/*}"
REMOTE_ANDROID_BACKUP="$PHONE$ANDROID_REL"
REMOTE_ANDROID_DIR="$PHONE${ANDROID_REL%/*}"

# Show the local Android tars, newest first, and let the user pick one.
select_android_backup() {
  local -a candidates files
  local f pick i size
  shopt -s nullglob
  candidates=("$LOCAL_ANDROID_DIR"/*.tar.zst)
  shopt -u nullglob
  if [ ${#candidates[@]} -eq 0 ]; then
    echo "No local Android backup in $LOCAL_ANDROID_DIR; run an Android backup first."
    return 1
  fi
  mapfile -t files < <(ls -1t -- "${candidates[@]}")
  echo "Available Android backups in $LOCAL_ANDROID_DIR:"
  i=1
  for f in "${files[@]}"; do
    size=$(du -h --apparent-size "$f" 2>/dev/null | cut -f1)
    printf '  %d) %-48s %s\n' "$i" "${f##*/}" "$size"
    i=$((i + 1))
  done
  read -r -p "Enter number [1]: " pick
  pick=${pick:-1}
  case $pick in
    '' | *[!0-9]*) echo "Invalid selection."; return 1 ;;
  esac
  if [ "$pick" -lt 1 ] || [ "$pick" -gt ${#files[@]} ]; then
    echo "Invalid selection."
    return 1
  fi
  LOCAL_ANDROID_BACKUP="${files[$((10#$pick - 1))]}"
  return 0
}

echo "b) Backup          (Phone -> Local)"
echo "a) Android backup  (Phone -> Local, tar only)"
echo "r) Restore         (Local -> Phone)"
echo "s) Android restore (Local -> Phone, tar only)"
read -p "Enter choice: " choice

case $choice in
b) MODE="BACKUP";  SRC="$PHONE";     DST="$LOCAL_DIR"; CMD=(sync --delete-excluded) ;;
a) MODE="ANDROID BACKUP";  SRC="$REMOTE_ANDROID_BACKUP"; DST="$LOCAL_ANDROID_DIR"; CMD=(copy) ;;
r) MODE="RESTORE"; SRC="$LOCAL_DIR"; DST="$PHONE";     CMD=(copy) ;;
s) MODE="ANDROID RESTORE"; CMD=(copy) ;;
*) echo "Invalid option. Exiting."; exit 1 ;;
esac

# The full restore uses the standard tar; an Android-only restore chooses one.
RESTORE_REMOTE="$ANDROID_BACKUP"
if [ "$MODE" = "ANDROID RESTORE" ]; then
  select_android_backup || exit 1
  SRC="$LOCAL_ANDROID_BACKUP"
  DST="$REMOTE_ANDROID_DIR"
  RESTORE_REMOTE="/home/$PHONE_USER/${LOCAL_ANDROID_BACKUP##*/}"
fi

echo "------------------------------------------------"
echo "Action: $MODE over $LINK ($HOST)"
echo "Source: $SRC"
echo "Destination: $DST"
echo "------------------------------------------------"
read -n 1 -r -s -p "Press any key to continue..."
echo

if [ "$MODE" = BACKUP ] || [ "$MODE" = "ANDROID BACKUP" ]; then
  echo "Backing up Android to $ANDROID_BACKUP (Android stops while it runs)..."
  # droidloomctl never overwrites a file, so the previous backup goes first.
  ssh "$PHONE_USER@$HOST" "rm -f '$ANDROID_BACKUP' && droidloomctl backup '$ANDROID_BACKUP'" ||
    echo "WARNING: the Android backup failed; carrying on."
fi

case $MODE in
  BACKUP|RESTORE)   mkdir -p "$LOCAL_DIR" ;;
  "ANDROID BACKUP") mkdir -p "$LOCAL_ANDROID_DIR" ;;
esac
rclone "${CMD[@]}" -vP --transfers 8 "${RCLONE_FILTERS[@]}" "$SRC" "$DST"

RESTORE_ANDROID=""
if [ "$MODE" = "ANDROID RESTORE" ]; then
  RESTORE_ANDROID=1
elif [ "$MODE" = RESTORE ]; then
  read -p "Also restore Android from $ANDROID_BACKUP? [y/N] " android
  [ "$android" = y ] && RESTORE_ANDROID=1
fi
if [ -n "$RESTORE_ANDROID" ]; then
  # droidloomctl restore needs root; -t lets sudo prompt on this terminal.
  ssh -t "$PHONE_USER@$HOST" "sudo droidloomctl restore '$RESTORE_REMOTE'"
fi
echo "--- Finished $MODE $(date) ---"
