# Security Model

AgentPace is built around **least privilege, zero browser cookie access, and minimal local state**.

## Core Security Guarantees

1. **Zero Browser Cookie Scraping**
   - AgentPace never accesses Safari, Chrome, Arc, Brave, Edge, or Firefox cookie databases or browser Keychain entries.
   - It never requests Full Disk Access.

2. **Strict Privilege Separation**
   - **`AgentPaceWidget.appex` (macOS WidgetKit Extension):**
     - Runs under macOS **App Sandbox** (`com.apple.security.app-sandbox = true`).
     - Has **no network entitlements**, so the widget process cannot initiate outbound network connections.
     - Only reads its own container's sanitized JSON file (`maxSnapshotBytes = 256 KB`) using `open(O_NOFOLLOW)` + `fstat` on the same descriptor (no TOCTOU symlink race), rejecting non-regular files, foreign owners, and group/world-writable files.
   - **`AgentPace.app` (macOS Host Studio & Sync Helper):**
     - Built with **macOS Hardened Runtime** (`ENABLE_HARDENED_RUNTIME = YES`).
     - No JIT, no unsigned executable memory, and no DYLD injection.
   - **`AgentPaceiOS` + `AgentPaceiOSWidget` (iPhone):**
     - Both run in the iOS App Sandbox and share only the configured App Group container.
     - The iPhone app signs in directly to Codex, Claude, and Antigravity (Codex device code; Claude and Antigravity OAuth paste-code with PKCE and state verification). The widget extension fetches quota directly from the same allowlisted provider endpoints.
     - Credentials live only in the protected `agentpace-mobile-auth.json` App Group file (see Local Persistence below) and are never placed in the widget snapshot.

3. **Hardened Subprocess Execution (Codex, Antigravity & Copilot)**
   - Never spawns a shell (`/bin/sh -c`, `/bin/zsh -c`).
   - Resolves CLI binaries (`codex`, `agy`, `gh`) strictly from trusted directories (`/opt/homebrew/bin`, `/usr/local/bin`, `/usr/bin`, `~/.local/bin`), verifying via `stat(2)` that the target is a regular executable file owned by `root` or the current user, **not group- or world-writable**, and that every ancestor directory of the resolved binary is owned by `root`/the current user, not world-writable, and (when root-owned) not group-writable.
   - Passes a minimal sanitized environment (`PATH`, `HOME`, `USER`, `LANG`, `NO_COLOR`) and runs children from the read-only `/` directory so project-local config can never be injected through the working directory. Extra accounts may add only a user-configured `CODEX_HOME` or `GH_CONFIG_DIR` path.
   - Discards stderr to avoid pipe-buffer deadlocks; enforces strict execution timeouts (3–8s), bounded output caps (256 KB), and guaranteed termination (`SIGTERM` → `SIGKILL`) with process reaping. Output that exceeds the cap is discarded rather than parsed as truncated data.

