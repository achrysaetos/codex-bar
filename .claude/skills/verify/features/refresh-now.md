# Refresh Now

`Refresh Now` re-reads quota from Codex and token usage from ccusage. While running, the item reads `Refreshing…` and is disabled. Afterwards it reads `Refresh Now (updated at <time>)`. The keyboard equivalent is `r` while the menu is open.

## Sub-features

- `refresh-start` switches the item to `Refreshing…` and disables it until every provider's fetch and ccusage run finishes.
- `refresh-finish` re-enables the item with a new `updated at` time.
- `refresh-stale-label` appends `, stale` when the tokens came from account data and the account read failed.

## How to get to it (user POV)

- Click the status item, then choose `Refresh Now`.
- Press `r` while the menu is open.

## Driving it with cbctl

Preconditions:

- Live launch. `$C wait '^item: Refresh Now \(updated at [^)]+\) \[enabled\]$' 60` has matched once.

- **Before.** Record the current time. Run `$C state before-refresh`. Note the `updated at` time.
- **Press.** Choose Refresh Now. Run `$C press 'Refresh Now'`. `actions.log` gets a timestamped line.
- **In progress.** Run `$C wait '^item: Refreshing…$' 5`. The item reads `Refreshing…` without `[enabled]`.
- **Settled.** Run `$C wait '^item: Refresh Now \(updated at [^)]+\) \[enabled\]$' 60`, then `$C state after-refresh`. The time is the same as or later than before, and matches the wall clock at the press.
- **Proof.** Run `$C shot after-refresh`, and keep both state files.

## Gotchas

- Refresh Now is the only progress indicator. The provider rows keep their last values while a refresh runs.
- A refresh finishing within the same minute shows the same `updated at` time. Prove the refresh ran with the `Refreshing…` capture, not a time change.
- The `r` shortcut only works while the menu is open. AX `press` is the reliable way in.
