#!/bin/bash
# Set up the Brother MFC-J4440DW printer/scanner.
# NOTE: the brother-mfc-j4440dw driver was AUR-only and isn't in Fedora's repos.
# Install Brother's own RPM driver first (brother.com support downloads), which
# provides the PPD used below.
set -euo pipefail

PPD=/usr/share/cups/model/Brother/brother_mfcj4440dw_printer_en.ppd

if [ ! -f "$PPD" ]; then
  echo "Brother driver not found ($PPD). Install it from brother.com first." >&2
  exit 1
fi

sudo dnf install -y sane-airscan

sudo lpadmin -p Brother -E -v lpd://brother.lan/BINARY_P1 -P "$PPD"
lpstat -v

echo "Complete."