4. **Hardened Networking (Direct OAuth / Provider API / Updates)**
   - All macOS, iPhone app, and iPhone widget network calls go through the same hardened client and use `URLSessionConfiguration.ephemeral` (no disk URLCache, no cookie jar, no credential persistence, and system proxy settings disabled).
   - Enforces **TLS 1.3 minimum** (`tlsMinimumSupportedProtocolVersion = .TLSv13`) for direct OAuth/API, provider quota requests, HTTPS snapshot sync, and GitHub update checks.
   - Strictly blocks HTTP redirects (`willPerformHTTPRedirection` returns `nil`) so `Authorization` headers can never be forwarded to another host; rejects the request on any redirect or if the final response URL does not match the requested HTTPS host.
   - Streams responses through a bounded data delegate that cancels the task as soon as a response exceeds the per-request limit (64 KB–256 KB for quota/snapshot requests, 1 MB for OAuth token/update metadata responses) instead of buffering an attacker-controlled body in memory first.
   - The iPhone client additionally allowlists exact HTTPS provider hostnames (`auth.openai.com`, `chatgpt.com`, `platform.claude.com`, `api.anthropic.com`, `oauth2.googleapis.com`, `daily-cloudcode-pa.googleapis.com`), rejects non-443 ports, embedded credentials, and unsafe request headers.
   - Rejects HTTPS snapshot URLs with embedded credentials; validates scheme, host, and response size before importing.
   - Codex device login uses the provider's device-code flow; Claude and Antigravity paste-code flows use PKCE (`S256`) with random state, require matching state on callback inputs, and reject missing or mismatched state. Bare pasted authorization codes remain bound to the initiating session by the one-time PKCE verifier. The Antigravity flow uses the public installed-app Google OAuth client credentials embedded in the Antigravity CLI; Google treats installed-app client secrets as non-confidential identifiers, not server secrets.
   - Runs the installed Claude Code CLI (`claude -p /usage`) at most every 10 minutes per account, with MCP servers, hooks and plugins turned off. Claude Code uses its own sign-in; AgentPace receives only the usage text. Credential-free mode turns this off.
   - Reads the Claude Code OAuth token directly through Apple's native `Security.framework` (`SecItemCopyMatching`) rather than shelling out to `/usr/bin/security` (avoiding process-table argument exposure). The optional `.credentials.json` fallback is accepted only as an owner-only (`0600`-style) regular file owned by the current user.
   - **OpenRouter sign-in** uses OAuth PKCE (`S256`) with a random one-time verifier and state. The callback is received by a temporary listener bound only to `127.0.0.1` on an ephemeral port, validates `state`, and stops immediately after one callback. The exchange request goes through the same TLS 1.3, no-redirect, bounded client; the resulting API key is validated and stored only in the macOS Keychain (`kSecClassGenericPassword`, keyed by provider + opaque account ID). It is never written to snapshots, preferences, or provider files.
   - **In-app usage** for Gemini, Cursor, and Windsurf stores only percentages and reset dates in `UserDefaults`; it contains no credentials. Legacy drop-in JSON files are still read silently if already present, but the UI no longer creates or asks users to edit them.
   - Can be disabled completely in **Security** in favor of the zero-credential local statusLine hook (`Scripts/claude-statusline-hook.sh`).
   - **Check for Updates** (from the sidebar update button or Settings → About) is user-initiated by default: it requests the public GitHub Releases API at `api.github.com` through the same ephemeral TLS 1.3, no-redirect, bounded-response client, sends only the app version as its User-Agent, displays the notes for each release since the installed version in a popover, and opens only validated HTTPS `github.com/ChristianEllehammer/agent-pace/releases/…` links in the default browser rather than downloading or executing them. The opt-in **Check for updates automatically** setting in Settings → General is off by default; when enabled it runs the same request on launch and at most once every 24 hours and only updates the sidebar button state.
   - **Codex public reset signals** (opt-in in Settings → General or on the Codex provider page in Studio) is off by default. When enabled, Studio requests public JSON from `codex-reset.com` (`/api/forecast` and `/api/status-history`) at most once every 15 minutes (or on manual refresh) through the same ephemeral TLS 1.3, no-redirect, 256 KB-bounded client, sending only the identifying `AgentPace/<version>` User-Agent and zero account data or credentials. External links are restricted to HTTPS `codex-reset.com` and `x.com/thsottiaux/status/<digits>` URLs. Public signal data is kept in memory only, never written to widget snapshots or `ResetHistory/ledger.json`, and is never used in personal quota or `ResetAdvice` calculations; the Studio card always displays inline `Data: codex-reset.com` attribution. Labelled dev builds and offscreen snapshot renders use synthetic data and never contact `codex-reset.com`.

5. **Minimal Local Persistence & Credential Isolation**
   - The widget snapshot (`agentpace-snapshot.json`) stores **only** numeric `leftPercent`, `windowMinutes`, and `resetsAtEpoch` timestamps (plus optional display settings, opaque local account profile IDs, and optional user-chosen account labels). AgentPace **never** writes API tokens, account email addresses, spend history, or prompt transcripts into the snapshot. Account labels are stored exactly as you type them, so do not put anything private in one.
   - On macOS, OpenRouter API keys live only in the user's Keychain; **Credential-free mode** in Security stops reading them and disables all authenticated provider fetching. Labelled local builds from `Scripts/dev-app.sh` / `agentpace-build` run in demo-data-only mode with their own bundle id, Application Support folder, config folder, Keychain service, and widget bundle id; they never read provider credentials, check for updates, or install LaunchAgents or login items.
   - On iPhone, provider OAuth tokens and the optional account email live only in `agentpace-mobile-auth.json` inside the App Group container, separate from the widget snapshot. It is written via an `O_EXCL`/`O_NOFOLLOW` temp file with POSIX **`0600`** inside a symlink-checked **`0700`** directory, read with owner-only checks and a 128 KB cap, protected with iOS Data Protection (`completeUntilFirstUserAuthentication`), excluded from device backups, and updated under a cross-process file lock. It is never stored in `UserDefaults`.
   - Legacy iPhone sync bearer tokens and plaintext `UserDefaults` values from earlier builds are deleted on launch.
   - Decoding validates schema version, provider count, finite numbers, clamps ranges, and sanitizes display settings (known providers only, valid color hex values).
   - Reads and writes use descriptor-based `O_NOFOLLOW` + `fstat` checks, an `O_EXCL` temp file, `fsync`, and atomic `rename(2)` with POSIX mode **`0600`** inside a symlink-checked **`0700`** directory, rejecting symlink, group/world-writable, or untrusted-owner destinations without following links.
   - Snapshot publication (freshness check + atomic replace + removal) holds an owner-only `flock(2)` lock file in the snapshot directory, serializing the macOS app, LaunchAgent CLI, and iOS import writers across processes; lock acquisition fails closed if the lock file is not a trusted owner-only regular file.

