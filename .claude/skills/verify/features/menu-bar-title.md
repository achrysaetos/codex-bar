# Menu-bar title

With only Codex, the status item shows the remaining percentage of the Codex 5-hour and weekly windows, each with a compact countdown to its reset, such as `62% (31m) · 86% (5d 22h)`. When Claude or OpenCode Go is also signed in, it shows each provider's tightest window by name instead, such as `Codex 62% (31m) · Claude 20% (2d) · Go 75% (3d)`. While loading it reads `Codex …`, on failure `Codex unavailable`, and it appends `· stale` when older data is shown next to a failure.

## Sub-features

- `title-loading` shows `Codex …` before the first data arrives.
- `title-quota` shows `<n>% (<countdown>) · <n>% (<countdown>)` once rate limits load.
- `title-countdown` ticks down at least once a minute without a refresh.
- `title-unavailable` shows `Codex unavailable` when no data was ever loaded and Codex fails.
- `title-multi` shows `<name> <n>% (<countdown>)` per provider once more than one provider is signed in.
- `title-a11y` has a spoken description with both windows, reset countdowns, and token totals.

## How to get to it (user POV)

- Look at the menu bar after launching Codex Bar.
- Hover the item for the tooltip, which is the same text as the spoken description.

## Driving it with cbctl

Preconditions:

- Live launch. `codex` is signed in.

- **Loading.** Launch. Run `$C launch`. The printed status item is `Codex …`, or already the quota title on a fast machine.
- **Quota.** Wait for data. With only Codex signed in, run `$C wait '^title: [0-9]+% \([0-9dhm ]+\) · [0-9]+% \([0-9dhm ]+\)$' 20`. With other providers, run `$C wait '^title: Codex [0-9]+% ' 20`. The title matches.
- **Spoken description.** Read state. Run `$C state quota`. The `description:` line contains `Codex <n> percent remaining in the 5-hour window` and `Codex <n> percent remaining in the Weekly window`.
- **Countdown ticks.** Note the 5-hour countdown, wait at least 61 s, then run `$C state tick`. The countdown decreased with no refresh pressed.
- **Unavailable.** Run `$C stop`, then `$C launch --no-codex`. The printed status item is `Codex unavailable`.
- **Proof.** Run `$C shot quota` in live mode. The PNG shows the same text as `title:`.

## Gotchas

- Minutes in countdowns round up, so `0m` appears only at or after the reset time.
- Right after launch, a `rateLimits/updated` notification can change the title before the first read finishes. Wait on the pattern, not a fixed delay.
- `· stale` appears only when a failure happens after data loaded. `--no-codex` never loads data, so it can't produce `stale`.
