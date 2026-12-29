import Foundation

// Compile with the three Reset*.swift backend files, SnapshotModel.swift, SnapshotStore.swift
// and StandaloneFetchers.swift, using swiftc -parse-as-library -enable-bare-slash-regex.
// All provider replies are fixtures. The ledger lives in a temporary directory.
@main
struct ResetEvidenceTests {
    private static let time = Date(timeIntervalSince1970: 1_798_500_000)
    private static let codex = ProviderAccount.defaultAccount(for: .codex)
    private static let claude = ProviderAccount.defaultAccount(for: .claude)
    private static let key = ResetProfileKey(account: codex)!
    private static let sessionReset = time.addingTimeInterval(4 * 3600)
    private static let weeklyReset = time.addingTimeInterval(5 * 86_400)

    struct Failure: Error, CustomStringConvertible {
        let description: String
    }

    actor Reads {
        private(set) var count = 0
        func increment() { count += 1 }
    }

    static func main() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("AgentPace-ResetTests-\(UUID())")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: root) }

        try parseProviderEvidence()
        try observeRefillsAndSafeRates(store(root, "refills"))
        try observeScheduleAndGaps(store(root, "gaps"))
        try isolateScopes(store(root, "scope"))
        try handleExpiryAndManualEvidence(store(root, "expiry"))
        try await checkCachedQuotaAndConcurrency(store(root, "refresh"))
        try checkStorage(root)
        print("Reset evidence regressions passed")
    }

    private static func check(_ condition: Bool, _ message: String, line: Int = #line) throws {
        guard condition else { throw Failure(description: "Line \(line): \(message)") }
    }

    private static func store(_ root: URL, _ name: String) -> ResetHistoryStore {
        ResetHistoryStore(directory: root.appendingPathComponent(name))
    }

    private static func t(_ seconds: TimeInterval) -> Date { time.addingTimeInterval(seconds) }
    private static func epoch(_ date: Date) -> Int { Int(date.timeIntervalSince1970) }

    private static func credit(_ id: String, expiry: String = "null", granted: Date = time,
                               status: String = "available", type: String = "codexRateLimits") -> String {
        """
        {"id":"\(id)","resetType":"\(type)","status":"\(status)","grantedAt":\(epoch(granted)),"expiresAt":\(expiry),
         "title":"synthetic-private-title","description":"synthetic-private-description"}
        """.replacingOccurrences(of: "\n", with: "")
    }

    private static func reply(
        at now: Date, plan: String = "plus", accountID: String = "synthetic-provider-a", sessionLeft: Double = 60,
        weeklyLeft: Double? = 40, sessionDue: Date = sessionReset, weeklyDue: Date = weeklyReset,
        summary: String = "null", profile: ResetProfileKey = key
    ) -> ResetCodexReader.Reading {
        let weekly = weeklyLeft.map {
            #"{"usedPercent":\#(100 - $0),"windowDurationMins":10080,"resetsAt":\#(epoch(weeklyDue))}"#
        } ?? "null"
        let lines = [
            #"{"id":1,"result":{"ignored":"init"}}"#,
            #"{"method":"notification","params":{"rateLimitResetCredits":{"availableCount":99}}}"#,
            #"{"id": 2, "result":{"rateLimits":{"planType":"\#(plan)","primary":{"usedPercent":\#(100 - sessionLeft),"windowDurationMins":300,"resetsAt":\#(epoch(sessionDue))},"secondary":\#(weekly)},"accountId":"\#(accountID)","rateLimitResetCredits":\#(summary)}}"#
        ]
        return ResetCodexReader.decode(Data(lines.joined(separator: "\n").utf8), profile: profile, at: now)!
    }

    private static func summary(_ count: Int, _ details: String? = nil) -> String {
        #"{"availableCount":\#(count),"credits":\#(details.map { "[" + $0 + "]" } ?? "null")}"#
    }

    private static func evidence(_ store: ResetHistoryStore, at now: Date, account: ProviderAccount = codex,
                                 allowed: Bool = true) throws -> ResetAccountEvidence {
        try store.evidence(for: account, credentialUseAllowed: allowed, at: now)!
    }

    private static func parseProviderEvidence() throws {
        let request = String(decoding: ResetCodexReader.request, as: UTF8.self)
        let methods = request.split(separator: "\n").compactMap {
            (try? JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any])?["method"] as? String
        }
        try check(methods == ["initialize", "initialized", "account/rateLimits/read"], "Only the documented read goes on stdin")
        try check(ResetCodexReader.isReadReply(#"{"id": 2,"error":{"code":-1}}"#), "RPC errors terminate the read")
        try check(!ResetCodexReader.isReadReply(#"{"method":"update","params":{"id":2}}"#), "Nested notification ID is ignored")

        let missing = reply(at: time).credits
        try check(missing.availableCount == nil, "Absent credit summary is unavailable")
        let empty = reply(at: time, summary: summary(0, "")).credits
        try check(empty.availableCount == 0 && empty.detailCompleteness == .complete, "Explicit zero is confirmed")
        let countOnly = reply(at: time, summary: summary(4)).credits
        try check(countOnly.availableCount == 4 && countOnly.detailCompleteness == .unavailable, "Count survives null details")
        let capped = reply(at: time, summary: summary(4, credit("one"))).credits
        try check(capped.availableCount == 4 && capped.detailCompleteness == .partial && capped.details.count == 1, "Capped rows aren't a full count")
        try check(capped.details[0].coverage == .sessionAndWeekly && capped.details[0].expiry == .none, "Known coverage and explicit null expiry")

        let withoutExpiry = #"{"id":"unknown-expiry","resetType":"future","status":"available"}"#
        let rows = [credit("used", status: "redeemed"), credit("redeeming", status: "redeeming"),
                    credit("expired", expiry: String(epoch(t(-1)))), withoutExpiry, withoutExpiry, "{}"]
        let mixed = reply(at: time, summary: summary(7, rows.joined(separator: ","))).credits
        try check(mixed.availableCount == 7 && mixed.detailCompleteness == .partial, "Invalid rows cannot erase count")
        try check(mixed.availableDetails(at: time).count == 1, "Expired, unavailable and duplicate details excluded")
        try check(mixed.availableDetails(at: time)[0].coverage == .unknown
                  && mixed.availableDetails(at: time)[0].expiry == .unknown, "Missing expiry and unknown reset type preserved")

        let large = (0..<40).map { credit("detail-\($0)") }.joined(separator: ",")
        let bounded = reply(at: time, summary: summary(40, large)).credits
        try check(bounded.availableCount == 40 && bounded.details.count == 32 && bounded.detailCompleteness == .partial,
                  "Local detail cap preserves the provider count")
        let quotaFailure = #"{"id":2,"result":{"rateLimits":false,"rateLimitResetCredits":{"availableCount":2,"credits":3}}}"#
        let independent = ResetCodexReader.decode(Data(quotaFailure.utf8), profile: key, at: time)
        try check(independent?.limits == nil && independent?.credits.availableCount == 2, "Malformed quota and details cannot erase the credit count")
    }

    private static func observeRefillsAndSafeRates(_ store: ResetHistoryStore) throws {
        let first = reply(at: time, summary: summary(1, credit("credit-to-use")))
        try store.recordCodex(first, for: key, at: time)
        try check(try evidence(store, at: time).activeHistory?.history(at: time).isEmpty == true, "First import creates no past events")

        let before = reply(at: t(180), sessionLeft: 59, weeklyLeft: 39, summary: summary(1, credit("credit-to-use")))
        try store.recordCodex(before, for: key, at: t(180))
        let smallRefill = reply(at: t(360), sessionLeft: 61, weeklyLeft: 42, summary: summary(0, ""))
        try store.recordCodex(smallRefill, for: key, at: t(360))
        try store.recordCodex(smallRefill, for: key, at: t(360))
        try store.recordCodex(before, for: key, at: t(180))
        let inferred = try evidence(store, at: t(360)).activeHistory!
        let refills = inferred.history(at: t(360))
        try check(inferred.samples.count == 6 && refills.count == 2, "Repeated and stale syncs emit one observation per affected window")
        try check(refills.allSatisfy { $0.kind == .observedRefill && $0.from == t(180) && $0.through == t(360) },
                  "Small refill with unchanged weekly date is a bounded observation")
        try check(!refills.contains { $0.kind == .confirmedUse }, "Count decrease and missing credit do not prove use")
        let session = refills.first { $0.coverage == .session }!
        let action = UUID()
        for _ in 0..<2 {
            try store.confirm(in: first.scope, kind: .confirmedUse, id: action, coverage: .sessionAndWeekly,
                              from: t(300), through: t(300), creditID: first.credits.details[0].id,
                              observationID: session.id, now: t(360))
        }
        let automatic = reply(at: t(540), sessionLeft: 100, weeklyLeft: 42, summary: summary(0))
        try store.recordCodex(automatic, for: key, at: t(540))
        let observedAutomatic = try evidence(store, at: t(540)).activeHistory!.history(at: t(540))
            .first { $0.kind == .observedRefill && $0.from == t(360) }!
        try store.confirm(in: first.scope, kind: .providerRefill, id: UUID(), coverage: .session,
                          from: t(400), through: t(510), observationID: observedAutomatic.id, now: t(540))
        let final = try evidence(store, at: t(540)).activeHistory!
        try check(final.events.filter { $0.kind == .confirmedUse }.count == 1, "Explicit use is idempotent")
        try check(final.events.filter { $0.kind == .providerRefill }.count == 1, "Later automatic refill remains distinct")
        let rates = final.validUsageIntervals(for: .session)
        try check(rates.count == 1 && rates[0].percentagePointsPerHour == 20, "Safe rate excludes both refills")
        try check(final.events.contains { $0.kind == .observedRefill && $0.coverage == .weekly },
                  "Unconfirmed observations for another window remain available")

        let newGrant = reply(at: t(660), sessionLeft: 99, weeklyLeft: 41,
                             summary: summary(1, credit("new-synthetic", granted: t(600))))
        try store.recordCodex(newGrant, for: key, at: t(660))
        let grant = try evidence(store, at: t(660)).activeHistory!.events.first { $0.kind == .grant }
        try check(grant?.through == t(600) && grant?.source == .codexAppServer, "Provider grant is separate from allowance changes")
    }

    private static func observeScheduleAndGaps(_ store: ResetHistoryStore) throws {
        try store.recordCodex(reply(at: time, sessionDue: t(180)), for: key, at: time)
        try store.recordCodex(reply(at: t(200), sessionLeft: 100, sessionDue: t(180 + 18_000)), for: key, at: t(200))
        try store.recordCodex(reply(at: t(300), sessionLeft: 99, sessionDue: t(280 + 18_000)), for: key, at: t(300))
        try store.recordCodex(reply(at: t(2500), sessionLeft: 97, weeklyLeft: nil, sessionDue: t(280 + 18_000)), for: key, at: t(2500))
        try store.recordCodex(reply(at: t(2600), sessionLeft: 96, weeklyLeft: 32, sessionDue: t(280 + 18_000)), for: key, at: t(2600))
        let history = try evidence(store, at: t(2600)).activeHistory!
        try check(history.observationsBeganAt == time && history.samples.contains { $0.continuity == .gap }, "Coverage begins with the first reading and marks gaps")
        try check(history.events.count == 1 && history.events[0].kind == .scheduledRenewal, "Only the observed refill around the expected deadline is scheduled")
        let session = history.validUsageIntervals(for: .session)
        try check(session.count == 1 && session[0].start.observedAt == t(2500), "Timing changes and sleep do not contribute rates")
        try check(history.validUsageIntervals(for: .weekly).allSatisfy { $0.end.observedAt < t(2500) }, "Missing window breaks continuity")
    }

    private static func isolateScopes(_ store: ResetHistoryStore) throws {
        try store.recordCodex(reply(at: time), for: key, at: time)
        try store.recordCodex(reply(at: t(120), plan: "pro"), for: key, at: t(120))
        try store.recordCodex(reply(at: t(180), plan: "pro", accountID: "synthetic-provider-b"), for: key, at: t(180))
        try store.recordCodex(reply(at: t(240), sessionLeft: 100), for: key, at: t(240))
        let histories = try evidence(store, at: t(240))
        try check(histories.histories.count == 3 && histories.activeScope?.plan == .plus, "Account login and plan changes select separate histories")
        try check(histories.activeHistory!.validUsageIntervals(for: .session).isEmpty && histories.activeHistory!.events.isEmpty,
                  "Switching back cannot turn an observation across accounts into a rate or refill")

        let extra = ProviderAccount(id: "synthetic-profile-b", provider: .codex, label: "Synthetic", configDirectory: "/synthetic/codex")
        let extraKey = ResetProfileKey(account: extra)!
        try store.recordCodex(reply(at: t(240), profile: extraKey), for: extraKey, at: t(240))
        try check(try evidence(store, at: t(240), account: extra).histories.count == 1, "A configured second profile has its own ledger")
        let renamed = ProviderAccount(id: extra.id, provider: .codex, label: "Renamed", configDirectory: "/synthetic/codex")
        let moved = ProviderAccount(id: extra.id, provider: .codex, label: "Renamed", configDirectory: "/synthetic/different")
        try check(try evidence(store, at: t(240), account: renamed).histories.count == 1, "Renames preserve account scope")
        try check(try evidence(store, at: t(240), account: moved).histories.isEmpty, "A different config does not inherit evidence")

        let unknown = try evidence(store, at: time, account: claude)
        try check(unknown.providerCredits == .manualOnly, "Claude advertises manual-only credit access")
        let claudePlan = try store.configureClaudeAccount(claude, plan: .max, at: time)
        let claudeQuota = ProviderQuota(provider: .claude,
            session: .make(label: "Session", shortWindow: "5h", windowMinutes: 300, leftPercent: 70, resetsAt: sessionReset, now: time),
            weekly: .make(label: "Weekly", shortWindow: "7d", windowMinutes: 10080, leftPercent: 37, resetsAt: weeklyReset, now: time),
            updatedAt: time)
        for source in [ProviderDataSource.cached, .claudeLocalCache, .claudeLocalCache] {
            let result = ProviderFetchResult(provider: .claude, quota: claudeQuota, source: source, elapsedMs: 0, note: nil)
            try store.recordClaude(result, for: claude, at: t(10))
        }
        let claudeEvidence = try evidence(store, at: t(10), account: claude)
        try check(claudeEvidence.activeScope == claudePlan && claudeEvidence.activeHistory?.samples.count == 2,
                  "Only the fresh Claude status-line observation is recorded")
        let differentClaude = try store.configureClaudeAccount(claude, plan: .max, newLogin: true, at: t(20))
        try check(differentClaude != claudePlan && (try evidence(store, at: t(20), account: claude)).activeHistory == nil,
                  "Manually identifying a new Claude login separates same-plan observations")
    }

    private static func handleExpiryAndManualEvidence(_ store: ResetHistoryStore) throws {
        let initial = reply(at: time, summary: summary(2, credit("sleep-credit", expiry: String(epoch(t(120))))))
        try store.recordCodex(initial, for: key, at: time)
        let early = try evidence(store, at: t(60))
        try check(early.providerExpiry(at: t(60)) == .nearestKnown(t(120)), "Nearest known expiry is available for partial details")
        try check(early.providerCreditDetails(at: t(120)).isEmpty && early.providerExpiry(at: t(120)) == .unknown,
                  "Expiry at decision time filters details while unlisted credits stay unknown")
        let slept = try evidence(store, at: t(7200))
        try check(slept.providerCredits == .stale(initial.credits) && slept.providerCreditDetails(at: t(7200)).isEmpty,
                  "Waking after expiry never revives a stale credit")
        try check(slept.activeHistory?.history(at: t(7200)).map(\.kind) == [.expiration], "A known deadline is logged once after sleep")
        try store.recordCodex(reply(at: t(7200), summary: summary(0, "")), for: key, at: t(7200))
        let after = try evidence(store, at: t(7200))
        try check(after.providerExpiry(at: t(7200)) == .noneAvailable
                  && after.activeHistory?.history(at: t(7200)).filter { $0.kind == .expiration }.count == 1,
                  "Confirmed zero after expiry preserves the one deadline event")

        let scope = try store.configureClaudeAccount(claude, plan: .max20x, at: time)
        let id = UUID()
        for _ in 0..<2 {
            _ = try store.recordManualGrant(in: scope, id: id, coverage: .sessionAndFableWeekly, expiry: .deadline(t(900)),
                                            grantedAt: time, now: time)
        }
        let manual = try evidence(store, at: t(300), account: claude)
        try check(manual.manualCredits(at: t(300)).count == 1 && manual.activeHistory?.events.map(\.kind) == [.grant],
                  "Manual grant is idempotent and never implies a refill")
        try store.confirm(in: scope, kind: .confirmedUse, id: UUID(), coverage: .sessionAndFableWeekly,
                          from: t(300), through: t(300), creditID: id.uuidString, now: t(300))
        let used = try evidence(store, at: t(1000), account: claude)
        try check(used.manualCredits(at: t(1000)).isEmpty
                  && used.activeHistory?.history(at: t(1000)).map(\.kind) == [.confirmedUse, .grant],
                  "Confirmed manual use before the deadline does not expire again")
    }

    private static func checkCachedQuotaAndConcurrency(_ store: ResetHistoryStore) async throws {
        let reads = Reads()
        let reader: ResetHistoryStore.CodexRead = { _, now in
            await reads.increment()
            return reply(at: now, summary: summary(3))
        }
        let preferences = FetchPreferences()
        let cached = ProviderFetchResult(provider: .codex, quota: nil, source: .cached, elapsedMs: 0, note: nil)
        let fromLog = ProviderFetchResult(provider: .codex, quota: nil, source: .codexSessionLog, elapsedMs: 0, note: nil)
        try await withThrowingTaskGroup(of: Void.self) { group in
            for index in 0..<12 {
                group.addTask {
                    try await store.recordAfterQuotaRefresh(index.isMultiple(of: 2) ? cached : fromLog, for: codex,
                        preferences: preferences, at: time, force: false, readCodex: reader)
                    _ = try store.evidence(for: codex, credentialUseAllowed: true, at: time)
                }
            }
            try await group.waitForAll()
        }
        try check(await reads.count == 1, "Simultaneous cached or log paths claim a single independent Codex read")
        let snapshot = try evidence(store, at: time)
        try check(snapshot.providerCredits == .current(reply(at: time, summary: summary(3)).credits)
                  && snapshot.activeHistory?.samples.count == 2, "Cached quota can obtain fresh count and observed windows")
        try await store.recordAfterQuotaRefresh(cached, for: codex, preferences: FetchPreferences(disableKeychainAccess: true),
                                               at: t(400), force: true, readCodex: reader)
        try check(await reads.count == 1 && (try evidence(store, at: t(400), allowed: false)).providerCredits == .credentialAccessDisabled,
                  "Credential-free mode refuses the authenticated read")
        try await store.recordAfterQuotaRefresh(fromLog, for: codex, preferences: preferences,
                                               at: t(400), force: false, readCodex: { _, _ in nil })
        try check(try evidence(store, at: t(400)).providerCredits == .unavailable(checkedAt: t(400)), "Failure after a previously known count is unavailable")
    }

    private static func checkStorage(_ root: URL) throws {
        let directory = root.appendingPathComponent("storage")
        let file = directory.appendingPathComponent("ledger.json")
        let store = ResetHistoryStore(directory: directory)
        try store.recordCodex(reply(at: time, summary: summary(1, credit("synthetic-private-credit-id"))), for: key, at: time)
        let bytes = try String(contentsOf: file, encoding: .utf8)
        try check(!bytes.contains("synthetic-private") && !bytes.contains("synthetic-provider-a"),
                  "Only projected values and digests are serialized")
        let fileAttributes = try FileManager.default.attributesOfItem(atPath: file.path)
        let directoryAttributes = try FileManager.default.attributesOfItem(atPath: directory.path)
        try check(fileAttributes[.posixPermissions] as? Int == 0o600 && directoryAttributes[.posixPermissions] as? Int == 0o700,
                  "Ledger and directory are owner-only")
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: file.path)
        do {
            _ = try evidence(store, at: time)
            throw Failure(description: "Unsafe file permissions were accepted")
        } catch ResetHistoryError.untrustedStore {}
    }
}
