# Readiness evidence

Synthetic captures for offline review.

[SHA-256 checksums](SHA256SUMS)

## Claude quota range correction

1ce022c. Out-of-range windows are corrected to unknown. Valid sibling and recovered readings are controls.

| State | Before | After | Comparison |
| --- | --- | --- | --- |
| snapshot-session-dark | [Before](review-claude-range/snapshot-session-before-dark.png) | [After](review-claude-range/snapshot-session-after-dark.png) | [Comparison](review-claude-range/snapshot-session-before-after-dark.png) |
| snapshot-session-light | [Before](review-claude-range/snapshot-session-before-light.png) | [After](review-claude-range/snapshot-session-after-light.png) | [Comparison](review-claude-range/snapshot-session-before-after-light.png) |
| snapshot-weekly-dark | [Before](review-claude-range/snapshot-weekly-before-dark.png) | [After](review-claude-range/snapshot-weekly-after-dark.png) | [Comparison](review-claude-range/snapshot-weekly-before-after-dark.png) |
| snapshot-weekly-light | [Before](review-claude-range/snapshot-weekly-before-light.png) | [After](review-claude-range/snapshot-weekly-after-light.png) | [Comparison](review-claude-range/snapshot-weekly-before-after-light.png) |
| studio-session-dark | [Before](review-claude-range/studio-session-before-dark.png) | [After](review-claude-range/studio-session-after-dark.png) | [Comparison](review-claude-range/studio-session-before-after-dark.png) |
| studio-session-light | [Before](review-claude-range/studio-session-before-light.png) | [After](review-claude-range/studio-session-after-light.png) | [Comparison](review-claude-range/studio-session-before-after-light.png) |
| studio-weekly-dark | [Before](review-claude-range/studio-weekly-before-dark.png) | [After](review-claude-range/studio-weekly-after-dark.png) | [Comparison](review-claude-range/studio-weekly-before-after-dark.png) |
| studio-weekly-light | [Before](review-claude-range/studio-weekly-before-light.png) | [After](review-claude-range/studio-weekly-after-light.png) | [Comparison](review-claude-range/studio-weekly-before-after-light.png) |

- [snapshot-before-after-dark](review-claude-range/snapshot-before-after-dark.png)
- [snapshot-before-after-light](review-claude-range/snapshot-before-after-light.png)
- [studio-before-after-dark](review-claude-range/studio-before-after-dark.png)
- [studio-before-after-light](review-claude-range/studio-before-after-light.png)

## Provider input correction

86fa9ab. The baseline extracts existing conversion logic for in-memory testing. Alert sheets show synthetic decisions without notification delivery. Earlier provider views show their own review stage.

| State | Before | After | Comparison |
| --- | --- | --- | --- |
| cursor-session-dark | [Before](review-provider-inputs/cursor-session-before-dark.png) | [After](review-provider-inputs/cursor-session-after-dark.png) | [Comparison](review-provider-inputs/cursor-session-before-after-dark.png) |
| cursor-session-light | [Before](review-provider-inputs/cursor-session-before-light.png) | [After](review-provider-inputs/cursor-session-after-light.png) | [Comparison](review-provider-inputs/cursor-session-before-after-light.png) |
| cursor-weekly-dark | [Before](review-provider-inputs/cursor-weekly-before-dark.png) | [After](review-provider-inputs/cursor-weekly-after-dark.png) | [Comparison](review-provider-inputs/cursor-weekly-before-after-dark.png) |
| cursor-weekly-light | [Before](review-provider-inputs/cursor-weekly-before-light.png) | [After](review-provider-inputs/cursor-weekly-after-light.png) | [Comparison](review-provider-inputs/cursor-weekly-before-after-light.png) |
| gemini-session-dark | [Before](review-provider-inputs/gemini-session-before-dark.png) | [After](review-provider-inputs/gemini-session-after-dark.png) | [Comparison](review-provider-inputs/gemini-session-before-after-dark.png) |
| gemini-session-light | [Before](review-provider-inputs/gemini-session-before-light.png) | [After](review-provider-inputs/gemini-session-after-light.png) | [Comparison](review-provider-inputs/gemini-session-before-after-light.png) |
| gemini-weekly-dark | [Before](review-provider-inputs/gemini-weekly-before-dark.png) | [After](review-provider-inputs/gemini-weekly-after-dark.png) | [Comparison](review-provider-inputs/gemini-weekly-before-after-dark.png) |
| gemini-weekly-light | [Before](review-provider-inputs/gemini-weekly-before-light.png) | [After](review-provider-inputs/gemini-weekly-after-light.png) | [Comparison](review-provider-inputs/gemini-weekly-before-after-light.png) |
| openrouter-session-dark | [Before](review-provider-inputs/openrouter-session-before-dark.png) | [After](review-provider-inputs/openrouter-session-after-dark.png) | [Comparison](review-provider-inputs/openrouter-session-before-after-dark.png) |
| openrouter-session-light | [Before](review-provider-inputs/openrouter-session-before-light.png) | [After](review-provider-inputs/openrouter-session-after-light.png) | [Comparison](review-provider-inputs/openrouter-session-before-after-light.png) |
| windsurf-session-dark | [Before](review-provider-inputs/windsurf-session-before-dark.png) | [After](review-provider-inputs/windsurf-session-after-dark.png) | [Comparison](review-provider-inputs/windsurf-session-before-after-dark.png) |
| windsurf-session-light | [Before](review-provider-inputs/windsurf-session-before-light.png) | [After](review-provider-inputs/windsurf-session-after-light.png) | [Comparison](review-provider-inputs/windsurf-session-before-after-light.png) |
| windsurf-weekly-dark | [Before](review-provider-inputs/windsurf-weekly-before-dark.png) | [After](review-provider-inputs/windsurf-weekly-after-dark.png) | [Comparison](review-provider-inputs/windsurf-weekly-before-after-dark.png) |
| windsurf-weekly-light | [Before](review-provider-inputs/windsurf-weekly-before-light.png) | [After](review-provider-inputs/windsurf-weekly-after-light.png) | [Comparison](review-provider-inputs/windsurf-weekly-before-after-light.png) |

- [provider-inputs-before-after-dark](review-provider-inputs/provider-inputs-before-after-dark.png)
- [provider-inputs-before-after-light](review-provider-inputs/provider-inputs-before-after-light.png)

## Medium Matrix header correction

a9034af. Medium headers-off cases show the correction. Large and enabled cases are controls, unchanged within the one percent tolerance. Formatter strings are synthetic, with no live VoiceOver delivery. Earlier Matrix captures show their own review stage.

