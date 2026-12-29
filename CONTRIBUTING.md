# Contributing to AgentPace

Thanks for contributing to AgentPace. Keep changes small and focused, use Apple frameworks only, and avoid adding telemetry or browser access.

## Ground Rules

- **No third-party dependencies:** use Apple first-party frameworks only.
- **No browser cookie access:** never read browser profiles or cookie databases.
- **No telemetry:** no analytics, crash reporters, or silent background update checks (the opt-in automatic update check is off by default).
- **No PII in snapshots:** widget snapshots stay numeric (percentages, windows, reset timestamps); never persist tokens, emails, or provider account IDs in snapshots. iPhone provider credentials live only in the protected, backup-excluded App Group auth file and use owner-only, symlink-safe atomic I/O.
- **Keep macOS widgets sandboxed with no network entitlements.** iPhone widgets may fetch quota only from the allowlisted provider endpoints via the hardened TLS 1.3 client.
- **Never commit secrets:** no tokens, cookies, provisioning profiles, or personal paths. Provider OAuth client credentials are supplied at build time via a gitignored `Config/Local.xcconfig` (see `Config/Local.xcconfig.example`).

## Development Setup

Requirements: macOS 14+, Xcode 15+ (CI uses `macos-14`), Node.js 20+ for the website check.

```bash
git clone https://github.com/ChristianEllehammer/agent-pace.git
cd agent-pace
open AgentPace.xcodeproj
```

Build without signing from the command line:

```bash
# macOS app + widget extension
xcodebuild -project AgentPace.xcodeproj -scheme AgentPace -configuration Release \
  -derivedDataPath build CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO build

# iPhone app + widgets (Simulator)
xcodebuild -project AgentPace.xcodeproj -scheme AgentPaceiOS -configuration Debug \
  -destination 'generic/platform=iOS Simulator' -derivedDataPath build \
  CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO build
```

Local install / widget registration:

```bash
./build-and-install.sh
```

## Multiple Local Builds

To keep the installed app and several checkouts or branches running side by side, build a labelled local profile instead of replacing `/Applications/AgentPace.app`:

```bash
Scripts/dev-app.sh build feature-x        # build only
Scripts/dev-app.sh run feature-x          # build and open
Scripts/dev-app.sh list                   # show installed + profile builds and which are running
```

With the script copied (or symlinked) to `~/.local/bin/agentpace-build`:

```bash
agentpace-build ~/dev/projects/personal/agent-pace/feature-x feature-x
agentpace-build list
```

Each profile gets its own name (`AgentPace DEV feature-x`), bundle id, storage, Keychain service, and derived-data folder. Profiles default to the checkout folder name, and each gets its own colour. They show demo data only and cannot read real provider accounts, check for updates, or install helpers, so they never interfere with the installed app. As with gui-build, a coloured tag on the menu bar item, a `DEV name | branch commit` badge and stripe in the window and popover, and a coloured Dock icon tell builds apart. Build output lives under the checkout's `build/dev-app/<slug>/`, which is gitignored and kept out of Spotlight; the headless helper similarly builds `AgentPace Headless.app` with its own bundle id.

## Headless Build & Screenshots

Agents and contributors doing UI/screenshot verification should keep builds and captures off the host desktop and out of `/Applications` by using `Scripts/dev-headless.sh`. It builds `AgentPace Headless.app` into `build/headless/` and renders real SwiftUI/AppKit views in a never-ordered offscreen window with demo data, so nothing appears on screen, the host's running `/Applications/AgentPace.app` (and widgets) is untouched, and no widget/LaunchAgent registration happens.

No extra tooling or large downloads are needed beyond Xcode. `snapshot` and `showcase` auto-rebuild when sources are newer than the built binary:

