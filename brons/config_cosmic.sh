#!/bin/bash
# COSMIC desktop settings (config files edited directly; cosmic-config unavailable):
#   panel/dock hide on window overlap, no reserved space, transparent panel
#   screen off after 5 min idle, never suspend on AC
#   night light enabled
#   breeze-dark icon theme
#   keyboard backlight off while the screen is off (user service)

set -euo pipefail

COSMIC_DIR="${XDG_CONFIG_HOME:-$HOME/.config}/cosmic"

# write a value file, creating its app dir if needed
#   $1 = app id, $2 = key, $3 = value
cosmic_set() {
    local dir="$COSMIC_DIR/$1/v1"
    mkdir -p "$dir"
    printf '%s' "$3" > "$dir/$2"
}

echo "Cosmic settings..."

# panel/dock: hide when windows overlap instead of reserving screen space
cosmic_set com.system76.CosmicPanel.Panel autohide 'OnOverlap'
cosmic_set com.system76.CosmicPanel.Panel exclusive_zone 'false'
cosmic_set com.system76.CosmicPanel.Dock autohide 'OnOverlap'
cosmic_set com.system76.CosmicPanel.Dock exclusive_zone 'false'

# fully transparent panel
#cosmic_set com.system76.CosmicPanel.Panel opacity '0.0'

# power/idle: display off after 5 min on battery or AC, never suspend on AC
cosmic_set com.system76.CosmicIdle screen_off_time 'Some(300000)'
cosmic_set com.system76.CosmicIdle suspend_on_ac_time 'None'

# night light
cosmic_set com.system76.CosmicComp night_light_enabled 'true'

# icon theme: Breeze Dark
# the only file cosmic-settings touches for this is com.system76.CosmicTk/icon_theme
# (it does not touch gsettings or the gtk settings.ini files).
# cosmic-config serialises strings RON-quoted, so the value must keep its quotes.
sudo dnf install -y breeze-icon-theme
cosmic_set com.system76.CosmicTk icon_theme '"breeze-dark"'

# window management: no active-hint border, click-to-focus only
cosmic_set com.system76.CosmicComp active_hint 'false'
cosmic_set com.system76.CosmicComp focus_follows_cursor 'false'

# touchpad: natural scroll, two-finger scrolling, clickfinger, tap to click
# (input_touchpad is one serialized struct, so the whole file is written)
mkdir -p "$COSMIC_DIR/com.system76.CosmicComp/v1"
cat > "$COSMIC_DIR/com.system76.CosmicComp/v1/input_touchpad" <<'EOF'
(
    state: Enabled,
    click_method: Some(Clickfinger),
    scroll_config: Some((
        method: Some(TwoFinger),
        natural_scroll: Some(true),
        scroll_button: None,
        scroll_factor: None,
    )),
    tap_config: Some((
        enabled: true,
        button_map: Some(LeftRightMiddle),
        drag: true,
        drag_lock: false,
    )),
)
EOF

# keyboard backlight: off while the screen is off, restored on wake (as KDE does)
# COSMIC has no setting for this, so a small user service follows the
# compositor's screen power events and sets the backlight through UPower.
# remove: systemctl --user disable --now cosmic-kbd-backlight.service
if compgen -G '/sys/class/leds/*kbd_backlight*' > /dev/null; then
    mkdir -p "$HOME/.local/bin" "$HOME/.config/systemd/user"
    cat > "$HOME/.local/bin/cosmic-kbd-backlight" <<'EOF'
#!/usr/bin/python3
"""Turn the keyboard backlight off while every screen is off, restore it on wake.

Speaks the few Wayland messages it needs directly, to avoid any dependencies.
"""
import os
import signal
import socket
import struct
import subprocess
import sys
from pathlib import Path

STATE = Path(os.environ.get("XDG_STATE_HOME") or Path.home() / ".local/state") / "cosmic-kbd-backlight"
MANAGER = "zwlr_output_power_manager_v1"
DISPLAY_ID, REGISTRY_ID = 1, 2


def upower(method, *args):
    out = subprocess.run(
        ["busctl", "--system", "call", "org.freedesktop.UPower", "/org/freedesktop/UPower/KbdBacklight",
         "org.freedesktop.UPower.KbdBacklight", method, *args],
        check=True, capture_output=True, text=True, timeout=10).stdout.split()
    return int(out[1]) if len(out) > 1 else None


def light_off():
    level = upower("GetBrightness")
    if level:
        # saved on disk, so the level survives a crash or reboot
        STATE.parent.mkdir(parents=True, exist_ok=True)
        STATE.write_text(str(level))
        upower("SetBrightness", "i", "0")
        print(f"screen off: backlight {level} -> 0", flush=True)


def light_restore():
    if not STATE.exists():
        return
    level = STATE.read_text().strip()
    # leave it alone if something else already turned the light on
    if level.isdigit() and upower("GetBrightness") == 0:
        upower("SetBrightness", "i", level)
        print(f"screen on: backlight 0 -> {level}", flush=True)
    STATE.unlink()


