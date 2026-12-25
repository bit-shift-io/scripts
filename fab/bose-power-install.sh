#!/bin/bash
# Installs bose-power.sh into COSMIC:
#   - a .desktop launcher (so it can be pinned to the dock / app tray)
#   - a custom keyboard shortcut "Bose Power" bound to F12
set -euo pipefail

SCRIPT_PATH="$(readlink -f "$(dirname "${BASH_SOURCE[0]}")/bose-power.sh")"
SHORTCUT_NAME="Bose Power"
SHORTCUT_KEY="${BOSE_POWER_KEY:-F12}"

chmod +x "$SCRIPT_PATH"

# Run once now so the python3 / broadlink dependencies get installed up front.
echo "installing dependencies..."
"$SCRIPT_PATH" > /dev/null 2>&1 || echo "Note: test toggle failed (speakers/Broadlink unreachable?), dependencies are still installed."

echo "creating desktop launcher..."
APPS_DIR="$HOME/.local/share/applications"
mkdir -p "$APPS_DIR"
tee "$APPS_DIR/bose-power.desktop" > /dev/null << EOL
[Desktop Entry]
Type=Application
Name=${SHORTCUT_NAME}
Comment=Toggle Bose speakers via Broadlink
Exec=${SCRIPT_PATH}
Icon=audio-speakers
Terminal=false
Categories=Utility;
EOL
update-desktop-database "$APPS_DIR" 2> /dev/null || true

echo "adding keyboard shortcut (${SHORTCUT_KEY})..."
SHORTCUTS_DIR="$HOME/.config/cosmic/com.system76.CosmicSettings.Shortcuts/v1"
SHORTCUTS_FILE="$SHORTCUTS_DIR/custom"
mkdir -p "$SHORTCUTS_DIR"

ENTRY="    (
        modifiers: [],
        key: \"${SHORTCUT_KEY}\",
        description: Some(\"${SHORTCUT_NAME}\"),
    ): Spawn(\"${SCRIPT_PATH}\"),"

if [ -f "$SHORTCUTS_FILE" ] && grep -q "bose-power.sh" "$SHORTCUTS_FILE"; then
  echo "shortcut already present, skipping."
elif [ ! -s "$SHORTCUTS_FILE" ] || [ "$(tr -d '[:space:]' < "$SHORTCUTS_FILE")" = "{}" ]; then
  printf '{\n%s\n}\n' "$ENTRY" > "$SHORTCUTS_FILE"
else
  cp "$SHORTCUTS_FILE" "$SHORTCUTS_FILE.bak"
  # Drop the closing brace, make sure the last entry ends in a comma, append ours, close again.
  body="$(sed -e '$!b' -e '/^[[:space:]]*}[[:space:]]*$/d' "$SHORTCUTS_FILE" | sed -e '$s/\([^,[:space:]]\)[[:space:]]*$/\1,/')"
  printf '%s\n%s\n}\n' "$body" "$ENTRY" > "$SHORTCUTS_FILE"
  echo "previous shortcuts backed up to $SHORTCUTS_FILE.bak"
fi

echo "done. Press ${SHORTCUT_KEY} to toggle the speakers; pin '${SHORTCUT_NAME}' to the dock from the App Library."
