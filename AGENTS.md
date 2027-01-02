# AGENTS.md

Guidance for AI coding agents working in this repository.

## Project

AgentPace is native SwiftUI macOS/iOS quota widgets plus a menu bar and Studio app, a static marketing site (`site/`), and HTML design prototypes (`mockups/`). Zero third-party dependencies, zero browser cookie access, zero telemetry — see `README.md`, `CONTRIBUTING.md`, and `SECURITY.md`.

## UI/UX changes require screenshots

Every change that affects anything a person sees or interacts with — the macOS app, Studio pages, onboarding, menu bar/popover, widgets, iPhone app and widgets, the website, or HTML mockups — **must include screenshots** before the work is reported complete. This is not optional and applies to small tweaks (copy, spacing, color, icons, layout) as well as new screens.

**Never run `./build-and-install.sh`, launch the macOS app, or open `Simulator.app` on the host Mac during development.** The one exception is a labelled local profile from `Scripts/dev-app.sh` or `agentpace-build` (own app name, bundle id, storage, demo data only), which may run beside the installed app. Use the headless helper (`Scripts/dev-headless.sh`, see `CONTRIBUTING.md`): it builds into `build/headless/` and renders screenshots offscreen, so no windows, menu-bar items, or widget registrations appear on the host screen or overwrite the user's `/Applications/AgentPace.app`.

For each UI/UX change:

1. **Always capture before and after.** Build and run the base commit (`main` or the PR base) first and save matching before screenshots using the same demo data, theme, window size, and state. Then build the change and capture matching after screenshots.
2. **Drive the surface to every relevant state**: dark and light themes when color/theming changed, desktop and mobile widths for the website, empty/error/loading states, and onboarding steps/resume states.
3. **Save screenshots** under `build/screenshots/` (gitignored), using descriptive names that pair before/after (e.g. `settings-before-light.png` / `settings-widgets-light.png`). Only write to `docs/` when updating shipped showcase assets.
4. **Attach them to the PR** (PR description) as before/after pairs and **show them to the user** in the final reply. Embed screenshots inline in chat using Markdown image syntax with absolute paths, e.g. `![settings before light](/abs/path/build/screenshots/settings-before-light.png)`, so T3 Code renders them directly — a bare file link is not enough. For non-PR work, present the screenshots inline in chat. A UI change without visible before and after screenshots is incomplete.
5. **Inspect the images yourself** and confirm the changed UI rendered as intended. A passing build or test is not visual verification. If a before or after screenshot genuinely cannot be captured, say so explicitly and explain why.

Privacy: use demo or sample data. Never capture real credentials, tokens, emails, or account IDs from a live snapshot — use the built-in demo data or redact them first.

### Capture recipes

- **Website (`site/`)** — serve `python3 -m http.server 8000 --directory site`, then use the Playwright CLI (see the `playwright` skill / `playwright-cli`) to screenshot at desktop and mobile widths, in both themes if affected:
  ```bash
  playwright-cli open http://127.0.0.1:8000
  playwright-cli resize 1440 900
  playwright-cli screenshot --filename=build/screenshots/site-desktop-dark.png
  ```
- **HTML mockups (`mockups/**/index.html`)** — open the file with the Playwright CLI and screenshot the affected panels/states (e.g. open the popover or pacing lab before capturing).
- **macOS app and widgets** — build and render offscreen with demo data (no visible window, never on the host):
  ```bash
  Scripts/dev-headless.sh verify
  Scripts/dev-headless.sh surfaces
  Scripts/dev-headless.sh snapshot studio build/screenshots/studio-before-light.png --light
  Scripts/dev-headless.sh snapshot settings:appearance build/screenshots/settings-before-dark.png --dark
  # After the change:
  Scripts/dev-headless.sh snapshot studio build/screenshots/studio-after-light.png --light
  ```
  Surfaces include `studio`, `providers`, `provider:<id>`, `widgets`, `pacing`, `settings:<general|appearance|menuBar|alerts|sync|security|about>`, `onboarding:<welcome|providers|menuBar|background|finish>`, and `popover` / `popover:list`, `accounts:<id>`, `account-name:<new|rename>`, `update` / `update:<single|many|about|about-many>`. Options: `--demo-accounts`, `--light` / `--dark`, `--scenario realistic|burningHot|freshReset|empty`, `--width`, `--height`, `--scale`. Widget showcase changes can be rendered directly:
  ```bash
  Scripts/dev-headless.sh showcase build/screenshots/showcase-light.png --demo
  Scripts/dev-headless.sh showcase build/screenshots/showcase-dark.png --demo --dark
  ```
  Flow videos can be generated from a sequence of offscreen surfaces (crossfades, no visible window):
  ```bash
  Scripts/dev-headless.sh video build/screenshots/onboarding-tour.mp4 \
    onboarding:welcome onboarding:providers onboarding:menuBar onboarding:background onboarding:finish \
    --light --seconds 1.5
  ```
- **iPhone app and widgets** — build and run the Simulator headlessly with `simctl` (never open Simulator.app): `Scripts/dev-headless.sh ios-screenshot build/screenshots/ios-<state>.png`. Record short headless Simulator videos with `Scripts/dev-headless.sh ios-video build/screenshots/ios-<flow>.mp4 --seconds 5`.

## Checks

Use the commands in `CONTRIBUTING.md`. In short: unsigned macOS and iOS builds plus `node --check site/assets/app.js`, and the website validation script in CI.

## Public project card

`portfolio.json` is what the owner's website shows about this project. When you ship something a
visitor would notice, update `highlight` and `updated` in the same change, in English and Danish, and
`stage` or `summary` if they are no longer true. Keep `summary` under 280 characters and `highlight`
under 160. The text goes public without another review: only plain claims that can be checked; no
secrets, personal or work information, figures, names of other people or plans. A new link or image
needs the owner's approval.
