# Usage details menu

Opening the status item shows one group of rows per provider, separated by lines. Each row has aligned columns: the provider name (first row of the group only), the window, the percentage left, and a countdown to its reset in the window's units (hours and minutes for 5-hour, days and hours for weekly, weeks and days for monthly). The last row of each group is the token summary, indented under the window names with no label. The only extra line is a failure note.

## Sub-features

- `menu-rows` shows `Codex  5-hour  <n>% left  <h>h <m>m`, then `Weekly  <n>% left  <d>d <h>h`, with the name only on the first row.
- `menu-tokens` shows `<a> (1d) · <b> (7d) · <c> (30d)` in compact units (K, M, B), or `Loading…` / `Unavailable`.
- `menu-align` lines up the window, percentage, and countdown columns across every provider group.
- `menu-loading` shows `Codex  Loading…` in place of the window rows before the first read.
- `menu-failure` adds one untabbed line with the failure message under the group.

## How to get to it (user POV)

- Click the status item in the menu bar.

## Driving it with cbctl

Preconditions:

- Live launch. `codex` is signed in and `bunx` is on PATH.

Accessibility reports each row with literal tab characters between columns, so the patterns below use `[[:space:]]+`. Pipe `state` through `cat -vet` to see tabs as `^I`.

- **Rows.** Run `$C wait '^item: Codex[[:space:]]+5-hour[[:space:]]+[0-9]+% left' 20`. `$C state menu` then shows `item: Codex^I5-hour^I<n>% left^I<countdown>` followed by `item: ^IWeekly^I<n>% left^I<countdown>`.
- **Tokens.** Run `$C wait '^item: [[:space:]]+[0-9.]+[KMB]? \(1d\) · [0-9.]+[KMB]? \(7d\) · [0-9.]+[KMB]? \(30d\)$' 60`.
- **Alignment.** Run `$C open`, capture the area below the status item with `screencapture -x -R <x>,0,560,330 <run dir>/NN-shot-open-menu.png`, then `$C close`. The percentage and countdown columns start at the same x in every group.
- **No extra lines when settled.** Once settled, every `item:` row before `Refresh Now` contains a tab.
- **Failure line.** Run `$C stop`, `$C launch --no-codex`, then `$C state failure`. The Codex group reads `Codex^IUnavailable`, `^IUnavailable`, then the failure message without tabs.

## Gotchas

- Opening the menu isn't needed for reads. `state` reads the items while it's closed, and `shot` captures only the status item, not the open menu.
- Window names fall back to `Primary` and `Secondary` when the server omits the window duration. That's the correct display, not a failure.
- A row without a countdown means the provider sent no reset time, or a monthly or unnamed window reset before the next read.
- A cold `bunx` can take tens of seconds to download ccusage. Give the tokens wait 60 s or more on a fresh machine.
