// Build with Shared/{SnapshotModel,SnapshotStore,StandaloneFetchers}.swift.
import Foundation

@main
enum QuotaRolloutTest {
    static func main() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let sessions = root.appendingPathComponent("sessions")
        try FileManager.default.createDirectory(at: sessions, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let log = sessions.appendingPathComponent("synthetic.jsonl")
        let formatter = ISO8601DateFormatter()
        let now = formatter.date(from: "2026-12-29T20:00:00Z")!
        let account = ProviderAccount(id: "codex-test", provider: .codex, label: "Synthetic",
                                      configDirectory: root.path)

        func read(timestamp: String?, used: Double? = 90, maxAge: TimeInterval? = nil) throws -> ProviderQuota? {
            var event: [String: Any] = [
                "payload": ["rate_limits": ["primary": [
                    "used_percent": used.map { $0 as Any } ?? NSNull(), "window_minutes": 300,
                    "resets_at": now.addingTimeInterval(1800).timeIntervalSince1970,
                ], "secondary": ["used_percent": 20, "window_minutes": 10080,
                                  "resets_at": now.addingTimeInterval(3600).timeIntervalSince1970]]],
            ]
            event["timestamp"] = timestamp
            let line = try JSONSerialization.data(withJSONObject: event)
            try (line + Data("\n{\"timestamp\":\"2026-12-29T20:00:00Z\",\"payload\":{}}\n".utf8))
                .write(to: log)
            // A newer non-quota write must not become the quota observation time.
            try FileManager.default.setAttributes([.modificationDate: now], ofItemAtPath: log.path)
            return StandaloneQuotaFetcher.parseLatestCodexSessionLog(now: now, account: account, maxAgeSeconds: maxAge)
        }

        for timestamp in ["2026-12-29T19:58:00Z", "2026-12-29T19:58:00.125Z", "2026-12-29T20:58:00+01:00"] {
            let quota = try read(timestamp: timestamp)
            precondition(quota?.session.leftPercent == 10)
            precondition(quota?.updatedAt.map { (119...120).contains(now.timeIntervalSince($0)) } == true)
        }
        let boundary = try read(timestamp: "2026-12-29T19:45:00Z")
        precondition(boundary?.updatedAt == now.addingTimeInterval(-900))
        for timestamp in [nil, "invalid", "2026-12-29T19:58:00Zjunk", "2026-12-29T19:44:59Z", "2026-12-29T20:00:01Z"] {
            let quota = try read(timestamp: timestamp)
            precondition(quota == nil)
        }
        let tooOldForFastPath = try read(timestamp: "2026-12-29T19:58:00Z", maxAge: 60)
        let badPercent = try read(timestamp: "2026-12-29T19:58:00Z", used: 101)
        precondition(tooOldForFastPath == nil && badPercent == nil)
        let partial = try read(timestamp: "2026-12-29T19:58:00Z", used: nil)
        precondition(partial?.session.resetsAt == nil && partial?.weekly.leftPercent == 80)
        let unconfigured = ProviderAccount(id: "codex-unconfigured", provider: .codex)
        precondition(StandaloneQuotaFetcher.parseLatestCodexSessionLog(now: now, account: unconfigured) == nil)
        let unavailable = await StandaloneQuotaFetcher.fetchCodex(account: unconfigured, preferences: FetchPreferences(), now: now)
        precondition(unavailable.quota == nil && unavailable.source == .unavailable)

        let dto = NormalizedSnapshotDTO(
            schemaVersion: 1, generatedAtEpoch: now.timeIntervalSince1970, settings: nil,
            providers: [.init(
                provider: "codex", accountId: nil, accountLabel: nil,
                session: .init(leftPercent: 10, resetsAtEpoch: now.timeIntervalSince1970 + 300, windowMinutes: 300),
                weekly: .init(leftPercent: 40, resetsAtEpoch: now.timeIntervalSince1970 + 3600, windowMinutes: 10080),
                updatedAtEpoch: now.timeIntervalSince1970
            )], customProviders: nil
        )
        let data = try JSONEncoder().encode(dto)
        guard let legacy = SnapshotStore.decodeNormalized(data: data, now: now),
              let reading = legacy.providers["codex"] else {
            preconditionFailure("Legacy snapshot should remain displayable")
        }
        precondition(reading.updatedAt == nil)
        let rewritten = try JSONDecoder().decode(NormalizedSnapshotDTO.self, from: SnapshotStore.encodeNormalized(legacy))
        precondition(rewritten.providers.first?.updatedAtEpoch == nil)
        print("Codex rollout timestamps and legacy snapshot rewrite tests passed.")
    }
}
