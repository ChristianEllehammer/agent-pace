import Foundation

// Run with Scripts/test-resets.sh. All provider replies are fixtures and the ledger is temporary.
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

    private final class ProgressLog: @unchecked Sendable {
        private let lock = NSLock()
        private var values: [ProviderFetchResult] = []

        func append(_ result: ProviderFetchResult) {
            lock.withLock { values.append(result) }
        }

        var readings: [ProviderFetchResult] { lock.withLock { values } }
    }

    static func main() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("AgentPace-ResetTests-\(UUID())")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: root) }

        try parseProviderEvidence()
        try checkAntigravityCLIWindows()
        try await fetchPartialCodex(root)
        try await checkLedgerFailuresDuringCollection(root)
        try observeRefillsAndSafeRates(store(root, "refills"))
        try observeScheduleAndGaps(store(root, "gaps"))
        try isolateScopes(store(root, "scope"))
        try isolateAnonymousCodex(store(root, "anonymous"))
        try await checkCodexWindows(root)
        try await checkCacheExclusions()
        try checkClaudeSourceBinding(root)
        try checkCopilotCacheMapping(root)
        try checkClaudeStatusLineWindows(root)
        try rejectStaleEditors(store(root, "stale-editor"))
        try handleExpiryAndManualEvidence(store(root, "expiry"))
        try assistClaudeGrantRecording(store(root, "claude-grants"))
        try checkClaudeGrantWithChangedDeadline(store(root, "claude-changed-deadline"))
        try checkClaudeGrantExpiryCombinations(root)
        try await checkCachedQuotaAndConcurrency(store(root, "refresh"))
        try checkStorage(root)
        try roundTripForecast(root)
        try preserveComparableHistory(store(root, "comparable"))
        print("Reset evidence regressions passed")
    }

    private static func check(_ condition: Bool, _ message: String, line: Int = #line) throws {
        guard condition else { throw Failure(description: "Line \(line): \(message)") }
    }

    private static func checkAntigravityCLIWindows() throws {
        let account = ProviderAccount.defaultAccount(for: .antigravity)
        let now = t(0)
        let sessionDue = now.addingTimeInterval(2 * 3600)
        let weeklyDue = now.addingTimeInterval(3 * 86_400)
        let sessionDate = ISO8601DateFormatter().string(from: sessionDue)
        let weeklyDate = ISO8601DateFormatter().string(from: weeklyDue)
        let session = #"{"window":"5h","remaining_fraction":0.25,"reset_time":"\#(sessionDate)"}"#
        let weekly = #"{"id":"gemini-weekly","remaining_fraction":0.4,"reset_time":"\#(weeklyDate)"}"#

        func group(_ name: String, _ rows: [String]) -> String {
            #"{"name":"\#(name)","buckets":[\#(rows.joined(separator: ","))]}"#
        }

        func quota(_ groups: [String]) throws -> ProviderQuota {
            let json = #"{"status":"ok","command":{"data":{"groups":[\#(groups.joined(separator: ","))]}}}"#
            guard let reading = StandaloneQuotaFetcher.parseAntigravityCLIUsage(Data(json.utf8), account: account, now: now)
            else { throw Failure(description: "A CLI read should survive with unknown windows") }
            let snapshot = PaceSnapshot(generatedAt: now, providers: [account.id: reading])
            let encoded = try SnapshotStore.encodeNormalized(snapshot)
            guard let decoded = SnapshotStore.decodeNormalized(data: encoded, now: now)?.providers[account.id]
            else { throw Failure(description: "Antigravity reading is missing from the normalized snapshot") }
            try check(decoded == reading, "Normalization must preserve Antigravity windows and timing")
            return decoded
        }

        func unknown(_ window: QuotaWindowMetrics) -> Bool {
            window.leftPercent == 100 && window.resetsAt == nil
        }

        let ambiguous = [
            #"{"window":"5h","id":"gemini-weekly","remaining_fraction":0.25,"reset_time":"\#(sessionDate)"}"#,
            #"{"window":"weekly","id":"gemini-5h","remaining_fraction":0,"reset_time":"\#(sessionDate)"}"#,
            #"{"id":"gemini-5h-weekly","remaining_fraction":0,"reset_time":"\#(sessionDate)"}"#,
            #"{"window":"monthly","id":"gemini-5h","remaining_fraction":0,"reset_time":"\#(sessionDate)"}"#,
            #"{"id":"gemini-15h-biweekly-5hour","remaining_fraction":0,"reset_time":"\#(sessionDate)"}"#
        ]
        for row in ambiguous {
            let alone = try quota([group("Gemini Models", [row])])
            try check(unknown(alone.session) && unknown(alone.weekly), "No window may use an ambiguous or unmatched identity")
            let independent = try quota([group("Gemini Models", [row, weekly])])
            try check(unknown(independent.session) && independent.weekly.leftPercent == 40
                      && independent.weekly.resetsAt == weeklyDue, "A distinct valid weekly row must survive")
        }

        let badFractions = ["", #","remaining_fraction":null"#, #","remaining_fraction":-0.1"#,
                            #","remaining_fraction":1.1"#, #","remaining_fraction":"0.25""#,
                            #","remaining_fraction":false"#, #","remaining_fraction":"NaN""#]
        for field in badFractions {
            let invalid = #"{"window":"5h","reset_time":"\#(sessionDate)"\#(field)}"#
            let reading = try quota([group("Gemini Models", [invalid, weekly])])
            try check(unknown(reading.session) && reading.weekly.resetsAt == weeklyDue,
                      "Missing or invalid fractions must lose their dates without erasing weekly usage")
        }

        let zero = #"{"window":" 5H ","id":"gemini_5h","remaining_fraction":0,"reset_time":"\#(sessionDate)"}"#
        let malformed = #"{"window":"5h","remaining_fraction":"invalid","reset_time":"\#(sessionDate)"}"#
        for second in [zero, malformed] {
            for rows in [[session, second], [second, session]] {
                let duplicate = try quota([group("Gemini Models", rows + [weekly])])
                try check(unknown(duplicate.session) && duplicate.weekly.resetsAt == weeklyDue,
                          "Duplicate session rows suppress that window regardless of row order or metric validity")
            }
        }
        let anotherWeekly = #"{"window":"weekly","remaining_fraction":0,"reset_time":"\#(weeklyDate)"}"#
        for rows in [[weekly, anotherWeekly], [anotherWeekly, weekly]] {
            let duplicate = try quota([group("Gemini Models", rows + [session])])
            try check(unknown(duplicate.weekly) && duplicate.session.resetsAt == sessionDue,
                      "Duplicate weekly rows suppress only weekly regardless of row order")
        }

        let confirmed = try quota([group("Other Models", [session]), group("Gemini Models", [zero, weekly])])
        try check(confirmed.session.leftPercent == 0 && confirmed.session.resetsAt == sessionDue
                  && confirmed.weekly.leftPercent == 40 && confirmed.weekly.resetsAt == weeklyDue,
                  "Agreeing markers preserve a real zero in the preferred Gemini group and an ID-only weekly row")
        let undated = #"{"id":"gemini/5h","remaining_fraction":0.25,"reset_time":false}"#
        let fallback = try quota([group("Other Models", [undated]), group("Another Group", [weekly])])
        try check(fallback.session.leftPercent == 25 && fallback.session.resetsAt == nil && unknown(fallback.weekly),
                  "Without Gemini, use the first group and preserve an ID-only valid fraction when its date is invalid")
        let full = #"{"window":"weekly","remaining_fraction":1,"reset_time":"\#(weeklyDate)"}"#
        let fullReading = try quota([group("Gemini Models", [session, full])])
        try check(fullReading.session.leftPercent == 25 && fullReading.session.resetsAt == sessionDue
                  && fullReading.weekly.leftPercent == 100 && fullReading.weekly.resetsAt == weeklyDue,
                  "Preserve explicit windows and a valid full fraction with its date")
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
        at now: Date, plan: String = "plus", accountID: String? = "synthetic-provider-a", sessionLeft: Double = 60,
        weeklyLeft: Double? = 40, sessionDue: Date = sessionReset, weeklyDue: Date = weeklyReset,
        summary: String = "null", profile: ResetProfileKey = key
    ) -> ResetCodexReader.Reading {
        let weekly = weeklyLeft.map {
            #"{"usedPercent":\#(100 - $0),"windowDurationMins":10080,"resetsAt":\#(epoch(weeklyDue))}"#
        } ?? "null"
        let accountField = accountID.map { #","accountId":"\#($0)""# } ?? ""
        let lines = [
            #"{"id":1,"result":{"ignored":"init"}}"#,
            #"{"method":"notification","params":{"rateLimitResetCredits":{"availableCount":99}}}"#,
            #"{"id": 2, "result":{"rateLimits":{"planType":"\#(plan)","primary":{"usedPercent":\#(100 - sessionLeft),"windowDurationMins":300,"resetsAt":\#(epoch(sessionDue))},"secondary":\#(weekly)}\#(accountField),"rateLimitResetCredits":\#(summary)}}"#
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

    private static func fetchPartialCodex(_ root: URL) async throws {
        let calendar = Calendar.current
        let dateParts = calendar.dateComponents([.year, .month, .day], from: time)
        let relative = String(format: "sessions/%04d/%02d/%02d", dateParts.year!, dateParts.month!, dateParts.day!)
        let defaultRoot = root.appendingPathComponent("codex-default")
        let secondaryRoot = root.appendingPathComponent("codex-secondary")
        let emptyRoot = root.appendingPathComponent("codex-empty")
        let extra = ProviderAccount(id: "synthetic-codex-extra", provider: .codex)
        let configured = ProviderAccount(id: extra.id, provider: .codex, configDirectory: secondaryRoot.path)
        let allowed = FetchPreferences()
        let noCredentials = FetchPreferences(disableKeychainAccess: true)
        let reads = Reads()

        func rollout(root: URL, primary: String, secondary: String, timestamp: String? = time.ISO8601Format(),
                     modified: Date = time, appendOtherEvent: Bool = false) throws {
            let folder = root.appendingPathComponent(relative)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let file = folder.appendingPathComponent("synthetic-rollout.jsonl")
            let eventTime = timestamp.map { #""timestamp":"\#($0)","# } ?? ""
            let quotaRow = #"{\#(eventTime)"payload":{"rate_limits":{"primary":\#(primary),"secondary":\#(secondary)}}}"#
            let otherRow = #"{"timestamp":"\#(modified.ISO8601Format())","type":"session_meta"}"#
            let text = appendOtherEvent ? quotaRow + "\n" + otherRow : quotaRow
            try Data(text.utf8).write(to: file)
            try FileManager.default.setAttributes([.modificationDate: modified], ofItemAtPath: file.path)
        }

        let session = #"{"used_percent":70,"window_minutes":300,"resets_at":\#(epoch(sessionReset))}"#
        let weekly = #"{"used_percent":0,"window_minutes":10080,"resets_at":\#(epoch(weeklyReset))}"#
        try rollout(root: defaultRoot, primary: session, secondary: weekly)
        try rollout(root: secondaryRoot, primary: "null", secondary: weekly)

        let completeRead: @Sendable (ProviderAccount, Date) async -> ResetCodexReader.Reading? = { account, date in
            await reads.increment()
            return reply(at: date, sessionLeft: 81, weeklyLeft: 100, profile: ResetProfileKey(account: account)!)
        }
        let unavailable = await StandaloneQuotaFetcher.fetchCodex(account: extra, preferences: allowed, now: time,
                                                                  defaultCodexRoot: defaultRoot, readAppServer: completeRead)
        let readsAfterUnconfigured = await reads.count
        try check(unavailable.quota == nil && unavailable.codexPartialQuota == nil && unavailable.source == .unavailable
                  && readsAfterUnconfigured == 0, "An unconfigured secondary account reads neither the default log nor the app-server")

        let previouslyLeaked = ProviderQuota(provider: .codex, accountID: extra.id, session:
            .make(label: "Session", shortWindow: "5h", windowMinutes: 300, leftPercent: 50, resetsAt: sessionReset, now: time),
            weekly: .make(label: "Weekly", shortWindow: "7d", windowMinutes: 10080, leftPercent: 80, resetsAt: weeklyReset, now: time),
            updatedAt: time)
        let previous = PaceSnapshot(generatedAt: time, providers: [extra.id: previouslyLeaked])
        let cached = await StandaloneQuotaFetcher.fetchOrReuse(account: extra, previous: previous, recentlyAttempted: true,
                                                             preferences: allowed, now: time) { _, _, _ in
            fatalError("Unconfigured secondary account reached native fetch")
        }
        try check(cached.quota == nil && cached.source == .unavailable, "Prior cached data does not bypass the config guard")

        let primary = await StandaloneQuotaFetcher.fetchCodex(account: codex, preferences: allowed, now: time,
                                                              defaultCodexRoot: defaultRoot, readAppServer: completeRead)
        let readsAfterDefault = await reads.count
        try check(primary.source == .codexSessionLog && primary.quota?.session.leftPercent == 30
                  && primary.quota?.weekly.leftPercent == 100 && readsAfterDefault == 0,
                  "A complete default rollout preserves genuine full quota and the fast path")

        let full = await StandaloneQuotaFetcher.fetchCodex(account: configured, preferences: allowed, now: time,
                                                           defaultCodexRoot: defaultRoot, readAppServer: completeRead)
        let readsAfterConfigured = await reads.count
        try check(full.source == .codexAppServer && full.quota?.session.leftPercent == 81 && full.codexPartialQuota == nil
                  && readsAfterConfigured == 1, "A fresh partial rollout allows a complete app-server read")

        let partialLog = await StandaloneQuotaFetcher.fetchCodex(account: configured, preferences: noCredentials, now: time,
                                                                 defaultCodexRoot: defaultRoot, readAppServer: completeRead)
        let readsAfterLog = await reads.count
        try check(partialLog.quota == nil && partialLog.codexPartialQuota?.session == nil
                  && partialLog.codexPartialQuota?.weekly?.leftPercent == 100
                  && partialLog.codexPartialQuota?.profile == ResetProfileKey(account: configured)
                  && partialLog.codexPartialQuota?.source == .codexSessionLog && readsAfterLog == 1,
                  "A partial rollout preserves the valid window and its profile privately in Studio")

        let invalidAppServer: @Sendable (ProviderAccount, Date) async -> ResetCodexReader.Reading? = { account, date in
            let row = #"{"id":2,"result":{"rateLimits":{"primary":{"usedPercent":"invalid","windowDurationMins":300,"resetsAt":\#(epoch(sessionReset))},"secondary":{"usedPercent":0,"windowDurationMins":10080}}}}"#
            return ResetCodexReader.decode(Data(row.utf8), profile: ResetProfileKey(account: account)!, at: date)
        }
        let partialServer = await StandaloneQuotaFetcher.fetchCodex(account: codex, preferences: allowed, now: time,
                                                                    defaultCodexRoot: emptyRoot, readAppServer: invalidAppServer)
        try check(partialServer.quota == nil && partialServer.codexPartialQuota?.session == nil
                  && partialServer.codexPartialQuota?.weekly?.leftPercent == 100
                  && partialServer.codexPartialQuota?.weekly?.resetsAt == nil && partialServer.source == .codexAppServer,
                  "Malformed app-server usage does not discard the sibling, invent a date, or enter the full snapshot")

        let invalidRollout = #"{"used_percent":-1,"window_minutes":300,"resets_at":\#(epoch(sessionReset))}"#
        try rollout(root: secondaryRoot, primary: invalidRollout, secondary: weekly)
        let outOfRange = await StandaloneQuotaFetcher.fetchCodex(account: configured, preferences: noCredentials, now: time,
                                                                 defaultCodexRoot: defaultRoot, readAppServer: completeRead)
        try check(outOfRange.quota == nil && outOfRange.codexPartialQuota?.session == nil
                  && outOfRange.codexPartialQuota?.weekly?.leftPercent == 100,
                  "Out-of-range rollout usage is unavailable, rather than a manufactured full window")

        let missingDuration = #"{"used_percent":0,"resets_at":\#(epoch(sessionReset))}"#
        try rollout(root: secondaryRoot, primary: missingDuration, secondary: weekly)
        let incomplete = await StandaloneQuotaFetcher.fetchCodex(account: configured, preferences: noCredentials, now: time,
                                                                 defaultCodexRoot: defaultRoot, readAppServer: completeRead)
        try check(incomplete.quota == nil && incomplete.codexPartialQuota?.session == nil
                  && incomplete.codexPartialQuota?.weekly?.windowMinutes == 10080,
                  "A missing duration cannot fabricate a session or change the valid sibling")

        try rollout(root: defaultRoot, primary: session, secondary: weekly, timestamp: t(-300).ISO8601Format(), modified: t(-300))
        let olderFull = await StandaloneQuotaFetcher.fetchCodex(account: codex, preferences: allowed, now: time,
                                                               defaultCodexRoot: defaultRoot, readAppServer: invalidAppServer)
        try check(olderFull.source == .codexSessionLog && olderFull.quota?.updatedAt == t(-300)
                  && olderFull.codexPartialQuota?.observedAt == time && olderFull.codexPartialQuota?.source == .codexAppServer,
                  "A complete older rollout remains available while Studio receives the newer partial")

        let oldTime = t(-3600)
        try rollout(root: defaultRoot, primary: session, secondary: weekly, timestamp: oldTime.ISO8601Format(),
                    appendOtherEvent: true)
        let staleFull = await StandaloneQuotaFetcher.fetchCodex(account: codex, preferences: noCredentials, now: time,
                                                                defaultCodexRoot: defaultRoot, readAppServer: completeRead)
        let readsBeforeStaleFull = await reads.count
        let refreshedFull = await StandaloneQuotaFetcher.fetchCodex(account: codex, preferences: allowed, now: time,
                                                                    defaultCodexRoot: defaultRoot, readAppServer: completeRead)
        let readsAfterStaleFull = await reads.count
        try check(staleFull.quota?.updatedAt == oldTime && staleFull.quota?.staleAge(at: time) != nil,
                  "A complete old quota stays stale after a non-quota append")
        try check(refreshedFull.source == .codexAppServer && refreshedFull.quota?.updatedAt == time
                  && readsAfterStaleFull == readsBeforeStaleFull + 1,
                  "A freshly touched old complete rollout cannot bypass the app-server")

        try rollout(root: secondaryRoot, primary: "null", secondary: weekly, timestamp: oldTime.ISO8601Format(),
                    appendOtherEvent: true)
        let stalePartial = await StandaloneQuotaFetcher.fetchCodex(account: configured, preferences: noCredentials, now: time,
                                                                  defaultCodexRoot: defaultRoot, readAppServer: completeRead)
        let refreshedPartial = await StandaloneQuotaFetcher.fetchCodex(account: configured, preferences: allowed, now: time,
                                                                       defaultCodexRoot: defaultRoot, readAppServer: completeRead)
        let readsAfterStalePartial = await reads.count
        try check(stalePartial.quota == nil && stalePartial.codexPartialQuota?.observedAt == oldTime
                  && stalePartial.codexPartialQuota?.weekly?.leftPercent == 100,
                  "An old partial retains its real observation time and known window")
        try check(refreshedPartial.source == .codexAppServer && refreshedPartial.codexPartialQuota == nil
                  && readsAfterStalePartial == readsAfterStaleFull + 1,
                  "The app-server is tried when a recent append follows an old partial quota")

        let fractionalTime = t(-60).ISO8601Format().replacingOccurrences(of: "Z", with: ".125001Z")
        let readsBeforeFractional = await reads.count
        for primary in [session, "null"] {
            try rollout(root: defaultRoot, primary: primary, secondary: weekly, timestamp: fractionalTime, modified: t(-300))
            let preferences = primary == session ? allowed : noCredentials
            let observed = await StandaloneQuotaFetcher.fetchCodex(account: codex, preferences: preferences, now: time,
                                                                   defaultCodexRoot: defaultRoot, readAppServer: completeRead)
            let observedAt = observed.quota?.updatedAt ?? observed.codexPartialQuota?.observedAt
            try check(observed.source == .codexSessionLog
                      && (observedAt.map { abs($0.timeIntervalSince(t(-59.874999))) < 0.000001 } ?? false),
                      "A fresh quota preserves fractional event time independently of file modification time")
        }
        let readsAfterFractional = await reads.count
        try check(readsAfterFractional == readsBeforeFractional, "A fresh complete quota keeps the 120-second fast path")

        let nearFuture = time.ISO8601Format().replacingOccurrences(of: "Z", with: ".000100Z")
        for timestamp in [nil, "invalid-time", "2026-02-31T12:00:00Z", t(60).ISO8601Format(), nearFuture] {
            for primary in [session, "null"] {
                try rollout(root: defaultRoot, primary: primary, secondary: weekly, timestamp: timestamp,
                            appendOtherEvent: true)
                let rejected = await StandaloneQuotaFetcher.fetchCodex(account: codex, preferences: noCredentials, now: time,
                                                                       defaultCodexRoot: defaultRoot, readAppServer: completeRead)
                try check(rejected.quota == nil && rejected.codexPartialQuota == nil && rejected.source == .unavailable,
                          "Neither full nor partial quota can use a missing, invalid, or future event time")
            }
        }
        let afterInvalid = await StandaloneQuotaFetcher.fetchCodex(account: codex, preferences: allowed, now: time,
                                                                   defaultCodexRoot: defaultRoot, readAppServer: completeRead)
        let readsAfterInvalid = await reads.count
        try check(afterInvalid.source == .codexAppServer && readsAfterInvalid == readsAfterFractional + 1,
                  "An invalid rollout timestamp leaves the provider fallback available")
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
        try check(Set(histories.histories.map(\.scope.plan)) == [.plus, .pro] && histories.activeScope?.plan == .plus,
                  "Only the verified login's plan histories are visible after it returns")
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

    private static func isolateAnonymousCodex(_ store: ResetHistoryStore) throws {
        let first = reply(at: time, sessionLeft: 20, weeklyLeft: 20, summary: summary(1, credit("identified")))
        try store.recordCodex(first, for: key, at: time)
        _ = try store.recordManualGrant(in: first.scope, id: UUID(), coverage: .weekly, expiry: .none,
                                       grantedAt: time, now: time)
        for (date, id, count, left) in [(t(180), nil, 0, 20.0), (t(360), "   ", 2, 100.0), (t(540), "x y", 3, 70.0)] {
            let unidentified = reply(at: date, accountID: id, sessionLeft: left, weeklyLeft: left,
                                     summary: summary(count, credit("anonymous")))
            try check(unidentified.scope.providerAccountKey == nil, "Missing, blank and ambiguous IDs cannot establish identity")
            try store.recordCodex(unidentified, for: key, at: date)
            let current = try evidence(store, at: date)
            try check(current.activeScope == nil && current.histories.isEmpty && current.manualCredits(at: date).isEmpty,
                      "Anonymous replies cannot expose another login's history or manual grants")
            if case .current(let check) = current.providerCredits {
                try self.check(check.availableCount == count && check.details.isEmpty,
                               "Anonymous lookup preserves only the latest independently reported count")
            } else {
                throw Failure(description: "Anonymous count disappeared")
            }
        }
        try store.recordCodex(reply(at: t(480)), for: key, at: t(480))
        try check(try evidence(store, at: t(540)).activeScope == nil, "An older verified reply cannot override the latest anonymous read")

        do {
            try store.confirm(in: first.scope, kind: .confirmedUse, id: UUID(), coverage: .weekly,
                              from: t(550), through: t(550), now: t(550))
            throw Failure(description: "A stale editor confirmed use without a verified Codex login")
        } catch ResetHistoryError.scopeChanged {}
        do {
            let anonymousScope = ResetScope(profile: key, providerAccountKey: nil, plan: .unknown)
            _ = try store.recordManualGrant(in: anonymousScope, id: UUID(), coverage: .weekly,
                                            expiry: .none, grantedAt: t(550), now: t(550))
            throw Failure(description: "An anonymous editor created a Codex grant")
        } catch ResetHistoryError.scopeChanged {}

        let returned = reply(at: t(720), sessionLeft: 100, weeklyLeft: 100,
                             summary: summary(1, credit("newly-visible", granted: t(600))))
        try store.recordCodex(returned, for: key, at: t(720))
        let verified = try evidence(store, at: t(720))
        let history = verified.activeHistory!
        try check(verified.activeScope == first.scope && verified.manualCredits(at: t(720)).count == 1
                  && history.samples.count == 4 && history.events.map(\.kind) == [.grant],
                  "A verified return restores its own history without an inferred grant or refill across the gap")
        try check(history.validUsageIntervals(for: .weekly).isEmpty && history.samples.last?.continuity == .gap,
                  "No burn interval crosses an anonymous gap")
    }

    private static func checkCodexWindows(_ root: URL) async throws {
        let empty = root.appendingPathComponent("no-codex-rollouts")
        func window(_ used: Int, _ minutes: Int) -> String {
            #"{"usedPercent":\#(used),"windowDurationMins":\#(minutes),"resetsAt":\#(epoch(t(3600)))}"#
        }
        func read(plan: String, primary: String, secondary: String) -> ResetCodexReader.Reading {
            let row = #"{"id":2,"result":{"accountId":"synthetic-login","rateLimits":{"planType":"\#(plan)","primary":\#(primary),"secondary":\#(secondary)},"rateLimitResetCredits":{"availableCount":1,"credits":[\#(credit("window-credit"))]}}}"#
            return ResetCodexReader.decode(Data(row.utf8), profile: key, at: time)!
        }
        func fetched(_ reading: ResetCodexReader.Reading) async -> ProviderFetchResult {
            await StandaloneQuotaFetcher.fetchCodex(account: codex, preferences: FetchPreferences(),
                                                    now: time, defaultCodexRoot: empty) { _, _ in reading }
        }
        let pro = read(plan: "pro200", primary: window(100, 10080), secondary: "null")
        let weekly = await fetched(pro)
        try check(weekly.quota?.planWindowLayout == .weeklyOnly
                  && weekly.quota?.session.isUnknown == true
                  && weekly.quota?.weekly.leftPercent == 0
                  && weekly.codexPartialQuota == nil
                  && pro.quotaReadings.map(\.window) == [.weekly],
                  "An identified Pro 200 weekly primary belongs in Weekly across snapshots, Studio, and history")
        let go = read(plan: "go", primary: window(100, 43200), secondary: "null")
        let monthly = await fetched(go)
        try check(monthly.quota?.planWindowLayout == .sessionOnly
                  && monthly.quota?.session.label == "Monthly"
                  && monthly.quota?.session.windowMinutes == 43200
                  && monthly.quota?.weekly.isUnknown == true
                  && monthly.codexPartialQuota == nil
                  && go.quotaReadings.map(\.window) == [.monthly],
                  "An identified Go primary is Monthly, with no manufactured weekly counterpart")

        let reversed = await fetched(read(plan: "plus", primary: window(53, 10080), secondary: window(12, 300)))
        try check(reversed.quota?.session.leftPercent == 88 && reversed.quota?.weekly.leftPercent == 47
                  && reversed.codexPartialQuota == nil, "A reordered Plus pair retains both actual windows")
        let partial = await fetched(read(plan: "plus", primary: window(-5, 300), secondary: window(0, 10080)))
        try check(partial.quota == nil && partial.codexPartialQuota?.session == nil
                  && partial.codexPartialQuota?.weekly?.leftPercent == 100, "Malformed usage leaves a true Plus partial")
        let duplicate = await fetched(read(plan: "plus", primary: window(10, 10080), secondary: window(0, 10080)))
        try check(duplicate.quota == nil && duplicate.codexPartialQuota == nil,
                  "Two inputs for one window cannot produce an invented second window")
        let genericPro = read(plan: "pro", primary: window(100, 10080), secondary: "null")
        try check(genericPro.scope.plan == .pro && genericPro.credits.details.first?.coverage == .unknown,
                  "Window duration does not infer a Pro tier or its credit coverage")
    }

    private static func checkLedgerFailuresDuringCollection(_ root: URL) async throws {
        let codexHome = root.appendingPathComponent("ledger-test-codex", isDirectory: true)
        let sessions = codexHome.appendingPathComponent("sessions", isDirectory: true)
        try FileManager.default.createDirectory(at: sessions, withIntermediateDirectories: true)
        let rollout = #"{"timestamp":"\#(t(-300).ISO8601Format())","payload":{"rate_limits":{"primary":{"used_percent":30,"window_minutes":300,"resets_at":\#(epoch(sessionReset))},"secondary":{"used_percent":18,"window_minutes":10080,"resets_at":\#(epoch(weeklyReset))}}}}"#
        try Data(rollout.utf8).write(to: sessions.appendingPathComponent("older-plus.jsonl"))

        let emptyDirectory = root.appendingPathComponent("empty-ledger")
        try FileManager.default.createDirectory(at: emptyDirectory, withIntermediateDirectories: false,
                                                attributes: [.posixPermissions: 0o700])
        let empty = emptyDirectory.appendingPathComponent("ledger.json")
        try Data(#"{"version":1,"profiles":[]}"#.utf8).write(to: empty)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: empty.path)
        let firstRunStores = [store(root, "missing-ledger"), ResetHistoryStore(directory: emptyDirectory)]
        for emptyLedger in firstRunStores {
            try check(try emptyLedger.codexFullQuotaCutoff(for: key) == nil,
                      "Missing and valid empty first-run ledgers are readable without a cutoff")
            let first = await StandaloneQuotaFetcher.fetchCodex(account: codex, preferences: FetchPreferences(),
                now: time, defaultCodexRoot: codexHome, resetHistoryStore: emptyLedger) { _, _ in nil }
            try check(!first.codexHistoryReadFailed && first.source == .codexSessionLog && first.quota?.weekly.leftPercent == 82,
                      "Ordinary first-run behavior still accepts a valid rollout")
        }

        let directory = root.appendingPathComponent("second-read-ledger")
        let ledger = ResetHistoryStore(directory: directory)
        let file = directory.appendingPathComponent("ledger.json")
        let bad = Data("invalid synthetic ledger contents".utf8)
        try ledger.recordCodex(reply(at: t(-300)), for: key, at: t(-300))
        let valid = try Data(contentsOf: file)
        let old = await StandaloneQuotaFetcher.fetchCodex(account: codex, preferences: FetchPreferences(),
            now: time, defaultCodexRoot: codexHome, resetHistoryStore: ledger) { _, _ in nil }
        guard let oldQuota = old.quota else { throw Failure(description: "The older complete rollout is missing") }
        let gemini = ProviderAccount.defaultAccount(for: .gemini)
        let geminiQuota = ProviderQuota(provider: .gemini, session: oldQuota.session,
                                         weekly: oldQuota.weekly, updatedAt: time)
        let previous = PaceSnapshot(generatedAt: t(-5), providers: [codex.id: oldQuota, gemini.id: geminiQuota])

        let failed = await StandaloneQuotaFetcher.fetchCodex(account: codex, preferences: FetchPreferences(),
            now: time, defaultCodexRoot: codexHome, resetHistoryStore: ledger) { _, _ in
                try? bad.write(to: file)
                return nil
            }
        try check(try Data(contentsOf: file) == bad, "The synthetic app-server callback broke the second read")
        try check(failed.codexHistoryReadFailed && failed.source == .unavailable && failed.quota == nil,
                  "A later failed lookup blocks the older rollout even after a readable first lookup")

        try valid.write(to: file)
        let authorized = reply(at: time, weeklyLeft: 49)
        let direct = await StandaloneQuotaFetcher.fetchCodex(account: codex, preferences: FetchPreferences(),
            now: time, defaultCodexRoot: codexHome, resetHistoryStore: ledger) { _, _ in
                try? bad.write(to: file)
                return authorized
            }
        try check(try Data(contentsOf: file) == bad, "The successful synthetic reply also leaves a broken ledger")
        try check(direct.source == .codexAppServer && direct.quota?.weekly.leftPercent == 49,
                  "A current authorized response is usable after a failed second lookup")

        try valid.write(to: file)
        let progress = ProgressLog()
        let collected = await StandaloneQuotaFetcher.collectQuotaReadings(accounts: [codex, gemini], previous: previous,
            historyStore: ledger, preferences: FetchPreferences(), now: time, recentlyAttempted: true,
            fetch: { _, _, _ in fatalError("Both input rows should use the first cache lookup") },
            record: { result, account in
                if account.id == codex.id && result.source == .cached { try? bad.write(to: file) }
            }, onPartial: { progress.append($0) })
        let codexProgress = progress.readings.filter { $0.accountID == codex.id }
        let codexResult = collected.results.first { $0.accountID == codex.id }
        try check(try Data(contentsOf: file) == bad, "The post-fetch callback corrupted only the disposable ledger")
        try check(codexResult?.source == .unavailable && codexResult?.codexHistoryReadFailed == true
                  && codexResult?.quota == nil && !codexProgress.isEmpty
                  && codexProgress.allSatisfy { $0.quota == nil && $0.source == .unavailable }
                  && collected.quotas[codex.id] == nil && collected.quotas[gemini.id] == geminiQuota,
                  "Final ledger failure drops reused Codex quota from production progress, results and merge")

        let initiallyBroken = await StandaloneQuotaFetcher.collectQuotaReadings(accounts: [codex, gemini], previous: previous,
            historyStore: ledger, preferences: FetchPreferences(), now: time, recentlyAttempted: true,
            fetch: { account, prefs, date in
                guard account.id == codex.id else { fatalError("The unrelated Gemini row should still be reused") }
                return await StandaloneQuotaFetcher.fetchCodex(account: account, preferences: prefs, now: date,
                    defaultCodexRoot: codexHome, resetHistoryStore: ledger) { _, _ in authorized }
            })
        try check(initiallyBroken.results.first { $0.accountID == codex.id }?.source == .codexAppServer
                  && initiallyBroken.quotas[codex.id]?.weekly.leftPercent == 49
                  && initiallyBroken.quotas[gemini.id] == geminiQuota,
                  "An initially failed ledger check bypasses the stale shortcut and admits only the current direct read")

        try valid.write(to: file)
        let recovered = await StandaloneQuotaFetcher.collectQuotaReadings(accounts: [codex, gemini], previous: previous,
            historyStore: ledger, preferences: FetchPreferences(), now: time, recentlyAttempted: true,
            fetch: { _, _, _ in fatalError("The readable refresh should reuse its synthetic inputs") })
        try check(recovered.results.first { $0.accountID == codex.id }?.source == .cached
                  && recovered.quotas[codex.id]?.weekly.leftPercent == 82 && recovered.quotas[gemini.id] == geminiQuota,
                  "Restoring the same ledger makes ordinary reuse possible again on the next readable refresh")
    }

    private static func checkCacheExclusions() async throws {
        let old = ProviderAccount(id: "test-codex-work", provider: .codex, configDirectory: "/synthetic/original")
        let replacement = ProviderAccount(id: old.id, provider: .codex, configDirectory: "/synthetic/replacement")
        try check(ResetProfileKey(account: old) != ResetProfileKey(account: replacement), "A config edit changes the scoped profile")
        func quota(id: String, left: Double, date: Date) -> ProviderQuota {
            ProviderQuota(provider: .codex, accountID: id,
                          session: .make(label: "Session", shortWindow: "5h", windowMinutes: 300, leftPercent: left,
                                         resetsAt: sessionReset, now: time),
                          weekly: .make(label: "Weekly", shortWindow: "7d", windowMinutes: 10080, leftPercent: left,
                                        resetsAt: weeklyReset, now: time),
                          updatedAt: date)
        }
        let oldQuota = quota(id: old.id, left: 82, date: time)
        let saved = PaceSnapshot(generatedAt: time, providers: [old.id: oldQuota, codex.id: quota(id: codex.id, left: 60, date: time)])
        let fetched = quota(id: old.id, left: 12, date: t(-30))
        for recentlyAttempted in [true, false] {
            let result = await StandaloneQuotaFetcher.fetchOrReuse(account: replacement, previous: saved,
                recentlyAttempted: recentlyAttempted, preferences: FetchPreferences(), now: t(30), excludesCachedQuota: true) { _, _, _ in
                    ProviderFetchResult(provider: .codex, accountID: old.id, quota: fetched, source: .codexSessionLog,
                                        elapsedMs: 0, note: nil)
                }
            try check(result.source == .codexSessionLog, "Both ordinary and forced refresh paths read the replacement profile")
            let map = StandaloneQuotaFetcher.mergedQuotaReadings([result], previous: saved,
                configuredIDs: [old.id, codex.id], excludingCachedAccountIDs: [old.id], now: t(30))
            try check(map[old.id]?.weekly.leftPercent == 12 && map[codex.id]?.weekly.leftPercent == 60,
                      "The old ID's newer date cannot hide a valid replacement or disturb unchanged accounts")
        }
        let unavailable = StandaloneQuotaFetcher.mergedQuotaReadings([], previous: saved,
            configuredIDs: [old.id, codex.id], excludingCachedAccountIDs: [old.id], now: t(30))
        try check(unavailable[old.id] == nil && unavailable[codex.id]?.weekly.leftPercent == 60,
                  "Outage fallback skips only the old configuration")
    }

    private static func checkCopilotCacheMapping(_ root: URL) throws {
        let first = root.appendingPathComponent("copilot-config-first", isDirectory: true)
        let second = root.appendingPathComponent("copilot-config-second", isDirectory: true)
        let account = ProviderAccount(id: "copilot-work", provider: .copilot, label: "Work", configDirectory: first.path)
        let renamed = ProviderAccount(id: account.id, provider: .copilot, label: "Renamed", configDirectory: first.path)
        let remapped = ProviderAccount(id: account.id, provider: .copilot, configDirectory: second.path)
        let usesDefault = ProviderAccount(id: account.id, provider: .copilot)
        let differentAccount = ProviderAccount(id: "copilot-personal", provider: .copilot, configDirectory: first.path)
        let cached = StandaloneQuotaFetcher.copilotCacheKey(for: account)
        let matching = StandaloneQuotaFetcher.copilotCacheKey(for: renamed)
        try check(matching == cached && matching.matches(cached, fetchedAt: time, at: t(299)),
                  "An unchanged Copilot mapping remains cache-eligible before expiry")
        try check(!matching.matches(cached, fetchedAt: time, at: t(300))
                  && !matching.matches(cached, fetchedAt: time, at: t(301)),
                  "The five-minute Copilot cache stops matching at expiry")
        for candidate in [remapped, usesDefault, differentAccount] {
            let key = StandaloneQuotaFetcher.copilotCacheKey(for: candidate)
            try check(key != cached && !key.matches(cached, fetchedAt: time, at: t(1)),
                      "Different configuration paths, unset overrides and other accounts must not reuse a cache entry")
        }
        let defaultKey = StandaloneQuotaFetcher.copilotCacheKey(for: usesDefault)
        try check(defaultKey.matches(defaultKey, fetchedAt: time, at: t(299))
                  && !matching.matches(defaultKey, fetchedAt: time, at: t(1)),
                  "The default mapping matches itself without crossing into an explicit configuration")
        print("Copilot cache keys passed for remap, default override, account isolation, and five-minute expiry")
    }

    private static func checkClaudeSourceBinding(_ home: URL) throws {
        let override = home.appendingPathComponent("claude-profile")
        let custom = ProviderAccount(id: claude.id, provider: .claude, configDirectory: override.path)
        let unconfigured = ProviderAccount(id: "secondary-claude", provider: .claude)
        let primary = StandaloneQuotaFetcher.ClaudeSources(account: claude, homeDirectory: home)
        let scoped = StandaloneQuotaFetcher.ClaudeSources(account: custom, homeDirectory: home)
        let unavailable = StandaloneQuotaFetcher.ClaudeSources(account: unconfigured, homeDirectory: home)
        try check(primary.localCache == home.appendingPathComponent(".config/agentpace/claude-usage.json")
                  && primary.credentialFile == home.appendingPathComponent(".claude/.credentials.json")
                  && primary.permitsPrimaryKeychain, "The ordinary primary keeps its existing Claude sources")
        try check(scoped.localCache == override.appendingPathComponent("agentpace/claude-usage.json")
                  && scoped.credentialFile == override.appendingPathComponent(".credentials.json")
                  && !scoped.permitsPrimaryKeychain, "A custom primary resolves only its existing scoped Claude files")
        try check(unavailable.localCache == nil && unavailable.credentialFile == nil && !unavailable.permitsPrimaryKeychain,
                  "An unconfigured secondary Claude profile cannot fall back to primary sources")
        var throttle = StandaloneQuotaFetcher.ClaudeUsageThrottle()
        let old = ResetProfileKey(account: claude)!
        let new = ResetProfileKey(account: custom)!
        try check(!throttle.claim(profile: old, persistedAttempt: t(-10), bypassIDThrottle: false, force: false, now: time),
                  "The ordinary Claude refresh still respects the persisted ID's throttle")
        try check(throttle.claim(profile: new, persistedAttempt: t(-10), bypassIDThrottle: true, force: false, now: time),
                  "A remapped Claude profile can read without inheriting the old ID's throttle")
        try check(!throttle.claim(profile: new, persistedAttempt: time, bypassIDThrottle: true, force: true, now: t(60))
                  && throttle.claim(profile: new, persistedAttempt: time, bypassIDThrottle: true, force: false, now: t(600)),
                  "A remapped profile suppresses repeat attempts until its scoped interval expires")
    }

    private static func checkClaudeStatusLineWindows(_ root: URL) throws {
        let config = root.appendingPathComponent("claude-windows", isDirectory: true)
        let account = ProviderAccount(id: claude.id, provider: .claude, configDirectory: config.path)
        let sources = StandaloneQuotaFetcher.ClaudeSources(account: account, homeDirectory: root)
        guard let file = sources.localCache, file.path.hasPrefix(config.path + "/") else {
            throw Failure(description: "Expected the status-line file inside the synthetic Claude config")
        }
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)

        func bucket(_ utilization: Double?, reset: Date) -> String {
            let used = utilization.map { "\"utilization\":\($0)," } ?? ""
            return "{\(used)\"resets_at\":\"\(reset.ISO8601Format())\"}"
        }

        func read(_ payload: String, observed: Date, saved: Bool = false) throws -> ProviderFetchResult {
            try Data(payload.utf8).write(to: file)
            try FileManager.default.setAttributes([.posixPermissions: 0o600, .modificationDate: observed],
                                                  ofItemAtPath: file.path)
            guard let reading = StandaloneQuotaFetcher.claudeStatusLineResult(account: account, sources: sources,
                                                                               now: time, lastKnown: saved) else {
                throw Failure(description: "A status-line file with a valid neighboring window must be readable")
            }
            return reading
        }

        let expiredReset = t(-300)
        let sevenDay = bucket(67, reset: weeklyReset)
        for saved in [true, false] {
            let observed = saved ? t(-660) : t(-360)
            let expired = bucket(67, reset: expiredReset)
            let reading = try read("{\"five_hour\":\(expired),\"seven_day\":\(sevenDay)}", observed: observed, saved: saved)
            guard let quota = reading.quota else { throw Failure(description: "The open Claude week was lost") }
            try check(quota.updatedAt == observed && quota.session.leftPercent == 33
                      && quota.session.resetsAt == expiredReset && !quota.isKnown(quota.session, at: time),
                      "An expired Session keeps its observed value and reset date without becoming known now")
            try check(quota.weekly.leftPercent == 33 && quota.weekly.resetsAt == weeklyReset
                      && quota.isKnown(quota.weekly, at: time), "The still-open Weekly observation stays known")
        }

        let zero = bucket(0, reset: sessionReset)
        let noSessionUtilization = bucket(nil, reset: sessionReset)
        let noWeeklyUtilization = bucket(nil, reset: weeklyReset)
        let missing: [(String, ResetWindow)] = [
            ("{\"five_hour\":\(noSessionUtilization),\"seven_day\":\(sevenDay)}", .session),
            ("{\"seven_day\":\(sevenDay)}", .session),
            ("{\"five_hour\":\(zero),\"seven_day\":\(noWeeklyUtilization)}", .weekly),
            ("{\"five_hour\":\(zero)}", .weekly),
        ]
        for (payload, window) in missing {
            let result = try read(payload, observed: t(-60))
            guard let partial = result.claudePartialQuota else {
                throw Failure(description: "A file with one measured window did not return partial Claude quota")
            }
            let unknown = window == .session ? partial.session : partial.weekly
            let known = window == .session ? partial.weekly : partial.session
            try check(result.quota == nil && unknown == nil && known != nil,
                      "Missing \(window) usage must remain unknown while the neighboring value stays available")
            try check(known?.leftPercent == (window == .session ? 33 : 100),
                      "A measured zero utilization still means an available 100%")
        }
    }

    private static func rejectStaleEditors(_ store: ResetHistoryStore) throws {
        let initial = try evidence(store, at: time, account: claude).activeScope!
        _ = try store.recordManualGrant(in: initial, id: UUID(), coverage: .session, expiry: .none,
                                       grantedAt: time, now: time)
        try check(try evidence(store, at: time, account: claude).manualCredits(at: time).count == 1,
                  "Manual evidence can be started before an account has a known plan")
        let older = try store.configureClaudeAccount(claude, plan: .max, at: t(60), expectedScope: initial)
        _ = try store.recordManualGrant(in: older, id: UUID(), coverage: .weekly, expiry: .none,
                                       grantedAt: t(70), now: t(70))
        let active = try store.configureClaudeAccount(claude, plan: .max20x, at: t(120), expectedScope: older)
        _ = try store.recordManualGrant(in: active, id: UUID(), coverage: .weekly, expiry: .none,
                                       grantedAt: t(125), now: t(125))

        func reject(_ action: () throws -> Void) throws {
            do {
                try action()
                throw Failure(description: "A stale editor changed the ledger")
            } catch ResetHistoryError.scopeChanged {}
        }
        try reject {
            _ = try store.recordManualGrant(in: older, id: UUID(), coverage: .weekly, expiry: .none,
                                           grantedAt: t(130), now: t(130))
        }
        try reject {
            try store.confirm(in: older, kind: .confirmedUse, id: UUID(), coverage: .weekly,
                              from: t(130), through: t(130), now: t(130))
        }
        try reject {
            _ = try store.configureClaudeAccount(claude, plan: .pro, at: t(130), expectedScope: older)
        }
        let newLogin = try store.configureClaudeAccount(claude, plan: .max20x, newLogin: true,
                                                        at: t(180), expectedScope: active)
        try reject {
            _ = try store.configureClaudeAccount(claude, plan: .pro, at: t(190), expectedScope: active)
        }
        try reject {
            _ = try store.recordManualGrant(in: active, id: UUID(), coverage: .session, expiry: .none,
                                           grantedAt: t(190), now: t(190))
        }
        let readback = try evidence(store, at: t(190), account: claude)
        try check(readback.activeScope == newLogin && newLogin.plan == active.plan && readback.activeHistory == nil
                  && Set(readback.histories.map(\.scope)) == [initial, older, active]
                  && readback.histories.allSatisfy { $0.events.map(\.kind) == [.grant] },
                  "Rejected writes change neither the old ledger nor the new login's plan")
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

    private static func assistClaudeGrantRecording(_ store: ResetHistoryStore) throws {
        let other = ProviderAccount(id: "synthetic-second-claude", provider: .claude)
        let first = try store.configureClaudeAccount(claude, plan: .max, at: time)
        let second = try store.configureClaudeAccount(other, plan: .max, at: time)
        let empty = try evidence(store, at: time, account: claude)
        try check(empty.providerCredits == .manualOnly && empty.manualCredits(at: time).isEmpty,
                  "No local records leaves the Claude balance unknown")
        try check(try evidence(store, at: time, account: claude, allowed: false).providerCredits == .manualOnly,
                  "Manual evidence is independent of credential access")

        let id = UUID()
        let initial = try store.recordManualGrant(in: first, id: id, coverage: .weekly, expiry: .unknown,
                                                  grantedAt: t(60), now: t(60))
        do {
            _ = try store.recordManualGrant(in: first, id: UUID(), coverage: .weekly, expiry: .none,
                                            grantedAt: t(62), now: t(62))
            throw Failure(description: "Overlapping entry was saved without confirmation")
        } catch ResetHistoryError.possibleDuplicateGrant(let match) {
            try check(match == initial, "Duplicate prompt identifies the existing record for correction")
        }
        let otherCredit = try store.recordManualGrant(in: second, id: UUID(), coverage: .weekly, expiry: .unknown,
                                                      grantedAt: t(62), now: t(62))
        do {
            try store.correctClaudeGrantExpiry(in: second, credit: initial, to: .none, now: t(90))
            throw Failure(description: "Another Claude profile accepted a foreign credit")
        } catch ResetHistoryError.invalidEvidence {}
        try store.correctClaudeGrantExpiry(in: first, credit: initial, to: .deadline(t(200)), now: t(100))
        var saved = try evidence(store, at: t(110), account: claude)
        guard let corrected = saved.manualCredits(at: t(110)).first else {
            throw Failure(description: "Missing corrected Claude grant")
        }
        try check(corrected.id == initial.id && corrected.expiry == .deadline(t(200))
                  && saved.activeHistory?.events.map(\.kind) == [.grant],
                  "An expiry correction updates the existing credit without another grant")
        try check(try evidence(store, at: t(110), account: other).manualCredits(at: t(110)) == [otherCredit],
                  "The same offer can be recorded independently on a different profile")
        do {
            try store.correctClaudeGrantExpiry(in: first, credit: initial, to: .none, now: t(110))
            throw Failure(description: "Stale editor overwrote corrected expiry")
        } catch ResetHistoryError.invalidEvidence {}
        do {
            _ = try store.recordManualGrant(in: first, id: UUID(), coverage: .weekly, expiry: .deadline(t(201)),
                                            grantedAt: t(130), now: t(130))
            throw Failure(description: "Same deadline was saved without confirmation")
        } catch ResetHistoryError.possibleDuplicateGrant(let match) {
            try check(match == corrected, "The same deadline still matches at a different grant time")
        }
        let separate = try store.recordManualGrant(in: first, id: UUID(), coverage: .weekly, expiry: corrected.expiry,
                                                   grantedAt: t(130), now: t(130), confirmedDuplicateID: corrected.id)
        saved = try evidence(store, at: t(200), account: claude)
        try check(saved.manualCredits(at: t(200)).isEmpty && saved.providerCredits == .manualOnly,
                  "A deadline can remove all local credits while provider availability stays unknown")
        try store.correctClaudeGrantExpiry(in: first, credit: corrected, to: .unknown, now: t(210))
        saved = try evidence(store, at: t(210), account: claude)
        try check(saved.manualCredits(at: t(210)).map(\.id) == [corrected.id]
                  && saved.activeHistory?.history(at: t(210)).filter { $0.kind == .expiration }.map(\.creditID) == [separate.id],
                  "Fixing a past deadline restores only its record and removes its incorrect expiration")
        try store.confirm(in: first, kind: .confirmedUse, id: UUID(), coverage: .weekly, from: t(220), through: t(220),
                          creditID: corrected.id, now: t(220))
        guard let used = saved.manualCredits(at: t(210)).first else {
            throw Failure(description: "Missing Claude grant before use")
        }
        do {
            try store.correctClaudeGrantExpiry(in: first, credit: used, to: .none, now: t(221))
            throw Failure(description: "A used credit’s expiry was editable")
        } catch ResetHistoryError.invalidEvidence {}
        let newLogin = try store.configureClaudeAccount(claude, plan: .max, newLogin: true, at: t(230))
        _ = try store.recordManualGrant(in: newLogin, id: UUID(), coverage: .weekly, expiry: separate.expiry,
                                        grantedAt: t(130), now: t(230))
        try check(try evidence(store, at: t(230), account: claude).activeHistory?.credits.count == 1,
                  "A new login does not inherit duplicate warnings or records from the previous login")
    }

    private static func checkClaudeGrantWithChangedDeadline(_ store: ResetHistoryStore) throws {
        let grantedAt = ISO8601DateFormatter().date(from: "2026-01-01T11:00:00Z")!
        let now = grantedAt.addingTimeInterval(3600)
        let scope = try store.configureClaudeAccount(claude, plan: .max, at: now)
        let originalExpiry = ResetExpiry.deadline(grantedAt.addingTimeInterval(8 * 3600))
        let revisedExpiry = ResetExpiry.deadline(grantedAt.addingTimeInterval(9 * 3600))
        let initial = try store.recordManualGrant(in: scope, id: UUID(), coverage: .weekly, expiry: originalExpiry,
                                                  grantedAt: grantedAt, now: now)
        let revisedID = UUID()
        do {
            _ = try store.recordManualGrant(in: scope, id: revisedID, coverage: .weekly, expiry: revisedExpiry,
                                            grantedAt: grantedAt, now: now)
            throw Failure(description: "Same Claude grant minute with a changed deadline was saved without confirmation")
        } catch ResetHistoryError.possibleDuplicateGrant(let match) {
            try check(match == initial, "A changed deadline points to the existing weekly grant")
        }
        let afterRejection = try evidence(store, at: now, account: claude)
        try check(afterRejection.manualCredits(at: now) == [initial]
                  && afterRejection.activeHistory?.events.map(\.creditID) == [initial.id],
                  "Rejecting a duplicate leaves the credit and event untouched")

        let separate = try store.recordManualGrant(in: scope, id: revisedID, coverage: .weekly, expiry: revisedExpiry,
                                                   grantedAt: grantedAt, now: now, confirmedDuplicateID: initial.id)
        let retry = try store.recordManualGrant(in: scope, id: revisedID, coverage: .weekly, expiry: revisedExpiry,
                                                grantedAt: grantedAt, now: now)
        try check(retry == separate, "Retrying the exact confirmed entry is idempotent")
        let independent = try store.recordManualGrant(in: scope, id: UUID(), coverage: .weekly,
                                                      expiry: .deadline(grantedAt.addingTimeInterval(10 * 3600)),
                                                      grantedAt: grantedAt.addingTimeInterval(60), now: now)
        let differentCoverage = try store.recordManualGrant(in: scope, id: UUID(), coverage: .session, expiry: revisedExpiry,
                                                            grantedAt: grantedAt, now: now)
        let saved = try evidence(store, at: now, account: claude)
        let expectedIDs = Set([initial.id, separate.id, independent.id, differentCoverage.id])
        let events = saved.activeHistory?.events ?? []
        try check(Set(saved.manualCredits(at: now).map(\.id)) == expectedIDs
                  && events.count == expectedIDs.count
                  && Set(events.compactMap(\.creditID)) == expectedIDs && events.allSatisfy { $0.kind == .grant },
                  "A confirmed separate grant, a different grant time with a different deadline, and different coverage save once each")
        print("Claude grants with a changed deadline passed duplicate, confirmation, and isolation checks")
    }

    private static func checkClaudeGrantExpiryCombinations(_ root: URL) throws {
        let expiries: [ResetExpiry] = [.unknown, .none, .deadline(t(3600)), .deadline(t(7200))]
        for (originalIndex, originalExpiry) in expiries.enumerated() {
            for (revisedIndex, revisedExpiry) in expiries.enumerated() {
                let scenario = "\(originalIndex)-\(revisedIndex)"
                let ledger = store(root, "claude-expiry-\(scenario)")
                let scope = try ledger.configureClaudeAccount(claude, plan: .max, at: time)
                let original = try ledger.recordManualGrant(in: scope, id: UUID(), coverage: .weekly,
                                                            expiry: originalExpiry, grantedAt: t(60), now: t(120))
                let before = try evidence(ledger, at: t(180), account: claude)
                let retryID = UUID()
                for retry in 0..<2 {
                    do {
                        _ = try ledger.recordManualGrant(in: scope, id: retryID, coverage: .weekly,
                                                        expiry: revisedExpiry, grantedAt: t(95), now: t(130 + Double(retry)))
                        throw Failure(description: "Expiry combination \(scenario) accepted an unconfirmed duplicate")
                    } catch ResetHistoryError.possibleDuplicateGrant(let match) {
                        try check(match == original, "Expiry combination \(scenario) identifies the original grant")
                    }
                    let after = try evidence(ledger, at: t(180), account: claude)
                    try check(after.manualCredits(at: t(180)) == [original]
                              && after.activeHistory == before.activeHistory,
                              "Expiry combination \(scenario) preserves the stored credit and grant event on each rejected attempt")
                }
            }
        }
        print("Claude grants passed all 16 ordered expiry combinations with no writes on rejected attempts")
    }

    private static func claudeReading(
        at observedAt: Date, sessionLeft: Double, weeklyLeft: Double, sessionDue: Date, weeklyDue: Date,
        source: ProviderDataSource = .claudeLocalCache
    ) -> ProviderFetchResult {
        let session = QuotaWindowMetrics.make(label: "Session", shortWindow: "5h", windowMinutes: 300,
                                              leftPercent: sessionLeft, resetsAt: sessionDue, now: observedAt)
        let weekly = QuotaWindowMetrics.make(label: "Weekly", shortWindow: "7d", windowMinutes: 10080,
                                             leftPercent: weeklyLeft, resetsAt: weeklyDue, now: observedAt)
        return ProviderFetchResult(provider: .claude, quota: ProviderQuota(provider: .claude, session: session,
            weekly: weekly, updatedAt: observedAt), source: source, elapsedMs: 0, note: nil)
    }

    private static func roundTripForecast(_ root: URL) throws {
        let dir = root.appendingPathComponent("forecast")
        let ledger = ResetHistoryStore(directory: dir)
        let day: TimeInterval = 86_400
        let first = Date(timeIntervalSince1970: floor(time.timeIntervalSince1970 / day) * day)
        let scope = try ledger.configureClaudeAccount(claude, plan: .max, at: first)
        let last = first.addingTimeInterval(5 * day + 300)

        for tick in 0...240 {
            let observed = first.addingTimeInterval(Double(tick * 1800))
            let received = observed.addingTimeInterval(300)
            let bonus = (tick >= 72 ? 3.0 : 0) + (tick >= 120 ? 3.0 : 0)
            let reading = claudeReading(at: observed, sessionLeft: 70, weeklyLeft: 85 - Double(tick) * 0.1 + bonus,
                                        sessionDue: observed.addingTimeInterval(4 * 3600),
                                        weeklyDue: first.addingTimeInterval(7 * day))
            try ledger.recordClaude(reading, for: claude, at: received)
            if tick == 48 {
                let readback = ResetHistoryStore(directory: dir)
                let history = try evidence(readback, at: received, account: claude).activeHistory!
                try check(history.weeklyBonusForecast(at: received.addingTimeInterval(-1)).validation.eligibleDays == 0
                          && history.weeklyBonusForecast(at: received).validation.eligibleDays == 1,
                          "A UTC day is covered only when its closing sample reaches the ledger")
            }
            if tick == 72 || tick == 120 {
                let history = try evidence(ledger, at: received, account: claude).activeHistory!
                let refill = history.events.first { $0.kind == .observedRefill && $0.coverage == .weekly
                    && $0.through == observed }
                try check(refill?.recordedAt == received, "A delayed Claude observation records transaction time")
                let id = UUID()
                for _ in 0..<2 {
                    try ledger.confirm(in: scope, kind: tick == 72 ? .providerRefill : .confirmedUse, id: id,
                                       coverage: .weekly, from: observed, through: observed,
                                       observationID: refill!.id, now: received.addingTimeInterval(1))
                }
            }
            if tick == 156 {
                let id = UUID()
                for _ in 0..<2 {
                    _ = try ledger.recordManualGrant(in: scope, id: id, coverage: .weekly, expiry: .none,
                                                    grantedAt: observed, now: received)
                }
            }
            if tick == 204 {
                try ledger.confirm(in: scope, kind: .providerRefill, id: UUID(), coverage: .weekly,
                                   from: observed, through: observed, now: received)
            }
        }

        let readback = ResetHistoryStore(directory: dir)
        let history = try evidence(readback, at: last, account: claude).activeHistory!
        let forecast = history.weeklyBonusForecast(at: last)
        try check(forecast.outcome == .suppressed(.insufficientCoverage) && forecast.validation.eligibleDays == 2
                  && forecast.validation.bonusDays == 1, "Only the linked automatic weekly refill counts as a bonus")
        try check(history.events.filter { $0.kind == .confirmedUse }.count == 1
                  && history.events.filter { $0.kind == .grant }.count == 1, "Manual recording remains idempotent on readback")

        let switchAt = last.addingTimeInterval(60)
        _ = try readback.configureClaudeAccount(claude, plan: .max20x, at: switchAt)
        try check(try evidence(readback, at: switchAt, account: claude).activeHistory == nil,
                  "A new plan cannot inherit the prior plan's observations")
        _ = try readback.configureClaudeAccount(claude, plan: .max, at: switchAt.addingTimeInterval(60))
        let returned = try evidence(readback, at: switchAt.addingTimeInterval(60), account: claude).activeHistory!
        let returnedForecast = returned.weeklyBonusForecast(at: switchAt.addingTimeInterval(60))
        try check(returnedForecast.outcome == .suppressed(.unknownSchedule) && returnedForecast.validation.bonusDays == 1,
                  "Returning to a prior plan retains its evidence and requires a new weekly timestamp")

        let stored = dir.appendingPathComponent("ledger.json")
        let json = try JSONSerialization.jsonObject(with: Data(contentsOf: stored))
        var previousFormat = json as! [String: Any]
        var profiles = previousFormat["profiles"] as! [[String: Any]]
        for index in profiles.indices {
            let histories = profiles[index]["histories"] as! [[String: Any]]
            profiles[index]["histories"] = histories.map { history in
                var old = history
                old.removeValue(forKey: "forecastHistory")
                old.removeValue(forKey: "forecastActiveSince")
                old.removeValue(forKey: "archivedUsage")
                return old
            }
        }
        previousFormat["profiles"] = profiles
        let dirWithoutSummaries = root.appendingPathComponent("before-summaries")
        let encoded = try JSONSerialization.data(withJSONObject: previousFormat)
        try SecureFile.writeAtomic(encoded, to: dirWithoutSummaries.appendingPathComponent("ledger.json"))
        let old = try evidence(ResetHistoryStore(directory: dirWithoutSummaries), at: last, account: claude).activeHistory!
        try check(old.samples == returned.samples && old.events == returned.events
                  && old.weeklyBonusForecast(at: last).outcome == .suppressed(.unknownSchedule),
                  "Older owner-only ledger entries decode and start without forecast evidence")
    }

    private static func preserveComparableHistory(_ ledger: ResetHistoryStore) throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let now = calendar.date(from: DateComponents(year: 2026, month: 12, day: 27, hour: 14))!
        let origin = calendar.date(byAdding: .day, value: -14, to: now)!.addingTimeInterval(-3 * 3600)
        _ = try ledger.configureClaudeAccount(claude, plan: .max, at: origin)

        // Each older short run is deliberately interrupted by exactly one different condition.
        var breaks: [Date] = []
        for daysAgo in stride(from: 14, through: 0, by: -1) {
            let afternoon = calendar.date(byAdding: .day, value: -daysAgo, to: now)!
            let shortRun = (9...12).contains(daysAgo)
            let begin = afternoon.addingTimeInterval(shortRun ? -5_400 : -10_800)
            let sessionDue = afternoon.addingTimeInterval(2 * 3600)
            let weeklyDue = afternoon.addingTimeInterval(6 * 86_400)
            for tick in 0...(shortRun ? 8 : 60) {
                let secondHalf = tick >= 5
                let timeGap: TimeInterval = daysAgo == 9 && secondHalf ? 2400 : 0
                let date = begin.addingTimeInterval(Double(tick * 180) + timeGap)
                if shortRun && tick == 5 { breaks.append(date) }
                let sessionJump: Double = daysAgo == 12 && secondHalf ? 3 : 0
                let source: ProviderDataSource = daysAgo == 11 && secondHalf ? .claudeCodeUsage : .claudeLocalCache
                let sessionShift: TimeInterval = daysAgo == 10 && secondHalf ? 900 : 0
                let result = claudeReading(at: date, sessionLeft: 85 - Double(tick) * 0.2 + sessionJump,
                    weeklyLeft: 72 - Double(tick) * 0.1, sessionDue: sessionDue.addingTimeInterval(sessionShift),
                    weeklyDue: weeklyDue, source: source)
                try ledger.recordClaude(result, for: claude, at: date)
            }
        }

        let evidence = try evidence(ledger, at: now, account: claude)
        let history = evidence.activeHistory!
        let advice = ResetAdvice.recommend(from: evidence, at: now, calendar: calendar)
        try check(history.samples.count <= 768 && history.samples.first!.observedAt > now.addingTimeInterval(-7 * 86_400),
                  "High-frequency detailed samples remain bounded and cannot themselves supply the old weekends")
        try check(advice.windows.count == 2 && advice.windows.allSatisfy {
            $0.recent.pointsPerHour != nil && $0.comparable.dayCount >= 2 && $0.comparable.pointsPerHour != nil
        }, "Advice receives both recent and comparable weekend rates after reading the persisted ledger")

        let session = history.validUsageIntervals(for: .session)
        for boundary in breaks {
            try check(session.contains { calendar.isDate($0.end.observedAt, inSameDayAs: boundary) },
                      "A representative interval remains on each interruption fixture day")
            try check(!session.contains { $0.start.observedAt < boundary && $0.end.observedAt >= boundary },
                      "Compaction cannot bridge a refill, changed source, changed schedule, or gap")
        }
        try check(session.allSatisfy { $0.end.observedAt.timeIntervalSince($0.start.observedAt) <= ResetHistory.maximumSampleGap },
                  "Compacted intervals stay within the advice safety limit")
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
