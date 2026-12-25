#!/bin/bash
# Install qpwgraph on Fedora and add a "Combined Output" sink, so several
# headphones (USB, Bluetooth, analog) can play the same audio at once.
#
# Usage afterwards:
#   1. Pick "Combined Output" as the output device in Settings > Sound.
#   2. It forwards to every other output automatically. To choose which
#      headphones get audio, open qpwgraph and drag/remove the links from
#      "Combined Output" to each device, then save the patchbay
#      (File > Save) and turn on Patchbay > Activated so it sticks.
set -euo pipefail

CONF_DIR="$HOME/.config/pipewire/pipewire.conf.d"
CONF="$CONF_DIR/combined-output.conf"

echo "installing qpwgraph..."
sudo dnf install -y qpwgraph

echo "writing combined sink to ${CONF}..."
mkdir -p "$CONF_DIR"
cat > "$CONF" << 'EOL'
# Virtual sink that copies its audio to every real output device.
context.modules = [
  {
    name = libpipewire-module-combine-stream
    args = {
      combine.mode = sink
      node.name = "combined_output"
      node.description = "Combined Output"
      combine.latency-compensate = false
      combine.props = {
        audio.position = [ FL FR ]
      }
      stream.props = {}
      stream.rules = [
        {
          matches = [ { media.class = "Audio/Sink" } ]
          actions = { create-stream = {} }
        }
      ]
    }
  }
]
EOL

echo "restarting pipewire..."
systemctl --user restart pipewire pipewire-pulse wireplumber

echo "Complete. Select 'Combined Output' as your sound output; use 'qpwgraph' to fine-tune which devices it feeds."
