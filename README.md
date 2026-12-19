<p align="center">
  <img src="docs/app-icon.png" width="92" alt="AgentPace App Icon" />
</p>

<h1 align="center">AgentPace</h1>

<p align="center">
  <a href="https://christianellehammer.github.io/agent-pace/"><strong>Website</strong></a> ·
  <a href="https://github.com/ChristianEllehammer/agent-pace/security/advisories/new">Report Vulnerability</a> ·
  <a href="SECURITY.md">Security Model</a> ·
  <a href="CONTRIBUTING.md">Contributing</a>
</p>

<p align="center">
  <a href="https://github.com/ChristianEllehammer/agent-pace/actions/workflows/ci.yml"><img src="https://github.com/ChristianEllehammer/agent-pace/actions/workflows/ci.yml/badge.svg" alt="CI status" /></a>
  <a href="https://github.com/ChristianEllehammer/agent-pace/actions/workflows/pages.yml"><img src="https://github.com/ChristianEllehammer/agent-pace/actions/workflows/pages.yml/badge.svg" alt="GitHub Pages deploy" /></a>
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-MIT-blue.svg" alt="MIT License" /></a>
  <img src="https://img.shields.io/badge/platform-macOS%2014%2B%20%7C%20iOS%2017%2B-lightgrey.svg" alt="macOS 14+ and iOS 17+" />
  <img src="https://img.shields.io/badge/dependencies-0-brightgreen.svg" alt="Zero third-party dependencies" />
</p>

<p align="center">
  Clean, standalone <strong>macOS Notification Center</strong>, <strong>Menu Bar</strong>, &amp; <strong>free iPhone</strong> widgets for <strong>Codex</strong>, <strong>Claude</strong>, <strong>Antigravity</strong>, <strong>Copilot</strong>, <strong>Gemini</strong>, <strong>Cursor</strong>, <strong>Windsurf</strong>, and <strong>OpenRouter</strong> — showing what's remaining for your <strong>5-hour session</strong> and <strong>7-day weekly</strong> quotas, <strong>when each resets</strong>, and <strong>how you're pacing</strong> at a single glance.
</p>

<p align="center">
  <strong>No CodexBar required. No browser cookie scraping. Zero third-party dependencies. 100% Free &amp; MIT Open Source.</strong>
</p>

<p align="center">
  <a href="https://christianellehammer.github.io/agent-pace/"><img src="https://img.shields.io/badge/Live%20Website-christianellehammer.github.io%2Fagent--pace-34d399" alt="Open the AgentPace website" /></a>
</p>

![AgentPace Light Showcase](docs/showcase-light.png)

<details>
<summary>View macOS Dark Mode showcase</summary>

![AgentPace Dark Showcase](docs/showcase-dark.png)

</details>

---

## Table of Contents

