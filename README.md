<p align="center">
  <img src="docs/app-icon.png" width="92" alt="AgentPace App Icon" />
</p>

<h1 align="center">AgentPace</h1>

<p align="center">
  <strong>Website:</strong> <a href="https://christianellehammer.github.io/agent-pace/">christianellehammer.github.io/agent-pace</a>
</p>

Clean, standalone **macOS Notification Center**, **Menu Bar**, & **free iPhone** widgets for **Codex**, **Claude**, **Antigravity**, **Copilot**, **Gemini**, **Cursor**, **Windsurf**, and **OpenRouter** — showing what's remaining for your **5-hour session** and **7-day weekly** quotas, **when each resets**, and **how you're pacing** at a single glance.

**No CodexBar required. No browser cookie scraping. Zero third-party dependencies. 100% Free & MIT Open Source.**

![AgentPace Light Showcase](docs/showcase-light.png)

<details>
<summary>View macOS Dark Mode showcase</summary>

![AgentPace Dark Showcase](docs/showcase-dark.png)

</details>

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

Right-click **01, 02, 03, or 08** in Notification Center → **Edit Widget** to choose **Codex**, **Claude**, or **Antigravity**.

---

## Works 100% Standalone (Without CodexBar)

AgentPace fetches all three providers **in parallel** using official first-party CLIs and secure opt-in APIs:

| Provider | Primary Standalone Source | Secondary Local Source |
| --- | --- | --- |
| **Codex** | Official `codex app-server` JSON-RPC (`account/rateLimits/read`) | Latest local `~/.codex/sessions` rollout log |
| **Antigravity** | Official `agy usage --json` CLI | Drop-in JSON (`~/.config/agentpace/providers/antigravity.json`) |
| **Claude** | Zero-credential local statusLine hook (`Scripts/claude-statusline-hook.sh`) or `~/.claude/.credentials.json` | Direct Anthropic OAuth Usage API (TLS 1.3 via native `Security.framework`) |
| **GitHub Copilot** | Direct GitHub Copilot quota API via `gh auth token` (TLS 1.3, no redirects) | Drop-in JSON (`~/.config/agentpace/providers/copilot.json`) |
| **Gemini, Cursor, Windsurf, OpenRouter** | Universal drop-in JSON hook (`~/.config/agentpace/providers/<provider>.json`) | Local CLI / custom script |

---

## AgentPace Studio & Menu Bar App

Launch `/Applications/AgentPace.app` to open **AgentPace Studio** (native macOS System Settings-style sidebar + optional Menu Bar live readout):

- **Menu Bar Live Indicator & Forecast Popover:** Optional stacked 2-line Retina readout (`99% ▮+31%` / `14% ▮-24%`), compact single-line, or icon-only mode, with a clean provider-switching popover showing workday boundary ticks, warning markers, and live depletion forecasts (`31% in reserve · Lasts until reset · 1.5× headroom` / `24% in deficit · Runs out in 2d 3h`).
- **Widgets Studio & Interactive Pacing Lab:** Live per-provider data source & fetch latency telemetry (`ms`), preview all 6 widgets across **Sequoia / Midnight / Sunset / Studio** backdrops and **Light / Dark** modes, click any widget for side-by-side Light vs. Dark + What-If sliders, or export `@2x` Retina PNGs.
- **Customize Widgets (Live Applied to macOS & iPhone):** One-click **Minimal / Ultra-Zen / Detailed** presets plus 18 granular toggles:
  - **Text & Labels:** Toggle header title, header subtitle, section/column headers, window durations (`5h`/`7d`), provider names, percentage numbers, reset times, `"over / on / under pace"` pills, and depletion forecast text
  - **Visual Elements:** Toggle provider icons, even-pace vertical tick/dot, deficit hatch strip, subtle **weekly workday ticks**, **warning threshold markers**, and color palette (**Traffic Light**, **Provider Brand**, **Monochrome**)
  - **Pacing Schedule & Time:** Switch **7 calendar days** vs. **5 workdays (Mon–Fri)**, **Remaining %** vs. **Used %**, reset format (**Countdown + Clock**, **Countdown only**, **Clock only**), and **24h / 12h** clock (also editable per-widget via **Edit Widget**)
