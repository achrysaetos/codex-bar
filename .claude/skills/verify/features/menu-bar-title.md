# Menu-bar title

The status item shows each provider's remaining 5-hour and weekly percentages as `5h/weekly%`, then a compact countdown to the 5-hour reset. With only Codex it reads like `62/86% (31m)`. When Claude or OpenCode Go is also signed in, each segment is named, such as `Codex 62/86% (31m) · Claude 55/62% (2h 11m) · Go 100/100%`. While loading it reads `Codex …`, on failure `Codex unavailable`, and it appends `· stale` when older data is shown next to a failure.

## Sub-features

- `title-loading` shows `Codex …` before the first data arrives.
- `title-quota` shows `<5h>/<weekly>% (<countdown>)` for Codex once rate limits load.
- `title-countdown` ticks down at least once a minute without a refresh.
- `title-unavailable` shows `Codex unavailable` when no data was ever loaded and Codex fails.
- `title-multi` shows `<name> <5h>/<weekly>% (<countdown>)` per provider once more than one provider is signed in.
- `title-a11y` has a spoken description with both windows, reset countdowns, and token totals.

## How to get to it (user POV)

- Look at the menu bar after launching Codex Bar.
- Hover the item for the tooltip, which is the same text as the spoken description.

## Driving it with cbctl

Preconditions:

- Live launch. `codex` is signed in.

- **Loading.** Launch. Run `$C launch`. The printed status item is `Codex …`, or already the quota title on a fast machine.
- **Quota.** Wait for data. With only Codex signed in, run `$C wait '^title: [0-9]+/[0-9]+%( \([0-9dhm ]+\))?$' 20`. With other providers, run `$C wait '^title: Codex [0-9]+/[0-9]+%' 20`. The title matches.
- **Spoken description.** Read state. Run `$C state quota`. The `description:` line contains `Codex <n> percent remaining in the 5-hour window` and `Codex <n> percent remaining in the Weekly window`.
- **Countdown ticks.** Note the 5-hour countdown, wait at least 61 s, then run `$C state tick`. The countdown decreased with no refresh pressed.
- **Unavailable.** Run `$C stop`, then `$C launch --no-codex`. The printed status item is `Codex unavailable`.
- **Proof.** Run `$C shot quota` in live mode. The PNG shows the same text as `title:`.

## Gotchas

- Minutes in countdowns round up, so `0m` appears only at or after the reset time.
- Right after launch, a `rateLimits/updated` notification can change the title before the first read finishes. Wait on the pattern, not a fixed delay.
- `· stale` appears only when a failure happens after data loaded. `--no-codex` never loads data, so it can't produce `stale`.
