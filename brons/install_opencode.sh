#!/bin/bash
# Install OpenCode on Fedora (COPR), write its config + network watchdog plugin,
# and run it as a systemd user service on :49374.
set -euo pipefail

# if the COPR build breaks, use the official installer instead:
#   curl -fsSL https://opencode.ai/install | bash
sudo dnf copr enable -y sureclaw/opencode
sudo dnf install -y opencode

# === OpenCode configuration ===
OPENCODE_DIR="$HOME/.config/opencode"
mkdir -p "$OPENCODE_DIR/plugins"
mkdir -p "$OPENCODE_DIR"

# network watchdog plugin
cat > "$OPENCODE_DIR/plugins/network-watchdog.js" << 'ENDJS'
// ~/.config/opencode/plugins/network-watchdog.js
import { Plugin } from "@opencode/plugin";
import { exec } from "node:child_process";
import fs from "node:fs";
import path from "node:path";
import os from "node:os";

export default Plugin.define({
  id: "network-watchdog",
  async setup(ctx) {
    let isOnline = true;
    let wasOffline = false;
    let activeSessionID = null;
    let timer = null;

    const PING_INTERVAL_MS = 5000;
    const CONFIG_DIR = path.join(os.homedir(), ".config", "opencode");
    const STATE_FILE = path.join(CONFIG_DIR, ".watchdog-state");

    function isEnabled() {
      return fs.existsSync(STATE_FILE);
    }

    function notifyUser(title, message, variant = "info") {
      if (ctx.tui?.showToast) {
        try {
          ctx.tui.showToast({ body: { title, message, variant } });
          return;
        } catch {}
      }

      const urgency = variant === "error" || variant === "warning" ? "critical" : "normal";
      const cmd =
        process.platform === "linux"
          ? `notify-send -u ${urgency} "${title}" "${message}"`
          : process.platform === "darwin"
            ? `osascript -e 'display notification "${message}" with title "${title}"'`
            : null;

      if (cmd) exec(cmd, () => {});
    }

    async function checkNetwork() {
      try {
        const controller = new AbortController();
        const timeoutId = setTimeout(() => controller.abort(), 2000);
        const res = await fetch("https://1.1.1.1", { method: "HEAD", signal: controller.signal });
        clearTimeout(timeoutId);
        return res.ok;
      } catch {
        return false;
      }
    }

    async function waitForSessionIdle(sessionId, maxAttempts = 10) {
      for (let i = 0; i < maxAttempts; i++) {
        try {
          if (ctx.session?.get) {
            const res = await ctx.session.get({ path: { id: sessionId } });
            const status = res.data?.status || res.status;
            if (status !== "busy" && status !== "running") return true;
          }
        } catch {}
        await new Promise((r) => setTimeout(r, 500));
      }
      return true;
    }

    async function handleReconnection() {
      let targetSession = activeSessionID;

      if (!targetSession && ctx.session?.list) {
        try {
          const sessions = await ctx.session.list();
          const active = sessions.data?.find((s) => s.status === "busy" || s.active);
          if (active) targetSession = active.id;
        } catch {}
      }

      if (!targetSession) {
        notifyUser("Network Watchdog", "Reconnected, but no active session found.", "warning");
        wasOffline = false;
        return;
      }

      notifyUser("Network Watchdog", "Internet restored! Resuming session...", "info");

      try {
        if (ctx.session?.abort) {
          await ctx.session.abort({ path: { id: targetSession } }).catch(() => {});
        }
        await waitForSessionIdle(targetSession);

        if (ctx.session?.prompt) {
          await ctx.session.prompt({
            path: { id: targetSession },
            body: { parts: [{ type: "text", text: "continue" }] },
          });
        }
        wasOffline = false;
      } catch (err) {
        notifyUser("Watchdog Error", `Recovery failed: ${err.message}`, "error");
      }
    }

    // Register /network-watchdog <on|off> command
    await ctx.command.transform((editor) => {
      editor.add({
        name: "network-watchdog",
        description: "Toggle network watchdog background monitor (on|off)",
        execute: async ({ sessionID, prompt, delivery }) => {
          const args = prompt.text.trim();
          if (args === "on") {
            fs.writeFileSync(STATE_FILE, "");
            await ctx.session.prompt({
              sessionID,
              text: "Network watchdog enabled.",
              delivery,
            });
          } else if (args === "off") {
            fs.unlinkSync(STATE_FILE);
            await ctx.session.prompt({
              sessionID,
              text: "Network watchdog disabled.",
              delivery,
            });
          } else {
            await ctx.session.prompt({
              sessionID,
              text: "Usage: /network-watchdog <on|off>",
              delivery,
            });
          }
        },
      });
    });

    // Subscribe to session events to track active session
    const eventController = new AbortController();
    void (async () => {
      for await (const event of ctx.event.subscribe({ signal: eventController.signal })) {
        const extractedID =
          event.properties?.sessionID ||
          event.properties?.id ||
          event.payload?.sessionID ||
          event.sessionID ||
          (event.type === "session.created" ? event.properties?.id : null);

        if (extractedID) {
          activeSessionID = extractedID;
        }
      }
    })();

    // Start network monitoring timer
    timer = setInterval(async () => {
      if (!isEnabled()) return;

      const reachable = await checkNetwork();

      if (!reachable) {
        if (isOnline) {
          notifyUser("Network Watchdog", "Connection dropped. Waiting...", "warning");
        }
        isOnline = false;
        wasOffline = true;
      } else {
        isOnline = true;
        if (wasOffline) {
          await handleReconnection();
        }
      }
    }, PING_INTERVAL_MS);

    // Return cleanup function
    return () => {
      clearInterval(timer);
      eventController.abort();
    };
  },
});
ENDJS

