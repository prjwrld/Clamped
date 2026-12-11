#!/bin/bash
# Removes the root helper and puts sleep back to normal. Run with sudo.
set -uo pipefail
[ "$(id -u)" = 0 ] || { echo "Run with sudo: sudo $0"; exit 1; }
launchctl bootout system/dev.clamped.helper 2>/dev/null
rm -f /Library/LaunchDaemons/dev.clamped.helper.plist /Library/PrivilegedHelperTools/dev.clamped.helper /var/run/dev.clamped.helper.sock
pmset -a disablesleep 0
echo "Helper removed; normal sleep restored."
