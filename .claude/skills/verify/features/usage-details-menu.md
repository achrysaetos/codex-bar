# Usage details menu

Opening the status item shows one section per provider. The Codex section has a `Codex` header, one line per quota window with its percentage left and a countdown to its reset (hours and minutes for 5-hour, days and hours for weekly, weeks and days for monthly), the rolling token totals for the last 1, 7, and 30 days, and a status line only when something needs attention.

## Sub-features

- `menu-header` starts the section with `Codex`.
- `menu-windows` lists `5-hour: <n>% left · resets in <h>h <m>m` and `Weekly: <n>% left · resets in <d>d <h>h`.
- `menu-tokens` shows `Tokens: <a> (1d) · <b> (7d) · <c> (30d)` in compact units (K, M, B).
- `menu-status` shows a status line such as `Refreshing…` or a failure message, and hides it when everything loaded.

## How to get to it (user POV)

- Click the status item in the menu bar.

## Driving it with cbctl

Preconditions:

- Live launch. `codex` is signed in and `bunx` is on PATH.

- **Windows.** Wait for data. Run `$C wait '^item: Weekly: [0-9]+% left · resets in [0-9]+[dhm]' 20`. `$C state menu` shows `item: Codex` followed by `item: 5-hour: <n>% left · resets in <h>h <m>m`.
- **Tokens.** Wait for ccusage. Run `$C wait '^item: Tokens: [0-9.]+[KMB]? \(1d\) · [0-9.]+[KMB]? \(7d\) · [0-9.]+[KMB]? \(30d\)$' 60`. The row matches.
- **Status line hidden.** Once settled, `$C state settled` has no item between the `Tokens:` row and `Refresh Now`.
- **Status line shown.** Run `$C stop` and `$C launch --no-codex`, then `$C state failure`. The section reads `Codex`, `Unavailable`, `Tokens: Unavailable`, then the failure message.

## Gotchas

- Opening the menu isn't needed. AX reads the items while it's closed, and `shot` captures only the status item, not the open menu.
- Window names fall back to `Primary` and `Secondary` when the server omits the window duration. That's the correct display, not a failure.
- A window line without `· resets` means the provider sent no reset time for it.
- A cold `bunx` can take tens of seconds to download ccusage. Give the tokens wait 60 s or more on a fresh machine.
