#!/bin/bash
# Installs Clamped for the current user. No admin password needed.
# Lid-closed mode needs the helper too: sudo scripts/install-helper.sh
set -euo pipefail
cd "$(dirname "$0")/.."

BIN="$HOME/.clamped/bin"
AGENT="$HOME/Library/LaunchAgents/dev.clamped.daemon.plist"
LOGS="$HOME/Library/Logs/Clamped"

echo "Building…"
swift build -c release --product clamped
swift build -c release --product clamped-helper
mkdir -p "$BIN" "$LOGS"
cp .build/release/clamped .build/release/clamped-helper "$BIN/"

echo "Starting the background service…"
cat > "$AGENT" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>Label</key><string>dev.clamped.daemon</string>
  <key>ProgramArguments</key><array><string>$BIN/clamped</string><string>daemon</string></array>
  <key>RunAtLoad</key><true/>
  <key>KeepAlive</key><true/>
  <key>ProcessType</key><string>Interactive</string>
  <key>StandardOutPath</key><string>$LOGS/clampedd.log</string>
  <key>StandardErrorPath</key><string>$LOGS/clampedd.log</string>
</dict></plist>
PLIST
launchctl bootout "gui/$(id -u)/dev.clamped.daemon" 2>/dev/null || true
launchctl bootstrap "gui/$(id -u)" "$AGENT"

echo "Connecting Claude Code…"
"$BIN/clamped" install-hooks

scripts/make-app.sh

cat <<MSG

Done. Next steps:
  1. Lid-closed mode (asks for your admin password once):  sudo scripts/install-helper.sh
  2. Phone alerts and approvals:                            $BIN/clamped phone setup
  3. Menu bar app: open dist/Clamped.app (drag it to Applications to keep it)
  4. Backpack mode (lid closed on battery, max 2 h):        $BIN/clamped config set lid-on-battery on
  Check anytime:                                            $BIN/clamped status
MSG