| State | Before | After | Comparison |
| --- | --- | --- | --- |
| large-both-hidden-clock-dark | [Before](review-matrix-headers/large-both-hidden-clock-dark-before.png) | [After](review-matrix-headers/large-both-hidden-clock-dark-after.png) | [Comparison](review-matrix-headers/large-both-hidden-clock-dark-comparison.png) |
| large-both-hidden-clock-light | [Before](review-matrix-headers/large-both-hidden-clock-light-before.png) | [After](review-matrix-headers/large-both-hidden-clock-light-after.png) | [Comparison](review-matrix-headers/large-both-hidden-clock-light-comparison.png) |
| large-default-clock-dark | [Before](review-matrix-headers/large-default-clock-dark-before.png) | [After](review-matrix-headers/large-default-clock-dark-after.png) | [Comparison](review-matrix-headers/large-default-clock-dark-comparison.png) |
| large-default-clock-light | [Before](review-matrix-headers/large-default-clock-light-before.png) | [After](review-matrix-headers/large-default-clock-light-after.png) | [Comparison](review-matrix-headers/large-default-clock-light-comparison.png) |
| large-enabled-clock-dark | [Before](review-matrix-headers/large-enabled-clock-dark-before.png) | [After](review-matrix-headers/large-enabled-clock-dark-after.png) | [Comparison](review-matrix-headers/large-enabled-clock-dark-comparison.png) |
| large-enabled-clock-light | [Before](review-matrix-headers/large-enabled-clock-light-before.png) | [After](review-matrix-headers/large-enabled-clock-light-after.png) | [Comparison](review-matrix-headers/large-enabled-clock-light-comparison.png) |
| large-enabled-icon-and-duration-clock-dark | [Before](review-matrix-headers/large-enabled-icon-and-duration-clock-dark-before.png) | [After](review-matrix-headers/large-enabled-icon-and-duration-clock-dark-after.png) | [Comparison](review-matrix-headers/large-enabled-icon-and-duration-clock-dark-comparison.png) |
| large-enabled-icon-and-duration-clock-light | [Before](review-matrix-headers/large-enabled-icon-and-duration-clock-light-before.png) | [After](review-matrix-headers/large-enabled-icon-and-duration-clock-light-after.png) | [Comparison](review-matrix-headers/large-enabled-icon-and-duration-clock-light-comparison.png) |
| large-enabled-icons-only-clock-dark | [Before](review-matrix-headers/large-enabled-icons-only-clock-dark-before.png) | [After](review-matrix-headers/large-enabled-icons-only-clock-dark-after.png) | [Comparison](review-matrix-headers/large-enabled-icons-only-clock-dark-comparison.png) |
| large-enabled-icons-only-clock-light | [Before](review-matrix-headers/large-enabled-icons-only-clock-light-before.png) | [After](review-matrix-headers/large-enabled-icons-only-clock-light-after.png) | [Comparison](review-matrix-headers/large-enabled-icons-only-clock-light-comparison.png) |
| large-enabled-micro-duration-clock-dark | [Before](review-matrix-headers/large-enabled-micro-duration-clock-dark-before.png) | [After](review-matrix-headers/large-enabled-micro-duration-clock-dark-after.png) | [Comparison](review-matrix-headers/large-enabled-micro-duration-clock-dark-comparison.png) |
| large-enabled-micro-duration-clock-light | [Before](review-matrix-headers/large-enabled-micro-duration-clock-light-before.png) | [After](review-matrix-headers/large-enabled-micro-duration-clock-light-after.png) | [Comparison](review-matrix-headers/large-enabled-micro-duration-clock-light-comparison.png) |
| large-enabled-whisper-clock-dark | [Before](review-matrix-headers/large-enabled-whisper-clock-dark-before.png) | [After](review-matrix-headers/large-enabled-whisper-clock-dark-after.png) | [Comparison](review-matrix-headers/large-enabled-whisper-clock-dark-comparison.png) |
| large-enabled-whisper-clock-light | [Before](review-matrix-headers/large-enabled-whisper-clock-light-before.png) | [After](review-matrix-headers/large-enabled-whisper-clock-light-after.png) | [Comparison](review-matrix-headers/large-enabled-whisper-clock-light-comparison.png) |
| large-headers-off-clock-dark | [Before](review-matrix-headers/large-headers-off-clock-dark-before.png) | [After](review-matrix-headers/large-headers-off-clock-dark-after.png) | [Comparison](review-matrix-headers/large-headers-off-clock-dark-comparison.png) |
| large-headers-off-clock-light | [Before](review-matrix-headers/large-headers-off-clock-light-before.png) | [After](review-matrix-headers/large-headers-off-clock-light-after.png) | [Comparison](review-matrix-headers/large-headers-off-clock-light-comparison.png) |
| large-style-hidden-clock-dark | [Before](review-matrix-headers/large-style-hidden-clock-dark-before.png) | [After](review-matrix-headers/large-style-hidden-clock-dark-after.png) | [Comparison](review-matrix-headers/large-style-hidden-clock-dark-comparison.png) |
| large-style-hidden-clock-light | [Before](review-matrix-headers/large-style-hidden-clock-light-before.png) | [After](review-matrix-headers/large-style-hidden-clock-light-after.png) | [Comparison](review-matrix-headers/large-style-hidden-clock-light-comparison.png) |
| medium-both-hidden-bar-only-dark | [Before](review-matrix-headers/medium-both-hidden-bar-only-dark-before.png) | [After](review-matrix-headers/medium-both-hidden-bar-only-dark-after.png) | [Comparison](review-matrix-headers/medium-both-hidden-bar-only-dark-comparison.png) |
| medium-both-hidden-bar-only-light | [Before](review-matrix-headers/medium-both-hidden-bar-only-light-before.png) | [After](review-matrix-headers/medium-both-hidden-bar-only-light-after.png) | [Comparison](review-matrix-headers/medium-both-hidden-bar-only-light-comparison.png) |
| medium-both-hidden-clock-dark | [Before](review-matrix-headers/medium-both-hidden-clock-dark-before.png) | [After](review-matrix-headers/medium-both-hidden-clock-dark-after.png) | [Comparison](review-matrix-headers/medium-both-hidden-clock-dark-comparison.png) |
| medium-both-hidden-clock-light | [Before](review-matrix-headers/medium-both-hidden-clock-light-before.png) | [After](review-matrix-headers/medium-both-hidden-clock-light-after.png) | [Comparison](review-matrix-headers/medium-both-hidden-clock-light-comparison.png) |
| medium-both-hidden-no-clock-dark | [Before](review-matrix-headers/medium-both-hidden-no-clock-dark-before.png) | [After](review-matrix-headers/medium-both-hidden-no-clock-dark-after.png) | [Comparison](review-matrix-headers/medium-both-hidden-no-clock-dark-comparison.png) |
| medium-both-hidden-no-clock-light | [Before](review-matrix-headers/medium-both-hidden-no-clock-light-before.png) | [After](review-matrix-headers/medium-both-hidden-no-clock-light-after.png) | [Comparison](review-matrix-headers/medium-both-hidden-no-clock-light-comparison.png) |
| medium-compact-both-hidden-bar-only-dark | [Before](review-matrix-headers/medium-compact-both-hidden-bar-only-dark-before.png) | [After](review-matrix-headers/medium-compact-both-hidden-bar-only-dark-after.png) | [Comparison](review-matrix-headers/medium-compact-both-hidden-bar-only-dark-comparison.png) |
| medium-compact-both-hidden-bar-only-light | [Before](review-matrix-headers/medium-compact-both-hidden-bar-only-light-before.png) | [After](review-matrix-headers/medium-compact-both-hidden-bar-only-light-after.png) | [Comparison](review-matrix-headers/medium-compact-both-hidden-bar-only-light-comparison.png) |
| medium-compact-both-hidden-clock-dark | [Before](review-matrix-headers/medium-compact-both-hidden-clock-dark-before.png) | [After](review-matrix-headers/medium-compact-both-hidden-clock-dark-after.png) | [Comparison](review-matrix-headers/medium-compact-both-hidden-clock-dark-comparison.png) |
| medium-compact-both-hidden-clock-light | [Before](review-matrix-headers/medium-compact-both-hidden-clock-light-before.png) | [After](review-matrix-headers/medium-compact-both-hidden-clock-light-after.png) | [Comparison](review-matrix-headers/medium-compact-both-hidden-clock-light-comparison.png) |
| medium-compact-both-hidden-no-clock-dark | [Before](review-matrix-headers/medium-compact-both-hidden-no-clock-dark-before.png) | [After](review-matrix-headers/medium-compact-both-hidden-no-clock-dark-after.png) | [Comparison](review-matrix-headers/medium-compact-both-hidden-no-clock-dark-comparison.png) |
| medium-compact-both-hidden-no-clock-light | [Before](review-matrix-headers/medium-compact-both-hidden-no-clock-light-before.png) | [After](review-matrix-headers/medium-compact-both-hidden-no-clock-light-after.png) | [Comparison](review-matrix-headers/medium-compact-both-hidden-no-clock-light-comparison.png) |
| medium-compact-default-bar-only-dark | [Before](review-matrix-headers/medium-compact-default-bar-only-dark-before.png) | [After](review-matrix-headers/medium-compact-default-bar-only-dark-after.png) | [Comparison](review-matrix-headers/medium-compact-default-bar-only-dark-comparison.png) |
| medium-compact-default-bar-only-light | [Before](review-matrix-headers/medium-compact-default-bar-only-light-before.png) | [After](review-matrix-headers/medium-compact-default-bar-only-light-after.png) | [Comparison](review-matrix-headers/medium-compact-default-bar-only-light-comparison.png) |
| medium-compact-default-clock-dark | [Before](review-matrix-headers/medium-compact-default-clock-dark-before.png) | [After](review-matrix-headers/medium-compact-default-clock-dark-after.png) | [Comparison](review-matrix-headers/medium-compact-default-clock-dark-comparison.png) |
| medium-compact-default-clock-light | [Before](review-matrix-headers/medium-compact-default-clock-light-before.png) | [After](review-matrix-headers/medium-compact-default-clock-light-after.png) | [Comparison](review-matrix-headers/medium-compact-default-clock-light-comparison.png) |
| medium-compact-default-no-clock-dark | [Before](review-matrix-headers/medium-compact-default-no-clock-dark-before.png) | [After](review-matrix-headers/medium-compact-default-no-clock-dark-after.png) | [Comparison](review-matrix-headers/medium-compact-default-no-clock-dark-comparison.png) |
| medium-compact-default-no-clock-light | [Before](review-matrix-headers/medium-compact-default-no-clock-light-before.png) | [After](review-matrix-headers/medium-compact-default-no-clock-light-after.png) | [Comparison](review-matrix-headers/medium-compact-default-no-clock-light-comparison.png) |
| medium-compact-enabled-bar-only-dark | [Before](review-matrix-headers/medium-compact-enabled-bar-only-dark-before.png) | [After](review-matrix-headers/medium-compact-enabled-bar-only-dark-after.png) | [Comparison](review-matrix-headers/medium-compact-enabled-bar-only-dark-comparison.png) |
| medium-compact-enabled-bar-only-light | [Before](review-matrix-headers/medium-compact-enabled-bar-only-light-before.png) | [After](review-matrix-headers/medium-compact-enabled-bar-only-light-after.png) | [Comparison](review-matrix-headers/medium-compact-enabled-bar-only-light-comparison.png) |
| medium-compact-enabled-clock-dark | [Before](review-matrix-headers/medium-compact-enabled-clock-dark-before.png) | [After](review-matrix-headers/medium-compact-enabled-clock-dark-after.png) | [Comparison](review-matrix-headers/medium-compact-enabled-clock-dark-comparison.png) |
| medium-compact-enabled-clock-light | [Before](review-matrix-headers/medium-compact-enabled-clock-light-before.png) | [After](review-matrix-headers/medium-compact-enabled-clock-light-after.png) | [Comparison](review-matrix-headers/medium-compact-enabled-clock-light-comparison.png) |
| medium-compact-enabled-icon-and-duration-clock-dark | [Before](review-matrix-headers/medium-compact-enabled-icon-and-duration-clock-dark-before.png) | [After](review-matrix-headers/medium-compact-enabled-icon-and-duration-clock-dark-after.png) | [Comparison](review-matrix-headers/medium-compact-enabled-icon-and-duration-clock-dark-comparison.png) |
| medium-compact-enabled-icon-and-duration-clock-light | [Before](review-matrix-headers/medium-compact-enabled-icon-and-duration-clock-light-before.png) | [After](review-matrix-headers/medium-compact-enabled-icon-and-duration-clock-light-after.png) | [Comparison](review-matrix-headers/medium-compact-enabled-icon-and-duration-clock-light-comparison.png) |
| medium-compact-enabled-icons-only-clock-dark | [Before](review-matrix-headers/medium-compact-enabled-icons-only-clock-dark-before.png) | [After](review-matrix-headers/medium-compact-enabled-icons-only-clock-dark-after.png) | [Comparison](review-matrix-headers/medium-compact-enabled-icons-only-clock-dark-comparison.png) |
| medium-compact-enabled-icons-only-clock-light | [Before](review-matrix-headers/medium-compact-enabled-icons-only-clock-light-before.png) | [After](review-matrix-headers/medium-compact-enabled-icons-only-clock-light-after.png) | [Comparison](review-matrix-headers/medium-compact-enabled-icons-only-clock-light-comparison.png) |
| medium-compact-enabled-micro-duration-clock-dark | [Before](review-matrix-headers/medium-compact-enabled-micro-duration-clock-dark-before.png) | [After](review-matrix-headers/medium-compact-enabled-micro-duration-clock-dark-after.png) | [Comparison](review-matrix-headers/medium-compact-enabled-micro-duration-clock-dark-comparison.png) |
| medium-compact-enabled-micro-duration-clock-light | [Before](review-matrix-headers/medium-compact-enabled-micro-duration-clock-light-before.png) | [After](review-matrix-headers/medium-compact-enabled-micro-duration-clock-light-after.png) | [Comparison](review-matrix-headers/medium-compact-enabled-micro-duration-clock-light-comparison.png) |
| medium-compact-enabled-no-clock-dark | [Before](review-matrix-headers/medium-compact-enabled-no-clock-dark-before.png) | [After](review-matrix-headers/medium-compact-enabled-no-clock-dark-after.png) | [Comparison](review-matrix-headers/medium-compact-enabled-no-clock-dark-comparison.png) |
| medium-compact-enabled-no-clock-light | [Before](review-matrix-headers/medium-compact-enabled-no-clock-light-before.png) | [After](review-matrix-headers/medium-compact-enabled-no-clock-light-after.png) | [Comparison](review-matrix-headers/medium-compact-enabled-no-clock-light-comparison.png) |
| medium-compact-enabled-whisper-clock-dark | [Before](review-matrix-headers/medium-compact-enabled-whisper-clock-dark-before.png) | [After](review-matrix-headers/medium-compact-enabled-whisper-clock-dark-after.png) | [Comparison](review-matrix-headers/medium-compact-enabled-whisper-clock-dark-comparison.png) |
| medium-compact-enabled-whisper-clock-light | [Before](review-matrix-headers/medium-compact-enabled-whisper-clock-light-before.png) | [After](review-matrix-headers/medium-compact-enabled-whisper-clock-light-after.png) | [Comparison](review-matrix-headers/medium-compact-enabled-whisper-clock-light-comparison.png) |
| medium-compact-headers-off-bar-only-dark | [Before](review-matrix-headers/medium-compact-headers-off-bar-only-dark-before.png) | [After](review-matrix-headers/medium-compact-headers-off-bar-only-dark-after.png) | [Comparison](review-matrix-headers/medium-compact-headers-off-bar-only-dark-comparison.png) |
| medium-compact-headers-off-bar-only-light | [Before](review-matrix-headers/medium-compact-headers-off-bar-only-light-before.png) | [After](review-matrix-headers/medium-compact-headers-off-bar-only-light-after.png) | [Comparison](review-matrix-headers/medium-compact-headers-off-bar-only-light-comparison.png) |
| medium-compact-headers-off-clock-dark | [Before](review-matrix-headers/medium-compact-headers-off-clock-dark-before.png) | [After](review-matrix-headers/medium-compact-headers-off-clock-dark-after.png) | [Comparison](review-matrix-headers/medium-compact-headers-off-clock-dark-comparison.png) |
| medium-compact-headers-off-clock-light | [Before](review-matrix-headers/medium-compact-headers-off-clock-light-before.png) | [After](review-matrix-headers/medium-compact-headers-off-clock-light-after.png) | [Comparison](review-matrix-headers/medium-compact-headers-off-clock-light-comparison.png) |
| medium-compact-headers-off-no-clock-dark | [Before](review-matrix-headers/medium-compact-headers-off-no-clock-dark-before.png) | [After](review-matrix-headers/medium-compact-headers-off-no-clock-dark-after.png) | [Comparison](review-matrix-headers/medium-compact-headers-off-no-clock-dark-comparison.png) |
| medium-compact-headers-off-no-clock-light | [Before](review-matrix-headers/medium-compact-headers-off-no-clock-light-before.png) | [After](review-matrix-headers/medium-compact-headers-off-no-clock-light-after.png) | [Comparison](review-matrix-headers/medium-compact-headers-off-no-clock-light-comparison.png) |
| medium-compact-style-hidden-bar-only-dark | [Before](review-matrix-headers/medium-compact-style-hidden-bar-only-dark-before.png) | [After](review-matrix-headers/medium-compact-style-hidden-bar-only-dark-after.png) | [Comparison](review-matrix-headers/medium-compact-style-hidden-bar-only-dark-comparison.png) |
| medium-compact-style-hidden-bar-only-light | [Before](review-matrix-headers/medium-compact-style-hidden-bar-only-light-before.png) | [After](review-matrix-headers/medium-compact-style-hidden-bar-only-light-after.png) | [Comparison](review-matrix-headers/medium-compact-style-hidden-bar-only-light-comparison.png) |
| medium-compact-style-hidden-clock-dark | [Before](review-matrix-headers/medium-compact-style-hidden-clock-dark-before.png) | [After](review-matrix-headers/medium-compact-style-hidden-clock-dark-after.png) | [Comparison](review-matrix-headers/medium-compact-style-hidden-clock-dark-comparison.png) |
| medium-compact-style-hidden-clock-light | [Before](review-matrix-headers/medium-compact-style-hidden-clock-light-before.png) | [After](review-matrix-headers/medium-compact-style-hidden-clock-light-after.png) | [Comparison](review-matrix-headers/medium-compact-style-hidden-clock-light-comparison.png) |
| medium-compact-style-hidden-no-clock-dark | [Before](review-matrix-headers/medium-compact-style-hidden-no-clock-dark-before.png) | [After](review-matrix-headers/medium-compact-style-hidden-no-clock-dark-after.png) | [Comparison](review-matrix-headers/medium-compact-style-hidden-no-clock-dark-comparison.png) |
| medium-compact-style-hidden-no-clock-light | [Before](review-matrix-headers/medium-compact-style-hidden-no-clock-light-before.png) | [After](review-matrix-headers/medium-compact-style-hidden-no-clock-light-after.png) | [Comparison](review-matrix-headers/medium-compact-style-hidden-no-clock-light-comparison.png) |
| medium-default-bar-only-dark | [Before](review-matrix-headers/medium-default-bar-only-dark-before.png) | [After](review-matrix-headers/medium-default-bar-only-dark-after.png) | [Comparison](review-matrix-headers/medium-default-bar-only-dark-comparison.png) |
| medium-default-bar-only-light | [Before](review-matrix-headers/medium-default-bar-only-light-before.png) | [After](review-matrix-headers/medium-default-bar-only-light-after.png) | [Comparison](review-matrix-headers/medium-default-bar-only-light-comparison.png) |
| medium-default-clock-dark | [Before](review-matrix-headers/medium-default-clock-dark-before.png) | [After](review-matrix-headers/medium-default-clock-dark-after.png) | [Comparison](review-matrix-headers/medium-default-clock-dark-comparison.png) |
| medium-default-clock-light | [Before](review-matrix-headers/medium-default-clock-light-before.png) | [After](review-matrix-headers/medium-default-clock-light-after.png) | [Comparison](review-matrix-headers/medium-default-clock-light-comparison.png) |
| medium-default-no-clock-dark | [Before](review-matrix-headers/medium-default-no-clock-dark-before.png) | [After](review-matrix-headers/medium-default-no-clock-dark-after.png) | [Comparison](review-matrix-headers/medium-default-no-clock-dark-comparison.png) |
| medium-default-no-clock-light | [Before](review-matrix-headers/medium-default-no-clock-light-before.png) | [After](review-matrix-headers/medium-default-no-clock-light-after.png) | [Comparison](review-matrix-headers/medium-default-no-clock-light-comparison.png) |
| medium-enabled-bar-only-dark | [Before](review-matrix-headers/medium-enabled-bar-only-dark-before.png) | [After](review-matrix-headers/medium-enabled-bar-only-dark-after.png) | [Comparison](review-matrix-headers/medium-enabled-bar-only-dark-comparison.png) |
| medium-enabled-bar-only-light | [Before](review-matrix-headers/medium-enabled-bar-only-light-before.png) | [After](review-matrix-headers/medium-enabled-bar-only-light-after.png) | [Comparison](review-matrix-headers/medium-enabled-bar-only-light-comparison.png) |
| medium-enabled-clock-dark | [Before](review-matrix-headers/medium-enabled-clock-dark-before.png) | [After](review-matrix-headers/medium-enabled-clock-dark-after.png) | [Comparison](review-matrix-headers/medium-enabled-clock-dark-comparison.png) |
| medium-enabled-clock-light | [Before](review-matrix-headers/medium-enabled-clock-light-before.png) | [After](review-matrix-headers/medium-enabled-clock-light-after.png) | [Comparison](review-matrix-headers/medium-enabled-clock-light-comparison.png) |
| medium-enabled-icon-and-duration-clock-dark | [Before](review-matrix-headers/medium-enabled-icon-and-duration-clock-dark-before.png) | [After](review-matrix-headers/medium-enabled-icon-and-duration-clock-dark-after.png) | [Comparison](review-matrix-headers/medium-enabled-icon-and-duration-clock-dark-comparison.png) |
| medium-enabled-icon-and-duration-clock-light | [Before](review-matrix-headers/medium-enabled-icon-and-duration-clock-light-before.png) | [After](review-matrix-headers/medium-enabled-icon-and-duration-clock-light-after.png) | [Comparison](review-matrix-headers/medium-enabled-icon-and-duration-clock-light-comparison.png) |
| medium-enabled-icons-only-clock-dark | [Before](review-matrix-headers/medium-enabled-icons-only-clock-dark-before.png) | [After](review-matrix-headers/medium-enabled-icons-only-clock-dark-after.png) | [Comparison](review-matrix-headers/medium-enabled-icons-only-clock-dark-comparison.png) |
| medium-enabled-icons-only-clock-light | [Before](review-matrix-headers/medium-enabled-icons-only-clock-light-before.png) | [After](review-matrix-headers/medium-enabled-icons-only-clock-light-after.png) | [Comparison](review-matrix-headers/medium-enabled-icons-only-clock-light-comparison.png) |
| medium-enabled-micro-duration-clock-dark | [Before](review-matrix-headers/medium-enabled-micro-duration-clock-dark-before.png) | [After](review-matrix-headers/medium-enabled-micro-duration-clock-dark-after.png) | [Comparison](review-matrix-headers/medium-enabled-micro-duration-clock-dark-comparison.png) |
| medium-enabled-micro-duration-clock-light | [Before](review-matrix-headers/medium-enabled-micro-duration-clock-light-before.png) | [After](review-matrix-headers/medium-enabled-micro-duration-clock-light-after.png) | [Comparison](review-matrix-headers/medium-enabled-micro-duration-clock-light-comparison.png) |
| medium-enabled-no-clock-dark | [Before](review-matrix-headers/medium-enabled-no-clock-dark-before.png) | [After](review-matrix-headers/medium-enabled-no-clock-dark-after.png) | [Comparison](review-matrix-headers/medium-enabled-no-clock-dark-comparison.png) |
| medium-enabled-no-clock-light | [Before](review-matrix-headers/medium-enabled-no-clock-light-before.png) | [After](review-matrix-headers/medium-enabled-no-clock-light-after.png) | [Comparison](review-matrix-headers/medium-enabled-no-clock-light-comparison.png) |
| medium-enabled-whisper-clock-dark | [Before](review-matrix-headers/medium-enabled-whisper-clock-dark-before.png) | [After](review-matrix-headers/medium-enabled-whisper-clock-dark-after.png) | [Comparison](review-matrix-headers/medium-enabled-whisper-clock-dark-comparison.png) |
| medium-enabled-whisper-clock-light | [Before](review-matrix-headers/medium-enabled-whisper-clock-light-before.png) | [After](review-matrix-headers/medium-enabled-whisper-clock-light-after.png) | [Comparison](review-matrix-headers/medium-enabled-whisper-clock-light-comparison.png) |
| medium-headers-off-bar-only-dark | [Before](review-matrix-headers/medium-headers-off-bar-only-dark-before.png) | [After](review-matrix-headers/medium-headers-off-bar-only-dark-after.png) | [Comparison](review-matrix-headers/medium-headers-off-bar-only-dark-comparison.png) |
| medium-headers-off-bar-only-light | [Before](review-matrix-headers/medium-headers-off-bar-only-light-before.png) | [After](review-matrix-headers/medium-headers-off-bar-only-light-after.png) | [Comparison](review-matrix-headers/medium-headers-off-bar-only-light-comparison.png) |
| medium-headers-off-clock-dark | [Before](review-matrix-headers/medium-headers-off-clock-dark-before.png) | [After](review-matrix-headers/medium-headers-off-clock-dark-after.png) | [Comparison](review-matrix-headers/medium-headers-off-clock-dark-comparison.png) |
| medium-headers-off-clock-light | [Before](review-matrix-headers/medium-headers-off-clock-light-before.png) | [After](review-matrix-headers/medium-headers-off-clock-light-after.png) | [Comparison](review-matrix-headers/medium-headers-off-clock-light-comparison.png) |
| medium-headers-off-no-clock-dark | [Before](review-matrix-headers/medium-headers-off-no-clock-dark-before.png) | [After](review-matrix-headers/medium-headers-off-no-clock-dark-after.png) | [Comparison](review-matrix-headers/medium-headers-off-no-clock-dark-comparison.png) |
| medium-headers-off-no-clock-light | [Before](review-matrix-headers/medium-headers-off-no-clock-light-before.png) | [After](review-matrix-headers/medium-headers-off-no-clock-light-after.png) | [Comparison](review-matrix-headers/medium-headers-off-no-clock-light-comparison.png) |
| medium-style-hidden-bar-only-dark | [Before](review-matrix-headers/medium-style-hidden-bar-only-dark-before.png) | [After](review-matrix-headers/medium-style-hidden-bar-only-dark-after.png) | [Comparison](review-matrix-headers/medium-style-hidden-bar-only-dark-comparison.png) |
| medium-style-hidden-bar-only-light | [Before](review-matrix-headers/medium-style-hidden-bar-only-light-before.png) | [After](review-matrix-headers/medium-style-hidden-bar-only-light-after.png) | [Comparison](review-matrix-headers/medium-style-hidden-bar-only-light-comparison.png) |
| medium-style-hidden-clock-dark | [Before](review-matrix-headers/medium-style-hidden-clock-dark-before.png) | [After](review-matrix-headers/medium-style-hidden-clock-dark-after.png) | [Comparison](review-matrix-headers/medium-style-hidden-clock-dark-comparison.png) |
| medium-style-hidden-clock-light | [Before](review-matrix-headers/medium-style-hidden-clock-light-before.png) | [After](review-matrix-headers/medium-style-hidden-clock-light-after.png) | [Comparison](review-matrix-headers/medium-style-hidden-clock-light-comparison.png) |
| medium-style-hidden-no-clock-dark | [Before](review-matrix-headers/medium-style-hidden-no-clock-dark-before.png) | [After](review-matrix-headers/medium-style-hidden-no-clock-dark-after.png) | [Comparison](review-matrix-headers/medium-style-hidden-no-clock-dark-comparison.png) |
| medium-style-hidden-no-clock-light | [Before](review-matrix-headers/medium-style-hidden-no-clock-light-before.png) | [After](review-matrix-headers/medium-style-hidden-no-clock-light-after.png) | [Comparison](review-matrix-headers/medium-style-hidden-no-clock-light-comparison.png) |


