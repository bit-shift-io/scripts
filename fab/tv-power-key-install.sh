#!/bin/bash
# Installs a system-wide F12 listener that toggles the Samsung TV via LIRC (irsend).
# Runs as a root systemd service reading /dev/input directly, so it works at the
# login screen, lock screen and inside any user session.
#
# Hardware: a USB IR blaster that shows up as /dev/lirc0 (e.g. Iguanaworks / IR Droid).
# Remote: Samsung AA59-00431A; the closest LIRC database match is AA59-00489A.
#
# Useful LIRC commands afterwards:
#   irsend LIST "" ""                      list registered remotes
#   irsend LIST <remote> ""                list a remote's codes
#   irw                                    show codes received from a physical remote
#   irrecord --device=/dev/lirc0 MyRemote  record your own remote config
set -euo pipefail

KEY="${TV_POWER_KEY:-KEY_F12}"
REMOTE_FILE="${TV_REMOTE_FILE:-samsung/AA59-00489A.lircd.conf}"
REMOTE_URL="https://sourceforge.net/p/lirc-remotes/code/ci/master/tree/remotes/${REMOTE_FILE}?format=raw"
LIRC_CONF_DIR=/etc/lirc/lircd.conf.d
LISTENER=/usr/local/bin/tv-power-key.py
UNIT=/etc/systemd/system/tv-power-key.service

echo "installing dependencies..."
sudo dnf install -y python3-evdev lirc curl

echo "configuring lircd..."
# Use the generic /dev/lirc0 driver instead of devinput (which only reads keyboards).
sudo sed -i -E 's/^(\s*driver\s*=\s*).*/\1default/' /etc/lirc/lirc_options.conf
# The stock devinput remote config clashes with the default driver; park it.
if [ -f "$LIRC_CONF_DIR/devinput.lircd.conf" ]; then
  sudo mv "$LIRC_CONF_DIR/devinput.lircd.conf" "$LIRC_CONF_DIR/devinput.lircd.dist"
fi

echo "downloading remote config (${REMOTE_FILE})..."
REMOTE_DEST="$LIRC_CONF_DIR/$(basename "$REMOTE_FILE")"
sudo curl -fsSL "$REMOTE_URL" -o "$REMOTE_DEST"
# irsend needs the remote's name as declared in the file, not the file name.
REMOTE_NAME="$(awk '/^[[:space:]]*name[[:space:]]/ {print $2; exit}' "$REMOTE_DEST")"
if [ -z "$REMOTE_NAME" ]; then
  echo "could not find a remote name in $REMOTE_DEST" >&2
  exit 1
fi
echo "remote name: ${REMOTE_NAME}"

sudo systemctl enable lircd.service
sudo systemctl restart lircd.service

echo "writing listener to ${LISTENER}..."
sudo tee "$LISTENER" > /dev/null << 'EOL'
#!/usr/bin/env python3
# Listens on every keyboard for one key and sends the TV power IR code.
import asyncio, os, subprocess, time
import evdev
from evdev import ecodes

KEY = ecodes.ecodes[os.environ.get("TV_POWER_KEY", "KEY_F12")]
REMOTE = os.environ.get("TV_REMOTE", "Samsung")
DEBOUNCE = 1.0  # seconds; the TV ignores rapid repeats anyway
last = 0.0
watched = {}

def press():
    global last
    now = time.monotonic()
    if now - last < DEBOUNCE:
        return
    last = now
    subprocess.run(["irsend", "SEND_ONCE", REMOTE, "KEY_POWER"], check=False)

async def listen(dev):
    try:
        async for ev in dev.async_read_loop():
            if ev.type == ecodes.EV_KEY and ev.code == KEY and ev.value == 1:
                press()
    except OSError:
        pass  # device unplugged
    finally:
        watched.pop(dev.path, None)

async def main():
    # Rescan periodically so keyboards plugged in later (or after resume) are picked up.
    while True:
        for path in evdev.list_devices():
            if path in watched:
                continue
            try:
                dev = evdev.InputDevice(path)
            except OSError:
                continue
            if KEY in dev.capabilities().get(ecodes.EV_KEY, []):
                watched[path] = asyncio.create_task(listen(dev))
            else:
                dev.close()
        await asyncio.sleep(5)

asyncio.run(main())
EOL
sudo chmod 755 "$LISTENER"

echo "creating systemd service..."
sudo tee "$UNIT" > /dev/null << EOL
[Unit]
Description=Toggle Samsung TV power on ${KEY}
After=lircd.service
Wants=lircd.service

[Service]
Environment=TV_POWER_KEY=${KEY}
Environment=TV_REMOTE=${REMOTE_NAME}
ExecStart=/usr/bin/python3 ${LISTENER}
Restart=always
RestartSec=2

[Install]
WantedBy=multi-user.target
EOL

# Separate oneshot so it fires once per boot/shutdown, not every time the listener restarts.
# KEY_POWER is a toggle; if the remote config has discrete on/off codes, use those instead.
ON_CODE=KEY_POWER; OFF_CODE=KEY_POWER
if grep -qw KEY_POWERON "$REMOTE_DEST"; then ON_CODE=KEY_POWERON; fi
if grep -qw KEY_POWEROFF "$REMOTE_DEST"; then OFF_CODE=KEY_POWEROFF; fi
echo "creating boot/shutdown service (boot: ${ON_CODE}, shutdown: ${OFF_CODE})..."
sudo tee /etc/systemd/system/tv-power-boot.service > /dev/null << EOL
[Unit]
Description=Turn Samsung TV on at boot and off at shutdown
# Ordered after lircd, so at shutdown this stops (sending OFF) before lircd does.
After=lircd.service
Wants=lircd.service

[Service]
Type=oneshot
RemainAfterExit=yes
# Give lircd a moment to open the IR device.
ExecStartPre=/usr/bin/sleep 2
ExecStart=/usr/bin/irsend SEND_ONCE ${REMOTE_NAME} ${ON_CODE}
ExecStop=/usr/bin/irsend SEND_ONCE ${REMOTE_NAME} ${OFF_CODE}

[Install]
WantedBy=multi-user.target
EOL

sudo systemctl daemon-reload
sudo systemctl enable --now tv-power-key.service
sudo systemctl enable tv-power-boot.service

echo "testing: sending KEY_POWER once (TV should toggle)..."
irsend SEND_ONCE "$REMOTE_NAME" KEY_POWER || echo "Note: test send failed, check the IR blaster is plugged in (ls /dev/lirc*)."

echo "done. Press ${KEY#KEY_} to toggle the TV. Logs: journalctl -u tv-power-key -f"