6. **Hardened Localhost Snapshot Server**
   - The optional macOS HTTP server binds only to `127.0.0.1`.
   - Requires a **192-bit random Bearer token** (from `SecRandomCopyBytes`) compared in constant time over the full length; token file is verified as owner-only, exactly 48 hex characters, and written atomically through an `O_EXCL` temp file with `0600` permissions.
   - Validates the request line, rejects query strings, duplicate headers, control characters, and non-loopback `Host` values (allowing only loopback or Tailscale `.ts.net` MagicDNS hosts); accepts only `GET /health` and `GET /snapshot.json` on HTTP/1.1.
   - Rejects browser-originated cross-site `Origin` requests with a strict same-host + exact-port check (mitigating localhost probing / DNS rebinding) while still supporting `tailscale serve` and CLI clients (which send no `Origin` header).
   - Enforces a 5-second per-connection lifetime, bounds request headers to 16 KB, and returns hardened headers (`Content-Security-Policy: default-src 'none'; frame-ancestors 'none'`, `X-Frame-Options: DENY`, `X-Content-Type-Options: nosniff`, `Referrer-Policy: no-referrer`, `Cache-Control: no-store`).
   - The standalone iPhone app does not consume this server and does not store a sync bearer token; its direct provider sign-in replaces the old sync flow.

7. **No Third-Party Dependencies or Telemetry**
   - Uses Apple first-party frameworks only (`SwiftUI`, `WidgetKit`, `AppIntents`, `Security`, `Foundation`, `AppKit`, `LocalAuthentication`).
   - No analytics, crash reporters, or silent background update checks. Both **Check for updates automatically** and **Codex public reset signals** are off by default.
   - The website has no external scripts, fonts, or trackers and ships a strict Content-Security-Policy.
   - CI/CD workflows pin every GitHub Action to a full commit SHA, scope write permissions to the release job, and disable persisted checkout credentials; release metadata generation validates versions, commit SHAs, and GitHub output values.
   - Update checks are manual by default and carry no telemetry. When the user opts in, they run on launch and at most once a day.
   - The release workflow builds and verifies an ad-hoc-signed macOS app and attaches its ZIP to GitHub Releases in both channels. Stable distribution requires Developer ID signing, notarization, and the [macOS release acceptance checks](CONTRIBUTING.md#macos-release-acceptance).

## Local reset history

Studio and the macOS sync helper share `~/Library/Application Support/AgentPace/ResetHistory/ledger.json`. The ledger uses atomic `0600` writes, owner-only reads, symlink checks, backup exclusion, and a `0600` file lock in the reset-history directory, which the app sets to `0700`. Reset history, including manual Claude credit records, stays out of widget snapshots, preference exports, the snapshot server, and iPhone sync. The iPhone app and widgets calculate their even-use budgets from quota readings and scheduled reset times. Demo captures use synthetic evidence.

The ledger stores quota percentages, dates, source and continuity markers, plan classifications, and credit and refill records. Profile keys and available Codex account and credit identifiers are hashed. Unrecognized Codex plan strings are hashed for separation. Claude uses a locally generated identifier when you mark a new login. Raw provider responses, credentials, emails, account labels, config paths, and prompt transcripts are excluded. The identifiers link observations within this local ledger.

Codex replies without a valid account identifier contribute only an independent credit count. They suspend history and local edits until the login is verified again. A custom Claude configuration uses its own status-line and credential files. The primary Keychain fallback is available only for the default configuration, under the existing credential settings. Credit checks reuse the trusted Codex CLI and respect credential-free mode. All redemption happens at the provider.

On writes, the current profile’s raw samples and events are pruned on a rolling 45-day basis. When an account-and-plan history exceeds 768 raw samples, it keeps the newest 576 and compacts eligible older readings. Each history keeps up to 128 events and 64 tracked credits. Old credit records are pruned by use, disappearance, or known expiry dates when available.

For the 28-day typical pace estimate, compaction keeps up to one representative interval per quota window in each four-hour bucket, for up to 29 days. Each interval comes from actual readings in an uninterrupted run. It measures usage between those endpoints only. Time between retained intervals remains unobserved by the archive. Weekly forecast evidence has its own observation coverage and rolling cap of 169 UTC days while a profile is retained.

The ledger keeps up to four histories per profile and 16 recently touched profiles. To fit the 12 MiB cap, the store first reduces raw samples to at most 384 per history, then keeps only the two most recent histories per profile, with the active history kept first in priority. If the result still exceeds the cap, the write is rejected. Pruning is write-driven, so an idle ledger can keep older records on disk.

## Reporting a Vulnerability

Please open a private security advisory on GitHub (`Security` → `Report a vulnerability`) or contact the maintainer directly before public disclosure. Do not include tokens, cookies, or personal data in public issues.