## Matrix accessibility formatter checks

b9169ef. These pairs check formatter strings. Live VoiceOver was outside the check.

| State | Before | After | Comparison |
| --- | --- | --- | --- |
| large | [Before](review-matrix-accessibility/large-before.png) | [After](review-matrix-accessibility/large-after.png) | [Comparison](review-matrix-accessibility/large-comparison.png) |
| large-compact | [Before](review-matrix-accessibility/large-compact-before.png) | [After](review-matrix-accessibility/large-compact-after.png) | [Comparison](review-matrix-accessibility/large-compact-comparison.png) |
| medium | [Before](review-matrix-accessibility/medium-before.png) | [After](review-matrix-accessibility/medium-after.png) | [Comparison](review-matrix-accessibility/medium-comparison.png) |
| medium-compact | [Before](review-matrix-accessibility/medium-compact-before.png) | [After](review-matrix-accessibility/medium-compact-after.png) | [Comparison](review-matrix-accessibility/medium-compact-comparison.png) |

## Matrix Medium widget fit correction

8ee8f1f. The Medium fit correction includes intermediate Large and preview states. See the Large fit correction for the later Large captures.

| State | Before | After | Comparison |
| --- | --- | --- | --- |
| large | [Before](review-matrix-fit/large-before.png) | [After](review-matrix-fit/large-after.png) | [Comparison](review-matrix-fit/large-comparison.png) |
| large-compact | [Before](review-matrix-fit/large-compact-before.png) | [After](review-matrix-fit/large-compact-after.png) | [Comparison](review-matrix-fit/large-compact-comparison.png) |
| medium | [Before](review-matrix-fit/medium-before.png) | [After](review-matrix-fit/medium-after.png) | [Comparison](review-matrix-fit/medium-comparison.png) |
| medium-compact | [Before](review-matrix-fit/medium-compact-before.png) | [After](review-matrix-fit/medium-compact-after.png) | [Comparison](review-matrix-fit/medium-compact-comparison.png) |
| preview-compact | [Before](review-matrix-fit/preview-compact-before.png) | [After](review-matrix-fit/preview-compact-after.png) | [Comparison](review-matrix-fit/preview-compact-comparison.png) |
| preview-compact-countdown | [Before](review-matrix-fit/preview-compact-countdown-before.png) | [After](review-matrix-fit/preview-compact-countdown-after.png) | [Comparison](review-matrix-fit/preview-compact-countdown-comparison.png) |
| preview-regular | [Before](review-matrix-fit/preview-regular-before.png) | [After](review-matrix-fit/preview-regular-after.png) | [Comparison](review-matrix-fit/preview-regular-comparison.png) |
| preview-regular-countdown | [Before](review-matrix-fit/preview-regular-countdown-before.png) | [After](review-matrix-fit/preview-regular-countdown-after.png) | [Comparison](review-matrix-fit/preview-regular-countdown-comparison.png) |