# Overwrite the config file with the desired settings
cat > "$OPENCODE_DIR/opencode.jsonc" << 'ENDEOF'
{
  "$schema": "https://opencode.ai/config.json",
  "provider": {
    "options": {
      "timeout": 300000,
      "chunkTimeout": 10000,
      "keepAlive": true,
      "keepAliveMsecs": 5000
    }
  },
  "compaction": {
    "auto": true,
    "threshold": 0.65
  },
  "lsp": true,
  "permission": {
    "write": "allow",
    "apply_patch": "allow",
    "todowrite": "allow",
    "skill": {
      "*": "allow"
    },
    "read": {
      "*": "allow",
      "data": "allow",
      "data/**": "allow",
      "~/.cargo": "allow",
      "~/.cargo/**": "allow",
      "/tmp": "allow",
      "/tmp/**": "allow",
      "/var/tmp": "allow",
      "/var/tmp/**": "allow"
    },
    "edit": {
      "*": "allow",
      "data": "allow",
      "data/**": "allow",
      "~/.cargo": "allow",
      "~/.cargo/**": "allow",
      "/tmp": "allow",
      "/tmp/**": "allow",
      "/var/tmp": "allow",
      "/var/tmp/**": "allow"
    },
    "bash": {
      "*": "allow",
      "*data*": "allow",
      "git commit*": "allow",
      "git push*": "allow"
    }
  },
  "plugin": [
    "./plugins/network-watchdog.js",
    "superpowers@git+https://github.com/obra/superpowers.git"
  ]
}
ENDEOF


echo "OpenCode configuration complete."

# === OpenCode startup service ===
# V2 service mode registers this foreground server for normal TUI discovery,
# so systemd and terminal clients share one server rather than competing ones.
OPENCODE_BIN="$(command -v opencode)"
mkdir -p "$HOME/.config/systemd/user"

# Read and confirm before stopping anything. Blank preserves the current (or
# automatically generated) password; never store the secret in the unit file.
while true; do
    if ! IFS= read -rsp "OpenCode password (blank keeps current/generated password): " OPENCODE_PASSWORD_INPUT; then
        echo "ERROR: Could not read OpenCode password; service setup cancelled." >&2
        exit 1
    fi
    echo >&2
    [[ -z "$OPENCODE_PASSWORD_INPUT" ]] && break
    if ! IFS= read -rsp "Confirm OpenCode password: " OPENCODE_PASSWORD_CONFIRM; then
        echo "ERROR: Could not confirm OpenCode password; service setup cancelled." >&2
        exit 1
    fi
    echo >&2
    [[ "$OPENCODE_PASSWORD_INPUT" == "$OPENCODE_PASSWORD_CONFIRM" ]] && break
    unset OPENCODE_PASSWORD_INPUT OPENCODE_PASSWORD_CONFIRM
    echo "Passwords do not match. Please try again." >&2
done

# Stop supervision before changing settings (each service set stops the old
# background server). This also migrates an automatically started V2 daemon.
systemctl --user stop opencode.service 2>/dev/null || true
"$OPENCODE_BIN" service set hostname 0.0.0.0
"$OPENCODE_BIN" service set port 49374
"$OPENCODE_BIN" service unset disabled

if [[ -n "$OPENCODE_PASSWORD_INPUT" ]]; then
    "$OPENCODE_BIN" service set password "$OPENCODE_PASSWORD_INPUT" > /dev/null
fi
unset OPENCODE_PASSWORD_INPUT OPENCODE_PASSWORD_CONFIRM

# Escape systemd specifiers in the resolved executable path.
OPENCODE_EXEC="${OPENCODE_BIN//%/%%}"
# The agent's tool subprocesses are forked by *this* server, not by the krust
# PTY (the TUI just talks to the shared V2 service), so it needs the same
# graphical-session wiring as krust/grit. Otherwise the tools it spawns inherit
# an environment with no WAYLAND_DISPLAY/DISPLAY and cannot open a GUI.
cat > "$HOME/.config/systemd/user/opencode.service" << EOL
[Unit]
Description=OpenCode shared API and web service
PartOf=graphical-session.target
After=graphical-session.target

[Service]
Type=simple
ExecStart="$OPENCODE_EXEC" serve --service
WorkingDirectory=%h
Environment="PATH=%h/.local/bin:%h/.opencode/bin:%h/.cargo/bin:/usr/local/bin:/usr/bin:/bin"
Restart=on-failure
RestartSec=3

[Install]
WantedBy=graphical-session.target
EOL

systemctl --user daemon-reload
loginctl enable-linger "$USER"
# reenable, not enable: WantedBy moved off default.target, so the stale
# default.target.wants symlink must be dropped or the unit would still start
# before the desktop session has imported WAYLAND_DISPLAY and friends.
systemctl --user reenable opencode.service
systemctl --user start opencode.service

echo "OpenCode web UI: http://<LAN-IP>:49374 (allow TCP 49374 on your LAN firewall if needed)."
echo "Authentication username: opencode. The configured password is stored by OpenCode, not in the unit file."
echo "If your browser requires pairing, run: opencode pair --url http://<LAN-IP>:49374"
echo "Open the generated one-time link on that device. Do not expose this port to the internet."
echo "Complete."
