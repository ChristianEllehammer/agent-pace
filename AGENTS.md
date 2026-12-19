# AGENTS.md

Guidance for AI coding agents working in this repository.

## Project

AgentPace is native SwiftUI macOS/iOS quota widgets plus a menu bar and Studio app, a static marketing site (`site/`), and HTML design prototypes (`mockups/`). Zero third-party dependencies, zero browser cookie access, zero telemetry — see `README.md`, `CONTRIBUTING.md`, and `SECURITY.md`.

## UI/UX changes require screenshots

Every change that affects anything a person sees or interacts with — the macOS app, Studio pages, onboarding, menu bar/popover, widgets, iPhone app and widgets, the website, or HTML mockups — **must include screenshots** before the work is reported complete. This is not optional and applies to small tweaks (copy, spacing, color, icons, layout) as well as new screens.

For each UI/UX change:

1. **Build and run the changed surface**, and drive it to the exact changed state. Capture every relevant state: dark and light themes when color/theming changed, desktop and mobile widths for the website, empty/error/loading states, and onboarding steps/resume states.
2. **Capture after the change.** Save working screenshots under `build/screenshots/` (gitignored), using descriptive names. Only write to `docs/` when updating shipped showcase assets.
3. **Attach them to the PR** (PR description) and **show them to the user** in the final reply using absolute paths. For non-PR work, present the screenshot in chat. A UI change without a visible screenshot is incomplete.
4. **Inspect the image yourself** and confirm the changed UI rendered as intended. A passing build or test is not visual verification. If a screenshot genuinely cannot be captured, say so explicitly and explain why.

Privacy: use demo or sample data. Never capture real credentials, tokens, emails, or account IDs from a live snapshot — use the built-in demo data or redact them first.

### Capture recipes

- **Website (`site/`)** — serve `python3 -m http.server 8000 --directory site`, then use the Playwright CLI (see the `playwright` skill / `playwright-cli`) to screenshot at desktop and mobile widths, in both themes if affected:
  ```bash
  playwright-cli open http://127.0.0.1:8000
  playwright-cli resize 1440 900
  playwright-cli screenshot --filename=build/screenshots/site-desktop-dark.png
  ```
- **HTML mockups (`mockups/**/index.html`)** — open the file with the Playwright CLI and screenshot the affected panels/states (e.g. open the popover or pacing lab before capturing).
- **macOS app and widgets** — build and launch the app (`./build-and-install.sh` or `xcodebuild` into `build/`), open the changed window, and capture the window with a desktop screenshot (`screencapture` / the `screenshot` skill / computer-use). Widget showcase changes can be rendered directly:
  ```bash
  /Applications/AgentPace.app/Contents/MacOS/AgentPace --export-showcase build/screenshots/showcase-light.png --demo
  /Applications/AgentPace.app/Contents/MacOS/AgentPace --export-showcase build/screenshots/showcase-dark.png --demo --dark
  ```
- **iPhone app and widgets** — build into the iOS Simulator and capture with `xcrun simctl io booted screenshot build/screenshots/ios-<state>.png`.

## Checks

Use the commands in `CONTRIBUTING.md`. In short: unsigned macOS and iOS builds plus `node --check site/assets/app.js`, and the website validation script in CI.