## Local JSON quota readings

b16ea1c. Synthetic Gemini and custom readings and alert decisions.

| State | Before | After | Comparison |
| --- | --- | --- | --- |
| custom-session-dark | [Before](review-local-json/custom-session-before-dark.png) | [After](review-local-json/custom-session-after-dark.png) | [Comparison](review-local-json/custom-session-before-after-dark.png) |
| custom-session-light | [Before](review-local-json/custom-session-before-light.png) | [After](review-local-json/custom-session-after-light.png) | [Comparison](review-local-json/custom-session-before-after-light.png) |
| custom-weekly-dark | [Before](review-local-json/custom-weekly-before-dark.png) | [After](review-local-json/custom-weekly-after-dark.png) | [Comparison](review-local-json/custom-weekly-before-after-dark.png) |
| custom-weekly-light | [Before](review-local-json/custom-weekly-before-light.png) | [After](review-local-json/custom-weekly-after-light.png) | [Comparison](review-local-json/custom-weekly-before-after-light.png) |
| gemini-session-dark | [Before](review-local-json/gemini-session-before-dark.png) | [After](review-local-json/gemini-session-after-dark.png) | [Comparison](review-local-json/gemini-session-before-after-dark.png) |
| gemini-session-light | [Before](review-local-json/gemini-session-before-light.png) | [After](review-local-json/gemini-session-after-light.png) | [Comparison](review-local-json/gemini-session-before-after-light.png) |
| gemini-weekly-dark | [Before](review-local-json/gemini-weekly-before-dark.png) | [After](review-local-json/gemini-weekly-after-dark.png) | [Comparison](review-local-json/gemini-weekly-before-after-dark.png) |
| gemini-weekly-light | [Before](review-local-json/gemini-weekly-before-light.png) | [After](review-local-json/gemini-weekly-after-light.png) | [Comparison](review-local-json/gemini-weekly-before-after-light.png) |

- [local-json-before-after-dark](review-local-json/local-json-before-after-dark.png)
- [local-json-before-after-light](review-local-json/local-json-before-after-light.png)

## Large widget fit correction

6b60bc0. Includes the Medium comparison alongside the Large correction.

| State | Before | After | Comparison |
| --- | --- | --- | --- |
| large | [Before](review-large-fit/large-before.png) | [After](review-large-fit/large-after.png) | [Comparison](review-large-fit/large-comparison.png) |
| large-compact | [Before](review-large-fit/large-compact-before.png) | [After](review-large-fit/large-compact-after.png) | [Comparison](review-large-fit/large-compact-comparison.png) |
| large-compact-full-clock | [Before](review-large-fit/large-compact-full-clock-before.png) | [After](review-large-fit/large-compact-full-clock-after.png) | [Comparison](review-large-fit/large-compact-full-clock-comparison.png) |
| large-compact-full-countdown | [Before](review-large-fit/large-compact-full-countdown-before.png) | [After](review-large-fit/large-compact-full-countdown-after.png) | [Comparison](review-large-fit/large-compact-full-countdown-comparison.png) |
| large-compact-full-hidden | [Before](review-large-fit/large-compact-full-hidden-before.png) | [After](review-large-fit/large-compact-full-hidden-after.png) | [Comparison](review-large-fit/large-compact-full-hidden-comparison.png) |
| large-full-clock | [Before](review-large-fit/large-full-clock-before.png) | [After](review-large-fit/large-full-clock-after.png) | [Comparison](review-large-fit/large-full-clock-comparison.png) |
| large-full-countdown | [Before](review-large-fit/large-full-countdown-before.png) | [After](review-large-fit/large-full-countdown-after.png) | [Comparison](review-large-fit/large-full-countdown-comparison.png) |
| large-full-hidden | [Before](review-large-fit/large-full-hidden-before.png) | [After](review-large-fit/large-full-hidden-after.png) | [Comparison](review-large-fit/large-full-hidden-comparison.png) |
| medium | [Before](review-large-fit/medium-before.png) | [After](review-large-fit/medium-after.png) | [Comparison](review-large-fit/medium-comparison.png) |

## Imported Copilot readings on Mac

The imported alert baseline uses the corrected decoder and original alert logic. Alert panels show synthetic decisions without OS delivery. Menu and Studio use baseline 607f526. The menu examples are standalone label renders.

| State | Before | After | Comparison |
| --- | --- | --- | --- |
| alerts-session | [Before](review-imported-mac/alerts-session-before.png) | [After](review-imported-mac/alerts-session-after.png) | [Comparison](review-imported-mac/alerts-session-before-after.png) |
| alerts-weekly | [Before](review-imported-mac/alerts-weekly-before.png) | [After](review-imported-mac/alerts-weekly-after.png) | [Comparison](review-imported-mac/alerts-weekly-before-after.png) |
| menu-session-dark | [Before](review-imported-mac/menu-session-before-dark.png) | [After](review-imported-mac/menu-session-after-dark.png) | [Comparison](review-imported-mac/menu-session-before-after-dark.png) |
| menu-session-light | [Before](review-imported-mac/menu-session-before-light.png) | [After](review-imported-mac/menu-session-after-light.png) | [Comparison](review-imported-mac/menu-session-before-after-light.png) |
| menu-weekly-dark | [Before](review-imported-mac/menu-weekly-before-dark.png) | [After](review-imported-mac/menu-weekly-after-dark.png) | [Comparison](review-imported-mac/menu-weekly-before-after-dark.png) |
| menu-weekly-light | [Before](review-imported-mac/menu-weekly-before-light.png) | [After](review-imported-mac/menu-weekly-after-light.png) | [Comparison](review-imported-mac/menu-weekly-before-after-light.png) |
| studio-session-dark | [Before](review-imported-mac/studio-session-before-dark.png) | [After](review-imported-mac/studio-session-after-dark.png) | [Comparison](review-imported-mac/studio-session-before-after-dark.png) |
| studio-session-light | [Before](review-imported-mac/studio-session-before-light.png) | [After](review-imported-mac/studio-session-after-light.png) | [Comparison](review-imported-mac/studio-session-before-after-light.png) |
| studio-weekly-dark | [Before](review-imported-mac/studio-weekly-before-dark.png) | [After](review-imported-mac/studio-weekly-after-dark.png) | [Comparison](review-imported-mac/studio-weekly-before-after-dark.png) |
| studio-weekly-light | [Before](review-imported-mac/studio-weekly-before-light.png) | [After](review-imported-mac/studio-weekly-after-light.png) | [Comparison](review-imported-mac/studio-weekly-before-after-light.png) |

- [menu-before-after-dark](review-imported-mac/menu-before-after-dark.png)
- [menu-before-after-light](review-imported-mac/menu-before-after-light.png)
- [studio-before-after-dark](review-imported-mac/studio-before-after-dark.png)
- [studio-before-after-light](review-imported-mac/studio-before-after-light.png)

## Live Copilot reading paths

Baseline 293d3c4. The API and legacy file examples use synthetic data.

| State | Before | After | Comparison |
| --- | --- | --- | --- |
| api-chat-dark | [Before](review-live-copilot/api-chat-before-dark.png) | [After](review-live-copilot/api-chat-after-dark.png) | [Comparison](review-live-copilot/api-chat-before-after-dark.png) |
| api-chat-light | [Before](review-live-copilot/api-chat-before-light.png) | [After](review-live-copilot/api-chat-after-light.png) | [Comparison](review-live-copilot/api-chat-before-after-light.png) |
| api-premium-dark | [Before](review-live-copilot/api-premium-before-dark.png) | [After](review-live-copilot/api-premium-after-dark.png) | [Comparison](review-live-copilot/api-premium-before-after-dark.png) |
| api-premium-light | [Before](review-live-copilot/api-premium-before-light.png) | [After](review-live-copilot/api-premium-after-light.png) | [Comparison](review-live-copilot/api-premium-before-after-light.png) |
| file-chat-dark | [Before](review-live-copilot/file-chat-before-dark.png) | [After](review-live-copilot/file-chat-after-dark.png) | [Comparison](review-live-copilot/file-chat-before-after-dark.png) |
| file-chat-light | [Before](review-live-copilot/file-chat-before-light.png) | [After](review-live-copilot/file-chat-after-light.png) | [Comparison](review-live-copilot/file-chat-before-after-light.png) |
| file-premium-dark | [Before](review-live-copilot/file-premium-before-dark.png) | [After](review-live-copilot/file-premium-after-dark.png) | [Comparison](review-live-copilot/file-premium-before-after-dark.png) |
| file-premium-light | [Before](review-live-copilot/file-premium-before-light.png) | [After](review-live-copilot/file-premium-after-light.png) | [Comparison](review-live-copilot/file-premium-before-after-light.png) |

- [copilot-before-after-dark](review-live-copilot/copilot-before-after-dark.png)
- [copilot-before-after-light](review-live-copilot/copilot-before-after-light.png)

## Claude corrected deadline

