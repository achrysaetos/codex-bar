# Quit

`Quit Codex Bar` (keyboard `q` while the menu is open) exits the app, removes its status item, and stops the `codex app-server` and any ccusage process it started.

## Sub-features

- `quit-exit` exits the process within a few seconds.
- `quit-children` stops the app-server child and any in-flight `bunx ccusage` group.

## How to get to it (user POV)

- Click the status item, then choose `Quit Codex Bar`.
- Press `q` while the menu is open.

## Driving it with cbctl

Preconditions:

- Live launch. `$C doctor` lists at least one app-server child.

- **Quit.** Choose Quit Codex Bar. Run `$C quit`. It prints `pressed "Quit Codex Bar"`, `pid <n> exited after Quit`, and one `ok   child <pid> exited` line per child.
- **Cleanup record.** Run `$C stop`. It prints `already exited` and keeps the evidence directory.

## Gotchas

- A `LEAK child <pid> still running` line fails the recipe even though the app itself exited.
- Children spawned after the helper's snapshot (a ccusage run that starts during quit) aren't listed. Run `pgrep -P <app pid>` just before quitting when you need them covered.
