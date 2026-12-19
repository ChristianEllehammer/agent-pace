# AgentPace cross-platform

Cross-platform AgentPace targets share one zero-dependency TypeScript core for quota math, pacing, formatting, settings, normalized snapshots, and provider fetchers.

| Target | Path | Status |
| --- | --- | --- |
| Core library + tests | [`core/`](core/) | 24 tests, zero runtime dependencies |
| Shared Studio UI + widgets | [`ui/`](ui/) | Preact + Vite, 6 widget layouts |
| Web / PWA | [`web/`](web/) | Installable dashboard deployed from the shared UI |
| Desktop (Windows / Linux / macOS) | [`desktop/`](desktop/) | Tauri v2 tray app, Studio window, popover, floating widget windows |
| Android | [`android/`](android/) | Tauri v2 shell + native Kotlin home-screen widget (Keystore-encrypted secrets, CI APK) |

## Quick start

```bash
cd platform
npm install
npm run test:core        # core unit + parity tests
npm run typecheck        # TypeScript check
npm run build            # build ui + web PWA into ui/dist and web/dist

# Web PWA preview
npm run preview --workspace @agentpace/web

# Desktop app (needs Rust toolchain)
npm run dev --workspace @agentpace/desktop
npm run build --workspace @agentpace/desktop
```

## What is shared

- **`@agentpace/core`** ports `Shared/SnapshotModel.swift`, the pacing/workday math, reset formatting, settings presets, the zero-PII normalized snapshot codec, demo scenarios, and the standalone provider fetchers (Codex, Claude, Antigravity, Copilot, OpenRouter, manual usage, drop-in JSON hooks) behind a `HostAdapter`.
- **`@agentpace/ui`** renders the Overview, Widgets gallery + preview, Providers/connections, Pacing Lab, Settings, Snapshot Sync, tray popover, and floating widget surfaces. Desktop and Android shells reuse the same built UI.

## Platform host differences

| Capability | Desktop | Web / PWA | Android |
| --- | --- | --- | --- |
| Codex CLI / rollout logs | Yes | No | Yes (Tauri commands) |
| Antigravity `agy` CLI | Yes | No | Yes |
| Copilot via `gh auth token` | Yes | No | Optional (if `gh` installed) |
| Claude local statusline cache | Yes | No | Yes |
| Claude OAuth API | Opt-in toggle | No | Opt-in toggle |
| OpenRouter API key | OS keychain | Browser-local only | Android Keystore/keychain |
| Manual usage entry | Yes | Yes | Yes |
| Snapshot import/export | Yes | Yes | Yes |

Secrets are stored in the OS keychain (macOS Keychain, Windows Credential Manager, Linux Secret Service via keyring) on desktop, and in browser local storage on web. No telemetry, no cookie scraping, no third-party runtime dependencies, allowlisted HTTPS hosts only.

## Floating widgets

On desktop, the Widgets page can pin any layout to a borderless, always-on-top window. Floating windows read the shared app state snapshot and stay in sync with the Studio window and tray readout.

## Verification

- Core: `npm run test:core`
- Typecheck: `npm run typecheck` and `npx tsc --noEmit -p ui`
- Desktop Rust unit tests: `cargo test --manifest-path desktop/src-tauri/Cargo.toml --lib`
- Desktop check: `cargo check --manifest-path desktop/src-tauri/Cargo.toml`
- Android check (host typecheck): `cargo check --manifest-path android/src-tauri/Cargo.toml`
- Browser E2E: `node scripts/e2e-web.mjs` (32 checks: cold boot, manual usage, OpenRouter key, widgets, presets, pacing lab, snapshot import/export, theme persistence, tray + floating widget surfaces, PWA assets)
- Apple snapshot parity: `scripts/parity-check.sh` (Swift encodes → TypeScript decodes and TypeScript encodes → Swift decodes using the real `Shared/` model and codec)
- Android APK: `npx tauri android build --debug --apk --target aarch64` (requires Android SDK/NDK + JDK 21; built in CI on Ubuntu)
- Android secrets: `SecretStore.kt` stores provider keys encrypted with an AES-256-GCM key held in Android Keystore; the Rust shell reaches it through the JNI bridge.
- UI screenshots: `node scripts/screenshots.mjs` (requires the web build served on `127.0.0.1:5182` and Google Chrome or `CHROME_PATH`)

Screenshots are written to `build/screenshots/cross-*.png` (gitignored).