| State | Before | After | Comparison |
| --- | --- | --- | --- |
| entry | [Before](review-credit/entry-before.png) | [After](review-credit/entry-after.png) | [Comparison](review-credit/entry-before-after.png) |
| result | [Before](review-credit/result-before.png) | [After](review-credit/result-after.png) | [Comparison](review-credit/comparison.png) |

## Widget forecast and Antigravity

The forecast comparison and demo show an earlier version of the badge. See the pace badge correction below for the current “At risk” warning.

| State | Before | After | Comparison |
| --- | --- | --- | --- |
| antigravity | [Before](review-widget/antigravity-before.png) | [After](review-widget/antigravity-after.png) | [Comparison](review-widget/antigravity-before-after.png) |
| forecast | [Before](review-widget/forecast-before.png) | [After](review-widget/forecast-after.png) | [Comparison](review-widget/forecast-before-after.png) |
| timeline | [Before](review-widget/timeline-before.png) | [After](review-widget/timeline-after.png) | [Comparison](review-widget/timeline-before-after.png) |

## Setup and resume guidance

| State | Before | After | Comparison |
| --- | --- | --- | --- |
| hidden-guidance-dark | [Before](review-setup/hidden-guidance-before-dark.png) | [After](review-setup/hidden-guidance-after-dark.png) | [Comparison](review-setup/hidden-guidance-pair-dark.png) |
| hidden-guidance-light | [Before](review-setup/hidden-guidance-before-light.png) | [After](review-setup/hidden-guidance-after-light.png) | [Comparison](review-setup/hidden-guidance-pair-light.png) |
| hidden-handoff-dark | [Before](review-setup/hidden-handoff-before-dark.png) | [After](review-setup/hidden-handoff-after-dark.png) | [Comparison](review-setup/hidden-handoff-pair-dark.png) |
| hidden-handoff-light | [Before](review-setup/hidden-handoff-before-light.png) | [After](review-setup/hidden-handoff-after-light.png) | [Comparison](review-setup/hidden-handoff-pair-light.png) |
| hidden-paused-settings-dark | [Before](review-setup/hidden-paused-settings-before-dark.png) | [After](review-setup/hidden-paused-settings-after-dark.png) | [Comparison](review-setup/hidden-paused-settings-pair-dark.png) |
| hidden-paused-settings-light | [Before](review-setup/hidden-paused-settings-before-light.png) | [After](review-setup/hidden-paused-settings-after-light.png) | [Comparison](review-setup/hidden-paused-settings-pair-light.png) |
| hidden-resumed-dark | [Before](review-setup/hidden-resumed-before-dark.png) | [After](review-setup/hidden-resumed-after-dark.png) | [Comparison](review-setup/hidden-resumed-pair-dark.png) |
| hidden-resumed-light | [Before](review-setup/hidden-resumed-before-light.png) | [After](review-setup/hidden-resumed-after-light.png) | [Comparison](review-setup/hidden-resumed-pair-light.png) |
| hidden-skipped-settings-dark | [Before](review-setup/hidden-skipped-settings-before-dark.png) | [After](review-setup/hidden-skipped-settings-after-dark.png) | [Comparison](review-setup/hidden-skipped-settings-pair-dark.png) |
| hidden-skipped-settings-light | [Before](review-setup/hidden-skipped-settings-before-light.png) | [After](review-setup/hidden-skipped-settings-after-light.png) | [Comparison](review-setup/hidden-skipped-settings-pair-light.png) |
| visible-guidance-dark | [Before](review-setup/visible-guidance-before-dark.png) | [After](review-setup/visible-guidance-after-dark.png) | [Comparison](review-setup/visible-guidance-pair-dark.png) |
| visible-guidance-light | [Before](review-setup/visible-guidance-before-light.png) | [After](review-setup/visible-guidance-after-light.png) | [Comparison](review-setup/visible-guidance-pair-light.png) |
| visible-handoff-dark | [Before](review-setup/visible-handoff-before-dark.png) | [After](review-setup/visible-handoff-after-dark.png) | [Comparison](review-setup/visible-handoff-pair-dark.png) |
| visible-handoff-light | [Before](review-setup/visible-handoff-before-light.png) | [After](review-setup/visible-handoff-after-light.png) | [Comparison](review-setup/visible-handoff-pair-light.png) |

## Pace badge correction

| State | Before | After | Comparison |
| --- | --- | --- | --- |
| sculpted-dark | [Before](review-badge/sculpted-dark-before.png) | [After](review-badge/sculpted-dark-after.png) | [Comparison](review-badge/sculpted-dark-before-after.png) |
| standard-light | [Before](review-badge/standard-light-before.png) | [After](review-badge/standard-light-after.png) | [Comparison](review-badge/standard-light-before-after.png) |

## Claude expiry correction

| State | Before | After | Comparison |
| --- | --- | --- | --- |
| entry | [Before](review-expiry/entry-before.png) | [After](review-expiry/entry-after.png) | [Comparison](review-expiry/entry-before-after.png) |
| result | [Before](review-expiry/result-before.png) | [After](review-expiry/result-after.png) | [Comparison](review-expiry/comparison.png) |

## Antigravity alias reconciliation

| State | Before | After | Comparison |
| --- | --- | --- | --- |
| timing | [Before](review-aliases/timing-before.png) | [After](review-aliases/timing-after.png) | [Comparison](review-aliases/timing-before-after.png) |
| usage | [Before](review-aliases/usage-before.png) | [After](review-aliases/usage-after.png) | [Comparison](review-aliases/usage-before-after.png) |

## Mac Antigravity

| State | Before | After | Comparison |
| --- | --- | --- | --- |
| budget-dark | [Before](review-mac-antigravity/budget-before-dark.png) | [After](review-mac-antigravity/budget-after-dark.png) | [Comparison](review-mac-antigravity/budget-before-after-dark.png) |
| budget-light | [Before](review-mac-antigravity/budget-before-light.png) | [After](review-mac-antigravity/budget-after-light.png) | [Comparison](review-mac-antigravity/budget-before-after-light.png) |
| independent-dark | [Before](review-mac-antigravity/independent-before-dark.png) | [After](review-mac-antigravity/independent-after-dark.png) | [Comparison](review-mac-antigravity/independent-before-after-dark.png) |
| independent-light | [Before](review-mac-antigravity/independent-before-light.png) | [After](review-mac-antigravity/independent-after-light.png) | [Comparison](review-mac-antigravity/independent-before-after-light.png) |
| zero-dark | [Before](review-mac-antigravity/zero-before-dark.png) | [After](review-mac-antigravity/zero-after-dark.png) | [Comparison](review-mac-antigravity/zero-before-after-dark.png) |
| zero-light | [Before](review-mac-antigravity/zero-before-light.png) | [After](review-mac-antigravity/zero-after-light.png) | [Comparison](review-mac-antigravity/zero-before-after-light.png) |

## Lock Screen widget settings

| State | Before | After | Comparison |
| --- | --- | --- | --- |
| hidden | [Before](review-lock-settings/hidden-before.png) | [After](review-lock-settings/hidden-after.png) | [Comparison](review-lock-settings/hidden-before-after.png) |
| used | [Before](review-lock-settings/used-before.png) | [After](review-lock-settings/used-after.png) | [Comparison](review-lock-settings/used-before-after.png) |

## Mobile status and circular accessibility

| State | Before | After | Comparison |
| --- | --- | --- | --- |
| circular | [Before](review-mobile-status/circular-before.png) | [After](review-mobile-status/circular-after.png) | [Comparison](review-mobile-status/circular-before-after.png) |
| providers | [Before](review-mobile-status/providers-before.png) | [After](review-mobile-status/providers-after.png) | [Comparison](review-mobile-status/providers-before-after.png) |

## Lock Screen widget headers

| State | Before | After | Comparison |
| --- | --- | --- | --- |
| large-narrow | [Before](review-lock-headers/large-narrow-before.png) | [After](review-lock-headers/large-narrow-after.png) | [Comparison](review-lock-headers/large-narrow-before-after.png) |
| large-pace | [Before](review-lock-headers/large-pace-before.png) | [After](review-lock-headers/large-pace-after.png) | [Comparison](review-lock-headers/large-pace-before-after.png) |
| rect-headers | [Before](review-lock-headers/rect-headers-before.png) | [After](review-lock-headers/rect-headers-after.png) | [Comparison](review-lock-headers/rect-headers-before-after.png) |
| rect-readings | [Before](review-lock-headers/rect-readings-before.png) | [After](review-lock-headers/rect-readings-after.png) | [Comparison](review-lock-headers/rect-readings-before-after.png) |

## Snapshot value limits

| State | Before | After | Comparison |
| --- | --- | --- | --- |
| excess | [Before](review-snapshot-range/excess-before.png) | [After](review-snapshot-range/excess-after.png) | [Comparison](review-snapshot-range/excess-before-after.png) |
| negative | [Before](review-snapshot-range/negative-before.png) | [After](review-snapshot-range/negative-after.png) | [Comparison](review-snapshot-range/negative-before-after.png) |

## Mac unknown readings

| State | Before | After | Comparison |
| --- | --- | --- | --- |
| session-dark | [Before](review-mac-unknown/session-before-dark.png) | [After](review-mac-unknown/session-after-dark.png) | [Comparison](review-mac-unknown/session-before-after-dark.png) |
| session-light | [Before](review-mac-unknown/session-before-light.png) | [After](review-mac-unknown/session-after-light.png) | [Comparison](review-mac-unknown/session-before-after-light.png) |
| weekly-dark | [Before](review-mac-unknown/weekly-before-dark.png) | [After](review-mac-unknown/weekly-after-dark.png) | [Comparison](review-mac-unknown/weekly-before-after-dark.png) |
| weekly-light | [Before](review-mac-unknown/weekly-before-light.png) | [After](review-mac-unknown/weekly-after-light.png) | [Comparison](review-mac-unknown/weekly-before-after-light.png) |

## Mac per-window alert decisions

| State | Before | After | Comparison |
| --- | --- | --- | --- |
| depletion-light | [Before](review-window-alerts/depletion-before-light.png) | [After](review-window-alerts/depletion-after-light.png) | [Comparison](review-window-alerts/depletion-before-after-light.png) |
| recovery-light | [Before](review-window-alerts/recovery-before-light.png) | [After](review-window-alerts/recovery-after-light.png) | [Comparison](review-window-alerts/recovery-before-after-light.png) |

## Mac alerts (superseded intermediate evidence)

| State | Before | After | Comparison |
| --- | --- | --- | --- |
| session-light | [Before](review-mac-alerts/session-before-light.png) | [After](review-mac-alerts/session-after-light.png) | [Comparison](review-mac-alerts/session-before-after-light.png) |
| weekly-light | [Before](review-mac-alerts/weekly-before-light.png) | [After](review-mac-alerts/weekly-after-light.png) | [Comparison](review-mac-alerts/weekly-before-after-light.png) |

## Claude reset credits

