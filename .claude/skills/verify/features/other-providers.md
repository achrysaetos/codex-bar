# Claude and OpenCode Go

When Claude Code or OpenCode Go has a saved login on this Mac, the menu adds a section for that provider with its quota windows, and the title switches to one named segment per provider. A provider without a saved login never appears.

## Sub-features

- `claude-section` shows `Claude`, then `5-hour` and `Weekly` lines with percent left and a countdown to reset.
- `go-section` shows `OpenCode`, then `5-hour`, `Weekly`, and `Monthly` lines. The monthly countdown is in weeks and days. Every window has a countdown, even at 100%.
- `provider-failure` keeps the last windows and adds the failure line, such as `Claude is rate-limiting usage checks. Retrying later.`
- `provider-absent` shows no section for a provider without a saved login.

## How to get to it (user POV)

- Sign in to Claude Code with a Pro or Max plan, or save an OpenCode Go key with OpenCode, then launch Codex Bar.
- Click the status item.

## Driving it with cbctl

Preconditions:

- The user approved a live run that reads their Claude Code keychain login. macOS may show a keychain prompt for `security` that only the user can answer.
- Live launch with `$C launch`.

- **Sections.** Run `$C wait '^item: (Claude|OpenCode)[[:space:]]+5-hour' 30`, then `$C state providers`. Each signed-in provider's first row starts with its name, and its window rows match `(5-hour|Weekly|Monthly)[[:space:]]+[0-9]+% left`.
- **Title.** In the same state, `title:` matches `^title: CX [0-9]+%.* · (CL|OC) [0-9]+%`.
- **Failure line.** Read `stderr.log` in the run directory. Every failure is logged as `Codex Bar: <Provider> usage unavailable: <message>`, and the same message is the last line of that provider's section.
- **Proof.** Run `$C shot providers`.

## Gotchas

- These endpoints are undocumented. A parse failure shows `<Provider> returned usage Codex Bar could not read.` and means the response shape changed.
- Anthropic rate-limits the Claude usage endpoint. Repeated Refresh Now presses can produce the rate-limit line. Wait a few minutes before counting it as a failure.
- A pending keychain prompt keeps the Claude read in flight with no section shown. Refresh Now stays enabled.
- The OpenCode Go reset time on an unused 5-hour window slides forward on every read, so it stays near 5h until you use the window.
