# AgentPace Studio #19–21 evidence

Verified against `096f46fa1d49728bf77939a42517dd3a6f55ae61`. App captures are offscreen and use synthetic data.

## Cursor visibility after Clear

| Case | Labelled comparison | Original before | Original after | Clip | Captions |
| --- | --- | --- | --- | --- | --- |
| Turn off Cursor visibility and clear the only saved Gemini row during sync | [Pair](media/reset-integrated-096f46f/comparisons/visibility-after-clear.png) | [PNG](media/reset-integrated-096f46f/frames/visibility-after-clear-before.png) | [PNG](media/reset-integrated-096f46f/frames/visibility-after-clear-after.png) | [Video](media/reset-integrated-096f46f/bug-visibility-after-clear.mp4) | [SRT](media/reset-integrated-096f46f/bug-visibility-after-clear.srt) |

The helper saves Cursor 62% in both versions. The fix keeps visibility off, so the saved quota stays hidden and yields no alert candidate. Gemini stays cleared in either edit order. Both versions request a reload. The clip narrates matched readbacks from temporary files. No widget is reloaded and no alert is sent.

[Synthetic settings and eligibility results](media/reset-integrated-096f46f/visibility-after-clear-results.txt).

## Earlier case with Cursor visibility left on

| Case | Labelled comparison | Original before | Original after | Clip | Captions |
| --- | --- | --- | --- | --- | --- |
| Clear removes the only saved row while Cursor stays enabled | [Pair](media/reset-integrated-7f0463c/comparisons/last-saved-account.png) | [PNG](media/reset-integrated-7f0463c/frames/last-saved-account-before.png) | [PNG](media/reset-integrated-7f0463c/frames/last-saved-account-after.png) | [Video](media/reset-integrated-7f0463c/bug-last-saved-account.mp4) | [SRT](media/reset-integrated-7f0463c/bug-last-saved-account.srt) |

This earlier test leaves Cursor visibility enabled. Sync collects a fresh Cursor reading before Clear removes the only saved Gemini row. Gemini stays cleared in both versions. The fix saves Cursor 62%, returns Cursor for alert evaluation and requests a widget reload. The clip narrates matched readbacks from temporary files. No widget is reloaded and no alert is sent.

[Synthetic last-account results](media/reset-integrated-7f0463c/last-account-results.txt).

## Earlier edits during sync

The deleted-file example in the earlier Gemini Clear clip has no independent new reading. With that setup, the just-cleared file stays absent.

| Case | Labelled comparison | Original before | Original after | Clip | Captions |
| --- | --- | --- | --- | --- | --- |
| Codex display-name change during mixed sync | [Pair](media/reset-integrated-022bbb0/comparisons/rename-sync.png) | [PNG](media/reset-integrated-022bbb0/frames/rename-sync-before.png) | [PNG](media/reset-integrated-022bbb0/frames/rename-sync-after.png) | [Video](media/reset-integrated-022bbb0/bug-codex-rename.mp4) | [SRT](media/reset-integrated-022bbb0/bug-codex-rename.srt) |
| Gemini Clear during sync, with no fresh replacement in the deleted-file example | [Pair](media/reset-integrated-022bbb0/comparisons/clear-sync.png) | [PNG](media/reset-integrated-022bbb0/frames/clear-sync-before.png) | [PNG](media/reset-integrated-022bbb0/frames/clear-sync-after.png) | [Video](media/reset-integrated-022bbb0/bug-gemini-clear.mp4) | [SRT](media/reset-integrated-022bbb0/bug-gemini-clear.srt) |
| Settings save and an unrelated Cursor write | [Pair](media/reset-integrated-022bbb0/comparisons/other-edits.png) | [PNG](media/reset-integrated-022bbb0/frames/other-edits-before.png) | [PNG](media/reset-integrated-022bbb0/frames/other-edits-after.png) | [Video](media/reset-integrated-022bbb0/bug-settings-unrelated.mp4) | [SRT](media/reset-integrated-022bbb0/bug-settings-unrelated.srt) |

The clips narrate paired stills from the actual temporary-file tests. Alert eligibility is a test result. The tests exercise ordinary and forced publication without sending alerts or opening live UI.