| State | Original | Candidate | Comparison |
| --- | --- | --- | --- |
| claude-details-dark | [Original](claude/claude-details-before-dark.png) | [Candidate](claude/claude-details-after-dark.png) | [Comparison](claude/claude-details-comparison-dark.png) |
| claude-details-light | [Original](claude/claude-details-before-light.png) | [Candidate](claude/claude-details-after-light.png) | [Comparison](claude/claude-details-comparison-light.png) |
| claude-duplicate-dark | [Original](claude/claude-duplicate-before-dark.png) | [Candidate](claude/claude-duplicate-after-dark.png) | [Comparison](claude/claude-duplicate-comparison-dark.png) |
| claude-duplicate-light | [Original](claude/claude-duplicate-before-light.png) | [Candidate](claude/claude-duplicate-after-light.png) | [Comparison](claude/claude-duplicate-comparison-light.png) |
| claude-empty-light | [Original](claude/claude-empty-before-light.png) | [Candidate](claude/claude-empty-after-light.png) | [Comparison](claude/claude-empty-comparison-light.png) |
| claude-grant-dark | [Original](claude/claude-grant-before-dark.png) | [Candidate](claude/claude-grant-after-dark.png) | [Comparison](claude/claude-grant-comparison-dark.png) |
| claude-grant-light | [Original](claude/claude-grant-before-light.png) | [Candidate](claude/claude-grant-after-light.png) | [Comparison](claude/claude-grant-comparison-light.png) |
| claude-grant-narrow | [Original](claude/claude-grant-before-narrow.png) | [Candidate](claude/claude-grant-after-narrow.png) | [Comparison](claude/claude-grant-comparison-narrow.png) |
| claude-provider-dark | [Original](claude/claude-provider-before-dark.png) | [Candidate](claude/claude-provider-after-dark.png) | [Comparison](claude/claude-provider-comparison-dark.png) |
| claude-provider-light | [Original](claude/claude-provider-before-light.png) | [Candidate](claude/claude-provider-after-light.png) | [Comparison](claude/claude-provider-comparison-light.png) |
| claude-result-dark | [Original](claude/claude-result-before-dark.png) | [Candidate](claude/claude-result-after-dark.png) | [Comparison](claude/claude-result-comparison-dark.png) |
| claude-result-light | [Original](claude/claude-result-before-light.png) | [Candidate](claude/claude-result-after-light.png) | [Comparison](claude/claude-result-comparison-light.png) |
| claude-summary-dark | [Original](claude/claude-summary-before-dark.png) | [Candidate](claude/claude-summary-after-dark.png) | [Comparison](claude/claude-summary-comparison-dark.png) |
| claude-summary-light | [Original](claude/claude-summary-before-light.png) | [Candidate](claude/claude-summary-after-light.png) | [Comparison](claude/claude-summary-comparison-light.png) |
| claude-used-dark | [Original](claude/claude-used-before-dark.png) | [Candidate](claude/claude-used-after-dark.png) | [Comparison](claude/claude-used-comparison-dark.png) |
| claude-used-light | [Original](claude/claude-used-before-light.png) | [Candidate](claude/claude-used-after-light.png) | [Comparison](claude/claude-used-comparison-light.png) |

## Mac onboarding

| State | Original | Candidate | Comparison |
| --- | --- | --- | --- |
| onboarding-background-dark | [Original](onboarding/onboarding-background-before-dark.png) | [Candidate](onboarding/onboarding-background-after-dark.png) | [Comparison](onboarding/onboarding-background-pair-dark.png) |
| onboarding-background-light | [Original](onboarding/onboarding-background-before-light.png) | [Candidate](onboarding/onboarding-background-after-light.png) | [Comparison](onboarding/onboarding-background-pair-light.png) |
| onboarding-background-compact-dark | [Original](onboarding/onboarding-background-compact-before-dark.png) | [Candidate](onboarding/onboarding-background-compact-after-dark.png) | [Comparison](onboarding/onboarding-background-compact-pair-dark.png) |
| onboarding-background-compact-light | [Original](onboarding/onboarding-background-compact-before-light.png) | [Candidate](onboarding/onboarding-background-compact-after-light.png) | [Comparison](onboarding/onboarding-background-compact-pair-light.png) |
| onboarding-finish-dark | [Original](onboarding/onboarding-finish-before-dark.png) | [Candidate](onboarding/onboarding-finish-after-dark.png) | [Comparison](onboarding/onboarding-finish-pair-dark.png) |
| onboarding-finish-light | [Original](onboarding/onboarding-finish-before-light.png) | [Candidate](onboarding/onboarding-finish-after-light.png) | [Comparison](onboarding/onboarding-finish-pair-light.png) |
| onboarding-finish-compact-dark | [Original](onboarding/onboarding-finish-compact-before-dark.png) | [Candidate](onboarding/onboarding-finish-compact-after-dark.png) | [Comparison](onboarding/onboarding-finish-compact-pair-dark.png) |
| onboarding-finish-compact-light | [Original](onboarding/onboarding-finish-compact-before-light.png) | [Candidate](onboarding/onboarding-finish-compact-after-light.png) | [Comparison](onboarding/onboarding-finish-compact-pair-light.png) |
| onboarding-menuBar-dark | [Original](onboarding/onboarding-menuBar-before-dark.png) | [Candidate](onboarding/onboarding-menuBar-after-dark.png) | [Comparison](onboarding/onboarding-menuBar-pair-dark.png) |
| onboarding-menuBar-light | [Original](onboarding/onboarding-menuBar-before-light.png) | [Candidate](onboarding/onboarding-menuBar-after-light.png) | [Comparison](onboarding/onboarding-menuBar-pair-light.png) |
| onboarding-menuBar-compact-dark | [Original](onboarding/onboarding-menuBar-compact-before-dark.png) | [Candidate](onboarding/onboarding-menuBar-compact-after-dark.png) | [Comparison](onboarding/onboarding-menuBar-compact-pair-dark.png) |
| onboarding-menuBar-compact-light | [Original](onboarding/onboarding-menuBar-compact-before-light.png) | [Candidate](onboarding/onboarding-menuBar-compact-after-light.png) | [Comparison](onboarding/onboarding-menuBar-compact-pair-light.png) |
| onboarding-providers-dark | [Original](onboarding/onboarding-providers-before-dark.png) | [Candidate](onboarding/onboarding-providers-after-dark.png) | [Comparison](onboarding/onboarding-providers-pair-dark.png) |
| onboarding-providers-light | [Original](onboarding/onboarding-providers-before-light.png) | [Candidate](onboarding/onboarding-providers-after-light.png) | [Comparison](onboarding/onboarding-providers-pair-light.png) |
| onboarding-providers-compact-dark | [Original](onboarding/onboarding-providers-compact-before-dark.png) | [Candidate](onboarding/onboarding-providers-compact-after-dark.png) | [Comparison](onboarding/onboarding-providers-compact-pair-dark.png) |
| onboarding-providers-compact-light | [Original](onboarding/onboarding-providers-compact-before-light.png) | [Candidate](onboarding/onboarding-providers-compact-after-light.png) | [Comparison](onboarding/onboarding-providers-compact-pair-light.png) |
| onboarding-welcome-dark | [Original](onboarding/onboarding-welcome-before-dark.png) | [Candidate](onboarding/onboarding-welcome-after-dark.png) | [Comparison](onboarding/onboarding-welcome-pair-dark.png) |
| onboarding-welcome-light | [Original](onboarding/onboarding-welcome-before-light.png) | [Candidate](onboarding/onboarding-welcome-after-light.png) | [Comparison](onboarding/onboarding-welcome-pair-light.png) |
| onboarding-welcome-compact-dark | [Original](onboarding/onboarding-welcome-compact-before-dark.png) | [Candidate](onboarding/onboarding-welcome-compact-after-dark.png) | [Comparison](onboarding/onboarding-welcome-compact-pair-dark.png) |
| onboarding-welcome-compact-light | [Original](onboarding/onboarding-welcome-compact-before-light.png) | [Candidate](onboarding/onboarding-welcome-compact-after-light.png) | [Comparison](onboarding/onboarding-welcome-compact-pair-light.png) |

## iPhone and widgets

Intermediate where rectangular widget headers changed later.

| State | Original | Candidate | Comparison |
| --- | --- | --- | --- |
| mobile-phone-ax-light | [Original](mobile-final/mobile-phone-ax-light-base.png) | [Candidate](mobile-final/mobile-phone-ax-light-after.png) | [Comparison](mobile-final/mobile-pairs/mobile-phone-ax-light.png) |
| mobile-phone-crossed-dark | [Original](mobile-final/mobile-phone-crossed-dark-base.png) | [Candidate](mobile-final/mobile-phone-crossed-dark-after.png) | [Comparison](mobile-final/mobile-pairs/mobile-phone-crossed-dark.png) |
| mobile-phone-crossed-light | [Original](mobile-final/mobile-phone-crossed-light-base.png) | [Candidate](mobile-final/mobile-phone-crossed-light-after.png) | [Comparison](mobile-final/mobile-pairs/mobile-phone-crossed-light.png) |
| mobile-phone-current-dark | [Original](mobile-final/mobile-phone-current-dark-base.png) | [Candidate](mobile-final/mobile-phone-current-dark-after.png) | [Comparison](mobile-final/mobile-pairs/mobile-phone-current-dark.png) |
| mobile-phone-current-light | [Original](mobile-final/mobile-phone-current-light-base.png) | [Candidate](mobile-final/mobile-phone-current-light-after.png) | [Comparison](mobile-final/mobile-pairs/mobile-phone-current-light.png) |
| mobile-phone-exhausted-dark | [Original](mobile-final/mobile-phone-exhausted-dark-base.png) | [Candidate](mobile-final/mobile-phone-exhausted-dark-after.png) | [Comparison](mobile-final/mobile-pairs/mobile-phone-exhausted-dark.png) |
| mobile-phone-exhausted-light | [Original](mobile-final/mobile-phone-exhausted-light-base.png) | [Candidate](mobile-final/mobile-phone-exhausted-light-after.png) | [Comparison](mobile-final/mobile-pairs/mobile-phone-exhausted-light.png) |
| mobile-phone-providers-light | [Original](mobile-final/mobile-phone-providers-light-base.png) | [Candidate](mobile-final/mobile-phone-providers-light-after.png) | [Comparison](mobile-final/mobile-pairs/mobile-phone-providers-light.png) |
| mobile-phone-settings-light | [Original](mobile-final/mobile-phone-settings-light-base.png) | [Candidate](mobile-final/mobile-phone-settings-light-after.png) | [Comparison](mobile-final/mobile-pairs/mobile-phone-settings-light.png) |
| mobile-phone-stale-dark | [Original](mobile-final/mobile-phone-stale-dark-base.png) | [Candidate](mobile-final/mobile-phone-stale-dark-after.png) | [Comparison](mobile-final/mobile-pairs/mobile-phone-stale-dark.png) |
| mobile-phone-stale-light | [Original](mobile-final/mobile-phone-stale-light-base.png) | [Candidate](mobile-final/mobile-phone-stale-light-after.png) | [Comparison](mobile-final/mobile-pairs/mobile-phone-stale-light.png) |
| mobile-phone-unavailable-dark | [Original](mobile-final/mobile-phone-unavailable-dark-base.png) | [Candidate](mobile-final/mobile-phone-unavailable-dark-after.png) | [Comparison](mobile-final/mobile-pairs/mobile-phone-unavailable-dark.png) |
| mobile-phone-unavailable-light | [Original](mobile-final/mobile-phone-unavailable-light-base.png) | [Candidate](mobile-final/mobile-phone-unavailable-light-after.png) | [Comparison](mobile-final/mobile-pairs/mobile-phone-unavailable-light.png) |
| mobile-phone-unknown-dark | [Original](mobile-final/mobile-phone-unknown-dark-base.png) | [Candidate](mobile-final/mobile-phone-unknown-dark-after.png) | [Comparison](mobile-final/mobile-pairs/mobile-phone-unknown-dark.png) |
| mobile-phone-unknown-light | [Original](mobile-final/mobile-phone-unknown-light-base.png) | [Candidate](mobile-final/mobile-phone-unknown-light-after.png) | [Comparison](mobile-final/mobile-pairs/mobile-phone-unknown-light.png) |
| mobile-widgets-crossed-dark | [Original](mobile-final/mobile-widgets-crossed-dark-base.png) | [Candidate](mobile-final/mobile-widgets-crossed-dark-after.png) | [Comparison](mobile-final/mobile-pairs/mobile-widgets-crossed-dark.png) |
| mobile-widgets-crossed-light | [Original](mobile-final/mobile-widgets-crossed-light-base.png) | [Candidate](mobile-final/mobile-widgets-crossed-light-after.png) | [Comparison](mobile-final/mobile-pairs/mobile-widgets-crossed-light.png) |
| mobile-widgets-current-dark | [Original](mobile-final/mobile-widgets-current-dark-base.png) | [Candidate](mobile-final/mobile-widgets-current-dark-after.png) | [Comparison](mobile-final/mobile-pairs/mobile-widgets-current-dark.png) |
| mobile-widgets-current-light | [Original](mobile-final/mobile-widgets-current-light-base.png) | [Candidate](mobile-final/mobile-widgets-current-light-after.png) | [Comparison](mobile-final/mobile-pairs/mobile-widgets-current-light.png) |
| mobile-widgets-detailed-light | [Original](mobile-final/mobile-widgets-detailed-light-base.png) | [Candidate](mobile-final/mobile-widgets-detailed-light-after.png) | [Comparison](mobile-final/mobile-pairs/mobile-widgets-detailed-light.png) |
| mobile-widgets-exhausted-dark | [Original](mobile-final/mobile-widgets-exhausted-dark-base.png) | [Candidate](mobile-final/mobile-widgets-exhausted-dark-after.png) | [Comparison](mobile-final/mobile-pairs/mobile-widgets-exhausted-dark.png) |
| mobile-widgets-exhausted-light | [Original](mobile-final/mobile-widgets-exhausted-light-base.png) | [Candidate](mobile-final/mobile-widgets-exhausted-light-after.png) | [Comparison](mobile-final/mobile-pairs/mobile-widgets-exhausted-light.png) |
| mobile-widgets-narrow-dark | [Original](mobile-final/mobile-widgets-narrow-dark-base.png) | [Candidate](mobile-final/mobile-widgets-narrow-dark-after.png) | [Comparison](mobile-final/mobile-pairs/mobile-widgets-narrow-dark.png) |
| mobile-widgets-narrow-light | [Original](mobile-final/mobile-widgets-narrow-light-base.png) | [Candidate](mobile-final/mobile-widgets-narrow-light-after.png) | [Comparison](mobile-final/mobile-pairs/mobile-widgets-narrow-light.png) |
| mobile-widgets-stale-dark | [Original](mobile-final/mobile-widgets-stale-dark-base.png) | [Candidate](mobile-final/mobile-widgets-stale-dark-after.png) | [Comparison](mobile-final/mobile-pairs/mobile-widgets-stale-dark.png) |
| mobile-widgets-stale-light | [Original](mobile-final/mobile-widgets-stale-light-base.png) | [Candidate](mobile-final/mobile-widgets-stale-light-after.png) | [Comparison](mobile-final/mobile-pairs/mobile-widgets-stale-light.png) |
| mobile-widgets-unavailable-dark | [Original](mobile-final/mobile-widgets-unavailable-dark-base.png) | [Candidate](mobile-final/mobile-widgets-unavailable-dark-after.png) | [Comparison](mobile-final/mobile-pairs/mobile-widgets-unavailable-dark.png) |
| mobile-widgets-unavailable-light | [Original](mobile-final/mobile-widgets-unavailable-light-base.png) | [Candidate](mobile-final/mobile-widgets-unavailable-light-after.png) | [Comparison](mobile-final/mobile-pairs/mobile-widgets-unavailable-light.png) |
| mobile-widgets-unknown-dark | [Original](mobile-final/mobile-widgets-unknown-dark-base.png) | [Candidate](mobile-final/mobile-widgets-unknown-dark-after.png) | [Comparison](mobile-final/mobile-pairs/mobile-widgets-unknown-dark.png) |
| mobile-widgets-unknown-light | [Original](mobile-final/mobile-widgets-unknown-light-base.png) | [Candidate](mobile-final/mobile-widgets-unknown-light-after.png) | [Comparison](mobile-final/mobile-pairs/mobile-widgets-unknown-light.png) |

