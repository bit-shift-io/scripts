#!/bin/bash
# Developer setup on Fedora: fish shell, and optionally the folio, krust and
# grit apps built from source as systemd user services.
# OpenCode is separate: see install_opencode.sh
set -euo pipefail

# clone a rust repo, build it and copy the binary into ~/.local/bin
build_rust_app() {
    local repo="$1" bin="$2" dir
    echo "Building and installing $bin..."
    dir=$(mktemp -d)
    git clone "$repo" "$dir"
    cargo build --release --manifest-path "$dir/Cargo.toml"
    mkdir -p "$HOME/.local/bin"
    # write a temp name then rename: cp in-place fails with "Text file busy"
    # if the binary is running, mv does not
    cp "$dir/target/release/$bin" "$HOME/.local/bin/.$bin.new"
    mv -f "$HOME/.local/bin/.$bin.new" "$HOME/.local/bin/$bin"
    rm -rf "$dir"
}

sudo dnf install -y fish git rust cargo

# set fish default
#chsh -s "$(command -v fish)" # dont use this, it breaks all scripts!
chsh -s "$(command -v bash)"

# Configure fish shell via a dedicated conf.d drop-in instead of overwriting
# config.fish. `tee`-ing config.fish wholesale wipes settings other installers
# add (e.g. JAVA_HOME/ANDROID_HOME from install_android_flutter.sh), which then
# breaks Gradle builds. fish sources conf.d/*.fish automatically.
FISH_CONFD="$HOME/.config/fish/conf.d"
mkdir -p "$FISH_CONFD"
cat > "$FISH_CONFD/developer.fish" << 'EOL'
# Developer shell setup (managed by install_developer_apps.sh)
# Add user bin directories to PATH (Fish modern syntax)
fish_add_path ~/.local/bin ~/.opencode/bin

# disable greeting
set fish_greeting ""

# force Qt apps to use Wayland
set -gx QT_QPA_PLATFORM wayland
EOL


# Configure bashrc auto-switch to fish
BASHRC="$HOME/.bashrc"
if grep -q "fish" "$BASHRC"; then
    echo "Fish shell command is already present in $BASHRC. Skipping append."
else
    echo "Appending fish execution to $BASHRC..."
    cat <<'EOT' >> "$BASHRC"

# Switch to fish shell if interactive
if [[ $- == *i* ]]; then
    exec fish
fi
EOT
    echo "Bashrc configuration updated."
fi

# Ask if user wants to install developer apps (folio, grit, krust) at the start
read -rp "Install developer apps (folio, grit, krust)? [y/N] " install_apps
install_apps="${install_apps:-n}"
if [[ "$install_apps" != "y" && "$install_apps" != "Y" ]]; then
    echo "Skipping developer app installation."
else
    echo "Installing developer apps..."

    # Ensure systemd user directory exists
    mkdir -p "$HOME/.config/systemd/user"

    # Install folio first
    echo "=== Processing folio ==="
    systemctl --user stop folio.service 2>/dev/null || true
    build_rust_app https://github.com/bit-shift-io/folio.git folio

    # Same graphical-session wiring as krust/opencode below: a default.target
    # unit is started before Plasma imports WAYLAND_DISPLAY/DISPLAY/XAUTHORITY
    # into the systemd user manager, so folio would inherit an environment with
    # no Wayland/X11 access.
    tee "$HOME/.config/systemd/user/folio.service" > /dev/null << EOL
[Unit]
Description=folio Service
PartOf=graphical-session.target
After=graphical-session.target

[Service]
Type=simple
ExecStart=%h/.local/bin/folio
WorkingDirectory=%h
Restart=always
RestartSec=3

