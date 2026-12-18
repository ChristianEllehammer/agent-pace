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

3. **Hardened Subprocess Execution (Codex & Antigravity)**
   - Never spawns a shell (`/bin/sh -c`, `/bin/zsh -c`).
   - Resolves CLI binaries (`codex`, `agy`) strictly from trusted directories (`/opt/homebrew/bin`, `/usr/local/bin`, `/usr/bin`, `~/.local/bin`), verifying via `stat(2)` that the target is a regular file owned by `root` or the current user and **not world-writable** (`S_IWOTH == 0`).
   - Passes a minimal sanitized environment (`PATH`, `HOME`, `USER`, `LANG`, `NO_COLOR`).
   - Enforces strict execution timeouts (6–8s), bounded output caps (256 KB), and guaranteed process termination (`SIGTERM` → `SIGKILL`).

4. **Hardened Networking (Optional Direct Claude OAuth)**
   - Uses `URLSessionConfiguration.ephemeral` (no disk URLCache, no cookie jar, no credential persistence).
   - Enforces **TLS 1.3 minimum** (`tlsMinimumSupportedProtocolVersion = .TLSv13`) to `https://api.anthropic.com/api/oauth/usage` only.
   - Strictly blocks HTTP redirects (`willPerformHTTPRedirection` returns `nil`) so `Authorization` headers can never be forwarded to another host.
   - Reads the Claude Code OAuth token directly through Apple's native `Security.framework` (`SecItemCopyMatching`) rather than shelling out to `/usr/bin/security` (avoiding process-table argument exposure).
   - Can be disabled completely in **Sources & Security** in favor of the zero-credential local statusLine hook (`Scripts/claude-statusline-hook.sh`).

5. **Minimal Zero-PII Local Persistence**
   - The snapshot written to the widget container (`agentpace-snapshot.json`) stores **only** numeric `leftPercent`, `windowMinutes`, and `resetsAtEpoch` timestamps.
   - Account IDs, email addresses, API tokens, spend history, and prompt transcripts are **never** written to disk.
   - Written atomically via temp file + rename with POSIX mode **`0600`** (owner read/write only) inside a `0700` directory, rejecting symlink destinations.

6. **Zero Third-Party Dependencies & Zero Telemetry**
   - 100% Apple first-party frameworks (`SwiftUI`, `WidgetKit`, `AppIntents`, `Security`, `Foundation`, `AppKit`).
   - Zero analytics, crash reporters, or background update beacons.

## Reporting a Vulnerability

Please open a private security advisory on GitHub or contact the maintainer directly before public disclosure.