def apply(action):
    try:
        action()
    except (OSError, ValueError, subprocess.SubprocessError) as err:
        print(f"backlight: {err}", file=sys.stderr, flush=True)


def wl_string(text):
    data = text.encode() + b"\0"
    return struct.pack("=I", len(data)) + data + b"\0" * (-len(data) % 4)


class Client:
    def __init__(self):
        path = os.path.join(os.environ["XDG_RUNTIME_DIR"], os.environ.get("WAYLAND_DISPLAY", "wayland-1"))
        self.sock = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
        self.sock.connect(path)
        self.last_id = REGISTRY_ID
        self.manager = None
        self.outputs = {}  # global name -> wl_output id
        self.powers = {}   # output power id -> [global name, is on (None = not known yet)]
        self.send(DISPLAY_ID, 1, struct.pack("=I", REGISTRY_ID))  # get_registry

    def send(self, obj, opcode, body):
        self.sock.sendall(struct.pack("=II", obj, (len(body) + 8) << 16 | opcode) + body)

    def new_id(self):
        self.last_id += 1
        return self.last_id

    def bind(self, name, interface):
        obj = self.new_id()
        self.send(REGISTRY_ID, 0, struct.pack("=I", name) + wl_string(interface) + struct.pack("=II", 1, obj))
        return obj

    def watch(self, name):
        power = self.new_id()
        self.send(self.manager, 0, struct.pack("=II", power, self.outputs[name]))  # get_output_power
        self.powers[power] = [name, None]

    def event(self, obj, opcode, body):
        if obj == DISPLAY_ID and opcode == 0:
            sys.exit(f"wayland error: {body[12:]!r}")
        elif obj == REGISTRY_ID and opcode == 0:  # global
            name, length = struct.unpack_from("=II", body)
            interface = body[8:8 + length - 1].decode()
            if interface == "wl_output":
                self.outputs[name] = self.bind(name, interface)
                if self.manager:
                    self.watch(name)
            elif interface == MANAGER:
                self.manager = self.bind(name, interface)
                for output in self.outputs:
                    self.watch(output)
        elif obj == REGISTRY_ID and opcode == 1:  # global_remove
            name, = struct.unpack("=I", body)
            self.outputs.pop(name, None)
            self.powers = {k: v for k, v in self.powers.items() if v[0] != name}
        elif obj in self.powers and opcode == 0:  # mode
            self.powers[obj][1] = struct.unpack("=I", body)[0] == 1
        elif obj in self.powers and opcode == 1:  # failed
            del self.powers[obj]

    def run(self):
        buf, was_on = b"", None
        while data := self.sock.recv(65536):
            buf += data
            while len(buf) >= 8:
                obj, header = struct.unpack_from("=II", buf)
                size = header >> 16
                if len(buf) < size:
                    break
                self.event(obj, header & 0xffff, buf[8:size])
                buf = buf[size:]
            modes = [on for _, on in self.powers.values()]
            # no screens, or one still unknown: keep the light as it is
            if not modes or None in modes or any(modes) == was_on:
                continue
            was_on = any(modes)
            apply(light_restore if was_on else light_off)
        sys.exit("compositor closed the connection")


signal.signal(signal.SIGTERM, lambda *_: sys.exit(0))
try:
    Client().run()
finally:
    apply(light_restore)
EOF
    chmod +x "$HOME/.local/bin/cosmic-kbd-backlight"

    # tied to cosmic-session.target so it stays out of KDE/GNOME sessions
    cat > "$HOME/.config/systemd/user/cosmic-kbd-backlight.service" <<'EOF'
[Unit]
Description=Turn off the keyboard backlight while the screen is off (COSMIC)
PartOf=cosmic-session.target
After=cosmic-session.target

[Service]
ExecStart=%h/.local/bin/cosmic-kbd-backlight
Restart=on-failure
RestartSec=5

[Install]
WantedBy=cosmic-session.target
EOF
    systemctl --user daemon-reload
    systemctl --user enable cosmic-kbd-backlight.service
    if systemctl --user --quiet is-active cosmic-session.target; then
        systemctl --user restart cosmic-kbd-backlight.service
    fi
else
    echo "No keyboard backlight found, skipping its service"
fi

# systemd user environment generator: export WAYLAND_DISPLAY for user services
# (grit etc.) by auto-detecting the active wayland socket
#GENERATOR_DIR=/usr/lib/systemd/user-environment-generators
#sudo mkdir -p "$GENERATOR_DIR"
#sudo tee "$GENERATOR_DIR/50-cosmic-wayland.sh" > /dev/null <<'EOF'
#!/bin/sh
# Automatically find and export active Wayland display for systemd user services
#if [ -z "$WAYLAND_DISPLAY" ] && [ -n "$XDG_RUNTIME_DIR" ]; then
#    for sock in "$XDG_RUNTIME_DIR"/wayland-*; do
#        if [ -S "$sock" ]; then
#            echo "WAYLAND_DISPLAY=$(basename "$sock")"
#            break
#        fi
#    done
#fi
#EOF
#sudo chmod +x "$GENERATOR_DIR/50-cosmic-wayland.sh"

echo "Complete!"
