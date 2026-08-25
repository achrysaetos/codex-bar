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

Open the menu for reset times, tokens used today, last-update status, and **Refresh Now**.

Token usage prefers the larger of the official account total and the local total reported by pinned `ccusage@20.0.20`. Local usage reads `~/.codex` on launch, every five minutes, and on manual refresh; it does not include work from other machines or cloud tasks. If Bun or ccusage is unavailable, Codex Bar continues using the official account total.

## Protocol

The integration follows OpenAI's [Codex app-server reference](https://github.com/openai/codex/blob/main/codex-rs/app-server/README.md): initialize the JSONL stdio connection, read `account/rateLimits/read` and `account/usage/read`, and merge `account/rateLimits/updated` notifications.
