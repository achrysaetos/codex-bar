# Codex Bar

Codex Bar is a lightweight macOS menu-bar utility that shows how much quota remains in your Codex five-hour and weekly windows. If you also use Claude Code or OpenCode Go, it shows their quota windows too. Codex data comes from your existing Codex CLI login through the official `codex app-server --stdio` protocol.

## Requirements

- macOS 13 or later
- Swift 6 / Xcode Command Line Tools
- Codex CLI available on `PATH`
- A ChatGPT account signed in through `codex login`
- Bun for immediate local token usage (optional)
- Claude Code signed in with a Pro or Max subscription (optional)
- OpenCode signed in to OpenCode Go (optional)

## Verify

```sh
swift test
swift build -c release
```

## Run

Build the app bundle and open it:

```sh
./bundle.sh
open CodexBar.app
```

Codex Bar stays out of the Dock and keeps running after you close the terminal, until you choose **Quit Codex Bar** from its menu. It does not install a login item. After changing the code, quit Codex Bar, run `./bundle.sh` again, and reopen it.

An app opened from Finder does not inherit your terminal's PATH, so at launch Codex Bar reads the PATH from an interactive login shell (`$SHELL -l -i`) and adds `/opt/homebrew/bin`, `/usr/local/bin`, `~/.bun/bin`, and `~/.local/bin`. That is how it finds `codex`, `node`, and `bunx`.

For development, `./codex-bar` builds and runs the release executable in the foreground of the terminal.

The menu bar shows a small gauge per provider: its shorthand (`CDX` Codex, `CLD` Claude, `OPC` OpenCode) and the countdown to its five-hour reset, over a thick bar for the five-hour quota left and a thin bar for the tightest longer window (weekly, or OpenCode's monthly when lower). Every provider's bars are the same length, and each bar's percentage sits beside it. Bars are softly filled under solid text, and a bar turns full-strength yellow below 30% and red below 15%, and a provider whose numbers are stale or failing is drawn dimmed.

Until any provider has quota to draw, the menu bar shows text such as `Codex …`. The full text version, for example `Cdx 13·30% (4h 25m) | Cld 64·80% (2h 10m) | Opc 100·100·75% (5h 0m)`, remains the item's accessibility title.

A tick on the thin bar marks an even pace: the share of that window still to come (weekly taken as 7 days, monthly as 30). Fill reaching past the tick is quota to spare; fill short of it means you're ahead of an even pace. The text title, which screen readers use, adds a `*` instead when a weekly or monthly window has more than 30% left per whole day until it resets, or any quota left with less than a day to go.

Countdowns come from each provider's reported reset time, even at 100%. The exception is a five-hour window with exactly zero usage, which has not started and shows a steady `5h` instead of the provider's sliding "five hours from now". When a reset time passes, the window shows 100% with no countdown until the next check, at most two minutes later. Five-hour windows count down in hours and minutes, weekly and monthly windows in days and hours, always showing both units, such as `4h 0m` or `17d 0h`.

Open the menu for aligned rows per provider with every window, the time until it resets, that provider's rolling token usage, any failure, and **Refresh Now** with the last update time. While anything is loading, **Refresh Now** reads **Refreshing…**:

```text
Codex     5-hour    13% left    4h 25m
          Weekly    30% left    1d 7h
          368.1M (1d) · 671.5M (7d) · 3.2B (30d)
Refresh Now (updated at 9:41 AM)
```

The token values cover today, the rolling last 7 days, and the rolling last 30 days. They come from the local usage logs read by pinned `ccusage@20.0.20`: `ccusage codex` for Codex, `ccusage claude` for Claude, and `ccusage opencode` for OpenCode Go. The OpenCode count covers every OpenCode model on this Mac, not only Go. For Codex, the official account buckets are used as a fallback. Local usage is read on launch, every five minutes, and on manual refresh, so it does not include work from other machines or cloud tasks. A read is skipped when that tool's log files are unchanged since the last read on the same day, which avoids re-parsing weeks of Codex logs every five minutes. Bun may download the pinned ccusage package on first use. If Bun or ccusage is unavailable, Codex Bar continues using the official account data.

## Provider order

Providers appear in the menu bar and the menu as Codex, Claude, then OpenCode. To change the order, list provider IDs (`codex`, `claude`, `opencode`) with `defaults`. Providers you leave out keep their default order after the ones you list. Codex Bar picks up the change within a minute, without a restart.

```sh
defaults write CodexBar providerOrder -array claude codex opencode
```

To return to the default order:

```sh
defaults delete CodexBar providerOrder
```

To keep a provider out of the menu bar while still listing it in the dropdown menu, add its ID to `hiddenProviders`. If every provider is hidden, all of them stay in the menu bar, so the item can still be clicked.

```sh
defaults write CodexBar hiddenProviders -array codex
defaults delete CodexBar hiddenProviders
```

## Credentials

Codex Bar never reads `~/.codex/auth.json`. The Codex CLI authenticates its own app-server.

For the optional providers, Codex Bar reads the logins those tools already saved and sends each one only to its own service:

- **Claude.** Codex Bar reads the `Claude Code-credentials` keychain item through `/usr/bin/security`. macOS may ask once whether `security` may use it. Codex Bar keeps the login in memory and reads the keychain again only when it expires or a request fails. It never refreshes or rewrites the login. When the saved login expires, run `claude` in a terminal to refresh it.
- **OpenCode Go.** Codex Bar reads the `opencode-go` API key from `~/.local/share/opencode/auth.json`, or from `$XDG_DATA_HOME/opencode/auth.json` when that variable is set.

A provider without a saved login stays out of the menu.

## Protocol

The Codex integration follows OpenAI's [Codex app-server reference](https://github.com/openai/codex/blob/main/codex-rs/app-server/README.md): initialize the JSONL stdio connection, read `account/rateLimits/read` and `account/usage/read`, and merge `account/rateLimits/updated` notifications.

The Claude and OpenCode Go endpoints are not documented and can change without notice. Codex Bar calls `GET https://api.anthropic.com/api/oauth/usage`, the endpoint behind Claude Code's `/usage`, and `GET https://opencode.ai/zen/go/v1/usage`, the endpoint behind the OpenCode console. Quota percentages for all three providers are checked every two minutes and on manual refresh. When a provider answers with a rate limit, Codex Bar keeps its last numbers and skips it for five minutes. The title adds `| stale` once a provider's numbers are more than 15 minutes old.
