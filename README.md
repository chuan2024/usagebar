# UsageBar

A tiny macOS menu-bar app that shows how much of your **Claude**, **Codex** and **Antigravity** usage quota is left.

- The menu bar shows the single **lowest remaining %** across all providers (e.g. `Cl 15%`). It turns orange below 20%, red below 10%, and gray when data is stale.
- Click it to see a ring per usage window (Claude / Codex 5-hour and 7-day windows, Antigravity model groups) with **reset countdowns**.
- Codex **reset credits** are listed with their expiry dates, and you get a **macOS notification 24 hours before** a credit expires (once per credit).

![UsageBar panel](docs/screenshot.png)

## Requirements

- macOS 14 (Sonoma) or later
- Xcode Command Line Tools / Swift 5.9+ (`xcode-select --install`)
- The system Python at `/usr/bin/python3` (ships with the Command Line Tools; standard library only)
- At least one of: [Claude Code](https://docs.anthropic.com/en/docs/claude-code) logged in with a Pro/Max subscription, the Codex CLI or ChatGPT/Codex desktop app, or Antigravity

## Install

```bash
git clone https://github.com/chuan2024/usagebar.git
cd usagebar
bash scripts/bundle.sh && bash scripts/install-agent.sh
```

- `scripts/bundle.sh` builds a release binary, assembles `UsageBar.app` (the data script is copied into `Contents/Resources`), ad-hoc signs it and installs it to `~/Applications/UsageBar.app`.
- `scripts/install-agent.sh` installs a LaunchAgent (`io.github.chuan2024.usagebar`) so the app starts at login and restarts if it crashes. Choosing **Quit** in the panel is a clean exit and is not restarted.

The first time it reads your Claude Code login, macOS asks for Keychain access; choose **Always Allow**. Because the app is ad-hoc signed, macOS may ask again after a rebuild.

## Uninstall

```bash
launchctl bootout "gui/$(id -u)/io.github.chuan2024.usagebar"
rm ~/Library/LaunchAgents/io.github.chuan2024.usagebar.plist
rm -rf ~/Applications/UsageBar.app
rm -rf ~/.ai-usage            # optional: cached data and settings
defaults delete io.github.chuan2024.usagebar 2>/dev/null   # optional: saved menu-bar position
```

## How it works

```
UsageBar.app (SwiftUI MenuBarExtra)
   │ every 5 min: /usr/bin/python3 ai-usage-data refresh
   ▼
ai-usage-data ──► Claude:      Keychain "Claude Code-credentials*" → api.anthropic.com/api/oauth/usage
              ──► Codex:       local `codex app-server` → account/rateLimits/read
              ──► Antigravity: local language server on 127.0.0.1 → GetUserStatus
   │
   ▼
~/.ai-usage/usage.json  ──►  panel + menu-bar label
```

- If a provider fails in one round, the last known numbers are kept and marked stale; one broken provider never blocks the others.
- Every percentage is **% remaining** (100 = just reset, 0 = used up). Once a reset time has passed, the window is shown as 100%.
- Multiple Claude Code logins (several `Claude Code-credentials*` Keychain items) are shown as separate rows. Free-plan accounts are skipped.
- Antigravity is signed in to one account at a time. The signed-in account is fetched live; other accounts you've used keep their last known numbers and are marked "signed out".

## Configuration

All files live in `~/.ai-usage/` (override with the `AI_USAGE_DIR` environment variable). Everything is optional.

| File | Who writes it | Purpose |
|:--|:--|:--|
| `usage.json` | script | Latest data shown in the panel |
| `accounts.json` | you | Short display labels per email, e.g. `{"alex@example.com": "work"}`. Default label = the part before `@`. |
| `antigravity.json` | you | `{"main": "<email shown first>", "alias": {"<email>": "<label>"}, "hide": ["<email>"]}` |
| `coupons.json` | script / you | Manually added Codex reset credits (used only when they can't be fetched automatically) |
| `notified.json` | script | Which credits you've already been notified about |
| `claude-tier.json` | script | Cached account email + subscription status (re-checked every 6 h; no credentials) |
| `antigravity-snap.json` | script | Last known numbers per Antigravity account |
| `bar-state.json` | app | Current menu-bar label (handy for scripting / testing) |

## CLI

The data script can also be run directly:

```bash
/usr/bin/python3 scripts/ai-usage-data refresh [--force] [--no-notify]   # fetch once and print JSON
/usr/bin/python3 scripts/ai-usage-data coupon add "2026-12-31 23:59"     # add a Codex reset credit manually
/usr/bin/python3 scripts/ai-usage-data coupon rm <expires_at epoch>      # remove a manual credit
/usr/bin/python3 scripts/ai-usage-data notify-test                       # send a test expiry notification
/usr/bin/python3 scripts/ai-usage-data --help
```

Render the panel to a PNG without touching real data (useful for screenshots and testing):

```bash
swift build -c release
AI_USAGE_DIR=/path/to/fake-dir .build/release/UsageBar --render out.png [--open] [--dark]
```

`--open` expands the reset-credit list; `--dark` renders in dark mode. During development, set `AI_USAGE_SCRIPT=$PWD/scripts/ai-usage-data` to run the app against the script in the repo.

## Disclaimer & privacy

- **Not affiliated** with Anthropic, OpenAI or Google. Claude, Codex, ChatGPT and Antigravity are trademarks of their respective owners.
- UsageBar relies on **undocumented, unofficial endpoints** and local interfaces. They may change or break at any time without notice.
- **Claude:** the app reads your Claude Code OAuth access token from the local macOS Keychain, **read-only**, and sends it only to `api.anthropic.com` (the OAuth `usage` endpoint, plus the `profile` endpoint to get the account email and plan, cached for 6 hours). It **never refreshes tokens**, and never writes, prints or logs credentials. If the token has expired, open Claude Code once to renew it.
- **Codex:** data comes from the locally installed `codex app-server` (the same tool the Codex CLI uses); UsageBar does not handle any OpenAI credentials itself.
- **Antigravity:** data comes from the Antigravity language server running locally on `127.0.0.1`. The connection token is read from Antigravity's local files / process list and is used only for that local connection.
- No analytics, no telemetry. Nothing is sent anywhere except the requests listed above.

## License

[MIT](LICENSE)