[Install]
WantedBy=graphical-session.target
EOL

    systemctl --user daemon-reload
    # reenable, not enable: WantedBy moved off default.target, so the stale
    # default.target.wants symlink must be dropped or it would still be pulled
    # in early and keep the empty environment.
    systemctl --user reenable folio.service
    systemctl --user start folio.service

    # Install krust next (slowest build due to WASM)
    echo "=== Processing krust ==="
    systemctl --user stop krust.service 2>/dev/null || true
    # Reap any stray krust (e.g. one grit auto-spawned in the past) and wait
    # until the port is actually free, or the rebuilt service can't bind it.
    pkill -x krust 2>/dev/null || true
    for _ in $(seq 1 10); do
        curl -s --max-time 1 "http://127.0.0.1:3000/" >/dev/null 2>&1 || break
        sleep 1
    done
    build_rust_app https://github.com/bit-shift-io/krust.git krust

    # Create and enable krust systemd user service
    mkdir -p "$HOME/.config/systemd/user"

    # Wired to graphical-session.target, not default.target. krust spawns the
    # shell PTY and portable-pty copies krust's *own* environment into it
    # verbatim, so the PTY only ever sees what krust was started with.
    # XDG_RUNTIME_DIR/DBUS_SESSION_BUS_ADDRESS exist from the moment the systemd
    # user manager starts, but WAYLAND_DISPLAY/DISPLAY/XAUTHORITY/
    # XDG_SESSION_TYPE are imported into that manager by the desktop session
    # (Plasma) a moment later. A default.target unit starts before that import,
    # so every terminal it spawns is blind to Wayland/X11. Grit already uses
    # this wiring for exactly this reason.
    tee "$HOME/.config/systemd/user/krust.service" > /dev/null << EOL
[Unit]
Description=krust Web Terminal Service
PartOf=graphical-session.target
After=graphical-session.target

[Service]
Type=simple
ExecStart=%h/.local/bin/krust
WorkingDirectory=%h
Restart=always
RestartSec=3

[Install]
WantedBy=graphical-session.target
EOL

    systemctl --user daemon-reload
    # reenable, not enable: WantedBy moved off default.target, so the stale
    # default.target.wants symlink has to be dropped or the unit would still be
    # pulled in early on the next login and keep the empty environment.
    systemctl --user reenable krust.service
    systemctl --user start krust.service

    # Fail loudly if krust never comes up, instead of printing "Complete" over
    # a service that is crash-looping on a port an orphan still holds.
    krust_up=0
    for _ in $(seq 1 15); do
        if curl -s --max-time 1 "http://127.0.0.1:3000/" >/dev/null 2>&1; then
            krust_up=1
            break
        fi
        sleep 1
    done
    if [[ "$krust_up" -ne 1 ]]; then
        echo "ERROR: krust.service is not serving on :3000 after install" >&2
        exit 1
    fi

    # Build and install grit last: it serves the web UI on :5000 and its web
    # assets are embedded in the binary, so it can only start once krust is
    # confirmed up. Same stop/pkill/port-wait dance as krust above, or the
    # rebuilt service can't bind :5000.
    echo "=== Processing grit ==="
    systemctl --user stop grit.service 2>/dev/null || true
    pkill -x grit 2>/dev/null || true
    for _ in $(seq 1 10); do
        curl -s --max-time 1 "http://127.0.0.1:5000/" >/dev/null 2>&1 || break
        sleep 1
    done
    build_rust_app https://github.com/bit-shift-io/grit.git grit

    # Written here too so a fresh machine provisions without a hand-made unit
    # file. Wired to graphical-session.target (the desktop UI expects it) with
    # Restart=on-failure, matching the existing grit setup.
    tee "$HOME/.config/systemd/user/grit.service" > /dev/null << EOL
[Unit]
Description=Grit Git client daemon
PartOf=graphical-session.target
After=graphical-session.target

[Service]
ExecStart=%h/.local/bin/grit --headless --port 5000
Restart=on-failure

[Install]
WantedBy=graphical-session.target
EOL

    systemctl --user daemon-reload
    systemctl --user enable --now grit.service
    loginctl enable-linger "$USER"

    # Fail loudly if grit never comes up, instead of printing "Complete" over
    # a service that is crash-looping.
    grit_up=0
    for _ in $(seq 1 15); do
        if curl -s --max-time 1 "http://127.0.0.1:5000/" >/dev/null 2>&1; then
            grit_up=1
            break
        fi
        sleep 1
    done
    if [[ "$grit_up" -ne 1 ]]; then
        echo "ERROR: grit.service is not serving on :5000 after install" >&2
        exit 1
    fi
fi

echo "Complete."
