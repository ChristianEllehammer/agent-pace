<p align="center">
  <img src="docs/app-icon.png" width="92" alt="AgentPace App Icon" />
</p>

<h1 align="center">AgentPace</h1>

<p align="center">
  <a href="https://christianellehammer.github.io/agent-pace/"><strong>Website</strong></a> ·
  <a href="https://github.com/sponsors/ChristianEllehammer"><strong>Sponsor</strong></a> ·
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
  Standalone <strong>macOS Notification Center</strong>, <strong>Menu Bar</strong>, and <strong>iPhone</strong> widgets for <strong>Codex</strong>, <strong>Claude</strong>, <strong>Antigravity</strong>, <strong>Copilot</strong>, <strong>Gemini</strong>, <strong>Cursor</strong>, <strong>Windsurf</strong>, and <strong>OpenRouter</strong>. Tracks remaining <strong>5-hour session</strong> and <strong>7-day weekly</strong> quotas, reset times, and burn pace.
</p>

<p align="center">
  <strong>MIT-licensed, Apple frameworks only, no browser cookie access, and no third-party dependencies.</strong>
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
- [Standalone Provider Sources](#standalone-provider-sources)
- [AgentPace Studio & Menu Bar App](#agentpace-studio--menu-bar-app)
  - [Reset planning on macOS](#reset-planning-on-macos)
  - [Reset planning on iPhone and widgets](#reset-planning-on-iphone-and-widgets)
- [Security & Performance](#security--performance)
- [Install](#install)
- [CLI Flags](#cli-flags)
- [Repository Layout](#repository-layout)
- [Contributing](#contributing)
- [Support AgentPace](#support-agentpace)
- [Credits & Inspiration](#credits--inspiration)
- [License](#license)

---

## Why AgentPace?

AgentPace uses one consistent layout model across its six desktop and Home Screen widget layouts when quota readings are current:

- **Remaining %** is always the primary figure.
- **One vertical pace tick** (or ring dot) marks where your remaining quota *should* be at even burn across the window:
  - Fill **past** the tick → **under pace** (green)
  - Fill **near** the tick → **on pace** (blue)
  - Fill **short** of the tick → **over pace** (red, with a hatched deficit strip showing the gap)
- **Reset countdown and clock** (`4h 39m · 18:42`, `4d 7h · Tue 21:19`).

---

## Included Widgets

| Widget | Size | Scope | Best For |
| --- | --- | --- | --- |
| **01 · Pace-Tick Bars** | Medium | Editable provider | Quota bars with pace ticks, reset times, an even-use budget, and optional forecast text |
| **02 · Dual Split Tiles** | Medium | Editable provider | Two-column layout with quota percentages and a reset plan |
| **03 · Native Twin Rings** | Medium | Editable provider | Circular quota gauges and the tighter limit’s budget |
| **08 · Countdown Timeline** | Medium | Editable provider | Upcoming scheduled resets and how much to budget until reset |
| **09 · 3-in-1 Compact Stack** | Medium | Up to 4 accounts | Named accounts with limits, reset times, and budgets |
| **10 · All-in-One Overview** | Large | Up to 5 accounts | Limits, reset times, and budgets across more accounts |
| **Lock Screen Pace** *(iPhone)* | Rectangular & Circular | Editable provider | Quota and compact reset guidance on the iPhone Lock Screen |

Right-click **01, 02, 03, or 08** in Notification Center → **Edit Widget** to choose **Codex**, **Claude**, or **Antigravity** (and any other enabled provider).

---

## Standalone Provider Sources

AgentPace fetches providers in parallel using official CLIs, opt-in APIs, or in-app usage entry:

| Provider | Primary Standalone Source | Secondary Local Source |
| --- | --- | --- |
| **Codex** | Official `codex app-server` JSON-RPC (`account/rateLimits/read`) | Latest local `~/.codex/sessions` rollout log |
| **Antigravity** | Official `agy usage --json` CLI | Legacy drop-in file (`~/.config/agentpace/providers/antigravity.json`) |
| **Claude** | Claude Code's own usage report (`claude -p /usage`, every 10 minutes, no quota used) or the zero-credential statusLine hook (`Scripts/claude-statusline-hook.sh`) | Direct Anthropic OAuth Usage API (TLS 1.3 via native `Security.framework`) |
| **GitHub Copilot** | Direct GitHub Copilot quota API via `gh auth token` (TLS 1.3, no redirects, 5-min in-memory token cache) | Legacy drop-in file (`~/.config/agentpace/providers/copilot.json`) |
| **OpenRouter** | One-click browser sign-in (OAuth PKCE) + live key & credits API; key stored in macOS Keychain | Legacy drop-in file (`~/.config/agentpace/providers/openrouter.json`) |
| **Gemini, Cursor, Windsurf** | In-app usage entry with native sliders and reset pickers (no files or JSON) | Legacy drop-in file (`~/.config/agentpace/providers/<provider>.json`) |

Each account keeps its own connection: OpenRouter accounts have separate Keychain entries, Gemini/Cursor/Windsurf accounts have separate in-app usage entries, and Codex/Claude/Copilot accounts can use a dedicated config folder. Existing drop-in files from earlier builds are still read silently for backwards compatibility, but the app no longer asks anyone to create or edit JSON.

### Custom Providers

Any other provider can be added by dropping a JSON file into `~/.config/agentpace/providers/<id>.json` (for example `~/.config/agentpace/providers/zai-glm.json`). The filename stem becomes the provider ID, and up to 16 custom providers are discovered automatically and shown in the macOS app, menu bar, notifications, widgets, and iOS after sync.

```json
{
  "name": "Z.ai GLM",
  "accent": "#22C55E",
  "statusPageURL": "https://status.z.ai",
  "dashboardURL": "https://z.ai/manage",
  "sessionLeft": 64,
  "sessionResetsAt": "2026-12-19T22:00:00Z",
  "sessionWindowMinutes": 300,
  "weeklyLeft": 37,
  "weeklyResetsAt": "2026-12-23T22:00:00Z",
  "weeklyWindowMinutes": 10080
}
```

`name`, `accent` (`#RRGGBB`), `statusPageURL`, and `dashboardURL` (or `usageDashboardURL`) are optional; the ID is prettified and assigned a deterministic accent color when omitted. In editable widgets, choose **Provider → Custom…** and select the custom provider from the **Custom Provider** picker.

---

## AgentPace Studio & Menu Bar App

Launch `/Applications/AgentPace.app` to open **AgentPace Studio** (native macOS System Settings-style sidebar + optional Menu Bar live readout):

- **Menu Bar Live Indicator & Forecast Popover:** Optional stacked 2-line readout (`99% ▮+31%` / `14% ▮-24%`), compact single-line, selectable & reorderable per-provider **Pace Dots** (**Single Dot**, **Session + Weekly**, or **Mini Pace Bars** with even-pace ticks), or icon-only mode (adapting automatically to single-window plans like ChatGPT Pro Weekly), with a provider-switching popover featuring an executive pace summary, full-width single-window rows, pacing status icons, 1-click menu bar pinning, workday boundary ticks, warning markers, and depletion forecasts.
- **Widgets Studio & Pacing Lab:** Shows per-provider data source and response time (`ms`), previews all 6 widgets across **Sequoia / Midnight / Sunset / Studio** backdrops and **Light / Dark** modes, lets you inspect Light vs. Dark side by side with What-If sliders, and exports `@2x` PNGs.
- **Customize Widgets (Live Applied to macOS & iPhone):** **Minimal**, **OpenAI Mono**, **Detailed**, and **Raycast** presets plus 18 display toggles:
  - **Text & Labels:** Toggle header title, header subtitle, section/column headers, window durations (`5h`/`7d`), provider names, percentage numbers, reset times, `"over / on / under pace"` pills, and depletion forecast text
  - **Visual Elements:** Toggle provider icons, even-pace vertical tick/dot, deficit hatch strip, **weekly workday ticks**, **warning threshold markers**, and color palette (**Raycast / OpenAI Mono / Provider Brand / Classic**)
  - **Pacing Schedule & Time:** Switch **7 calendar days** vs. **5 workdays (Mon–Fri)**, **Remaining %** vs. **Used %**, reset format (**Countdown + Clock**, **Countdown only**, **Clock only**), and **24h / 12h** clock (also editable per-widget via **Edit Widget**)
- **Provider Connections:** OpenRouter uses browser sign-in (OAuth PKCE) with the resulting key stored only in macOS Keychain; an API-key fallback is available in the same sheet. Gemini, Cursor, and Windsurf use a **Set usage** sheet (two sliders and reset pickers) instead of hand-edited JSON.
- **Multiple Accounts per Provider:** Add extra accounts for the same provider (up to 8 each) from any provider's detail pane. Each account gets its own sign-in or usage entry (and Codex/Claude/Copilot can use a dedicated config folder), so quota cards, widgets, alerts, and the menu bar can track personal and work logins side by side.
- **Per-Provider Detail Panes:** Enable/disable individual providers, connect or disconnect in-app, inspect live sources & latency, customize brand accent colors, and set per-provider alert overrides (**Global / Custom / Off**).
- **Transition-Based macOS Alerts:** Native notifications for quota depleted/restored, customizable Session & Weekly warning/critical thresholds, pace risk warnings, and window resets.
- **General & Privacy:** Start at login (`SMAppService`), configurable refresh interval (`1m / 3m / 5m / 15m`), Low Power Mode throttle, dotfiles-safe **Export / Import Preferences** JSON (zero credentials), **Install `agentpace` CLI**, and **Disable Keychain access** privacy kill-switch.

### Reset planning on macOS

In Studio’s **Overview**, compare Session and Weekly quota by provider and named account. The lowest remaining quota stays visible alongside the individual readings. The even-pace tick marks where quota would be at a steady rate, and the reset time comes from the quota reading. Reset credits appear once per account because one credit can cover more than one window.

Open the account in **Providers** to see credit details and the last check time. A known deadline, a credit with no expiry, and an unknown expiry are separate states. The panel also lets you record a grant or mark a credit you already used at the provider.

- **Codex** checks the credit count through its existing read-only CLI connection. Local session logs can supply quota only. A fresh count, including zero, can be available even when credit details are incomplete or missing. A count is treated as fresh for five minutes. Non-default accounts need a dedicated Codex config folder for automatic checks.
- **Claude** can supply Session and Weekly quota readings. Credit grants, uses, and refill confirmations are manual records in Studio on Mac. Confirm the current plan and record a new login when you switch users in the same Claude config folder. Individual reset records do not establish shared Team or Enterprise limits. Model-specific Fable weekly coverage can be recorded, but there is no Fable-specific usage rate for advice.

For a reset Claude offers you, check **Settings → Usage → Limit resets** in Claude for the type and expiry. In Studio, open **Providers**, select the matching Claude account, and choose **Reset credits → Record a Claude reset…**. Enter the coverage, grant date and time, and expiry. Choose **Unknown** if you cannot verify the expiry. If Studio finds a matching grant, compare it with the offer and choose **Save separate grant** only if you received a distinct reset.

To fix an unused grant, open **Credit details → Correct expiry…** for that record. A recorded grant whose deadline has passed can still be corrected while it remains in local history. Use **Reset for free** in Claude to redeem the offer, then use **Mark used…** in Studio to record the use. AgentPace records these details locally and leaves the current Claude reset balance unknown. [Claude’s guide to limit resets](https://support.claude.com/en/articles/17007452-what-is-a-limit-reset)

When Codex reports a full reset, AgentPace recognizes Monthly coverage for Go, Session and Weekly for Plus and Business Standard, and Weekly for Pro 100/200/500 and Business Premium. Other reset types or unmapped plans have unknown coverage. Check the provider when coverage or deadlines are missing, or when the balance check is stale, disabled, or unavailable.

In **Pacing**, select the account and quota window to review local history and gaps. History is scoped to the account profile and plan. Codex history and local edits require an account identifier from the CLI. If the identifier is missing or invalid, Studio can still show the latest credit count. A verified login can resume its history with a gap in observations.

History begins with eligible local readings. Sleep, failed reads, and source changes can leave gaps. Scheduled renewals, grants, confirmed uses, and known deadlines are tracked separately. An unexplained quota increase shows a refill between two observations, and a missing credit or a lower count alone cannot show that you used it.

Reset advice compares waiting with using a known credit based on recent and comparable usage, the next scheduled refill, credit coverage and expiry, and other limits that could stop work. Sparse or stale readings can call for another check. Verify availability and eligibility in the provider’s usage settings and redeem there.

The experimental weekly forecast looks for unscheduled, automatic refills. It withholds an estimate when there are too few reliable observations, the next renewal is uncertain, or past predictions fail accuracy and false-alarm checks. Synthetic data exercises these checks. Accuracy on real promotional bonuses is still unknown, and reset advice never assumes one will arrive.

Studio’s reset credit records, usage history, and credit advice are Mac-only. The local reset ledger stays out of widget snapshots and sync. [Local reset history](SECURITY.md#local-reset-history)

### Reset planning on iPhone and widgets

See your plan in **Providers** or **Widgets** on iPhone, or in widgets on Mac and iPhone. The even-use budget spreads the remaining share of each quota window over the time until its scheduled reset. The plan compares the windows when both are current and asks you to check the other limit when it can only budget one. If a window is used up, wait for the scheduled reset, then refresh to confirm what refilled.

Planning treats readings older than 45 minutes as stale and prompts you to refresh after a reset passes. A fresh reading below 100% with unknown reset timing can still show the remaining quota. A reported 100% with a reset date is flagged for verification because that value can also represent missing or unlimited quota. Budgets and depletion forecasts require an eligible reading with a future reset.

Pace-Tick Bars can also show optional depletion forecast text. That projection uses the pace implied by the current reading to estimate whether quota will last until reset.

---

## Security & Performance

- **Zero browser cookies:** Never reads Chrome, Safari, Arc, or Firefox profiles. Never requests Full Disk Access.
- **Sandboxed zero-network widget:** `AgentPaceWidget.appex` on macOS runs in App Sandbox with **no network entitlement**. The iPhone widget extension fetches quota directly from signed-in provider endpoints.
- **Hardened Runtime host app:** No shell execution (`/bin/sh`), ownership-checked CLI resolution (including resolved parent-directory checks), TLS 1.3 with redirect blocking, bounded subprocess output with drained/closed stderr, and `0600` symlink-safe snapshot persistence without PII.
- **Validated snapshots:** Every imported/persisted snapshot is size-bounded (256 KB), schema-validated, finite-number checked, and range-clamped before use.
- **iPhone provider sign-in:** Codex device-code login, Claude OAuth paste-code, and Google/Antigravity OAuth paste-code run directly in the iPhone app. Tokens stay in an owner-only (`0600`, symlink-safe, backup-excluded) Data Protection file in the App Group container, all network calls use bounded TLS 1.3 with redirects/proxies/cookies disabled, and quota is fetched directly from allowlisted provider endpoints; widget snapshots strip all PII, emails, and provider account IDs.
- **Low overhead:** Parallel provider fetching (`async let`), coalesced refresh requests, single-read in-memory timeline projection (15 entries per refresh), thread-safe cached `ISO8601DateFormatter`/`DateFormatter` instances, cached `NSImage` icons, 5-minute in-memory Copilot token cache, and a `launchd` background sync (`AgentPace --sync-once`).

See [SECURITY.md](SECURITY.md) for the full threat model and reporting process.

---

## Install

### macOS 14+ (Xcode)

The current GitHub release workflow packages an ad-hoc-signed app in both channels. Gatekeeper rejected the tested beta download. The steps below build and install from source for local use. [Apple’s guide to Gatekeeper](https://support.apple.com/en-us/102445)

```bash
git clone https://github.com/ChristianEllehammer/agent-pace.git
cd agent-pace
./build-and-install.sh
```

`build-and-install.sh` automatically:
1. Detects your local `Apple Development` certificate (or falls back to ad-hoc signing)
2. Stamps the build with a developer version (`X.Y.Z-alpha.<short-sha>`, plus `+dirty` for uncommitted changes)
3. Compiles a Release build with Hardened Runtime enabled
4. Verifies the code signature and installs `/Applications/AgentPace.app` with `AgentPaceWidget.appex`
5. Installs a user `LaunchAgent` (`com.christian.agentpace.sync`) that runs `AgentPace --sync-once` every 3 minutes

Open AgentPace to follow the first-launch setup guide. Check provider readings, choose a menu bar style, review background auto-sync and start-at-login separately, then add a widget in **Notification Center → Edit Widgets** by searching for **AgentPace**.

Choose **Finish later** to save your step. Resume from the Studio sidebar or **Settings → General → Setup guide**, even if you hide the sidebar reminder.

To run a checkout or branch beside the installed app without replacing it, build a labelled local profile:

```bash
Scripts/dev-app.sh run feature-x
Scripts/dev-app.sh list
```

Each profile appears as **AgentPace DEV feature-x** with its own bundle id and storage, shows demo data only, and is marked in its own colour on the menu bar item, window, popover, and Dock icon. With the script on your PATH as `agentpace-build`:

```bash
agentpace-build /path/to/checkout feature-x
agentpace-build list
```

### iPhone App + Widgets (iOS 17+)

The iPhone app runs standalone. Sign in to Codex, Claude, and Antigravity directly on the phone without a Mac or sync server. Widgets fetch quotas directly and refresh on their own timeline.

1. Open `AgentPace.xcodeproj` in Xcode.
2. Select the **`AgentPaceiOS`** scheme and your iPhone. For widget updates on a self-signed build, set up an App Group first.
3. Run to install **AgentPace** with six Home Screen widget layouts and rectangular and circular Lock Screen widgets.
4. Open the **Providers** tab and sign in to each provider you want to track.

#### App Groups for self-signing

1. Use the same App Groups-capable signing team for **AgentPaceiOS** and **AgentPaceiOSWidget** in Xcode.
2. Register a unique identifier beginning with `group.` for that team, then assign it to both targets’ App IDs. [Register an app group](https://developer.apple.com/help/account/identifiers/register-an-app-group/), [Enable app groups](https://developer.apple.com/help/account/identifiers/enable-app-capabilities/#enable-app-groups)
3. Replace `group.com.christianellehammer.agentpace` with your identifier in both [the shared iOS entitlements file](iOSApp/AgentPaceiOS.entitlements) and `SnapshotPaths.iosAppGroupIdentifier` in [SnapshotStore.swift](Shared/SnapshotStore.swift). Both iOS targets use these files.
4. Build and install again with provisioning profiles that include the group. If shared storage is unavailable at runtime, the Settings tab shows a warning and stores snapshots in the app’s local container.

> iPhone provider tokens are stored in the App Group container with iOS Data Protection, POSIX 0600 permissions, and backup exclusion, and are never included in the widget snapshot.

---

## Versioning & Release Channels

AgentPace follows the T3 Code versioning style and uses three clearly labelled build types. The **About** pane in AgentPace Studio shows the version and build type (`Developer build`, `Beta build`, or `Stable build`), so a local build can never be mistaken for an official release.

| Build | Version format | Source | Published? |
| --- | --- | --- | --- |
| **Developer (alpha)** | `X.Y.Z-alpha.<short-sha>` (adds `+dirty` for uncommitted changes) | `./build-and-install.sh` from a local checkout, installed to `/Applications/AgentPace.app` | Never |
| **Beta (nightly / UAT)** | `X.Y.Z-beta.YYYYMMDD.RUN` | macOS build changes on `main` or a manual run of `release.yml` | GitHub prerelease, never marked latest |
| **Stable (official)** | `X.Y.Z` | Manual `vX.Y.Z` tag or workflow dispatch with `channel=stable` | GitHub latest release |

- **Developer / alpha builds** are local-only builds signed with your local Apple Development identity when available, with ad-hoc signing as the fallback. They are never uploaded and never appear in GitHub Releases. `X.Y.Z` is the current beta base (or the next patch after the latest stable tag), and `<short-sha>` identifies the exact commit.
- **Beta** is the single public prerelease channel for nightly and UAT builds. Beta versions sort after `alpha` and before the matching stable version (`1.1.1-alpha… < 1.1.1-beta… < 1.1.1`).
- **Stable** is the latest official release. Only stable releases are marked as GitHub's latest release.

The single source of truth for resolving these versions is [`Scripts/release_version.py`](Scripts/release_version.py) (`stable`, `beta`, and `dev` channels).

Open **Settings** from the sidebar (or press **⌘,**) to switch between the **Stable** and **Beta** update channels under **About**. Beta builds default to the Beta channel; stable and developer builds default to Stable. To check for updates, use the small update button beside **Settings** in the sidebar or **Check for Updates** under **About**. When a newer build is available, the sidebar button highlights and opens a release-notes popover with a **Download Update** action. Switching channels re-checks immediately, and an available update opens its release download in your browser. Checks only contact the GitHub Releases API when you trigger them; no background polling occurs by default. Enable **Check for updates automatically** under **Settings → General** to check on launch and at most once a day so the sidebar update button can highlight without a manual check.

In Studio on macOS, you can also opt in to **Codex public reset signals** (under **Settings → General** or directly on the Codex provider page, off by default). When enabled, AgentPace fetches public 24h/48h Codex reset outlooks, official reset/banked-drop announcements, and Codex service status from [codex-reset.com](https://codex-reset.com/) with zero account data sent, displayed separately from your personal quota budgets with inline `Data: codex-reset.com` attribution.

The [release workflow](.github/workflows/release.yml) publishes a beta when a push to `main` changes the macOS app, widget, shared macOS code, resources, Xcode project, macOS scheme or build settings. Changes limited to workflows, documentation, scripts or the website skip the beta. A push that also changes the app still publishes one.

You can run a beta manually. Stable distribution requires Developer ID signing, notarization, and the [macOS release acceptance checks](CONTRIBUTING.md#macos-release-acceptance). The current workflow packages an ad-hoc-signed app in the stable channel as well, so stable distribution remains blocked.

```bash
# Manual beta release
gh workflow run release.yml -f channel=beta
```

---

## CLI Flags

```bash
# Sync all providers and print timing
/Applications/AgentPace.app/Contents/MacOS/AgentPace --sync-once --force

# Export a 2x showcase PNG
/Applications/AgentPace.app/Contents/MacOS/AgentPace --export-showcase docs/showcase-light.png --demo
/Applications/AgentPace.app/Contents/MacOS/AgentPace --export-showcase docs/showcase-dark.png --demo --dark
```

---

## Repository Layout

```text
App/            macOS Studio, Menu Bar app, services & localhost sync server
Shared/         Snapshot model, hardened store, standalone fetchers & widget views
Widget/         macOS WidgetKit extension (6 widgets)
iOSApp/         Free iPhone app (standalone provider sign-in)
iOSWidget/      iPhone Home Screen & Lock Screen widgets
Scripts/        Zero-credential Claude Code statusLine hook
site/           Static website (GitHub Pages)
docs/           Showcase renders & app icon
```

---

## Contributing

Pull requests are welcome. Read [CONTRIBUTING.md](CONTRIBUTING.md) for build commands, security rules, and CI checks.

- [Report a bug](https://github.com/ChristianEllehammer/agent-pace/issues/new?template=bug_report.yml)
- [Request a feature](https://github.com/ChristianEllehammer/agent-pace/issues/new?template=feature_request.yml)
- [Report a security vulnerability privately](https://github.com/ChristianEllehammer/agent-pace/security/advisories/new)

---

## Support AgentPace

AgentPace is free and MIT-licensed, with no ads, accounts, or telemetry. If it helps you, you can support development through [GitHub Sponsors](https://github.com/sponsors/ChristianEllehammer).

---

## Credits & Inspiration

AgentPace was inspired by **[CodexBar](https://github.com/steipete/CodexBar)** by **[Peter Steinberger (@steipete)](https://github.com/steipete)**. Thanks to Peter for building CodexBar and inspiring this Notification Center and iPhone version.

Provider names, logos, and brand icons are trademarks of their respective owners and are used only to identify the services AgentPace monitors. AgentPace is not affiliated with or endorsed by any of them.

## License

MIT. See [LICENSE](LICENSE).
