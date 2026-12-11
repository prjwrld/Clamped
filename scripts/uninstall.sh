#!/bin/bash
# Removes Clamped for the current user (hooks, service, files). Helper: sudo scripts/uninstall-helper.sh
set -uo pipefail
"$HOME/.clamped/bin/clamped" uninstall-hooks || true
launchctl bootout "gui/$(id -u)/dev.clamped.daemon" 2>/dev/null
rm -f "$HOME/Library/LaunchAgents/dev.clamped.daemon.plist"
rm -rf "$HOME/.clamped"
echo "Removed. Settings kept in ~/Library/Application Support/Clamped (delete it to forget your phone topics)."
[ -e /Library/PrivilegedHelperTools/dev.clamped.helper ] && echo "The lid helper is still installed: sudo scripts/uninstall-helper.sh"
exit 0
