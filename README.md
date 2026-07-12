# Codex Bar

Codex Bar is a dependency-free macOS menu-bar utility that shows the remaining quota in your Codex five-hour and weekly windows. It uses your existing Codex CLI login through the official `codex app-server --stdio` protocol.

## Requirements

- macOS 13 or later
- Swift 6 / Xcode Command Line Tools
- Codex CLI available on `PATH`
- A ChatGPT account signed in through `codex login`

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

The menu-bar text shows percentage remaining:

```text
5-hour 13% · resets in 4h 25m · Weekly 30%
```

Open the menu for reset times, tokens used today, last-update status, and **Refresh Now**.

## Protocol

The integration follows OpenAI's [Codex app-server reference](https://github.com/openai/codex/blob/main/codex-rs/app-server/README.md): initialize the JSONL stdio connection, read `account/rateLimits/read` and `account/usage/read`, and merge `account/rateLimits/updated` notifications.
