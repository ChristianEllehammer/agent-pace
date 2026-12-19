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
     - Only reads its own container's sanitized JSON file (`maxSnapshotBytes = 256 KB`), verified with `lstat` as a regular non-symlink file.
   - **`AgentPace.app` (Host Studio & Sync Helper):**
     - Built with **macOS Hardened Runtime** (`ENABLE_HARDENED_RUNTIME = YES`).
     - Zero JIT, zero unsigned executable memory, zero DYLD injection surface.

3. **Hardened Subprocess Execution (Codex, Antigravity & Copilot)**
   - Never spawns a shell (`/bin/sh -c`, `/bin/zsh -c`).
   - Resolves CLI binaries (`codex`, `agy`, `gh`) strictly from trusted directories (`/opt/homebrew/bin`, `/usr/local/bin`, `/usr/bin`, `~/.local/bin`), verifying via `stat(2)` that the target is a regular executable file owned by `root` or the current user, **not world-writable** (`S_IWOTH == 0`), and that its resolved parent directory is likewise owned by `root`/the current user and not world-writable.
   - Passes a minimal sanitized environment (`PATH`, `HOME`, `USER`, `LANG`, `NO_COLOR`).
   - Discards stderr to avoid pipe-buffer deadlocks; enforces strict execution timeouts (3–8s), bounded output caps (256 KB), and guaranteed termination (`SIGTERM` → `SIGKILL`) with process reaping.

4. **Hardened Networking (Optional Direct OAuth / API)**
   - Uses `URLSessionConfiguration.ephemeral` (no disk URLCache, no cookie jar, no credential persistence).
   - Enforces **TLS 1.3 minimum** (`tlsMinimumSupportedProtocolVersion = .TLSv13`) for direct OSV/API and HTTPS snapshot sync calls.
   - Strictly blocks HTTP redirects (`willPerformHTTPRedirection` returns `nil`) in OAuth fetches **and** HTTPS snapshot sync, so `Authorization` headers can never be forwarded to another host.
   - Rejects HTTPS snapshot URLs with embedded credentials; checks response size and caps imports at 256 KB.
   - Reads the Claude Code OAuth token directly through Apple's native `Security.framework` (`SecItemCopyMatching`) rather than shelling out to `/usr/bin/security` (avoiding process-table argument exposure).
   - Can be disabled completely in **Sources & Security** in favor of the zero-credential local statusLine hook (`Scripts/claude-statusline-hook.sh`).

5. **Minimal Zero-PII Local Persistence**
   - The snapshot written to the widget container (`agentpace-snapshot.json`) stores **only** numeric `leftPercent`, `windowMinutes`, and `resetsAtEpoch` timestamps (plus optional display settings).
   - Account IDs, email addresses, API tokens, spend history, and prompt transcripts are **never** written to disk.
   - Decoding validates schema version, provider count, finite numbers, and clamps ranges before use.
   - Written atomically via temp file + rename with POSIX mode **`0600`** (owner read/write only) inside a symlink-checked **`0700`** directory, rejecting symlink or untrusted-owner destinations.

6. **Hardened Localhost-to-iPhone Sync**
   - The optional HTTP server binds only to `127.0.0.1`.
   - Requires a **192-bit random Bearer token** compared in constant time.
   - Token file is written atomically in a symlink-checked `0700` directory with `0600` permissions; pre-existing symlinks are removed before writing.
   - Rejects browser-originated cross-site `Origin` requests (mitigating localhost probing / DNS rebinding) while still supporting `tailscale serve` and CLI clients.
   - Bounds request headers to 16 KB and returns hardened headers (`Content-Security-Policy: default-src 'none'`, `X-Frame-Options: DENY`, `X-Content-Type-Options: nosniff`, `Referrer-Policy: no-referrer`, `Cache-Control: no-store`).
   - On iPhone, the optional Bearer token is stored in the **Keychain** with `kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly`; legacy plaintext `UserDefaults` tokens are migrated and removed.

7. **Zero Third-Party Dependencies & Zero Telemetry**
   - 100% Apple first-party frameworks (`SwiftUI`, `WidgetKit`, `AppIntents`, `Security`, `Foundation`, `AppKit`, `LocalAuthentication`).
   - Zero analytics, crash reporters, or background update beacons.
   - The website has no external scripts, fonts, or trackers and ships a strict Content-Security-Policy.

## Reporting a Vulnerability

Please open a private security advisory on GitHub (`Security` → `Report a vulnerability`) or contact the maintainer directly before public disclosure. Do not include tokens, cookies, or personal data in public issues.
