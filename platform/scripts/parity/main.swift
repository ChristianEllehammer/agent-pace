import Foundation

let args = CommandLine.arguments
let mode = args.count > 1 ? args[1] : "decode"
let path = args.count > 2 ? args[2] : ""
let now = Date()

if mode == "decode" {
    let data = try Data(contentsOf: URL(fileURLWithPath: path))
    guard let snapshot = SnapshotStore.decodeNormalized(data: data, now: now) else {
        fputs("TS snapshot failed Swift decode\n", stderr)
        exit(1)
    }
    guard let codex = snapshot.quota(for: .codex), let claude = snapshot.quota(for: .claude, accountID: "claude-work") else {
        fputs("missing accounts\n", stderr)
        exit(1)
    }
    guard codex.session.leftPercent == 99, codex.weekly.leftPercent == 15,
          claude.accountLabel == "Work", claude.session.leftPercent == 42,
          snapshot.settings.showColumnHeaders == true,
          snapshot.settings.colorTheme == .semantic,
          snapshot.settings.disabledProviders == ["cursor"],
          snapshot.settings.paceSchedule == .workdays5 else {
        fputs("decoded values mismatch\n", stderr)
        exit(1)
    }
    let encoded = try SnapshotStore.encodeNormalized(snapshot)
    guard let again = SnapshotStore.decodeNormalized(data: encoded, now: now), again.quota(for: .codex)?.session.leftPercent == 99 else {
        fputs("Swift re-encode failed decode\n", stderr)
        exit(1)
    }
    print("SWIFT_DECODE_OK codex=\(codex.session.leftPercent)/\(codex.weekly.leftPercent) claudeWork=\(claude.session.leftPercent)/\(claude.weekly.leftPercent) theme=\(snapshot.settings.colorTheme.rawValue)")
} else if mode == "encode" {
    let generated = now
    var s = WidgetDisplaySettings.detailedPreset
    s.colorTheme = .brand
    s.use24HourClock = false
    s.paceSchedule = .workdays5
    let snap = PaceSnapshot(
        generatedAt: generated,
        providers: [
            "codex": ProviderQuota(
                provider: .codex,
                session: QuotaWindowMetrics(label: "Session", shortWindow: "5h", leftPercent: 88, timeLeftPercent: 75, resetsAt: now.addingTimeInterval(4 * 3600), windowMinutes: 300),
                weekly: QuotaWindowMetrics(label: "Weekly", shortWindow: "7d", leftPercent: 33, timeLeftPercent: 55, resetsAt: now.addingTimeInterval(5 * 86400), windowMinutes: 10080),
                updatedAt: generated
            ),
            "claude-team": ProviderQuota(
                provider: .claude,
                accountID: "claude-team",
                accountLabel: "Team",
                session: QuotaWindowMetrics(label: "Session", shortWindow: "5h", leftPercent: 61, timeLeftPercent: 50, resetsAt: now.addingTimeInterval(2 * 3600), windowMinutes: 300),
                weekly: QuotaWindowMetrics(label: "Weekly", shortWindow: "7d", leftPercent: 12, timeLeftPercent: 40, resetsAt: now.addingTimeInterval(3 * 86400), windowMinutes: 10080),
                updatedAt: generated
            ),
        ],
        isLiveData: true,
        settings: s
    )
    let encoded = try SnapshotStore.encodeNormalized(snap)
    try encoded.write(to: URL(fileURLWithPath: path))
    print("SWIFT_ENCODE_OK bytes=\(encoded.count)")
}
