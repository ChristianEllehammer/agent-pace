## Summary

<!-- What changed and why? Keep it focused. -->

## Type of change

- [ ] Bug fix
- [ ] New feature / provider
- [ ] UI / UX change
- [ ] Performance improvement
- [ ] Security hardening
- [ ] Documentation / website / CI

## Verification

<!-- Paste commands you ran and their outcome. -->

- [ ] `xcodebuild -project AgentPace.xcodeproj -scheme AgentPace -configuration Release CODE_SIGNING_ALLOWED=NO build`
- [ ] `xcodebuild -project AgentPace.xcodeproj -scheme AgentPaceiOS -destination 'generic/platform=iOS Simulator' CODE_SIGNING_ALLOWED=NO build`
- [ ] `node --check site/assets/app.js`
- [ ] Checked the website in a browser (if changed)
- [ ] Attached screenshots for **every** UI/UX change (before/after where useful; dark+light and desktop+mobile where affected)

## Security checklist

- [ ] No browser cookie access, telemetry, or third-party dependencies added
- [ ] No credentials, tokens, or PII committed or written to disk
- [ ] Widget extensions still have zero network entitlements
- [ ] Subprocess/network/FileManager changes keep trusted-path, timeout, size, and permission checks intact
- [ ] Updated `SECURITY.md` if the threat model changed

## Screenshots (required for UI/UX changes)

<!--
Attach screenshots of every UI/UX change: macOS app, Studio, onboarding, menu bar/popover,
widgets, iPhone app/widgets, website, and mockups. Capture affected states (dark/light,
desktop/mobile, empty/error/onboarding). Use demo data only (no real credentials, tokens,
emails, or account IDs. Delete this section only if there is no user-visible change.
-->

## Notes
