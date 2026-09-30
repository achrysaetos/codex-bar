# Codex Bar verification map

This directory is the maintained source for verifying Codex Bar's user-facing behavior. Read this index first, then use the matching feature file as the recipe. `C` means `.claude/skills/verify/scripts/cbctl`, run from the repo root.

## Baseline preconditions

- No verification run is active. `$C stop` reports `no active run`.
- Live recipes need `codex` on PATH and a ChatGPT login from `codex login`. Token rows also need `bunx`.
- Failure recipes use `$C launch --no-codex` and need nothing else.
- `$C doctor` passes before the first action.
- Never drive a `CodexBar` pid that this run didn't start. `doctor` lists those.

## Driving conventions

- Read state with `$C state <label>` and wait with `$C wait '<regex>'`. Never sleep and hope.
- Press items with `$C press '<title prefix>'`. Titles embed live values, so match the stable prefix.
- Live values come from the real account. Assert on shape unless the recipe controls the input.

## Proof and skip reporting

- Capture state before the action, the transitional state, and the settled state.
- Attach one `shot` of the status item for any title change.
- Report the run directory (`.verify/runs/<timestamp>-<mode>/`) with every result.
- If a live precondition is missing (no `codex`, no login, no `bunx`), report the recipe as skipped with the unmet precondition. Don't report it as verified through `--no-codex`.

## Feature entry contract

Each feature file starts with an H1 title and one paragraph about the user-visible behavior. It then has exactly four H2 sections in this order: `Sub-features`, `How to get to it (user POV)`, `Driving it with cbctl`, `Gotchas`.

## Features

- [Menu-bar title](menu-bar-title.md). Remaining quota and reset countdowns in the menu bar.
- [Usage details menu](usage-details-menu.md). Per-window quota, reset times, token totals, and status line.
- [Refresh Now](refresh-now.md). Manual refresh with a live "updated at" time.
- [Connection failure and reconnect](connection-failure.md). What the user sees when Codex is unavailable.
- [Quit](quit.md). Quitting removes the item and stops the app-server.
- [Claude and OpenCode Go](other-providers.md). Extra provider sections from saved logins.
