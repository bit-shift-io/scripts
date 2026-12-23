#!/usr/bin/env bash
set -euo pipefail

# COSMIC stores "Turn off screen after" in ms as RON: Some(900000) or None (never)
COSMIC_IDLE_FILE="$HOME/.config/cosmic/com.system76.CosmicIdle/v1/screen_off_time"
CEC_TARGET="${CEC_TARGET:-0}"

# 1. Check and install missing Fedora packages
missing_pkgs=()
command -v swayidle >/dev/null 2>&1 || missing_pkgs+=("swayidle")
command -v cec-client >/dev/null 2>&1 || missing_pkgs+=("libcec")

if (( ${#missing_pkgs[@]} > 0 )); then
  echo "Installing missing packages: ${missing_pkgs[*]}"
  sudo dnf install -y "${missing_pkgs[@]}"
fi

# Ensure serial access to the Pulse-Eight adapter (/dev/ttyACM*)
if ! id -nG "$USER" | grep -qw dialout; then
  echo "Adding $USER to the 'dialout' group for Pulse-Eight USB serial access..."
  sudo usermod -aG dialout "$USER"
  echo "Note: Log out and back in if cec-client reports permission denied on /dev/ttyACM0."
fi

# Handle direct action calls invoked by swayidle
if [[ "${1:-}" == "--action" ]]; then
  case "${2:-}" in
    off)
      echo "SCREEN TURNING OFF"
      echo "standby ${CEC_TARGET}" | cec-client -s -d 1 >/dev/null
      ;;
    on)
      echo "SCREEN TURNING ON"
      echo "on ${CEC_TARGET}" | cec-client -s -d 1 >/dev/null
      ;;
  esac
  exit 0
fi

# 2. Read the screen-off timeout from COSMIC Settings (default 15 min if never set)
if [[ -f "$COSMIC_IDLE_FILE" ]]; then
  setting="$(tr -d '[:space:]' < "$COSMIC_IDLE_FILE")"
else
  setting="Some(900000)"
fi
if [[ "$setting" =~ ^Some\(([0-9]+)\)$ ]]; then
  IDLE_TIMEOUT=$(( BASH_REMATCH[1] / 1000 ))
else
  echo "COSMIC screen-off is set to never ($setting); nothing to watch."
  exit 0
fi

# 3. Run the Wayland idle watcher and trigger CEC on/off
SCRIPT_PATH="$(readlink -f "$0")"
echo "Watching idle state (timeout: ${IDLE_TIMEOUT}s, CEC target: ${CEC_TARGET})..."

exec swayidle -w \
  timeout "$IDLE_TIMEOUT" "'$SCRIPT_PATH' --action off" \
  resume "'$SCRIPT_PATH' --action on"
