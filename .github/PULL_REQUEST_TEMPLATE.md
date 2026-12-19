## Summary

<!-- What changed and why? Keep it focused. -->

## Type of change

- [ ] Bug fix
- [ ] New feature / provider
- [ ] Performance improvement
- [ ] Security hardening
- [ ] Documentation / website / CI

## Verification

<!-- Paste commands you ran and their outcome. -->

- [ ] `xcodebuild -project AgentPace.xcodeproj -scheme AgentPace -configuration Release CODE_SIGNING_ALLOWED=NO build`
- [ ] `xcodebuild -project AgentPace.xcodeproj -scheme AgentPaceiOS -destination 'generic/platform=iOS Simulator' CODE_SIGNING_ALLOWED=NO build`
- [ ] `node --check site/assets/app.js`
- [ ] Checked the website in a browser (if changed)

## Security checklist

- [ ] No browser cookie access, telemetry, or third-party dependencies added
- [ ] No credentials, tokens, or PII committed or written to disk
- [ ] Widget extensions still have zero network entitlements
- [ ] Subprocess/network/FileManager changes keep trusted-path, timeout, size, and permission checks intact
- [ ] Updated `SECURITY.md` if the threat model changed

## Screenshots / notes (optional)