## Intermediate mobile corrections

These pairs compare c5a72a6 to 67f5380.

| State | Original | Candidate | Comparison |
| --- | --- | --- | --- |
| ambiguous-light | [Original](mobile-final/mobile-corrections/ambiguous-light-before.png) | [Candidate](mobile-final/mobile-corrections/ambiguous-light-after.png) | [Comparison](mobile-final/mobile-corrections/pairs/ambiguous-light.png) |
| crossed-forecast-light | [Original](mobile-final/mobile-corrections/crossed-forecast-light-before.png) | [Candidate](mobile-final/mobile-corrections/crossed-forecast-light-after.png) | [Comparison](mobile-final/mobile-corrections/pairs/crossed-forecast-light.png) |
| detailed-light | [Original](mobile-final/mobile-corrections/detailed-light-before.png) | [Candidate](mobile-final/mobile-corrections/detailed-light-after.png) | [Comparison](mobile-final/mobile-corrections/pairs/detailed-light.png) |
| detailed-narrow-light | [Original](mobile-final/mobile-corrections/detailed-narrow-light-before.png) | [Candidate](mobile-final/mobile-corrections/detailed-narrow-light-after.png) | [Comparison](mobile-final/mobile-corrections/pairs/detailed-narrow-light.png) |
| detailed-stale-dark | [Original](mobile-final/mobile-corrections/detailed-stale-dark-before.png) | [Candidate](mobile-final/mobile-corrections/detailed-stale-dark-after.png) | [Comparison](mobile-final/mobile-corrections/pairs/detailed-stale-dark.png) |
| missing-dark | [Original](mobile-final/mobile-corrections/missing-dark-before.png) | [Candidate](mobile-final/mobile-corrections/missing-dark-after.png) | [Comparison](mobile-final/mobile-corrections/pairs/missing-dark.png) |
| missing-light | [Original](mobile-final/mobile-corrections/missing-light-before.png) | [Candidate](mobile-final/mobile-corrections/missing-light-after.png) | [Comparison](mobile-final/mobile-corrections/pairs/missing-light.png) |
| phone-missing-dark | [Original](mobile-final/mobile-corrections/phone-missing-dark-before.png) | [Candidate](mobile-final/mobile-corrections/phone-missing-dark-after.png) | [Comparison](mobile-final/mobile-corrections/pairs/phone-missing-dark.png) |
| phone-missing-light | [Original](mobile-final/mobile-corrections/phone-missing-light-before.png) | [Candidate](mobile-final/mobile-corrections/phone-missing-light-after.png) | [Comparison](mobile-final/mobile-corrections/pairs/phone-missing-light.png) |
| settings-light | [Original](mobile-final/mobile-corrections/settings-light-before.png) | [Candidate](mobile-final/mobile-corrections/settings-light-after.png) | [Comparison](mobile-final/mobile-corrections/pairs/settings-light.png) |
| undated-light | [Original](mobile-final/mobile-corrections/undated-light-before.png) | [Candidate](mobile-final/mobile-corrections/undated-light-after.png) | [Comparison](mobile-final/mobile-corrections/pairs/undated-light.png) |

## Developer widget preview (isolated work)

Captured in the earlier isolated developer preview work. Rectangular captures here show earlier headers.

| State | Original | Candidate | Comparison |
| --- | --- | --- | --- |
| widget-empty-dark | [Original](preview/widget-empty-dark-before.png) | [Candidate](preview/widget-empty-dark-after.png) | [Comparison](preview/widget-empty-dark-comparison.png) |
| widget-empty-light | [Original](preview/widget-empty-light-before.png) | [Candidate](preview/widget-empty-light-after.png) | [Comparison](preview/widget-empty-light-comparison.png) |
| widget-everyday-dark | [Original](preview/widget-everyday-dark-before.png) | [Candidate](preview/widget-everyday-dark-after.png) | [Comparison](preview/widget-everyday-dark-comparison.png) |
| widget-everyday-light | [Original](preview/widget-everyday-light-before.png) | [Candidate](preview/widget-everyday-light-after.png) | [Comparison](preview/widget-everyday-light-comparison.png) |
| widget-many-accounts-dark | [Original](preview/widget-many-accounts-dark-before.png) | [Candidate](preview/widget-many-accounts-dark-after.png) | [Comparison](preview/widget-many-accounts-dark-comparison.png) |
| widget-many-accounts-light | [Original](preview/widget-many-accounts-light-before.png) | [Candidate](preview/widget-many-accounts-light-after.png) | [Comparison](preview/widget-many-accounts-light-comparison.png) |
| widget-old-readings-dark | [Original](preview/widget-old-readings-dark-before.png) | [Candidate](preview/widget-old-readings-dark-after.png) | [Comparison](preview/widget-old-readings-dark-comparison.png) |
| widget-old-readings-light | [Original](preview/widget-old-readings-light-before.png) | [Candidate](preview/widget-old-readings-light-after.png) | [Comparison](preview/widget-old-readings-light-comparison.png) |

## Final integrated widget preview at a9034af

Ten synthetic states match the original baseline bounds and themes. Browser baselines come from the earlier isolated developer preview. The captures show offscreen rendering only.

| State | Original | Final integrated | Comparison |
| --- | --- | --- | --- |
| widget-empty-dark | [Baseline](preview/widget-empty-dark-before.png) | [Final integrated](final-preview/widget-empty-dark-after.png) | [Comparison](final-preview/widget-empty-dark-comparison.png) |
| widget-empty-light | [Baseline](preview/widget-empty-light-before.png) | [Final integrated](final-preview/widget-empty-light-after.png) | [Comparison](final-preview/widget-empty-light-comparison.png) |
| widget-everyday-dark | [Baseline](preview/widget-everyday-dark-before.png) | [Final integrated](final-preview/widget-everyday-dark-after.png) | [Comparison](final-preview/widget-everyday-dark-comparison.png) |
| widget-everyday-light | [Baseline](preview/widget-everyday-light-before.png) | [Final integrated](final-preview/widget-everyday-light-after.png) | [Comparison](final-preview/widget-everyday-light-comparison.png) |
| widget-many-accounts-dark | [Baseline](preview/widget-many-accounts-dark-before.png) | [Final integrated](final-preview/widget-many-accounts-dark-after.png) | [Comparison](final-preview/widget-many-accounts-dark-comparison.png) |
| widget-many-accounts-light | [Baseline](preview/widget-many-accounts-light-before.png) | [Final integrated](final-preview/widget-many-accounts-light-after.png) | [Comparison](final-preview/widget-many-accounts-light-comparison.png) |
| widget-old-readings-dark | [Baseline](preview/widget-old-readings-dark-before.png) | [Final integrated](final-preview/widget-old-readings-dark-after.png) | [Comparison](final-preview/widget-old-readings-dark-comparison.png) |
| widget-old-readings-light | [Baseline](preview/widget-old-readings-light-before.png) | [Final integrated](final-preview/widget-old-readings-light-after.png) | [Comparison](final-preview/widget-old-readings-light-comparison.png) |
| widget-preview-dark | [Isolated preview](preview/widget-preview-dark.png) | [Final integrated](final-preview/widget-preview-dark.png) | [Comparison](final-preview/widget-preview-dark-comparison.png) |
| widget-preview-narrow-light | [Isolated preview](preview/widget-preview-narrow-light.png) | [Final integrated](final-preview/widget-preview-narrow-light.png) | [Comparison](final-preview/widget-preview-narrow-light-comparison.png) |

## Intermediate integrated widget preview

Intermediate capture verified at 7c31bac with app sources at 4c5d741. It predates the final rectangular headers and the /d to /24h change.

