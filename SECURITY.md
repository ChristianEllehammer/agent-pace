# Security Model

AgentPace is built around **least privilege, zero browser cookie access, and minimal local state**.

## Core Security Guarantees

1. **Zero Browser Cookie Scraping**
   - AgentPace never accesses Safari, Chrome, Arc, Brave, Edge, or Firefox cookie databases or browser Keychain entries.
   - It never requests Full Disk Access.

2. **Strict Privilege Separation**
   - **`AgentPaceWidget.appex` (WidgetKit Extension):**
     - Runs under macOS **App Sandbox** (`com.apple.security.app-sandbox = true`).
     - Has **zero network entitlements** — the widget process cannot initiate any outbound network connections.
     - Only reads its own container's sanitized JSON file (`maxSnapshotBytes = 256 KB`) using `open(O_NOFOLLOW)` + `fstat` on the same descriptor (no TOCTOU symlink race), rejecting non-regular files, foreign owners, and group/world-writable files.
   - **`AgentPace.app` (Host Studio & Sync Helper):**
     - Built with **macOS Hardened Runtime** (`ENABLE_HARDENED_RUNTIME = YES`).
     - Zero JIT, zero unsigned executable memory, zero DYLD injection surface.

3. **Hardened Subprocess Execution (Codex, Antigravity & Copilot)**
   - Never spawns a shell (`/bin/sh -c`, `/bin/zsh -c`).
   - Resolves CLI binaries (`codex`, `agy`, `gh`) strictly from trusted directories (`/opt/homebrew/bin`, `/usr/local/bin`, `/usr/bin`, `~/.local/bin`), verifying via `stat(2)` that the target is a regular executable file owned by `root` or the current user, **not group- or world-writable**, and that every ancestor directory of the resolved binary is owned by `root`/the current user and not world-writable.
   - Passes a minimal sanitized environment (`PATH`, `HOME`, `USER`, `LANG`, `NO_COLOR`) and runs children from the read-only `/` directory so project-local config can never be injected through the working directory. Extra accounts may add only a user-configured `CODEX_HOME` or `GH_CONFIG_DIR` path.
   - Discards stderr to avoid pipe-buffer deadlocks; enforces strict execution timeouts (3–8s), bounded output caps (256 KB), and guaranteed termination (`SIGTERM` → `SIGKILL`) with process reaping.

4. **Hardened Networking (Optional Direct OAuth / API)**
   - Uses `URLSessionConfiguration.ephemeral` (no disk URLCache, no cookie jar, no credential persistence, and system proxy settings disabled for these requests).
   - Enforces **TLS 1.3 minimum** (`tlsMinimumSupportedProtocolVersion = .TLSv13`) for direct OAuth/API and HTTPS snapshot sync calls.
   - Strictly blocks HTTP redirects (`willPerformHTTPRedirection` returns `nil`) in OAuth fetches **and** HTTPS snapshot sync, so `Authorization` headers can never be forwarded to another host; verifies the final response URL matches the requested HTTPS host.
   - Streams responses through a bounded data delegate that cancels the task as soon as a response exceeds 64 KB–256 KB (instead of buffering an attacker-controlled body in memory first).
   - Rejects HTTPS snapshot URLs with embedded credentials; validates scheme, host, and response size before importing.
   - Reads the Claude Code OAuth token directly through Apple's native `Security.framework` (`SecItemCopyMatching`) rather than shelling out to `/usr/bin/security` (avoiding process-table argument exposure). The optional `.credentials.json` fallback is accepted only as an owner-only (`0600`-style) regular file owned by the current user.
   - Can be disabled completely in **Sources & Security** in favor of the zero-credential local statusLine hook (`Scripts/claude-statusline-hook.sh`).

5. **Minimal Zero-PII Local Persistence**
   - The snapshot written to the widget container (`agentpace-snapshot.json`) stores **only** numeric `leftPercent`, `windowMinutes`, and `resetsAtEpoch` timestamps (plus optional display settings, opaque local account profile IDs, and optional user-chosen account labels).
   - Provider account IDs, email addresses, API tokens, spend history, and prompt transcripts are **never** written to disk.
   - Decoding validates schema version, provider count, finite numbers, clamps ranges, and sanitizes display settings (known providers only, valid color hex values).
   - Reads and writes use descriptor-based `O_NOFOLLOW` + `fstat` checks, an `O_EXCL` temp file, `fsync`, and atomic `rename(2)` with POSIX mode **`0600`** inside a symlink-checked **`0700`** directory, rejecting symlink or untrusted-owner destinations without following links.

6. **Hardened Localhost-to-iPhone Sync**
   - The optional HTTP server binds only to `127.0.0.1`.
   - Requires a **192-bit random Bearer token** (from `SecRandomCopyBytes`) compared in constant time over the full length; token file is verified as owner-only, exactly 48 hex characters, and written atomically through an `O_EXCL` temp file with `0600` permissions.
   - Validates the request line, rejects query strings, duplicate headers, control characters, and non-loopback `Host` values (allowing only loopback or Tailscale `.ts.net` MagicDNS hosts); accepts only `GET /health` and `GET /snapshot.json` on HTTP/1.1.
   - Rejects browser-originated cross-site `Origin` requests with a strict same-host + exact-port check (mitigating localhost probing / DNS rebinding) while still supporting `tailscale serve` and CLI clients (which send no `Origin` header).
   - Enforces a 5-second per-connection lifetime, bounds request headers to 16 KB, and returns hardened headers (`Content-Security-Policy: default-src 'none'; frame-ancestors 'none'`, `X-Frame-Options: DENY`, `X-Content-Type-Options: nosniff`, `Referrer-Policy: no-referrer`, `Cache-Control: no-store`).
   - On iPhone, the optional Bearer token is stored in the **Keychain** with `kSecAttrAccessibleWhenUnlockedThisDeviceOnly` and `kSecUseDataProtectionKeychain`; legacy plaintext `UserDefaults` tokens are migrated and removed. Clipboard imports are capped at 256 KB.

7. **Zero Third-Party Dependencies & Zero Telemetry**
   - 100% Apple first-party frameworks (`SwiftUI`, `WidgetKit`, `AppIntents`, `Security`, `Foundation`, `AppKit`, `LocalAuthentication`).
   - Zero analytics, crash reporters, or background update beacons.
   - The website has no external scripts, fonts, or trackers and ships a strict Content-Security-Policy.
   - CI/CD workflows pin every GitHub Action to a full commit SHA and disable persisted checkout credentials.

## Reporting a Vulnerability

Please open a private security advisory on GitHub (`Security` → `Report a vulnerability`) or contact the maintainer directly before public disclosure. Do not include tokens, cookies, or personal data in public issues.