- **Per-Provider Detail Panes:** Enable/disable individual providers, inspect live sources & latency, customize brand accent colors, and set per-provider alert overrides (**Global / Custom / Off**).
- **Transition-Based macOS Alerts:** Native notifications for quota depleted/restored, customizable Session & Weekly warning/critical thresholds, pace risk warnings, and window resets.
- **General, Privacy & Localhost iPhone Sync:** Start at login (`SMAppService`), configurable refresh interval (`1m / 3m / 5m / 15m`), Low Power Mode throttle, dotfiles-safe **Export / Import Preferences** JSON (zero credentials), **Install `agentpace` CLI**, **Disable Keychain access** privacy kill-switch, and an opt-in **127.0.0.1 Bearer-token HTTP snapshot server** ready for `tailscale serve` → iPhone sync.

---

## Security & Performance

- **Zero browser cookies:** Never reads Chrome, Safari, Arc, or Firefox profiles.
- **Sandboxed zero-network widget:** `AgentPaceWidget.appex` runs in App Sandbox with **no network entitlement**.
- **Hardened Runtime host app:** No shell execution (`/bin/sh`), ownership-checked CLI resolution, TLS 1.3 with redirect blocking, and `0600` symlink-safe zero-PII snapshot persistence. See [SECURITY.md](SECURITY.md) for the full threat model.
- **Fast by design:** Parallel provider fetching (`async let`), single-read in-memory timeline projection (15 entries per refresh), cached `DateFormatter`s and `NSImage` icons, and a zero-RAM `launchd` background sync (`AgentPace --sync-once`).

---

## Build & Install (macOS 14+, Xcode)

```bash
git clone https://github.com/ChristianEllehammer/agent-pace.git
cd agent-pace
./build-and-install.sh
```

### Free iPhone App + iPhone Widgets (iOS 17+)

1. Open `AgentPace.xcodeproj` in Xcode.
2. Select the **`AgentPaceiOS`** scheme and your iPhone (works with a free personal Apple ID).
3. Run to install **AgentPace** with all 6 Home Screen widgets + 2 Lock Screen widgets.
4. Sync live quotas privately via **HTTPS Snapshot URL (TLS 1.3)** or **Universal Clipboard** paste in the Sync tab.

`build-and-install.sh` automatically:
1. Detects your local `Apple Development` certificate (or falls back cleanly to ad-hoc signing)
2. Compiles a Release build with Hardened Runtime enabled
3. Installs `/Applications/AgentPace.app` and registers `AgentPaceWidget.appex`
4. Installs a lightweight user `LaunchAgent` (`com.christian.agentpace.sync`) that runs `AgentPace --sync-once` every 3 minutes

Then open **Notification Center → Edit Widgets → search "AgentPace"**.

### CLI Flags

```bash
# Sync all providers 100% standalone and print timing breakdown
/Applications/AgentPace.app/Contents/MacOS/AgentPace --sync-once --force

# Export a @2x Retina showcase banner PNG
/Applications/AgentPace.app/Contents/MacOS/AgentPace --export-showcase docs/showcase-light.png --demo
/Applications/AgentPace.app/Contents/MacOS/AgentPace --export-showcase docs/showcase-dark.png --demo --dark
```

## Credits & Inspiration

AgentPace was inspired by **[CodexBar](https://github.com/steipete/CodexBar)** by **[Peter Steinberger (@steipete)](https://github.com/steipete)**. Huge thanks to Peter for pioneering macOS AI quota tracking and inspiring this minimal, standalone Notification Center & iPhone take.

## License

MIT — see [LICENSE](LICENSE).
