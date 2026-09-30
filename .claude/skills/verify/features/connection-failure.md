# Connection failure and reconnect

When Codex can't be reached, the menu explains why and when it will retry, and the app keeps retrying with backoff (2, 5, 15, 30, then 60 s). When `codex` isn't installed, the message tells the user to install it or add it to PATH.

## Sub-features

- `fail-missing-cli` shows `The Codex CLI is unavailable. Install it or add codex to PATH. Reconnecting in <n> seconds.`
- `fail-backoff` increases the retry delay on consecutive failures.
- `fail-refresh-retries` lets `Refresh Now` retry immediately instead of waiting out the backoff.
- `fail-reconnect-menu-open` reconnects on schedule even while the dropdown menu is open.
- `fail-logged` writes the underlying cause to stderr as `Codex Bar: …`.

## How to get to it (user POV)

- Run Codex Bar on a machine without `codex` on PATH.
- Kill the `codex app-server` child while the menu is open.
- Sign out with `codex logout` or lose network. These paths aren't scripted yet.

## Driving it with cbctl

Preconditions:

- `$C launch --no-codex` has run and `$C wait '^title: Codex \(unavailable\)' 10` matched.

- **Message.** Run `$C wait 'Install it or add codex to PATH\. Reconnecting in [0-9]+ seconds\.$' 15`. The status row and the `description:` line both match.
- **Backoff.** Take states about 1 s, 3 s, 10 s, and 22 s after launch with `$C state backoff-<n>`. The `Reconnecting in` delay reads 2, 5, 15, then 30 seconds.
- **Manual retry.** Run `$C press 'Refresh Now'`, then `$C state after-retry`. The message is shown again with the next delay, and the attempt appears in `stderr.log` as another `env: codex: No such file or directory`.
- **Reconnect with the menu open.** In a live launch, run `$C open`, then `kill -9 "$(pgrep -P "$(cat .verify/current/pid)" -f app-server)"`. Within 5 s, `pgrep -P "$(cat .verify/current/pid)" -f app-server` prints a new pid and `$C state menu-open` no longer shows `exited unexpectedly`, while the menu is still open. Run `$C close` afterwards.
- **Logged cause.** Read `stderr.log` in the run directory. It contains `Codex Bar: env: codex: No such file or directory`, and `Codex Bar: Local token usage unavailable: ccusage exited with status 127`.

## Gotchas

- PATH is fixed at launch, so this instance can't recover. Test recovery with a fresh live launch.
- Missing `codex` fails in milliseconds, so a state read 3 s after launch is already on the second attempt (5 s). Time the backoff reads from launch.
- `--no-codex` also removes `bunx`, so the tokens row reads `Unavailable` for a separate reason.
- Reading state never opens the menu, so `state` and `wait` alone can't reproduce menu-tracking bugs. Use `$C open`. While it's open, `sample <pid> 1` shows `NSMenuTrackingSession` on the main thread.
