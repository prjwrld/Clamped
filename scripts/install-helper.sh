#!/bin/bash
# Installs the root helper that switches lid sleep. Needs root.
#   From Terminal:      sudo scripts/install-helper.sh
#   From Clamped.app:   run as root with: install-helper.sh <user-uid> <path-to-clamped-helper>
# The helper can only: turn `pmset disablesleep` on/off and sleep the Mac. It resets sleep to normal
# on start, on stop, and if Clamped's service is silent for 30 s.
set -euo pipefail
[ "$(id -u)" = 0 ] || { echo "Run with sudo: sudo $0"; exit 1; }
USER_UID="${1:-${SUDO_UID:-}}"
[ -n "$USER_UID" ] || { echo "usage: install-helper.sh <uid> [helper-path]"; exit 1; }
SRC="${2:-}"
if [ -z "$SRC" ]; then
  USER_HOME=$(dscl . -read "/Users/$(id -un "$USER_UID")" NFSHomeDirectory | awk '{print $2}')
  SRC="$USER_HOME/.clamped/bin/clamped-helper"
fi
DST=/Library/PrivilegedHelperTools/dev.clamped.helper
PLIST=/Library/LaunchDaemons/dev.clamped.helper.plist
[ -x "$SRC" ] || { echo "Helper program missing: $SRC"; exit 1; }

launchctl bootout system/dev.clamped.helper 2>/dev/null || true
mkdir -p /Library/PrivilegedHelperTools
install -o root -g wheel -m 755 "$SRC" "$DST"
cat > "$PLIST" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>Label</key><string>dev.clamped.helper</string>
  <key>ProgramArguments</key><array><string>$DST</string><string>--allowed-uid</string><string>$USER_UID</string></array>
  <key>RunAtLoad</key><true/>
  <key>KeepAlive</key><true/>
  <key>StandardOutPath</key><string>/var/log/clamped-helper.log</string>
  <key>StandardErrorPath</key><string>/var/log/clamped-helper.log</string>
</dict></plist>
PLIST
chown root:wheel "$PLIST"; chmod 644 "$PLIST"
launchctl bootstrap system "$PLIST" || { sleep 1; launchctl bootstrap system "$PLIST"; }
echo "Helper installed. Log: /var/log/clamped-helper.log"