| State | Original | Integrated | Comparison |
| --- | --- | --- | --- |
| widget-empty-dark | [Baseline](preview/widget-empty-dark-before.png) | [Integrated widgets](integrated/widget-empty-dark-after.png) | [Comparison](integrated/widget-empty-dark-comparison.png) |
| widget-empty-light | [Baseline](preview/widget-empty-light-before.png) | [Integrated widgets](integrated/widget-empty-light-after.png) | [Comparison](integrated/widget-empty-light-comparison.png) |
| widget-everyday-dark | [Baseline](preview/widget-everyday-dark-before.png) | [Integrated widgets](integrated/widget-everyday-dark-after.png) | [Comparison](integrated/widget-everyday-dark-comparison.png) |
| widget-everyday-light | [Baseline](preview/widget-everyday-light-before.png) | [Integrated widgets](integrated/widget-everyday-light-after.png) | [Comparison](integrated/widget-everyday-light-comparison.png) |
| widget-many-accounts-dark | [Baseline](preview/widget-many-accounts-dark-before.png) | [Integrated widgets](integrated/widget-many-accounts-dark-after.png) | [Comparison](integrated/widget-many-accounts-dark-comparison.png) |
| widget-many-accounts-light | [Baseline](preview/widget-many-accounts-light-before.png) | [Integrated widgets](integrated/widget-many-accounts-light-after.png) | [Comparison](integrated/widget-many-accounts-light-comparison.png) |
| widget-old-readings-dark | [Baseline](preview/widget-old-readings-dark-before.png) | [Integrated widgets](integrated/widget-old-readings-dark-after.png) | [Comparison](integrated/widget-old-readings-dark-comparison.png) |
| widget-old-readings-light | [Baseline](preview/widget-old-readings-light-before.png) | [Integrated widgets](integrated/widget-old-readings-light-after.png) | [Comparison](integrated/widget-old-readings-light-comparison.png) |
| widget-preview-dark | [Isolated preview](preview/widget-preview-dark.png) | [Integrated widgets](integrated/widget-preview-dark.png) | [Comparison](integrated/widget-preview-dark-comparison.png) |
| widget-preview-narrow-light | [Isolated preview](preview/widget-preview-narrow-light.png) | [Integrated widgets](integrated/widget-preview-narrow-light.png) | [Comparison](integrated/widget-preview-narrow-light-comparison.png) |

## Demo recordings

The Mac alerts recording shows the intermediate paired decision. The developer widget preview recording comes from isolated work.

| Area | Clean | Guided | Subtitle file |
| --- | --- | --- | --- |
| Claude quota range correction | [Clean](review-claude-range/review-claude-range-clean.mp4) | [Guided](review-claude-range/review-claude-range-guided.mp4) | [SRT](review-claude-range/review-claude-range-captions.srt) |
| Provider input correction | [Clean](review-provider-inputs/review-provider-inputs-clean.mp4) | [Guided](review-provider-inputs/review-provider-inputs-guided.mp4) | [SRT](review-provider-inputs/review-provider-inputs-captions.srt) |
| Medium Matrix header correction | [Clean](review-matrix-headers/matrix-headers-clean.mp4) | [Guided](review-matrix-headers/matrix-headers-guided.mp4) | [SRT](review-matrix-headers/matrix-headers-guided.srt) |
| Matrix accessibility formatter checks | [Clean](review-matrix-accessibility/matrix-clean.mp4) | [Guided](review-matrix-accessibility/matrix-guided.mp4) | [SRT](review-matrix-accessibility/matrix-guided.srt) |
| Matrix Medium widget fit correction | [Clean](review-matrix-fit/matrix-fit-clean.mp4) | [Guided](review-matrix-fit/matrix-fit-guided.mp4) | [SRT](review-matrix-fit/matrix-fit-guided.srt) |
| Local JSON quota readings | [Clean](review-local-json/review-local-json-clean.mp4) | [Guided](review-local-json/review-local-json-guided.mp4) | [SRT](review-local-json/review-local-json-captions.srt) |
| Large widget fit correction | [Clean](review-large-fit/large-fit-clean.mp4) | [Guided](review-large-fit/large-fit-guided.mp4) | [SRT](review-large-fit/large-fit-guided.srt) |
| Imported Copilot readings on Mac | [Clean](review-imported-mac/review-imported-mac-clean.mp4) | [Guided](review-imported-mac/review-imported-mac-guided.mp4) | [SRT](review-imported-mac/review-imported-mac-captions.srt) |
| Live Copilot reading paths | [Clean](review-live-copilot/review-live-copilot-clean.mp4) | [Guided](review-live-copilot/review-live-copilot-guided.mp4) | [SRT](review-live-copilot/review-live-copilot-captions.srt) |
| Claude corrected deadline | [Clean](review-credit/claude-corrected-deadline-clean.mp4) | [Guided](review-credit/claude-corrected-deadline-guided.mp4) | [SRT](review-credit/claude-corrected-deadline-guided.srt) |
| Widget forecast and Antigravity | [Clean](review-widget/review-widget-clean.mp4) | [Guided](review-widget/review-widget-guided.mp4) | [SRT](review-widget/review-widget-captions.srt) |
| Setup and resume guidance | [Clean](review-setup/resume-guidance-clean.mp4) | [Guided](review-setup/resume-guidance-guided.mp4) | [SRT](review-setup/resume-guidance-guided.srt) |
| Pace badge correction | [Clean](review-badge/review-badge-clean.mp4) | [Guided](review-badge/review-badge-guided.mp4) | [SRT](review-badge/review-badge-captions.srt) |
| Claude expiry correction | [Clean](review-expiry/claude-expiry-change-clean.mp4) | [Guided](review-expiry/claude-expiry-change-guided.mp4) | [SRT](review-expiry/claude-expiry-change-guided.srt) |
| Antigravity alias reconciliation | [Clean](review-aliases/review-aliases-clean.mp4) | [Guided](review-aliases/review-aliases-guided.mp4) | [SRT](review-aliases/review-aliases-captions.srt) |
| Mac Antigravity | [Clean](review-mac-antigravity/review-mac-antigravity-clean.mp4) | [Guided](review-mac-antigravity/review-mac-antigravity-guided.mp4) | [SRT](review-mac-antigravity/review-mac-antigravity-captions.srt) |
| Lock Screen widget settings | [Clean](review-lock-settings/review-lock-settings-clean.mp4) | [Guided](review-lock-settings/review-lock-settings-guided.mp4) | [SRT](review-lock-settings/review-lock-settings-captions.srt) |
| Mobile status and circular accessibility | [Clean](review-mobile-status/review-mobile-status-clean.mp4) | [Guided](review-mobile-status/review-mobile-status-guided.mp4) | [SRT](review-mobile-status/review-mobile-status-captions.srt) |
| Lock Screen widget headers | [Clean](review-lock-headers/review-lock-headers-clean.mp4) | [Guided](review-lock-headers/review-lock-headers-guided.mp4) | [SRT](review-lock-headers/review-lock-headers-captions.srt) |
| Snapshot value limits | [Clean](review-snapshot-range/review-snapshot-range-clean.mp4) | [Guided](review-snapshot-range/review-snapshot-range-guided.mp4) | [SRT](review-snapshot-range/review-snapshot-range-captions.srt) |
| Mac unknown readings | [Clean](review-mac-unknown/review-mac-unknown-clean.mp4) | [Guided](review-mac-unknown/review-mac-unknown-guided.mp4) | [SRT](review-mac-unknown/review-mac-unknown-captions.srt) |
| Mac per-window alert decisions | [Clean](review-window-alerts/review-window-alerts-clean.mp4) | [Guided](review-window-alerts/review-window-alerts-guided.mp4) | [SRT](review-window-alerts/review-window-alerts-captions.srt) |
| Mac alerts (superseded intermediate evidence) | [Clean](review-mac-alerts/review-mac-alerts-clean.mp4) | [Guided](review-mac-alerts/review-mac-alerts-guided.mp4) | [SRT](review-mac-alerts/review-mac-alerts-captions.srt) |
| Claude reset credits | [Clean](claude/claude-reset-recording-clean.mp4) | [Guided](claude/claude-reset-recording-guided.mp4) | [SRT](claude/claude-reset-recording-guided.srt) |
| Mac onboarding | [Clean](onboarding/onboarding-before-after-clean.mp4) | [Guided](onboarding/onboarding-before-after-guided.mp4) | [SRT](onboarding/onboarding-before-after-guided.srt) |
| iPhone and widgets | [Clean](mobile-final/mobile-reset-demo-clean.mp4) | [Guided](mobile-final/mobile-reset-demo-guided.mp4) | [SRT](mobile-final/mobile-reset-demo-captions.srt) |
| Developer widget preview (isolated work) | [Clean](preview/widget-preview-demo-clean.mp4) | [Guided](preview/widget-preview-demo-guided.mp4) | [SRT](preview/widget-preview-demo-guided.srt) |

## Additional captures

- [claude/claude-attempt-after-dark.png](claude/claude-attempt-after-dark.png)
- [claude/claude-attempt-after-light.png](claude/claude-attempt-after-light.png)
- [claude/claude-correct-after-dark.png](claude/claude-correct-after-dark.png)
- [claude/claude-correct-after-light.png](claude/claude-correct-after-light.png)
- [mobile-final/mobile-corrections/detailed-bars-closeup-pair.png](mobile-final/mobile-corrections/detailed-bars-closeup-pair.png)
- [review-aliases/review-aliases-before-after.png](review-aliases/review-aliases-before-after.png)
- [review-badge/review-badge-before-after.png](review-badge/review-badge-before-after.png)
- [review-local-json/alerts-before-after.png](review-local-json/alerts-before-after.png)
- [review-local-json/alerts-custom-session-before-after.png](review-local-json/alerts-custom-session-before-after.png)
- [review-local-json/alerts-custom-weekly-before-after.png](review-local-json/alerts-custom-weekly-before-after.png)
- [review-local-json/alerts-gemini-session-before-after.png](review-local-json/alerts-gemini-session-before-after.png)
- [review-local-json/alerts-gemini-weekly-before-after.png](review-local-json/alerts-gemini-weekly-before-after.png)
- [review-lock-headers/review-lock-headers-before-after.png](review-lock-headers/review-lock-headers-before-after.png)
- [review-lock-settings/review-lock-settings-before-after.png](review-lock-settings/review-lock-settings-before-after.png)
- [review-mac-alerts/review-mac-alerts-before-after-light.png](review-mac-alerts/review-mac-alerts-before-after-light.png)
- [review-mac-antigravity/review-mac-antigravity-before-after-dark.png](review-mac-antigravity/review-mac-antigravity-before-after-dark.png)
- [review-mac-antigravity/review-mac-antigravity-before-after-light.png](review-mac-antigravity/review-mac-antigravity-before-after-light.png)
- [review-mac-unknown/review-mac-unknown-before-after-dark.png](review-mac-unknown/review-mac-unknown-before-after-dark.png)
- [review-mac-unknown/review-mac-unknown-before-after-light.png](review-mac-unknown/review-mac-unknown-before-after-light.png)
- [review-mobile-status/review-mobile-status-before-after.png](review-mobile-status/review-mobile-status-before-after.png)
- [review-provider-inputs/alerts-before-after.png](review-provider-inputs/alerts-before-after.png)
- [review-provider-inputs/alerts-cursor-weekly-before-after.png](review-provider-inputs/alerts-cursor-weekly-before-after.png)
- [review-provider-inputs/alerts-gemini-session-before-after.png](review-provider-inputs/alerts-gemini-session-before-after.png)
- [review-provider-inputs/alerts-openrouter-session-before-after.png](review-provider-inputs/alerts-openrouter-session-before-after.png)
- [review-provider-inputs/alerts-windsurf-weekly-before-after.png](review-provider-inputs/alerts-windsurf-weekly-before-after.png)
- [review-snapshot-range/review-snapshot-range-before-after.png](review-snapshot-range/review-snapshot-range-before-after.png)
- [review-window-alerts/review-window-alerts-before-after-light.png](review-window-alerts/review-window-alerts-before-after-light.png)