```bash
Scripts/dev-headless.sh build
Scripts/dev-headless.sh surfaces
Scripts/dev-headless.sh snapshot studio build/screenshots/studio-light.png --light
Scripts/dev-headless.sh snapshot settings:appearance build/screenshots/settings-dark.png --dark --scenario realistic
Scripts/dev-headless.sh snapshot onboarding:providers build/screenshots/onboarding-providers-light.png --light
Scripts/dev-headless.sh snapshot popover:list build/screenshots/popover-list-light.png --light
Scripts/dev-headless.sh showcase build/screenshots/showcase-light.png --demo
Scripts/dev-headless.sh showcase build/screenshots/showcase-dark.png --demo --dark
Scripts/dev-headless.sh video build/screenshots/onboarding-tour.mp4 \
  onboarding:welcome onboarding:providers onboarding:menuBar onboarding:background onboarding:finish \
  --light --seconds 1.5
Scripts/dev-headless.sh ios-screenshot build/screenshots/ios.png   # headless simctl, no Simulator.app
Scripts/dev-headless.sh ios-video build/screenshots/ios-flow.mp4 --seconds 5
```

`video` renders the given surfaces with the selected theme/scenario and crossfades them into an H.264 MP4 with `ffmpeg` (no visible window). Use it for multi-state flows such as onboarding or settings tours; `ios-video` records the booted headless Simulator with `simctl io recordVideo` while launching the app.

`--scenario empty` renders empty states (`burningHot` and `freshReset` are also available). Offscreen snapshots use the fixed demo fixture at 2x by default; pass `--scale 1` for 1x.

Offscreen rendering covers SwiftUI/AppKit screens, Settings, onboarding, popovers, and widgets. It does not exercise real mouse interaction, Notification Center widget rendering, or menu-bar popover runtime; for those rare checks use CI or a separate machine rather than launching the app on the user's desktop.

## Reset Planning Checks

Keep reset evidence scoped by account, provider, plan, and quota window. Exercise missing and partial Codex credit lists, Claude manual records, identity changes, stale checks, and gaps using synthetic provider replies and temporary ledgers. Keep advice based on observed usage and scheduled refills. Evaluate the weekly automatic-refill experiment on later observations, using only eligible coverage and keeping grants, redemptions, and ambiguous refills out of its positive examples. Keep all writes local and all redemption in the provider.

Run the evidence, advice, and forecast fixtures together from the repository root:

```bash
Scripts/test-resets.sh
```

For offscreen Studio captures, use `Scripts/dev-headless.sh snapshot studio build/screenshots/studio-resets-light.png --light --demo-reset-evidence`. Repeat in dark mode and at narrow widths with the same demo data. Use `--demo-reset-evidence-stale` for a stale Codex credit check. Check account separation with different remaining amounts, stale or missing readings, and unknown credit counts. Headless captures have no live provider connection or writable reset ledger.

## Website Checks

The site in `site/` is static HTML/CSS/JS with no build step and no external requests.

```bash
node --check site/assets/app.js
python3 -m http.server 8000 --directory site
# Open http://127.0.0.1:8000 and check console + responsive layout
```

If you edit the inline JSON-LD block in `site/index.html`, update the matching `sha256-...` hash in the Content-Security-Policy meta tag (CI verifies both).

## Pull Requests

- Keep each PR focused and explain **why** in the summary.
- Fill out the PR template checklist.
- Include screenshots for **every** UI/UX change (macOS app, Studio, onboarding, menu bar/popover, widgets, iPhone app/widgets, website, mockups), including affected dark/light, desktop/mobile, and empty/error/onboarding states. Use demo data only; never capture real credentials, tokens, emails, or account IDs. See `AGENTS.md` for capture recipes.
- Include verification output for any build, runtime, or website change.
- Update `SECURITY.md` when a change touches the threat model (networking, subprocesses, file persistence, token handling).
- CI runs website validation plus unsigned macOS and iOS builds on every PR.

## Reporting Security Issues

Do **not** open a public issue. Use GitHub Security Advisories:
https://github.com/ChristianEllehammer/agent-pace/security/advisories/new