- [Why AgentPace?](#why-agentpace)
- [Included Widgets](#included-widgets)
- [Works 100% Standalone](#works-100-standalone-without-codexbar)
- [AgentPace Studio & Menu Bar App](#agentpace-studio--menu-bar-app)
- [Security & Performance](#security--performance)
- [Install](#install)
- [CLI Flags](#cli-flags)
- [Repository Layout](#repository-layout)
- [Contributing](#contributing)
- [Credits & Inspiration](#credits--inspiration)
- [License](#license)

---

## Why AgentPace?

Most AI quota widgets either bury you in unreadable burndown charts, mix pace deltas with remaining percentages, or scrape browser cookies in the background.

AgentPace uses one intuitive visual primitive across 6 native WidgetKit layouts:

- **Remaining %** is always the hero number.
- **One vertical pace tick** (or ring dot) marks where your remaining quota *should* be at even burn across the window:
  - Fill **past** the tick → **under pace** (green)
  - Fill **near** the tick → **on pace** (blue)
  - Fill **short** of the tick → **over pace** (red, with a hatched deficit strip showing the exact gap)
- **Exact reset countdown & clock** (`4h 39m · 18:42`, `4d 7h · Tue 21:19`) — never truncated.

---

## Included Widgets

| Widget | Size | Scope | Best For |
| --- | --- | --- | --- |
| **01 · Pace-Tick Bars** | Medium | Editable provider | Cleanest direct replacement with full pace & reset text |
| **02 · Dual Split Tiles** | Medium | Editable provider | Side-by-side oversized Session & Weekly numerals |
| **03 · Native Twin Rings** | Medium | Editable provider | Apple Watch / macOS Battery-style gauges with pace dot |
| **08 · Countdown Timeline** | Medium | Editable provider | Planning work around upcoming reset windows |
| **09 · 3-in-1 Compact Stack** | Medium | All 3 providers | Replacing 3 separate widgets with 1 compact card |
| **10 · All-in-One Overview** | Large | All 3 providers | Full resets, pace badges & bars for all 3 in one card |
| **Lock Screen Pace** *(iPhone)* | Rectangular & Circular | Editable provider | Glanceable session/weekly bars & pace ring on iPhone Lock Screen |

Right-click **01, 02, 03, or 08** in Notification Center → **Edit Widget** to choose **Codex**, **Claude**, or **Antigravity** (and any other enabled provider).

---

## Works 100% Standalone (Without CodexBar)

AgentPace fetches core providers **in parallel** using official first-party CLIs and secure opt-in APIs:

| Provider | Primary Standalone Source | Secondary Local Source |
| --- | --- | --- |
| **Codex** | Official `codex app-server` JSON-RPC (`account/rateLimits/read`) | Latest local `~/.codex/sessions` rollout log |
| **Antigravity** | Official `agy usage --json` CLI | Drop-in JSON (`~/.config/agentpace/providers/antigravity.json`) |
| **Claude** | Zero-credential local statusLine hook (`Scripts/claude-statusline-hook.sh`) or `~/.claude/.credentials.json` | Direct Anthropic OAuth Usage API (TLS 1.3 via native `Security.framework`) |
| **GitHub Copilot** | Direct GitHub Copilot quota API via `gh auth token` (TLS 1.3, no redirects, 5-min in-memory token cache) | Drop-in JSON (`~/.config/agentpace/providers/copilot.json`) |
| **Gemini, Cursor, Windsurf, OpenRouter** | Universal drop-in JSON hook (`~/.config/agentpace/providers/<provider>.json`) | Local CLI / custom script |

Additional accounts for any provider use their own drop-in hook at `~/.config/agentpace/providers/<provider>/<account-id>.json` (shown in the app with a copy button), or a dedicated config folder for Codex, Claude, and Copilot.

---

## AgentPace Studio & Menu Bar App

Launch `/Applications/AgentPace.app` to open **AgentPace Studio** (native macOS System Settings-style sidebar + optional Menu Bar live readout):

- **Menu Bar Live Indicator & Forecast Popover:** Optional stacked 2-line Retina readout (`99% ▮+31%` / `14% ▮-24%`), compact single-line, or icon-only mode, with a clean provider-switching popover showing workday boundary ticks, warning markers, and live depletion forecasts (`31% in reserve · Lasts until reset · 1.5× headroom` / `24% in deficit · Runs out in 2d 3h`).
- **Widgets Studio & Interactive Pacing Lab:** Live per-provider data source & fetch latency telemetry (`ms`), preview all 6 widgets across **Sequoia / Midnight / Sunset / Studio** backdrops and **Light / Dark** modes, click any widget for side-by-side Light vs. Dark + What-If sliders, or export `@2x` Retina PNGs.
- **Customize Widgets (Live Applied to macOS & iPhone):** One-click **Minimal / Ultra-Zen / Detailed** presets plus 18 granular toggles:
  - **Text & Labels:** Toggle header title, header subtitle, section/column headers, window durations (`5h`/`7d`), provider names, percentage numbers, reset times, `"over / on / under pace"` pills, and depletion forecast text
  - **Visual Elements:** Toggle provider icons, even-pace vertical tick/dot, deficit hatch strip, subtle **weekly workday ticks**, **warning threshold markers**, and color palette (**Raycast / OpenAI Mono / Provider Brand / Classic**)
  - **Pacing Schedule & Time:** Switch **7 calendar days** vs. **5 workdays (Mon–Fri)**, **Remaining %** vs. **Used %**, reset format (**Countdown + Clock**, **Countdown only**, **Clock only**), and **24h / 12h** clock (also editable per-widget via **Edit Widget**)
- **Multiple Accounts per Provider:** Add extra accounts for the same provider (up to 8 each) from any provider's detail pane. Each account gets its own config folder (`CODEX_HOME`, Claude credentials folder, `GH_CONFIG_DIR`) or zero-credential JSON hook (`~/.config/agentpace/providers/<provider>/<account-id>.json`), so quota cards, widgets, alerts, and the menu bar can track personal and work logins side by side.
- **Per-Provider Detail Panes:** Enable/disable individual providers, inspect live sources & latency, customize brand accent colors, and set per-provider alert overrides (**Global / Custom / Off**).
- **Transition-Based macOS Alerts:** Native notifications for quota depleted/restored, customizable Session & Weekly warning/critical thresholds, pace risk warnings, and window resets.
- **General, Privacy & Localhost iPhone Sync:** Start at login (`SMAppService`), configurable refresh interval (`1m / 3m / 5m / 15m`), Low Power Mode throttle, dotfiles-safe **Export / Import Preferences** JSON (zero credentials), **Install `agentpace` CLI**, **Disable Keychain access** privacy kill-switch, and an opt-in **127.0.0.1 Bearer-token HTTP snapshot server** ready for `tailscale serve` → iPhone sync.

---

## Security & Performance

- **Zero browser cookies:** Never reads Chrome, Safari, Arc, or Firefox profiles. Never requests Full Disk Access.
- **Sandboxed zero-network widget:** `AgentPaceWidget.appex` runs in App Sandbox with **no network entitlement**.
- **Hardened Runtime host app:** No shell execution (`/bin/sh`), ownership-checked CLI resolution (including resolved parent-directory checks), TLS 1.3 with redirect blocking, bounded subprocess output with drained/closed stderr, and `0600` symlink-safe zero-PII snapshot persistence.
- **Validated snapshots:** Every imported/persisted snapshot is size-bounded (256 KB), schema-validated, finite-number checked, and range-clamped before use.
- **Hardened localhost sync:** Loopback-only listener, 192-bit Bearer token written atomically with `0600` permissions via `O_NOFOLLOW`/`O_EXCL` + `rename(2)`, constant-time token comparison, strict request/header/`Host`/`Origin` validation, 5-second connection deadlines, request-size limits, and hardened response headers. On iPhone, the optional Bearer token is stored in the **Keychain** (`WhenUnlockedThisDeviceOnly`) — never in plaintext `UserDefaults`. Outbound sync uses bounded streaming TLS 1.3 with redirects and proxies disabled.
- **Fast by design:** Parallel provider fetching (`async let`), coalesced refresh requests, single-read in-memory timeline projection (15 entries per refresh), thread-safe cached `ISO8601DateFormatter`/`DateFormatter` instances, cached `NSImage` icons, 5-minute in-memory Copilot token cache, and a zero-RAM `launchd` background sync (`AgentPace --sync-once`).

See [SECURITY.md](SECURITY.md) for the full threat model and reporting process.

---

## Install

### macOS 14+ (Xcode)

```bash
git clone https://github.com/ChristianEllehammer/agent-pace.git
cd agent-pace
./build-and-install.sh
```

`build-and-install.sh` automatically:
1. Detects your local `Apple Development` certificate (or falls back cleanly to ad-hoc signing)
2. Compiles a Release build with Hardened Runtime enabled
3. Verifies the code signature and installs `/Applications/AgentPace.app` with `AgentPaceWidget.appex`
4. Installs a lightweight user `LaunchAgent` (`com.christian.agentpace.sync`) that runs `AgentPace --sync-once` every 3 minutes

Then open **Notification Center → Edit Widgets → search "AgentPace"**.

### Free iPhone App + iPhone Widgets (iOS 17+)

1. Open `AgentPace.xcodeproj` in Xcode.
2. Select the **`AgentPaceiOS`** scheme and your iPhone. For widget sync on a self-signed build, set up an App Group first.
3. Run to install **AgentPace** with all 6 Home Screen widgets + 2 Lock Screen widgets.
4. Sync live quotas privately via **HTTPS Snapshot URL (TLS 1.3)** or **Universal Clipboard** paste in the Sync tab.

#### App Groups for self-signing

1. Use the same App Groups-capable signing team for **AgentPaceiOS** and **AgentPaceiOSWidget** in Xcode.
2. Register a unique identifier beginning with `group.` for that team, then assign it to both targets’ App IDs. [Register an app group](https://developer.apple.com/help/account/identifiers/register-an-app-group/), [Enable app groups](https://developer.apple.com/help/account/identifiers/enable-app-capabilities/#enable-app-groups)
3. Replace `group.com.christianellehammer.agentpace` with your identifier in both [the shared iOS entitlements file](iOSApp/AgentPaceiOS.entitlements) and `SnapshotPaths.iosAppGroupIdentifier` in [SnapshotStore.swift](Shared/SnapshotStore.swift). Both iOS targets use these files.
4. Build and install again with provisioning profiles that include the group. If shared storage is unavailable at runtime, the Sync tab shows a warning and stores imported snapshots in the app’s local container.

### macOS installer

`build-and-install.sh` automatically:
1. Detects your local `Apple Development` certificate (or falls back cleanly to ad-hoc signing)
2. Compiles a Release build with Hardened Runtime enabled
3. Installs `/Applications/AgentPace.app` and registers `AgentPaceWidget.appex`
4. Installs a lightweight user `LaunchAgent` (`com.christian.agentpace.sync`) that runs `AgentPace --sync-once` every 3 minutes

> The iPhone sync bearer token is stored in the Keychain with `This Device Only` accessibility.

---

## CLI Flags

```bash
# Sync all providers 100% standalone and print timing breakdown
/Applications/AgentPace.app/Contents/MacOS/AgentPace --sync-once --force

# Export a @2x Retina showcase banner PNG
/Applications/AgentPace.app/Contents/MacOS/AgentPace --export-showcase docs/showcase-light.png --demo
/Applications/AgentPace.app/Contents/MacOS/AgentPace --export-showcase docs/showcase-dark.png --demo --dark
```

---

## Repository Layout

```text
App/            macOS Studio, Menu Bar app, services & localhost sync server
Shared/         Snapshot model, hardened store, standalone fetchers & widget views
Widget/         macOS WidgetKit extension (6 widgets)
iOSApp/         Free iPhone app (Keychain-backed sync)
iOSWidget/      iPhone Home Screen & Lock Screen widgets
Scripts/        Zero-credential Claude Code statusLine hook
site/           Zero-dependency static website (GitHub Pages)
docs/           Showcase renders & app icon
```

---

## Contributing

Pull requests are welcome. Please read [CONTRIBUTING.md](CONTRIBUTING.md) first — it covers the build/verification commands, security rules, and CI checks.

- [Report a bug](https://github.com/ChristianEllehammer/agent-pace/issues/new?template=bug_report.yml)
- [Request a feature](https://github.com/ChristianEllehammer/agent-pace/issues/new?template=feature_request.yml)
- [Report a security vulnerability privately](https://github.com/ChristianEllehammer/agent-pace/security/advisories/new)

---

## Credits & Inspiration

AgentPace was inspired by **[CodexBar](https://github.com/steipete/CodexBar)** by **[Peter Steinberger (@steipete)](https://github.com/steipete)**. Huge thanks to Peter for pioneering macOS AI quota tracking and inspiring this minimal, standalone Notification Center & iPhone take.

Provider names, logos, and brand icons are trademarks of their respective owners and are used only to identify the services AgentPace monitors. AgentPace is not affiliated with or endorsed by any of them.

## License

MIT — see [LICENSE](LICENSE).
