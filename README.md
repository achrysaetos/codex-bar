# Codex Bar

Codex Bar is a lightweight macOS menu-bar utility that shows the remaining quota in your Codex five-hour and weekly windows. It uses your existing Codex CLI login through the official `codex app-server --stdio` protocol.

## Requirements

- macOS 13 or later
- Swift 6 / Xcode Command Line Tools
- Codex CLI available on `PATH`
- A ChatGPT account signed in through `codex login`
- Bun for immediate local token usage (optional)

## Verify

```sh
swift test
swift build -c release
```

## Run

```sh
./codex-bar
```

The first run builds the release executable. Codex Bar stays out of the Dock and runs until you choose **Quit Codex Bar** from its menu. It does not install a login item or read `~/.codex/auth.json` directly.

The menu-bar text shows remaining quota and reset countdowns:

```text
13% (4h 25m) · 30% (1d 7h)
```

Open the menu for reset times, rolling token usage, last-update status, and **Refresh Now**:

```text
Tokens: 368.1M (1d) · 671.5M (7d) · 3.2B (30d)
Updated at 9:41 AM
```

The `d`, `w`, and `m` values cover today, the rolling last 7 days, and the rolling last 30 days. Token usage prefers the local totals reported by pinned `ccusage@20.0.20`; the official Codex account buckets are used only as a fallback. Local usage reads `~/.codex` on launch, every five minutes, and on manual refresh, so it does not include work from other machines or cloud tasks. Bun may download the pinned ccusage package on first use. If Bun or ccusage is unavailable, Codex Bar continues using the official account data.

## Protocol

The integration follows OpenAI's [Codex app-server reference](https://github.com/openai/codex/blob/main/codex-rs/app-server/README.md): initialize the JSONL stdio connection, read `account/rateLimits/read` and `account/usage/read`, and merge `account/rateLimits/updated` notifications.
