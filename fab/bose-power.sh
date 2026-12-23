#!/bin/bash
# Toggle the Bose speakers' power via the Broadlink IR blaster.
# Installs anything missing (python3 + the broadlink library in a private venv).
#
# IR code source: https://github.com/mjg59/python-broadlink/issues/545
set -euo pipefail

BROADLINK_HOST="${BROADLINK_HOST:-192.168.1.3}"
BROADLINK_MAC="${BROADLINK_MAC:-a043b032c784}"
BROADLINK_TYPE="${BROADLINK_TYPE:-0x653c}"
BOSE_POWER_CODE="26004800000127941212123712121237123712371212123712371237121212371212121212371212121212121237123712121212123712121237123712121212123712371212123712000501"

VENV="${XDG_DATA_HOME:-$HOME/.local/share}/broadlink-venv"

if ! command -v python3 > /dev/null; then
  echo "installing python3..."
  sudo dnf install -y python3
fi

if [ ! -x "$VENV/bin/python" ] || ! "$VENV/bin/python" -c "import broadlink" 2> /dev/null; then
  echo "installing broadlink library into $VENV..."
  python3 -m venv "$VENV"
  "$VENV/bin/pip" install --quiet --upgrade pip broadlink
fi

"$VENV/bin/python" - "$BROADLINK_HOST" "$BROADLINK_MAC" "$BROADLINK_TYPE" "$BOSE_POWER_CODE" << 'EOF'
import sys
import broadlink

host, mac, devtype, code = sys.argv[1:]
dev = broadlink.gendevice(int(devtype, 0), (host, 80), bytes.fromhex(mac))
dev.auth()
dev.send_data(bytes.fromhex(code))
EOF

echo "BOSE: Power toggled"
