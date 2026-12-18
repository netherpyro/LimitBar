# LimitBar

LimitBar is a native macOS menu bar app for tracking Codex and Claude subscription
usage. It shows the current limits, reset times, local history, pacing, and
burn-down forecasts without making model calls.

![LimitBar showing Codex and Claude usage, pacing, and burn-down forecasts](assets/limitbar-overview.png)

## Features

- Two always-visible menu bar meters:
  - blue for the Codex weekly limit;
  - orange for the selected Claude account's weekly limit.
- Codex weekly usage, reset time, and available banked resets.
- Claude 5-hour, weekly, and Fable limits.
- Separate Main and Alt Claude profiles. LimitBar polls only the selected account
  and keeps independent history and forecasts for each profile.
- Hoverable banked-reset indicators with expiration dates.
- Used or Remaining display modes for each provider.
- Automatic or fixed-interval local snapshots with configurable retention.
- Weekly pacing, workday budgets, overspend markers, and threshold notifications.
- Burn-down charts and depletion forecasts for Codex Week, Claude Week, and Fable.
- Interactive history points with timestamps, origin, deltas, and forecast ranges.
- Provider diagnostics for authentication, network, local CLI, rate-limit, and
  service-availability failures.
- Official OpenAI and Anthropic incident status. Degradation or outage adds a
  colored zigzag underline to the affected menu bar meter and a status badge in
  the popover.
- English and Russian UI.

## Weekly pacing

Weekly pacing divides the weekly allowance into 1–7 equal workday budgets. The
setting is a quota-planning model, not a calendar: LimitBar does not need to know
which weekdays you work.

The pacing switch controls the ideal burn-down line, current daily allowance,
overspend hatching, boundary warnings, and related notifications. With one
workday selected, there are no intermediate boundaries.

## History and forecasts

Snapshots can be disabled entirely. Existing history remains on disk until it is
cleared or removed by the selected retention policy. Available retention periods
are one week, one month, six months, one year, and forever.

In Automatic mode, LimitBar does not make additional provider requests. It saves
the result of normal polling when usage changes by at least 0.5 percentage points
and 15 minutes have passed, once per hour as a heartbeat, or shortly after a
5-point jump. Manual and fixed-interval snapshots remain available.

Forecasts are computed locally:

1. LimitBar uses valid snapshots from the current reset window, weighting recent
   segments more heavily.
2. A normal forecast requires at least three points spanning two hours.
3. After one week of history, the model can account for time-of-day patterns;
   after two weeks, it can also account for weekday patterns.
4. The chart shows the estimate and an uncertainty range. A nearly flat trend is
   reported as stable.

Snapshots with provider errors are excluded. A rise of at least 5 percentage
points is treated as a reset and is not interpreted as negative consumption.

## Data sources and privacy

- **Codex:** local `codex app-server`, using `account/rateLimits/read`.
- **Claude:** `https://api.anthropic.com/api/oauth/usage`, using the selected
  profile's OAuth credentials.
- **Codex banked resets:** the same `account/rateLimits/read` response.
- **Claude banked resets:** the primary usage response. If it omits the reset
  inventory, LimitBar can read the local Claude Desktop cache; this fallback
  requires `zstd`.
- **Service status:** the public OpenAI and Anthropic Statuspage APIs.

LimitBar does not send prompts, invoke models, use API keys, or upload usage
history. Claude credentials are read from:

```text
~/Library/Application Support/LimitBar/Credentials/
```

Credential files must be regular files owned by the current user with permissions
set to exactly `0600`. Symlinks and broader permissions are rejected. Tokens are
sent only to Anthropic's OAuth and usage endpoints.

Provider subscription endpoints can change without notice. A failure in one
provider does not prevent the other provider from updating.

## Reliability

- Last-known-good values remain visible during temporary failures.
- LimitBar refreshes immediately after wake.
- Automatic network retries use 30-second, 2-minute, and 5-minute delays.
- HTTP 429 respects `Retry-After`, with a 5-minute fallback.
- The app distinguishes authentication, offline, local client, rate limit,
  provider availability, and invalid-response failures.
- Official status checks do not override an observed endpoint failure.
- Manual refresh actions share a 30-second cooldown.
- Automatic polling can be disabled without disabling manual refresh.

## Requirements

- Apple Silicon Mac with macOS 14 or newer.
- An authenticated Codex CLI for Codex usage.
- Claude Code CLI plus a one-time credential import for Claude usage.
- `zstd` is optional and is used only for the Claude Desktop reset-cache fallback.

Codex Desktop is not required. LimitBar checks standalone Codex installations in
`~/.local/bin`, Homebrew, and `/usr/local/bin` before using the CLI bundled with
ChatGPT/Codex Desktop.

## Claude setup

Claude setup tokens are sufficient for inference, but the subscription usage API
requires the `user:profile` OAuth scope. Import the selected Claude profile once:

```sh
claude auth login --claudeai
python3 Scripts/install_claude_usage_credentials.py --profile main
```

For an Alt profile:

```sh
CLAUDE_CONFIG_DIR="$HOME/.claude-alt" claude auth login --claudeai
python3 Scripts/install_claude_usage_credentials.py --profile alt
```

The importer may trigger one macOS Keychain prompt. It copies the credentials into
a private `0600` file and leaves the original Keychain item intact unless
`--delete-keychain` is explicitly supplied.

## Development

```sh
swift test
swift run LimitBar
```

To include read-only live Codex and Claude usage probes without model calls:

```sh
LIMITBAR_LIVE_TEST=1 swift test
```

## Building the app

```sh
./Scripts/build_app.sh
open outputs/LimitBar.app
```

Local builds use an ad-hoc signature by default. To use an Apple Development or
Developer ID identity, supply its hash or full name:

```sh
LIMITBAR_SIGNING_IDENTITY="Apple Development: Example" ./Scripts/build_app.sh
```

Create a transferable Apple Silicon package with the app, setup guide, doctor,
credential importer, and checksums:

```sh
./Scripts/package_transfer.sh
```

No user credentials or usage history are copied into the package.

## Tested compatibility

Last verified on **December 18, 2026** on Apple Silicon:

| Component | Verified version |
| --- | --- |
| macOS | 26.7.3 (25G342) |
| LimitBar | 1.0, build 108 |
| Codex CLI | 0.178.0-alpha.5 |
| ChatGPT/Codex Desktop | 26.1212.42035 (42895) |
| Claude Code CLI | 2.1.352 |
| Claude Desktop | 19.28495.1 |
| Swift | 6.4.2 |
| Xcode | 27.2 (27B52) |

This table records verified versions; it is not a strict version pin. LimitBar is
intended to work with compatible newer CLI releases.

## License

[MIT](LICENSE)