[Synthetic concurrent-edit results](media/reset-integrated-022bbb0/concurrent-edit-results.txt).

## Background changes

| Case | Labelled comparison | Original before | Original after | Clip | Captions |
| --- | --- | --- | --- | --- | --- |
| Remove rejected Codex quota from the temporary file | [Pair](media/reset-integrated-cb39c77/comparisons/helper-file.png) | [PNG](media/reset-integrated-cb39c77/frames/helper-file-before.png) | [PNG](media/reset-integrated-cb39c77/frames/helper-file-after.png) | [Video](media/reset-integrated-cb39c77/bug-helper-publication.mp4) | [SRT](media/reset-integrated-cb39c77/bug-helper-publication.srt) |
| Recover within the same request | [Pair](media/reset-integrated-cb39c77/comparisons/recovery-collector.png) | [PNG](media/reset-integrated-cb39c77/frames/recovery-collector-before.png) | [PNG](media/reset-integrated-cb39c77/frames/recovery-collector-after.png) | [Video](media/reset-integrated-cb39c77/bug-same-request-recovery.mp4) | [SRT](media/reset-integrated-cb39c77/bug-same-request-recovery.srt) |

[Synthetic file and collector results](media/reset-integrated-cb39c77/background-results.txt) · [Copilot synthetic match](media/reset-integrated-cb39c77/frames/copilot-cache-match.png).

The helper clip shows a reload decision from the isolated publication operation. No host widget is rendered or reloaded. The same-request clip shows an injected direct result through the isolated Studio progress checks.

## Walkthroughs and clips

| Case | Video | Captions |
| --- | --- | --- |
| Codex restart with unreadable history | [Clip](media/reset-integrated-c7b1fd7/bug-unreadable-ledger.mp4) | [SRT](media/reset-integrated-c7b1fd7/bug-unreadable-ledger.srt) |
| N1 concurrent helper publication | [Clip](media/reset-integrated-c7b1fd7/bug-helper-conflict.mp4) | [SRT](media/reset-integrated-c7b1fd7/bug-helper-conflict.srt) |
| Saved menu list and detail, then fresh recovery | [Clip](media/reset-integrated-c7b1fd7/bug-saved-menu.mp4) | [SRT](media/reset-integrated-c7b1fd7/bug-saved-menu.srt) |
| Native numeric labels, Settings and menu setup previews | [Clip](media/reset-integrated-c7b1fd7/bug-numeric-preview.mp4) | [SRT](media/reset-integrated-c7b1fd7/bug-numeric-preview.srt) |
| Welcome sample label and live recovery | [Clip](media/reset-integrated-c7b1fd7/bug-welcome-sample.mp4) | [SRT](media/reset-integrated-c7b1fd7/bug-welcome-sample.srt) |
| Reset planning, clean | [Clean cut](media/reset-integrated-4142b20/reset-planning-clean.mp4) | |
| Reset planning, guided | [Guided cut](media/reset-integrated-4142b20/reset-planning-guided.mp4) | [SRT](media/reset-integrated-4142b20/reset-planning-guided.srt) |
| Copilot routine cache hit | [Clip](media/reset-integrated-020bd52/bug-copilot-cache.mp4) | [SRT](media/reset-integrated-020bd52/bug-copilot-cache.srt) |
| Copilot provider outage | [Clip](media/reset-integrated-020bd52/bug-copilot-outage.mp4) | [SRT](media/reset-integrated-020bd52/bug-copilot-outage.srt) |
| Gemini reading after Clear | [Clip](media/reset-integrated-020bd52/bug-gemini-drop-in.mp4) | [SRT](media/reset-integrated-020bd52/bug-gemini-drop-in.srt) |
| Codex restart after switching to Go | [Clip](media/reset-integrated-852ada1/bug-codex-restart.mp4) | [SRT](media/reset-integrated-852ada1/bug-codex-restart.srt) |
| Claude Session expires while Weekly is open | [Clip](media/reset-integrated-852ada1/bug-claude-session-expiry.mp4) | [SRT](media/reset-integrated-852ada1/bug-claude-session-expiry.srt) |
| Saved quota in Overview | [Clip](media/reset-integrated-4142b20/bug-stale-overview.mp4) | [SRT](media/reset-integrated-4142b20/bug-stale-overview.srt) |
| Two-account Pacing selection | [Clip](media/reset-integrated-4142b20/bug-selection-expiry.mp4) | [SRT](media/reset-integrated-4142b20/bug-selection-expiry.srt) |
| Go and Pro 200 reset advice | [Clip](media/reset-integrated-4142b20/bug-single-window-plans.mp4) | [SRT](media/reset-integrated-4142b20/bug-single-window-plans.srt) |
| Go expiry in the same Studio session | [Clip](media/reset-integrated-4142b20/bug-go-expiry.mp4) | [SRT](media/reset-integrated-4142b20/bug-go-expiry.srt) |
| Claude startup with a saved Weekly reading | [Clip](media/reset-integrated-4142b20/bug-claude-startup.mp4) | [SRT](media/reset-integrated-4142b20/bug-claude-startup.srt) |

