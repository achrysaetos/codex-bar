---
name: verify
description: Launch and drive the Codex Bar macOS menu-bar app (its status item and dropdown menu) through the Accessibility API, and capture proof. Use to confirm any change to the menu-bar title, menu contents, refresh, reconnect, or quit behavior works in the real app rather than only in `swift test`.
---

# Verify Codex Bar

Codex Bar is an AppKit accessory app with no window and no Dock icon. The only user surface is one status item in the macOS menu bar and its dropdown menu. `scripts/cbctl` launches a verification instance and reads or presses that surface through System Events (the macOS Accessibility API). It never uses screen coordinates for input. Screenshots are evidence only.

All commands below run from the repo root. `C=.claude/skills/verify/scripts/cbctl` keeps them short.

## Launch

```bash
C=.claude/skills/verify/scripts/cbctl
$C launch              # live mode: real `codex app-server` and `bunx ccusage` from your PATH
$C launch --no-codex   # PATH=/usr/bin:/bin, so `codex` and `bunx` are missing (failure states)
```

`launch` builds the release binary, starts `.build/release/CodexBar` in the background, and returns once the status item appears in the Accessibility tree (up to 20 s). It prints the pid, the first status-item title, and the evidence directory. It refuses to start while the previous run is still alive. Run `$C stop` first.

Live mode is read-only against your accounts. It spawns its own `codex app-server` with your existing login and reads `~/.codex` through ccusage. It also reads the saved Claude Code login from the keychain and the OpenCode Go key from opencode's `auth.json`, then calls both usage endpoints. `--no-codex` doesn't change that, because those reads don't use PATH. Get the user's approval before a live run on a machine where Claude Code is signed in: the keychain read is theirs to allow. Expect the first title to be `Codex …` and the real quota title within a few seconds.

## Doctor

```bash
$C doctor
```

It checks that the recorded pid is alive and runs this repo's release binary, that no Swift source changed after the build, that Accessibility access is enabled for this host, and that the status item is readable. It also lists other `CodexBar` pids. Those belong to the user, so never read, press, or kill them. It exits nonzero on any `FAIL`. Run it first whenever a step behaves unexpectedly.

## Drive

```bash
$C state [label]                   # dump title, spoken description, and menu items; saves NN-state-<label>.txt
$C wait '<extended regex>' [secs]  # poll the state dump until a line matches (default 30 s)
$C press '<name prefix>'           # AXPress the first menu item whose title starts with the prefix
$C open                            # open the dropdown menu and leave it tracking, as a user click does
$C close                           # close the dropdown menu (AXCancel, so no keystroke reaches another app)
$C shot [label]                    # screenshot of just the status item; saves NN-shot-<label>.png
$C quit                            # press "Quit Codex Bar", require exit within 5 s, check children exited
```

`state` prints one line per field:

```text
title: Cdx 62% · 86% (31m) | Cld 55% · 62% (2h 11m) | Opc 100% · 100% · 75% (5h)
description: Codex usage, 62 percent remaining in the five-hour window, ...
item: Codex	5-hour	62% left	31m
item: Refresh Now (updated at 7:02 PM) [enabled]
```

- `title:` is the menu-bar text. `description:` is the accessibility label, which is also the tooltip.
- `item:` lines are the visible menu items in order. Separators are skipped. Hidden items are absent. Only actionable items carry `[enabled]`, because informational rows are disabled by design.
- Provider rows are tab-separated columns, and only a group's first row starts with the provider name. Match with `[[:space:]]+` between columns, and anchor on stable words (`Refresh Now`, `Quit Codex Bar`, `(1d)`, `5-hour`, `Weekly`). Titles embed live numbers and times.
- `press` works without opening the menu, the same as choosing the item.

The feature map in `features/README.md` lists each user-facing feature and its recipe. Use it as the checklist.

## Evidence

Every run writes to `.verify/runs/<timestamp>-<mode>/` (gitignored). It contains `pid`, `mode`, `stdout.log`, `stderr.log` (the app logs `Codex Bar: …` lines here), `actions.log` (every press, timestamped), `exit-status` (the app's exit code once it ends, where 128+N means signal N), and the numbered `state` and `shot` artifacts in the order you captured them.

Proof standards:

- Drive the user path. Press menu items or change the environment the user controls (PATH, network, login). Never call Swift internals or add test hooks to prove UI behavior.
- Capture before and after. Take a `state` before the action, then the transitional state (`Refreshing…`), then the settled state. A final screen alone doesn't show that the action caused it.
- Check side effects alongside the UI. After `quit` or `stop`, confirm the helper reports every `codex app-server` and `bunx` child as exited. Read `stderr.log` for the logged cause of any failure message.
- Live numbers come from your real account. Assert on shape (`[0-9]+% \(`, `Resets: `), not exact values, unless you control the input.

## Cleanup

```bash
$C stop
```

`stop` sends SIGTERM to the recorded pid only, escalates to SIGKILL after 3 s, reports whether each child it saw has exited, and removes the `.verify/current` pointer. It never kills by process name. The run directory with all evidence stays in `.verify/runs/`. Delete old runs by hand when you no longer need them. Run `stop` after every failed attempt too, so no instance or status item is left behind.

## Constraints

- **macOS permissions.** The host terminal or agent app needs Accessibility access for `state`, `press`, and `wait`, and Screen Recording access for `shot`. `doctor` reports Accessibility. A blank or wallpaper-only screenshot means Screen Recording is missing.
- **Side-by-side instances.** Each instance adds its own status item and its own app-server, so a run can coexist with the user's copy. The helper targets its pid only. Menu-bar overflow can hide the item visually on a crowded menu bar. AX reads still work, but `shot` may capture the wrong spot.
- **Recovery can't be tested in place.** PATH is fixed at launch, so `--no-codex` can't be healed in place. Test recovery with a fresh live launch.
