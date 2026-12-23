#!/bin/bash
set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/../util.sh"

echo "installing..."
"$UTIL" -i denial droidloom

echo "Complete"
