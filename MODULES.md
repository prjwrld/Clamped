# Clamped — MODULES.md

## ClampedSafety (pure, shared with root)
- Owns: helper protocol types, `HelperSafety.decide`, fixed limits (30 s watchdog, 7 % floor).
- Promises: no I/O; same inputs → same answer.
- Hard part: rule order — critical heat and hard battery floor beat everything, then the watchdog, then the service's wish.
- Tests: `HelperSafetyTests` (red-tested).

## ClampedSystem (macOS wrappers)
- Owns: `Sensors` (IOPowerSources, IOPMrootDomain AppleClamshellState, ProcessInfo thermal, IOHIDSystem idle,
  CGSession lock), `IdleSleepAssertion`, `UnixSocketServer/Client`, `Pmset`, `NtfyClient`.
- Failure: a sensor that can't be read returns a safe default (not on battery, lid open, 0 idle).

## ClampedCore (pure app logic)
- Owns: `Settings`, `HookEvent`, `RunTracker`, `Policy`, `HookReply`, `HookInstaller`, `Messages`, daemon protocol, `Paths`.
- Promises: `Policy.decide` is pure; `HookInstaller` touches only Clamped's own hook entries.
- Hard part: run state from noisy hook events (staleness, waiting grace).
- Tests: `PolicyTests`, `RunTrackerTests`, `HookTests` (red-tested where safety-relevant).

## clamped (CLI + hook + service)
- `hook`: stdin JSON → service; prints a permission decision only when the phone answered.
- `daemon`: checks every 5 s → idle assertion + helper heartbeat; handles phone approvals; sends alerts.
- Failure: crash → launchd restarts it; the helper's watchdog covers the gap.

## clamped-helper (root LaunchDaemon)
- Interface: `/var/run/dev.clamped.helper.sock`, JSON lines `heartbeat{holdLid}`, `sleepNow`, `status`;
  only the installing user's UID (and root) are served (`getpeereid`).
- Promises: never leaves `disablesleep 1` behind (start, stop, watchdog, critical heat, 7 %).
- `--dry-run` logs instead of running pmset (used for tests).

## Clamped.app (the Mac app)
- Owns: menu bar status, Setup window (service, Claude hooks, lid helper via macOS admin prompt, phone QR pairing),
  Settings (General, Sleep & Safety, Phone, About/uninstall), Open at Login (SMAppService).
- Carries `clamped` + `clamped-helper` in Contents/Helpers; copies them to ~/.clamped/bin and refreshes them when
  the app's version changes (`ClampedVersion.current`).
- Writes config.json then asks the service to reload; no keep-awake rules of its own.
