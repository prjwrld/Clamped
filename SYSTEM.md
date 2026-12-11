# Clamped — SYSTEM.md

Mac menu bar tool that keeps Claude Code (Terminal and desktop app) working when you walk away or close
the lid, then lets the Mac sleep when the work is done. Personal project, open source. No accounts, no server.

## Use cases
1. Give Claude a task, close the lid on the desk charger → it keeps working.
2. Close the lid and travel with the Mac in a backpack (battery, phone hotspot) → it keeps working, at most 2 h.
3. Claude asks permission while you're away → phone shows Approve / Deny → Claude continues.
4. All work done → "done" on the phone → Mac goes to sleep.
5. Low battery, heat, 2 h bag limit, Clamped crash → Mac goes back to normal sleep, phone alert.

## Decisions
- **Swift + SwiftPM, four programs**: `clamped` (CLI, hook, background service), `clamped-helper` (root),
  `Clamped.app` (menu bar), shared libraries. The service runs as a LaunchAgent.
- **Root helper does one thing**: `pmset disablesleep 1|0` + sleep now. Its rules are a pure, tested function
  (`ClampedSafety.HelperSafety`). Resets sleep to normal on start, stop, and 30 s without a heartbeat.
- **Phone = ntfy** (free iOS/Android app, no account). Two secret topics: alerts, and replies from the buttons.
  Your own phone apps can replace the ntfy app later using the same topics.
  2026-12-11: phone briefly turned off, then back on (new topics) for Approve/Deny from the phone.
- **Claude Code only** (Terminal + desktop app share `~/.claude/settings.json` hooks; MEASURED: desktop sessions fire hooks).
- **Backpack mode off by default**; one command turns it on.
- **No pausing agents in v0.1**: guards stop holding and put the Mac to sleep instead (simpler, safer).
- **Privacy**: the service logs event names and tool names only, never prompts, commands or file paths.
- **Never block Claude**: if the service is down or anything fails, the hook exits 0 and prints nothing.

## Numbers
| What | Value | Label |
|---|---|---|
| Helper watchdog | 30 s | TARGET (Latte uses 30) |
| Service check / heartbeat interval | 5 s | TARGET |
| Helper check interval | 2 s | TARGET |
| Watchdog fired after last heartbeat (dry run) | 32 s | MEASURED 2026-12-11 |
| Battery floor | 25 % (hard 7 %) | MEASURED (Latte default) |
| Backpack limit | 2 h | TARGET (trips < 2 h) |
| Heat: lid closed on charger / on battery | sleep if "hot" / "warm" for 10 min; "critical" → now | MEASURED / TARGET |
| Away = lid closed, screen locked, or idle ≥ | 2 min | MEASURED (Latte default) |
| Keep awake while a permission waits | 5 min | MEASURED (Latte default) |
| Phone approval expires | 10 min (hook timeout 15 min) | MEASURED (Latte default) |
| "Done" alert only for turns longer than | 1 min | MEASURED (Latte default) |
| Run counts as gone after silence | 20 min (2 h if a tool is running) | MEASURED (Latte default) |
| Hook → service timeout | 2 s (permission: 880 s) | TARGET |
| Phone → Mac | one long-lived ntfy connection for both topics (ntfy.sh allows ~1 request / 5 s); reconnect 2 s → 60 s + jitter | DECISION |
| "sleep" from the phone (or menu Sleep Now) | sleeps now whatever Claude is doing; Clamped holds nothing until you're back at the Mac (so a dark wake can't re-hold the lid) | DECISION |
| "status" from the phone | read-only reply; at most 1 reply / 3 s; other text gets a help reply | DECISION |
| After an answer or expiry | the phone alert is replaced (same ntfy sequence ID) with one without buttons | DECISION |
| MacBook Air M5 battery, light use | ~8.5 h | MEASURED 2026-12-06 |

## Consistency
- Lid-sleep switch: CONSISTENT — the helper owns it and reads back `pmset -g`.
- Approvals: one random ID per request; the first answer wins; later taps are ignored.
- Run counts, worked time: EVENTUAL (in memory, rebuilt from hook events).

## Rules without an automated test (UNTESTED)
- Sensor readings (battery, lid, heat, idle, screen lock): checked by hand on this Mac (battery 19 % read correctly).
- ntfy round trip: checked by hand 2026-12-11 on a Pixel 3a (`clamped phone test-approve`: alert sent, Approve tap received by the Mac). No automated test.
- A real Claude permission prompt answered from the phone while away: not yet tried.
- Real `pmset disablesleep` + lid close: helper installed 2026-12-11; a full lid-closed run is not yet tried.
- Helper: "always release before the sleep cooldown" and pmset readback (Gemini review 2026-12-12) live in clamped-helper/main.swift, not in a unit test.
