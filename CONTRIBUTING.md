# Contributing to AgentPace

Thanks for taking the time to improve AgentPace! The project values small, focused changes, zero third-party dependencies, and a privacy-first security posture.

## Ground Rules

- **Zero third-party dependencies** — use Apple first-party frameworks only.
- **Zero browser cookie access** — never read browser profiles or cookie databases.
- **Zero telemetry** — no analytics, crash reporters, or update beacons.
- **Zero PII on disk** — snapshots stay numeric (percentages, windows, reset timestamps); never persist tokens, emails, or account IDs.
- **Keep widgets sandboxed with zero network entitlements.**
- **Never commit secrets** — no tokens, cookies, provisioning profiles, or personal paths.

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
- Include verification output for any build, runtime, or website change.
- Update `SECURITY.md` when a change touches the threat model (networking, subprocesses, file persistence, token handling).
- CI runs website validation plus unsigned macOS and iOS builds on every PR.

## Reporting Security Issues

Do **not** open a public issue. Use GitHub Security Advisories:
https://github.com/ChristianEllehammer/agent-pace/security/advisories/new
