#!/bin/bash
# X12: cap the Intel GPU frequency range to avoid voltage drops.
# Other things tried: i915.enable_psr=0, intel_pstate=no_turbo=1, gt_min_freq 450.
set -euo pipefail

sudo grubby --update-kernel=ALL --args="i915.gt_min_freq_mhz=500 i915.gt_max_freq_mhz=800"

echo "Complete. Reboot to apply."