The original clean and guided walkthroughs are preserved. Their current-state frames and those of the earlier short clips were rechecked against this revision.

## Earlier app comparisons and originals

| Case | Labelled pair | Original before | Original after |
| --- | --- | --- | --- |
| Restart with unreadable Codex history | [Pair](media/reset-integrated-c7b1fd7/comparisons/codex-unreadable.png) | [PNG](media/reset-integrated-c7b1fd7/frames/codex-unreadable-before.png) | [PNG](media/reset-integrated-c7b1fd7/frames/codex-unreadable-after.png) |
| N1 concurrent helper publication | [Pair](media/reset-integrated-c7b1fd7/comparisons/helper-conflict.png) | [PNG](media/reset-integrated-c7b1fd7/frames/helper-conflict-before.png) | [PNG](media/reset-integrated-c7b1fd7/frames/helper-conflict-after.png) |
| Copilot routine cache hit, list, light | [Pair](media/reset-integrated-c7b1fd7/comparisons/reuse-list-light.png) | [PNG](media/reset-integrated-c7b1fd7/frames/menu-before/reuse-list-light.png) | [PNG](media/reset-integrated-c7b1fd7/frames/popover-after/reuse-list-light.png) |
| Copilot routine cache hit, list, dark | [Pair](media/reset-integrated-c7b1fd7/comparisons/reuse-list-dark.png) | [PNG](media/reset-integrated-c7b1fd7/frames/menu-before/reuse-list-dark.png) | [PNG](media/reset-integrated-c7b1fd7/frames/popover-after/reuse-list-dark.png) |
| Copilot routine cache hit, detail, light | [Pair](media/reset-integrated-c7b1fd7/comparisons/reuse-detail-light.png) | [PNG](media/reset-integrated-c7b1fd7/frames/menu-before/reuse-detail-light.png) | [PNG](media/reset-integrated-c7b1fd7/frames/popover-after/reuse-detail-light.png) |
| Copilot routine cache hit, detail, dark | [Pair](media/reset-integrated-c7b1fd7/comparisons/reuse-detail-dark.png) | [PNG](media/reset-integrated-c7b1fd7/frames/menu-before/reuse-detail-dark.png) | [PNG](media/reset-integrated-c7b1fd7/frames/popover-after/reuse-detail-dark.png) |
| Copilot provider unavailable, list, light | [Pair](media/reset-integrated-c7b1fd7/comparisons/outage-list-light.png) | [PNG](media/reset-integrated-c7b1fd7/frames/menu-before/outage-list-light.png) | [PNG](media/reset-integrated-c7b1fd7/frames/popover-after/outage-list-light.png) |
| Copilot provider unavailable, list, dark | [Pair](media/reset-integrated-c7b1fd7/comparisons/outage-list-dark.png) | [PNG](media/reset-integrated-c7b1fd7/frames/menu-before/outage-list-dark.png) | [PNG](media/reset-integrated-c7b1fd7/frames/popover-after/outage-list-dark.png) |
| Copilot provider unavailable, detail, light | [Pair](media/reset-integrated-c7b1fd7/comparisons/outage-detail-light.png) | [PNG](media/reset-integrated-c7b1fd7/frames/menu-before/outage-detail-light.png) | [PNG](media/reset-integrated-c7b1fd7/frames/popover-after/outage-detail-light.png) |
| Copilot provider unavailable, detail, dark | [Pair](media/reset-integrated-c7b1fd7/comparisons/outage-detail-dark.png) | [PNG](media/reset-integrated-c7b1fd7/frames/menu-before/outage-detail-dark.png) | [PNG](media/reset-integrated-c7b1fd7/frames/popover-after/outage-detail-dark.png) |
| Copilot fresh recovery, list, light | [Pair](media/reset-integrated-c7b1fd7/comparisons/recovery-list-light.png) | [PNG](media/reset-integrated-c7b1fd7/frames/menu-before/recovery-list-light.png) | [PNG](media/reset-integrated-c7b1fd7/frames/popover-after/recovery-list-light.png) |
| Copilot fresh recovery, list, dark | [Pair](media/reset-integrated-c7b1fd7/comparisons/recovery-list-dark.png) | [PNG](media/reset-integrated-c7b1fd7/frames/menu-before/recovery-list-dark.png) | [PNG](media/reset-integrated-c7b1fd7/frames/popover-after/recovery-list-dark.png) |
| Copilot fresh recovery, detail, light | [Pair](media/reset-integrated-c7b1fd7/comparisons/recovery-detail-light.png) | [PNG](media/reset-integrated-c7b1fd7/frames/menu-before/recovery-detail-light.png) | [PNG](media/reset-integrated-c7b1fd7/frames/popover-after/recovery-detail-light.png) |
| Copilot fresh recovery, detail, dark | [Pair](media/reset-integrated-c7b1fd7/comparisons/recovery-detail-dark.png) | [PNG](media/reset-integrated-c7b1fd7/frames/menu-before/recovery-detail-dark.png) | [PNG](media/reset-integrated-c7b1fd7/frames/popover-after/recovery-detail-dark.png) |
| Copilot saved after outage, compact, percent left, light | [Pair](media/reset-integrated-c7b1fd7/comparisons/outage-label-compact-left-light.png) | [PNG](media/reset-integrated-c7b1fd7/frames/menu-before/outage-label-compact-left-light.png) | [PNG](media/reset-integrated-c7b1fd7/frames/popover-after/outage-label-compact-left-light.png) |
| Claude expired Session, compact, percent left, light | [Pair](media/reset-integrated-c7b1fd7/comparisons/claude-expired-sibling-label-compact-left-light.png) | [PNG](media/reset-integrated-c7b1fd7/frames/menu-before/claude-expired-sibling-label-compact-left-light.png) | [PNG](media/reset-integrated-c7b1fd7/frames/popover-after/claude-expired-sibling-label-compact-left-light.png) |
| Copilot saved after outage, compact, percent used, light | [Pair](media/reset-integrated-c7b1fd7/comparisons/outage-label-compact-used-light.png) | [PNG](media/reset-integrated-c7b1fd7/frames/menu-before/outage-label-compact-used-light.png) | [PNG](media/reset-integrated-c7b1fd7/frames/popover-after/outage-label-compact-used-light.png) |
| Claude expired Session, compact, percent used, light | [Pair](media/reset-integrated-c7b1fd7/comparisons/claude-expired-sibling-label-compact-used-light.png) | [PNG](media/reset-integrated-c7b1fd7/frames/menu-before/claude-expired-sibling-label-compact-used-light.png) | [PNG](media/reset-integrated-c7b1fd7/frames/popover-after/claude-expired-sibling-label-compact-used-light.png) |
| Copilot saved after outage, stacked, percent left, light | [Pair](media/reset-integrated-c7b1fd7/comparisons/outage-label-stacked-left-light.png) | [PNG](media/reset-integrated-c7b1fd7/frames/menu-before/outage-label-stacked-left-light.png) | [PNG](media/reset-integrated-c7b1fd7/frames/popover-after/outage-label-stacked-left-light.png) |
| Claude expired Session, stacked, percent left, light | [Pair](media/reset-integrated-c7b1fd7/comparisons/claude-expired-sibling-label-stacked-left-light.png) | [PNG](media/reset-integrated-c7b1fd7/frames/menu-before/claude-expired-sibling-label-stacked-left-light.png) | [PNG](media/reset-integrated-c7b1fd7/frames/popover-after/claude-expired-sibling-label-stacked-left-light.png) |
| Copilot saved after outage, stacked, percent used, light | [Pair](media/reset-integrated-c7b1fd7/comparisons/outage-label-stacked-used-light.png) | [PNG](media/reset-integrated-c7b1fd7/frames/menu-before/outage-label-stacked-used-light.png) | [PNG](media/reset-integrated-c7b1fd7/frames/popover-after/outage-label-stacked-used-light.png) |
| Claude expired Session, stacked, percent used, light | [Pair](media/reset-integrated-c7b1fd7/comparisons/claude-expired-sibling-label-stacked-used-light.png) | [PNG](media/reset-integrated-c7b1fd7/frames/menu-before/claude-expired-sibling-label-stacked-used-light.png) | [PNG](media/reset-integrated-c7b1fd7/frames/popover-after/claude-expired-sibling-label-stacked-used-light.png) |
| Copilot saved after outage, compact, percent left, dark | [Pair](media/reset-integrated-c7b1fd7/comparisons/outage-label-compact-left-dark.png) | [PNG](media/reset-integrated-c7b1fd7/frames/menu-before/outage-label-compact-left-dark.png) | [PNG](media/reset-integrated-c7b1fd7/frames/popover-after/outage-label-compact-left-dark.png) |
| Claude expired Session, compact, percent left, dark | [Pair](media/reset-integrated-c7b1fd7/comparisons/claude-expired-sibling-label-compact-left-dark.png) | [PNG](media/reset-integrated-c7b1fd7/frames/menu-before/claude-expired-sibling-label-compact-left-dark.png) | [PNG](media/reset-integrated-c7b1fd7/frames/popover-after/claude-expired-sibling-label-compact-left-dark.png) |
| Copilot saved after outage, compact, percent used, dark | [Pair](media/reset-integrated-c7b1fd7/comparisons/outage-label-compact-used-dark.png) | [PNG](media/reset-integrated-c7b1fd7/frames/menu-before/outage-label-compact-used-dark.png) | [PNG](media/reset-integrated-c7b1fd7/frames/popover-after/outage-label-compact-used-dark.png) |
| Claude expired Session, compact, percent used, dark | [Pair](media/reset-integrated-c7b1fd7/comparisons/claude-expired-sibling-label-compact-used-dark.png) | [PNG](media/reset-integrated-c7b1fd7/frames/menu-before/claude-expired-sibling-label-compact-used-dark.png) | [PNG](media/reset-integrated-c7b1fd7/frames/popover-after/claude-expired-sibling-label-compact-used-dark.png) |
| Copilot saved after outage, stacked, percent left, dark | [Pair](media/reset-integrated-c7b1fd7/comparisons/outage-label-stacked-left-dark.png) | [PNG](media/reset-integrated-c7b1fd7/frames/menu-before/outage-label-stacked-left-dark.png) | [PNG](media/reset-integrated-c7b1fd7/frames/popover-after/outage-label-stacked-left-dark.png) |
| Claude expired Session, stacked, percent left, dark | [Pair](media/reset-integrated-c7b1fd7/comparisons/claude-expired-sibling-label-stacked-left-dark.png) | [PNG](media/reset-integrated-c7b1fd7/frames/menu-before/claude-expired-sibling-label-stacked-left-dark.png) | [PNG](media/reset-integrated-c7b1fd7/frames/popover-after/claude-expired-sibling-label-stacked-left-dark.png) |
| Copilot saved after outage, stacked, percent used, dark | [Pair](media/reset-integrated-c7b1fd7/comparisons/outage-label-stacked-used-dark.png) | [PNG](media/reset-integrated-c7b1fd7/frames/menu-before/outage-label-stacked-used-dark.png) | [PNG](media/reset-integrated-c7b1fd7/frames/popover-after/outage-label-stacked-used-dark.png) |
| Claude expired Session, stacked, percent used, dark | [Pair](media/reset-integrated-c7b1fd7/comparisons/claude-expired-sibling-label-stacked-used-dark.png) | [PNG](media/reset-integrated-c7b1fd7/frames/menu-before/claude-expired-sibling-label-stacked-used-dark.png) | [PNG](media/reset-integrated-c7b1fd7/frames/popover-after/claude-expired-sibling-label-stacked-used-dark.png) |
| Claude current Weekly, expired Session | [Pair](media/reset-integrated-c7b1fd7/comparisons/claude-fresh-week-label-compact-left-light.png) | [PNG](media/reset-integrated-c7b1fd7/frames/menu-before/claude-fresh-week-label-compact-left-light.png) | [PNG](media/reset-integrated-c7b1fd7/frames/popover-after/claude-fresh-week-label-compact-left-light.png) |
| Claude recovery with both windows current | [Pair](media/reset-integrated-c7b1fd7/comparisons/claude-recovery-label-stacked-used-dark.png) | [PNG](media/reset-integrated-c7b1fd7/frames/menu-before/claude-recovery-label-stacked-used-dark.png) | [PNG](media/reset-integrated-c7b1fd7/frames/popover-after/claude-recovery-label-stacked-used-dark.png) |
| Saved numeric preview, settings | [Pair](media/reset-integrated-c7b1fd7/comparisons/outage-preview-settings.png) | [PNG](media/reset-integrated-c7b1fd7/frames/menu-before/outage-preview-settings.png) | [PNG](media/reset-integrated-c7b1fd7/frames/popover-after/outage-preview-settings.png) |
| Saved numeric preview, onboarding | [Pair](media/reset-integrated-c7b1fd7/comparisons/outage-preview-onboarding.png) | [PNG](media/reset-integrated-c7b1fd7/frames/menu-before/outage-preview-onboarding.png) | [PNG](media/reset-integrated-c7b1fd7/frames/popover-after/outage-preview-onboarding.png) |
| Saved numeric preview, export light | [Pair](media/reset-integrated-c7b1fd7/comparisons/outage-preview-export-light.png) | [PNG](media/reset-integrated-c7b1fd7/frames/menu-before/outage-preview-export-light.png) | [PNG](media/reset-integrated-c7b1fd7/frames/popover-after/outage-preview-export-light.png) |
| Saved numeric preview, export dark | [Pair](media/reset-integrated-c7b1fd7/comparisons/outage-preview-export-dark.png) | [PNG](media/reset-integrated-c7b1fd7/frames/menu-before/outage-preview-export-dark.png) | [PNG](media/reset-integrated-c7b1fd7/frames/popover-after/outage-preview-export-dark.png) |
| Welcome sample label from original | [Pair](media/reset-integrated-c7b1fd7/comparisons/welcome-original-to-final.png) | [PNG](media/reset-integrated-c7b1fd7/frames/welcome-before/welcome-original-to-final.png) | [PNG](media/reset-integrated-c7b1fd7/frames/welcome-after/outage-440.png) |
| Welcome sample label at 440 points | [Pair](media/reset-integrated-c7b1fd7/comparisons/welcome-outage-440.png) | [PNG](media/reset-integrated-c7b1fd7/frames/welcome-before/welcome-outage-440.png) | [PNG](media/reset-integrated-c7b1fd7/frames/welcome-after/outage-440.png) |
| Welcome sample label at 384 points | [Pair](media/reset-integrated-c7b1fd7/comparisons/welcome-outage-384.png) | [PNG](media/reset-integrated-c7b1fd7/frames/welcome-before/welcome-outage-384.png) | [PNG](media/reset-integrated-c7b1fd7/frames/welcome-after/outage-384.png) |
| Welcome sample with no quota | [Pair](media/reset-integrated-c7b1fd7/comparisons/welcome-no-data.png) | [PNG](media/reset-integrated-c7b1fd7/frames/welcome-before/welcome-no-data.png) | [PNG](media/reset-integrated-c7b1fd7/frames/welcome-after/no-data-440.png) |
| Welcome sample with expired Session | [Pair](media/reset-integrated-c7b1fd7/comparisons/welcome-expired.png) | [PNG](media/reset-integrated-c7b1fd7/frames/welcome-before/welcome-expired.png) | [PNG](media/reset-integrated-c7b1fd7/frames/welcome-after/expired-440.png) |
| Welcome with the recovered live reading | [Pair](media/reset-integrated-c7b1fd7/comparisons/welcome-live.png) | [PNG](media/reset-integrated-c7b1fd7/frames/welcome-before/welcome-live.png) | [PNG](media/reset-integrated-c7b1fd7/frames/welcome-after/live-440.png) |
| Copilot routine cache hit | [Pair](media/reset-integrated-020bd52/comparisons/copilot-cache.png) | [PNG](media/reset-integrated-020bd52/frames/copilot-cache-before.png) | [PNG](media/reset-integrated-020bd52/frames/copilot-cache-after.png) |
| Copilot provider outage | [Pair](media/reset-integrated-020bd52/comparisons/copilot-outage.png) | [PNG](media/reset-integrated-020bd52/frames/copilot-outage-before.png) | [PNG](media/reset-integrated-020bd52/frames/copilot-outage-after.png) |
| Gemini reading after Clear | [Pair](media/reset-integrated-020bd52/comparisons/gemini-drop-in.png) | [PNG](media/reset-integrated-020bd52/frames/gemini-drop-in-before.png) | [PNG](media/reset-integrated-020bd52/frames/gemini-drop-in-after.png) |
| Claude startup with a saved Weekly reading | [Pair](media/reset-integrated-852ada1/comparisons/claude-11min.png) | [PNG](media/reset-integrated-852ada1/frames/claude-11min-before.png) | [PNG](media/reset-integrated-852ada1/frames/claude-11min-after.png) |
| Claude expired Session | [Pair](media/reset-integrated-852ada1/comparisons/claude-expired.png) | [PNG](media/reset-integrated-852ada1/frames/claude-expired-before.png) | [PNG](media/reset-integrated-852ada1/frames/claude-expired-after.png) |
| Codex restart after switching to Go | [Pair](media/reset-integrated-852ada1/comparisons/codex-reopen.png) | [PNG](media/reset-integrated-852ada1/frames/codex-reopen-before.png) | [PNG](media/reset-integrated-852ada1/frames/codex-reopen-after.png) |
| Go at eleven minutes, same process | [Pair](media/reset-integrated-852ada1/comparisons/go-11min.png) | [PNG](media/reset-integrated-852ada1/frames/go-11min-before.png) | [PNG](media/reset-integrated-852ada1/frames/go-11min-after.png) |
| Go at the switch | [Pair](media/reset-integrated-852ada1/comparisons/go-initial.png) | [PNG](media/reset-integrated-852ada1/frames/go-initial-before.png) | [PNG](media/reset-integrated-852ada1/frames/go-initial-after.png) |
| Go advice, 1210 dark | [Pair](media/reset-integrated-852ada1/comparisons/go-pacing-codex-1210-dark.png) | [PNG](media/reset-integrated-852ada1/frames/go-pacing-codex-1210-dark-before.png) | [PNG](media/reset-integrated-852ada1/frames/go-pacing-codex-1210-dark-after.png) |
| Go advice, 1210 light | [Pair](media/reset-integrated-852ada1/comparisons/go-pacing-codex-1210-light.png) | [PNG](media/reset-integrated-852ada1/frames/go-pacing-codex-1210-light-before.png) | [PNG](media/reset-integrated-852ada1/frames/go-pacing-codex-1210-light-after.png) |
| Go advice, 960 dark | [Pair](media/reset-integrated-852ada1/comparisons/go-pacing-codex-960-dark.png) | [PNG](media/reset-integrated-852ada1/frames/go-pacing-codex-960-dark-before.png) | [PNG](media/reset-integrated-852ada1/frames/go-pacing-codex-960-dark-after.png) |
| Go advice, 960 light | [Pair](media/reset-integrated-852ada1/comparisons/go-pacing-codex-960-light.png) | [PNG](media/reset-integrated-852ada1/frames/go-pacing-codex-960-light-before.png) | [PNG](media/reset-integrated-852ada1/frames/go-pacing-codex-960-light-after.png) |
| Pro 200 advice, 1210 dark | [Pair](media/reset-integrated-852ada1/comparisons/pro-weekly-pacing-codex-1210-dark.png) | [PNG](media/reset-integrated-852ada1/frames/pro-weekly-pacing-codex-1210-dark-before.png) | [PNG](media/reset-integrated-852ada1/frames/pro-weekly-pacing-codex-1210-dark-after.png) |
| Pro 200 advice, 1210 light | [Pair](media/reset-integrated-852ada1/comparisons/pro-weekly-pacing-codex-1210-light.png) | [PNG](media/reset-integrated-852ada1/frames/pro-weekly-pacing-codex-1210-light-before.png) | [PNG](media/reset-integrated-852ada1/frames/pro-weekly-pacing-codex-1210-light-after.png) |
| Pro 200 advice, 960 dark | [Pair](media/reset-integrated-852ada1/comparisons/pro-weekly-pacing-codex-960-dark.png) | [PNG](media/reset-integrated-852ada1/frames/pro-weekly-pacing-codex-960-dark-before.png) | [PNG](media/reset-integrated-852ada1/frames/pro-weekly-pacing-codex-960-dark-after.png) |
| Pro 200 advice, 960 light | [Pair](media/reset-integrated-852ada1/comparisons/pro-weekly-pacing-codex-960-light.png) | [PNG](media/reset-integrated-852ada1/frames/pro-weekly-pacing-codex-960-light-before.png) | [PNG](media/reset-integrated-852ada1/frames/pro-weekly-pacing-codex-960-light-after.png) |
| Pro 200 at eleven minutes, same process | [Pair](media/reset-integrated-852ada1/comparisons/pro200-11min.png) | [PNG](media/reset-integrated-852ada1/frames/pro200-11min-before.png) | [PNG](media/reset-integrated-852ada1/frames/pro200-11min-after.png) |
| Pro 200 at the switch | [Pair](media/reset-integrated-852ada1/comparisons/pro200-initial.png) | [PNG](media/reset-integrated-852ada1/frames/pro200-initial-before.png) | [PNG](media/reset-integrated-852ada1/frames/pro200-initial-after.png) |
| Account selection at expiry, dark | [Pair](media/reset-integrated-852ada1/comparisons/selection-expired-dark.png) | [PNG](media/reset-integrated-852ada1/frames/selection-original-expired-dark.png) | [PNG](media/reset-integrated-852ada1/frames/selection-fixed-expired-dark.png) |
| Account selection at expiry, light | [Pair](media/reset-integrated-852ada1/comparisons/selection-expired-light.png) | [PNG](media/reset-integrated-852ada1/frames/selection-original-expired-light.png) | [PNG](media/reset-integrated-852ada1/frames/selection-fixed-expired-light.png) |
| Saved Overview reading, narrow dark | [Pair](media/reset-integrated-852ada1/comparisons/stale-overview-narrow-dark.png) | [PNG](media/reset-integrated-852ada1/frames/stale-overview-before-narrow-dark.png) | [PNG](media/reset-integrated-852ada1/frames/stale-overview-after-narrow-dark.png) |
| Saved Overview reading, narrow light | [Pair](media/reset-integrated-852ada1/comparisons/stale-overview-narrow-light.png) | [PNG](media/reset-integrated-852ada1/frames/stale-overview-before-narrow-light.png) | [PNG](media/reset-integrated-852ada1/frames/stale-overview-after-narrow-light.png) |
| Saved Overview reading, regular dark | [Pair](media/reset-integrated-852ada1/comparisons/stale-overview-regular-dark.png) | [PNG](media/reset-integrated-852ada1/frames/stale-overview-before-regular-dark.png) | [PNG](media/reset-integrated-852ada1/frames/stale-overview-after-regular-dark.png) |
| Saved Overview reading, regular light | [Pair](media/reset-integrated-852ada1/comparisons/stale-overview-regular-light.png) | [PNG](media/reset-integrated-852ada1/frames/stale-overview-before-regular-light.png) | [PNG](media/reset-integrated-852ada1/frames/stale-overview-after-regular-light.png) |

The [isolated N1 file result](media/reset-integrated-c7b1fd7/n1-file-result.txt) records 57% saved in Studio and the newer 56% on disk. The earlier cases keep their original capture labels.
