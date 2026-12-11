# Clamped

Give Claude Code a task, close your MacBook's lid, walk away. Clamped keeps the Mac working while
Claude works, sends permission questions to your phone, and lets the Mac sleep when the work is done.

- Works with Claude Code in Terminal and in the Claude desktop app (it uses Claude Code's official hooks).
- Lid closed on a charger, or (opt-in) in a backpack on battery for up to 2 hours.
- Phone alerts and Approve / Deny buttons through the free [ntfy](https://ntfy.sh) app. No account, no Clamped server.
- Safety first: battery floor (25 %, hard stop at 7 %), heat limits, a 2-hour backpack limit, and a
  30-second dead-man's switch that restores normal sleep if Clamped stops responding.

Requires macOS 15+, Xcode command-line tools (Swift 6), and an admin password once for lid-closed mode.

## Install

1. Build it: `scripts/make-app.sh` (makes `dist/Clamped.app` and `dist/Clamped-<version>.dmg`).
2. Drag **Clamped.app** into Applications and open it.
3. Click **Set Up Everything**. It installs the background service, connects Claude Code (backs up
   `~/.claude/settings.json` first) and asks for your password once for lid-closed mode.
4. Optional: **Phone → Set Up**, scan the QR code with your phone, tap **Test Approve/Deny**.

Restart open Claude sessions afterwards. Updating = replace the app and open it; it refreshes its parts itself.
Prefer Terminal? `scripts/install.sh` and `sudo scripts/install-helper.sh` do the same.

## How it works

| Piece | Runs as | Job |
|---|---|---|
| `clamped hook` | called by Claude Code | Passes each hook event to the service. Never blocks Claude: if anything fails it prints nothing. |
| `clamped daemon` | you (LaunchAgent) | Tracks sessions, holds a "don't idle-sleep" request while Claude works, applies the guards, talks to your phone. |
| `clamped-helper` | root (LaunchDaemon) | Only switches `pmset disablesleep` and sleeps the Mac. Resets to normal sleep on start, on stop, and after 30 s without a heartbeat. |
| `Clamped.app` | you | Menu bar status, setup, settings (sleep when done, backpack mode, battery, heat, phone), uninstall. Carries the other programs inside it. |

## Privacy

Everything stays on your Mac. Logs contain event and tool names only, never prompts, commands or file paths.
Phone messages go through ntfy topics that only you know: treat the topic like a password, or run your own ntfy server
(`clamped phone setup https://your-server`).

## Uninstall

Clamped → Settings → About → **Uninstall Clamped…** (or `scripts/uninstall.sh` + `sudo scripts/uninstall-helper.sh`).

## Development

```bash
swift build
swift test
```

The helper's safety rules live in `Sources/ClampedSafety/HelperSafety.swift` and the keep-awake rules in
`Sources/ClampedCore/Policy.swift`. Both are pure functions with unit tests. See `SYSTEM.md` and `MODULES.md`.

## Not yet

Pausing agents (instead of sleeping), stuck-loop detection, deferring macOS updates, Codex/other agents,
answering multi-choice questions from the phone, signed/notarized releases.

## License

MIT, see [LICENSE](LICENSE).

Clamped is an independent project. It is not affiliated with or endorsed by Anthropic.
Claude and Claude Code are trademarks of Anthropic.
