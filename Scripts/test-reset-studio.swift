import Foundation

/// Runs against the real Studio model with background services and stored state disabled.
@main
@MainActor
enum ResetStudioTests {
    nonisolated private static let now = Date(timeIntervalSince1970: 1_798_500_000)
    private static let codex = ProviderAccount.defaultAccount(for: .codex)
    private static let claude = ProviderAccount.defaultAccount(for: .claude)
    private static let gemini = ProviderAccount.defaultAccount(for: .gemini)

    private struct Failure: Error, CustomStringConvertible {
        let description: String
    }

    @MainActor
    private struct Fixture {
        let root: URL

        var snapshotURL: URL { root.appendingPathComponent("quota.json") }
        var absentRollouts: URL { root.appendingPathComponent("absent-rollouts", isDirectory: true) }

        func model(accounts: [ProviderAccount], at date: Date = now) -> StudioViewModel {
            let model = StudioViewModel(loadStoredState: false, startBackgroundServices: false)
            model.accounts = accounts
            model.clockNow = date
            return model
        }

        func seed(_ snapshot: PaceSnapshot) throws {
            _ = try SnapshotStore.writeSnapshot(snapshot, to: snapshotURL, forceWrite: true, names: nil)
        }

        func read(at date: Date = now) throws -> PaceSnapshot {
            let data = try Data(contentsOf: snapshotURL)
            guard let snapshot = SnapshotStore.decodeNormalized(data: data, now: date) else {
                throw Failure(description: "The production snapshot decoder rejected the file")
            }
            return snapshot
        }

        func makeDirectory(_ name: String) throws -> URL {
            let path = root.appendingPathComponent(name, isDirectory: true)
            try FileManager.default.createDirectory(at: path, withIntermediateDirectories: false,
                                                    attributes: [.posixPermissions: 0o700])
            return path
        }
    }

    static func main() async {
        do {
            try checkMissingAntigravityWindows()
            try checkLiveCopilotWindows()
            try checkStoredProviderInputs()
            try checkOpenRouterDailyCounts()
            try checkCodexPublicResetSignals()
            try checkAdaptivePlansAndPaceDotsMenuBar()
            let root = FileManager.default.temporaryDirectory
                .appendingPathComponent("AgentPace-Studio-\(UUID().uuidString)", isDirectory: true)
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false,
                                                    attributes: [.posixPermissions: 0o700])
            defer { try? FileManager.default.removeItem(at: root) }
            let run = Fixture(root: root)
            try checkClaudeUtilizationRange(in: Fixture(root: run.makeDirectory("claude-utilization-range")))
            try checkLocalJSONWindows(in: Fixture(root: run.makeDirectory("local-json-windows")))
            try await checkSyntheticAccountSwitching(in: Fixture(root: run.makeDirectory("synthetic-account-switch")))
            try await checkCopilotDropIn(in: Fixture(root: run.makeDirectory("copilot-drop-in")))
            try checkImportedAlertWindows(in: run)
            try checkAntigravityAlertWindows(in: Fixture(root: run.makeDirectory("antigravity-alerts")))
            try await supersededCodexQuota(in: Fixture(root: run.makeDirectory("go")), plan: .go,
                                           window: .monthly, duration: 43_200)
            try await supersededCodexQuota(in: Fixture(root: run.makeDirectory("pro")), plan: .pro200,
                                           window: .weekly, duration: 10080)
            try await incompletePlus(in: Fixture(root: run.makeDirectory("incomplete-plus")))
            print("Studio reset regressions passed for plan changes, partial expiry, and recovery")
            try await codexRestart(in: Fixture(root: run.makeDirectory("restart-go")), plan: .go)
            try await codexRestart(in: Fixture(root: run.makeDirectory("restart-pro")), plan: .pro200)
            print("Studio reset regressions passed for cold restart, cached fallback, and fresh rollout recovery")
            print("Studio reset regressions passed for rejected ledger reads and authorized recovery")
            try await publishCodexHelperSnapshot(in: Fixture(root: run.makeDirectory("codex-helper-publication")))
            try await recoverHistoryBeforeCodexFetch(in: Fixture(root: run.makeDirectory("codex-preflight-recovery")))
            try await reconcileConcurrentHelperEdits(in: run)
            try await honorCurrentHelperSettings(in: run)

            try savedClaude(in: Fixture(root: run.makeDirectory("claude")))
            try checkClaudeExpiredWindow(in: Fixture(root: run.makeDirectory("claude-expired-saved")), saved: true)
            try checkClaudeExpiredWindow(in: Fixture(root: run.makeDirectory("claude-expired-fresh")), saved: false)
            print("Studio reset regressions passed for scoped Claude startup and alert eligibility")

            for scenario in PersistenceScenario.allCases {
                try retainUntouchedReadings(in: Fixture(root: run.makeDirectory(scenario.rawValue)), scenario: scenario)
            }
            try persistSettingsAndForget(in: Fixture(root: run.makeDirectory("settings-forget")))
            try excludeChangedProfile(in: Fixture(root: run.makeDirectory("remap")))
            try rejectObsoleteSaves(in: Fixture(root: run.makeDirectory("out-of-order")))
            try retainVerifiedRemap(in: Fixture(root: run.makeDirectory("remap-settings")), clearsAnotherAccount: false)
            try retainVerifiedRemap(in: Fixture(root: run.makeDirectory("remap-forget")), clearsAnotherAccount: true)
            try retainVerifiedRemap(in: Fixture(root: run.makeDirectory("remap-old-settings")), clearsAnotherAccount: false,
                                     observedAt: t(-1200))
            try retainVerifiedRemap(in: Fixture(root: run.makeDirectory("remap-old-forget")), clearsAnotherAccount: true,
                                     observedAt: t(-1200))
            try retainReconnectedCopilot(in: Fixture(root: run.makeDirectory("copilot-reconnect")))
            print("Studio reset regressions passed for refresh, settings, and forget snapshot writes")
            try await reuseReverifiedCopilot(in: Fixture(root: run.makeDirectory("copilot-cache")))
            print("Studio reset regressions passed for Copilot cache hits, outage, and clear after reconnection")
            try await retainHelperPublication(in: Fixture(root: run.makeDirectory("helper-copilot-clear")),
                                               provider: .copilot, remaps: false)
            try await retainHelperPublication(in: Fixture(root: run.makeDirectory("helper-copilot-remap")),
                                               provider: .copilot, remaps: true)
            try await retainHelperPublication(in: Fixture(root: run.makeDirectory("helper-openrouter-clear")),
                                               provider: .openrouter, remaps: false)
            try rejectUntrustedHelperPublications(in: Fixture(root: run.makeDirectory("helper-negatives")))
            print("Studio reset regressions passed for concurrent helper publication and invalidated mappings")
            try await allowGeminiDropInAfterClear(in: Fixture(root: run.makeDirectory("gemini-clear")))
            try rejectDropInAfterMappingChange(in: Fixture(root: run.makeDirectory("gemini-remap")), removesAccount: false)
            try rejectDropInAfterMappingChange(in: Fixture(root: run.makeDirectory("gemini-readded")), removesAccount: true)
            print("Studio reset regressions passed for fresh Gemini hooks, clear timestamps, and mapping changes")
        } catch {
            FileHandle.standardError.write(Data("Studio regression failed — \(error)\n".utf8))
            exit(1)
        }
    }

    private static func check(_ condition: Bool, _ message: String, line: Int = #line) throws {
        guard condition else { throw Failure(description: "Line \(line): \(message)") }
    }

    private static func checkMissingAntigravityWindows() throws {
        let account = ProviderAccount.defaultAccount(for: .antigravity)
        let model = StudioViewModel(loadStoredState: false, startBackgroundServices: false)
        model.accounts = [account]
        model.clockNow = now

        func make(_ window: ResetWindow, left: Double, reset: Date?) -> QuotaWindowMetrics {
            let weekly = window == .weekly
            return .make(label: weekly ? "Weekly" : "Session", shortWindow: weekly ? "7d" : "5h",
                         windowMinutes: weekly ? 10_080 : 300, leftPercent: left, resetsAt: reset, now: now)
        }

        for missing in [ResetWindow.session, .weekly] {
            let sibling: ResetWindow = missing == .session ? .weekly : .session
            let unknown = make(missing, left: 100, reset: nil)
            for (left, reset) in [(100.0, t(3600)), (0, t(3600)), (37.5, nil), (0, nil)] as [(Double, Date?)] {
                let valid = make(sibling, left: left, reset: reset)
                let quota = ProviderQuota(provider: .antigravity, accountID: account.id,
                                          session: missing == .session ? unknown : valid,
                                          weekly: missing == .weekly ? unknown : valid, updatedAt: now)
                let row = StudioAccountQuota(quota, model: model)
                try check(!row.isKnown(unknown, at: now) && row.currentMetric(for: missing, at: now) == nil,
                          "A fresh missing \(missing) window cannot become a Studio percentage")
                guard case .unavailable = PopoverQuotaReading(quota: row, window: missing, at: now),
                      case let .current(reading) = PopoverQuotaReading(quota: row, window: sibling, at: now)
                else { throw Failure(description: "The popover must preserve only the valid sibling") }
                try check(reading == valid, "Full, zero and undated partial percentages stay available")
                try check(!quota.projected(at: t(60)).isKnown(unknown, at: t(60)),
                          "Projection cannot turn a missing percentage into a reading")
                try check(!quota.isKnown(valid, at: t(3601)), "Elapsed resets and stale undated readings remain unknown")
            }
        }

        let noCap = QuotaWindowMetrics.make(label: "No cap", shortWindow: "all", windowMinutes: 43_200,
                                            leftPercent: 100, resetsAt: nil, now: now)
        let openRouter = ProviderQuota(provider: .openrouter, session: make(.session, left: 75, reset: t(3600)),
                                       weekly: noCap, updatedAt: now)
        try check(openRouter.isKnown(noCap, at: now), "OpenRouter genuinely reports undated uncapped usage")
    }

    private static func checkAntigravityAlertWindows(in fixture: Fixture) throws {
        let account = ProviderAccount.defaultAccount(for: .antigravity)
        let model = fixture.model(accounts: [account])
        let settings = model.displaySettings
        let preferences = NotificationPreferences(resetNotifications: true)

        func reading(_ session: Double?, _ weekly: Double?, sessionReset: Date = t(4 * 3600),
                     weeklyReset: Date = t(6 * 86_400), provider: TrackedProvider = .antigravity) -> ProviderQuota {
            ProviderQuota(
                provider: provider,
                session: .make(label: "Session", shortWindow: "5h", windowMinutes: 300,
                               leftPercent: session ?? 100, resetsAt: session == nil ? nil : sessionReset, now: now),
                weekly: .make(label: "Weekly", shortWindow: "7d", windowMinutes: 10_080,
                              leftPercent: weekly ?? 100, resetsAt: weekly == nil ? nil : weeklyReset, now: now),
                updatedAt: now
            )
        }

        typealias State = QuotaNotificationManager.ProviderAlertState
        func step(_ quota: ProviderQuota, _ previous: State?) -> (state: State?, notices: [String]) {
            var notices: [String] = []
            let state = QuotaNotificationManager.evaluateReading(
                quota, previous: previous, notifPrefs: preferences, displaySettings: settings, now: now
            ) { title, _ in notices.append(title) }
            return (state, notices)
        }

        let oldJSON = Data(#"{"sessionLeft":40,"weeklyLeft":40,"sessionPaceAlerted":false,"weeklyPaceAlerted":true}"#.utf8)
        let original = try JSONDecoder().decode(State.self, from: oldJSON)
        let depletion = step(reading(0, nil), original)
        try check(depletion.notices.contains("Antigravity Session Depleted"),
                  "A missing weekly reading must not suppress a genuine session depletion")
        try check(depletion.notices.contains("Antigravity Session Over Pace")
                  && depletion.state?.sessionLeft == 0 && depletion.state?.weeklyLeft == 40
                  && depletion.state?.weeklyPaceAlerted == true,
                  "Only the known session updates its alert history")

        let missing = step(reading(nil, nil), depletion.state)
        let crossed = step(reading(100, nil, sessionReset: now), missing.state)
        try check(missing.notices.isEmpty && crossed.notices.isEmpty
                  && crossed.state?.sessionLeft == 0 && crossed.state?.sessionPaceAlerted == true
                  && crossed.state?.weeklyPaceAlerted == true,
                  "Absent and crossed windows leave the last comparison and both pace flags intact")
        let recovered = step(reading(100, nil), crossed.state)
        try check(recovered.notices == ["Antigravity Session Restored", "Antigravity Session Reset"]
                  && recovered.state?.sessionLeft == 100 && recovered.state?.sessionPaceAlerted == false,
                  "A genuine dated full reading restores and resets the session, clearing its pace flag")

        let inverse = step(reading(nil, 8), recovered.state)
        try check(inverse.notices == ["Antigravity Weekly Critical (8% left)"]
                  && inverse.state?.sessionLeft == 100 && inverse.state?.weeklyLeft == 8,
                  "An unavailable session does not block the weekly threshold")
        let weeklyPace = step(reading(nil, 8), inverse.state)
        try check(weeklyPace.notices.isEmpty && weeklyPace.state?.weeklyPaceAlerted == true,
                  "A weekly pace warning is not repeated while its flag is set")
        let weeklyReset = step(reading(nil, 100), step(reading(nil, nil), weeklyPace.state).state)
        try check(weeklyReset.notices == ["Antigravity Weekly Reset"]
                  && weeklyReset.state?.weeklyPaceAlerted == false,
                  "A known weekly reset still compares after an unavailable reading")
        let weeklyLow = step(reading(nil, 20), weeklyReset.state)
        try check(weeklyLow.notices == ["Antigravity Weekly Low (20% left)", "Antigravity Weekly Over Pace"],
                  "The known weekly window can warn and set its pace flag while session is unavailable")

        let newBaseline = step(reading(nil, 0), nil)
        let persisted = try JSONEncoder().encode(newBaseline.state)
        let reloaded = try JSONDecoder().decode(State.self, from: persisted)
        try check(newBaseline.notices.isEmpty && reloaded.sessionLeft == nil && reloaded.weeklyLeft == 0,
                  "A new partial baseline persists only the known percentage")
        let firstSession = step(reading(100, nil), reloaded)
        try check(firstSession.notices.isEmpty && firstSession.state?.sessionLeft == 100
                  && firstSession.state?.weeklyLeft == 0,
                  "The first known session establishes a baseline without a fabricated transition")
        let allMissing = step(reading(nil, nil), nil)
        try check(allMissing.notices.isEmpty && allMissing.state == nil,
                  "Two absent readings cannot establish an alert baseline")

        let liveQuota = reading(0, nil)
        let partialSnapshot = snapshot([liveQuota])
        let live = model.studioLiveReadingsForAlerts(partialSnapshot, at: now)
        try check(live.providers[account.id] == liveQuota, "A partial reading remains live in Studio")
        let helper = try StandaloneQuotaFetcher.publishHelperSnapshot(
            partialSnapshot, results: [result(account, liveQuota, source: .antigravityCLI)], previous: nil,
            accounts: [account], at: now, to: fixture.snapshotURL, forceWrite: true
        )
        try check(helper.alertSnapshot.providers[account.id] == liveQuota,
                  "The sync helper must forward a partial Antigravity reading to the same evaluator")

        let openRouter = reading(40, nil, provider: .openrouter)
        let uncapped = step(openRouter, original)
        try check(uncapped.state?.weeklyLeft == 100, "OpenRouter no-cap keeps its existing evaluation")
    }

    private static func checkLiveCopilotWindows() throws {
        let account = ProviderAccount(id: "synthetic-copilot", provider: .copilot, label: "Synthetic")
        let reset = t(24 * 86_400)
        let iso = ISO8601DateFormatter().string(from: reset)
        let settings = WidgetDisplaySettings()
        let preferences = NotificationPreferences(resetNotifications: true)
        let initial = QuotaNotificationManager.ProviderAlertState(
            sessionLeft: 0, weeklyLeft: 0, sessionPaceAlerted: true, weeklyPaceAlerted: true
        )

        func decode(_ chat: String?, _ premium: String?, hasReset: Bool = true) throws -> ProviderQuota {
            let buckets = [chat.map { "\"chat\":\($0)" }, premium.map { "\"premium_interactions\":\($0)" }]
                .compactMap { $0 }
                .joined(separator: ",")
            let resetField = hasReset ? "\"quota_reset_date_utc\":\"\(iso)\"," : ""
            let raw = "{\(resetField)\"quota_snapshots\":{\(buckets)}}"
            guard let quota = StandaloneQuotaFetcher.parseCopilotAPIUsage(Data(raw.utf8), account: account, now: now)
            else { throw Failure(description: "Copilot API decoding lost the quota account") }
            return quota
        }

        func stored(_ quota: ProviderQuota) throws -> ProviderQuota {
            let data = try SnapshotStore.encodeNormalized(snapshot([quota]))
            guard let reading = SnapshotStore.decodeNormalized(data: data, now: now)?.quota(forAccountID: account.id)
            else { throw Failure(description: "Copilot normalization lost the quota account") }
            return reading
        }

        let valid = #"{"percent_remaining":75}"#
        let negative = #"{"percent_remaining":-1}"#
        let invalidBuckets: [String?] = [
            negative, #"{"percent_remaining":101}"#, nil, "null", "{}",
            #"{"percent_remaining":null}"#, #"{"percent_remaining":"75%"}"#,
            #"{"percent_remaining":true}"#, #"{"percent_remaining":{}}"#, "false"
        ]
        for invalid in invalidBuckets {
            for missingChat in [true, false] {
                let quota = try decode(missingChat ? invalid : valid, missingChat ? valid : invalid)
                let missing = missingChat ? quota.session : quota.weekly
                let sibling = missingChat ? quota.weekly : quota.session
                let name = missingChat ? "Premium" : "Chat"
                let roundTrip = try stored(quota)
                let plan = QuotaResetPlan(quota: roundTrip, now: now)
                let summary = plan.circularAccessibilityLabel(settings: settings)
                if invalid == negative {
                    print("Copilot API \(missing.label) −1% | \(summary)")
                }
                try check(missing.isUnknown && missing.resetsAt == nil && !quota.isKnown(missing, at: now),
                          "A malformed live Copilot window must be unknown before any clamping")
                try check(sibling.label == name && sibling.shortWindow == "30d" && sibling.windowMinutes == 43_200
                          && sibling.leftPercent == 75 && sibling.resetsAt == reset && sibling.timeLeftPercent == 80
                          && quota.accountID == account.id && quota.accountLabel == account.displayName && quota.updatedAt == now,
                          "The independent Copilot limit retains its API timing and account metadata")

                try check(plan.windows[missingChat ? 0 : 1].state == .unknown
                          && plan.limitingWindow?.name == name && plan.limitingWindow?.exhausted == false
                          && summary.contains("\(name), 75% left") && !summary.contains("Wait")
                          && plan.compactGuidance(settings: settings).hasPrefix("\(name) budget only"),
                          "The circular widget keeps the valid budget and avoids false wait guidance")

                var notices: [String] = []
                let state = QuotaNotificationManager.evaluateReading(
                    quota, previous: initial, notifPrefs: preferences, displaySettings: settings, now: now
                ) { title, _ in notices.append(title) }
                let unknownSide = missingChat ? "Session" : "Weekly"
                let validSide = missingChat ? "Weekly" : "Session"
                try check(notices.contains(where: { $0.contains("\(validSide) Reset") })
                          && notices.allSatisfy { !$0.contains(" \(unknownSide) ") }
                          && (missingChat ? state?.sessionLeft : state?.weeklyLeft) == 0
                          && (missingChat ? state?.sessionPaceAlerted : state?.weeklyPaceAlerted) == true
                          && (missingChat ? state?.weeklyLeft : state?.sessionLeft) == 75,
                          "Only the valid live Copilot window can update or emit alerts")
            }
        }

        let bothUnknown = try stored(decode(nil, #"{"percent_remaining":null}"#))
        let unknownPlan = QuotaResetPlan(quota: bothUnknown, now: now)
        try check(bothUnknown.session.isUnknown && bothUnknown.weekly.isUnknown
                  && unknownPlan.limitingWindow == nil && !unknownPlan.guidance(settings: settings).contains("Wait"),
                  "Two unobserved limits cannot produce a budget or wait recommendation")

        let unlimited = try decode(#"{"unlimited":true,"percent_remaining":"unreported"}"#, #"{"percent_remaining":0}"#)
        let roundTripZero = try stored(unlimited)
        let wait = QuotaResetPlan(quota: roundTripZero, now: now)
        try check(unlimited.session.leftPercent == 100 && unlimited.session.resetsAt == reset
                  && !unlimited.session.isUnknown && unlimited.isKnown(unlimited.session, at: now)
                  && wait.windows[0].state == .unverified && wait.limitingWindow?.name == "Premium"
                  && wait.limitingWindow?.exhausted == true && wait.guidance(settings: settings).contains("Wait"),
                  "Explicit unlimited keeps its live behavior and a genuine zero still produces wait advice")

        let amounts = try stored(decode(#"{"percent_remaining":0.125,"unlimited":false}"#, #"{"percent_remaining":100}"#))
        let fractional = QuotaResetPlan(quota: amounts, now: now)
        try check(amounts.session.leftPercent == 0.125 && fractional.windows[0].percent(showUsed: false) == "<1%"
                  && fractional.limitingWindow?.exhausted == false
                  && amounts.weekly.leftPercent == 100 && amounts.weekly.resetsAt == reset && !amounts.weekly.isUnknown,
                  "Near-zero fractions and genuine dated 100% survive normalization")

        let undated = try decode(valid, #"{"percent_remaining":75,"unlimited":"invalid"}"#, hasReset: false)
        try check(undated.session.resetsAt == nil && undated.session.timeLeftPercent == 50
                  && undated.weekly.leftPercent == 75 && !undated.weekly.isUnknown,
                  "A valid percentage survives absent timing and an invalid unlimited field")
        print("Live Copilot quota decoding, circular advice and per-window alerts passed")
    }

    private static func checkStoredProviderInputs() throws {
        let sessionReset = t(2 * 3600)
        let weeklyReset = t(4 * 86_400)
        let previous = QuotaNotificationManager.ProviderAlertState(
            sessionLeft: 40, weeklyLeft: 40, sessionPaceAlerted: true, weeklyPaceAlerted: true
        )
        let settings = WidgetDisplaySettings()
        var hidden = settings
        hidden.showPercentageText = false
        hidden.showResetTime = false
        for provider in [TrackedProvider.gemini, .cursor, .windsurf] {
            let account = ProviderAccount.defaultAccount(for: provider)
            for bad in [-1, 101] {
                for missingSession in [true, false] {
                    // JSON decoding bypasses InAppUsageEntry's public clamping initializer.
                    let raw = """
                    {"sessionLeft":\(missingSession ? bad : 75),"weeklyLeft":\(missingSession ? 75 : bad),
                    "sessionResetsAt":\(sessionReset.timeIntervalSinceReferenceDate),
                    "weeklyResetsAt":\(weeklyReset.timeIntervalSinceReferenceDate),"updatedAt":\(now.timeIntervalSinceReferenceDate)}
                    """
                    let entry = try JSONDecoder().decode(InAppUsageEntry.self, from: Data(raw.utf8))
                    guard let result = StandaloneQuotaFetcher.makeInAppUsageResult(entry, account: account, now: now),
                          let quota = result.quota else {
                        throw Failure(description: "Invalid stored usage must preserve its independent sibling")
                    }
                    let data = try SnapshotStore.encodeNormalized(snapshot([quota]))
                    let loaded = SnapshotStore.decodeNormalized(data: data, now: now)?.quota(for: provider)
                    let plan = QuotaResetPlan(quota: loaded, now: now)
                    let badWindow = missingSession ? quota.session : quota.weekly
                    let goodWindow = missingSession ? quota.weekly : quota.session
                    let name = missingSession ? "Weekly" : "Session"
                    let summary = plan.circularAccessibilityLabel(settings: settings)
                    print("Stored \(provider.displayName) \(badWindow.label) \(bad)% | \(summary)")
                    try check(badWindow.isUnknown && badWindow.resetsAt == nil && goodWindow.leftPercent == 75
                              && goodWindow.resetsAt == (missingSession ? weeklyReset : sessionReset)
                              && quota.updatedAt == now && result.source == .manualEntry,
                              "Invalid stored remaining percentages must stay unknown")
                    try check(plan.windows[missingSession ? 0 : 1].state == .unknown && plan.limitingWindow?.metrics.leftPercent == 75
                              && !summary.contains("Wait")
                              && !plan.circularAccessibilityLabel(settings: hidden).contains("\(name), 75% left"),
                              "Cold reload retains the good budget, with measurement text subject to visibility settings")
                    var notices: [String] = []
                    let state = QuotaNotificationManager.evaluateReading(
                        quota, previous: previous, notifPrefs: .init(resetNotifications: true),
                        displaySettings: settings, now: now
                    ) { title, _ in notices.append(title) }
                    try check(notices == ["\(quota.displayTitle) \(name) Reset"]
                              && (missingSession ? state?.sessionLeft : state?.weeklyLeft) == 40
                              && (missingSession ? state?.sessionPaceAlerted : state?.weeklyPaceAlerted) == true,
                              "Only the measured stored window may affect alerts")
                }
            }
            let exhausted = InAppUsageEntry(sessionLeft: 0, sessionResetsAt: sessionReset,
                                            weeklyLeft: 75, weeklyResetsAt: weeklyReset, updatedAt: now)
            let quota = StandaloneQuotaFetcher.makeInAppUsageResult(exhausted, account: account, now: now)?.quota
            let data = try SnapshotStore.encodeNormalized(snapshot([quota].compactMap { $0 }))
            let loaded = SnapshotStore.decodeNormalized(data: data, now: now)?.quota(for: provider)
            try check(loaded?.session.leftPercent == 0 && loaded?.session.resetsAt == sessionReset
                      && QuotaResetPlan(quota: loaded, now: now).guidance(settings: settings).contains("Wait"),
                      "Verified stored zero retains dated depletion and wait guidance")
            var invalidTiming = exhausted
            invalidTiming.sessionLeft = -1
            invalidTiming.sessionResetsAt = Date(timeIntervalSince1970: 0)
            try check(StandaloneQuotaFetcher.makeInAppUsageResult(invalidTiming, account: account, now: now) == nil,
                      "Invalid percentages do not bypass stored reset-time validation")
        }
    }

    private static func checkOpenRouterDailyCounts() throws {
        let account = ProviderAccount.defaultAccount(for: .openrouter)
        let budget = #""effective_budget":{"limit_usd":20,"remaining_usd":15,"reset_interval":"weekly"}"#

        func decode(_ daily: String?, monetary: String? = nil) throws -> ProviderQuota {
            let fields = [daily.map { "\"free_model_daily_requests\":\($0)" }, monetary]
                .compactMap { $0 }.joined(separator: ",")
            let raw = Data("{\"data\":{\(fields)}}".utf8)
            guard let reading = StandaloneQuotaFetcher.parseOpenRouterUsage(raw, account: account, now: now) else {
                throw Failure(description: "Invalid daily counts must preserve independent OpenRouter monetary data")
            }
            return reading.quota
        }

        let invalid: [String?] = [
            #"{"limit":10,"remaining":-1}"#,
            nil, "null", "{}", "false", #"{"limit":10}"#, #"{"remaining":5}"#,
            #"{"limit":0,"remaining":0}"#, #"{"limit":-1,"remaining":0}"#,
            #"{"limit":10,"remaining":11}"#,
            #"{"limit":10,"remaining":5,"used":4}"#, #"{"limit":10,"remaining":0,"used":-1}"#,
            #"{"limit":10,"remaining":0,"used":11}"#, #"{"limit":10,"remaining":"5"}"#,
            #"{"limit":10,"remaining":0,"used":true}"#
        ]
        let settings = WidgetDisplaySettings()
        for daily in invalid {
            let quota = try decode(daily, monetary: budget)
            let data = try SnapshotStore.encodeNormalized(snapshot([quota]))
            let cold = SnapshotStore.decodeNormalized(data: data, now: now)?.quota(for: .openrouter)
            let plan = QuotaResetPlan(quota: cold, now: now)
            print("OpenRouter daily \(daily ?? "omitted") | \(plan.circularAccessibilityLabel(settings: settings))")
            try check(quota.session.isUnknown && quota.session.resetsAt == nil && quota.weekly.leftPercent == 75
                      && quota.weekly.resetsAt != nil && quota.updatedAt == now
                      && plan.windows[0].state == .unknown && plan.limitingWindow?.metrics.leftPercent == 75
                      && !plan.guidance(settings: settings).contains("Wait"),
                      "Invalid daily counts are unknown and do not replace the real monetary budget")
            let previous = QuotaNotificationManager.ProviderAlertState(
                sessionLeft: 40, weeklyLeft: 40, sessionPaceAlerted: true, weeklyPaceAlerted: true
            )
            var notices: [String] = []
            let state = QuotaNotificationManager.evaluateReading(
                quota, previous: previous, notifPrefs: .init(resetNotifications: true),
                displaySettings: settings, now: now
            ) { title, _ in notices.append(title) }
            try check(notices == ["OpenRouter Weekly Reset"] && state?.sessionLeft == 40
                      && state?.sessionPaceAlerted == true && state?.weeklyLeft == 75,
                      "Unknown daily counts leave alert history intact while the monetary sibling can reset")
        }

        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(secondsFromGMT: 0)!
        let midnight = utc.date(byAdding: .day, value: 1, to: utc.startOfDay(for: now))
        for daily in [#"{"limit":10,"remaining":5,"used":5}"#, #"{"limit":10,"remaining":5}"#,
                      #"{"limit":10,"remaining":5,"used":null}"#] {
            let partial = try decode(daily, monetary: budget)
            try check(partial.session.leftPercent == 50 && partial.session.resetsAt == midnight && !partial.session.isUnknown,
                      "A measured remaining count stays valid when the matching used count is present, absent or null")
        }
        for daily in [#"{"limit":10,"remaining":0}"#, #"{"limit":10,"remaining":0,"used":10}"#] {
            let exhausted = try decode(daily, monetary: budget)
            try check(!exhausted.session.isUnknown && exhausted.session.leftPercent == 0 && exhausted.session.resetsAt == midnight
                      && QuotaResetPlan(quota: exhausted, now: now).limitingWindow?.exhausted == true,
                      "A measured zero remaining, including a fully consumed count, is genuine exhaustion")
        }
        let capped = [#""effective_budget":{"limit_usd":20,"remaining_usd":-3,"reset_interval":"weekly"}"#,
                      #""limit":20,"limit_remaining":-3,"limit_reset":"weekly""#]
        for monetary in capped {
            let overdrawn = try decode(nil, monetary: monetary)
            try check(overdrawn.session.isUnknown && !overdrawn.weekly.isUnknown && overdrawn.weekly.leftPercent == 0
                      && overdrawn.weekly.resetsAt != nil && QuotaResetPlan(quota: overdrawn, now: now).limitingWindow?.exhausted == true,
                      "The monetary budget remains exhausted on a real overdraw")
        }
        let uncapped = try decode(nil)
        try check(uncapped.session.isUnknown && uncapped.weekly.label == "No cap" && uncapped.weekly.leftPercent == 100
                  && uncapped.weekly.resetsAt == nil && uncapped.isKnown(uncapped.weekly, at: now),
                  "Absent daily counts do not interfere with live monetary no-cap")
        let credits = StandaloneQuotaFetcher.parseOpenRouterUsage(
            Data(#"{"data":{"free_model_daily_requests":{"limit":10,"remaining":"invalid"}}}"#.utf8),
            creditsBody: Data(#"{"data":{"total_credits":20,"total_usage":5}}"#.utf8), account: account, now: now
        )?.quota
        try check(credits?.session.isUnknown == true && credits?.weekly.label == "Credits" && credits?.weekly.leftPercent == 75,
                  "Malformed typed counts do not discard an independently measured credit balance")
    }

    private static func checkLocalJSONWindows(in fixture: Fixture) throws {
        let definition = CustomProviderDefinition(id: "synthetic-hook", name: "Synthetic Hook")!
        let custom = TrackedProvider(definition: definition)!
        let sessionReset = t(2 * 3600)
        let weeklyReset = t(4 * 86_400)
        let preferences = NotificationPreferences(resetNotifications: true)
        let settings = WidgetDisplaySettings()
        let previous = QuotaNotificationManager.ProviderAlertState(
            sessionLeft: 40, weeklyLeft: 40, sessionPaceAlerted: true, weeklyPaceAlerted: true
        )
        var matches = true

        for provider in [custom, .gemini] {
            let file = fixture.root.appendingPathComponent("\(provider.rawValue).json")
            let account = ProviderAccount(id: provider.rawValue, provider: provider, customDropInPath: file.path)
            let fixturePath = fixture.root.path.hasSuffix("/") ? fixture.root.path : fixture.root.path + "/"
            guard account.customDropInPath != nil, account.expandedDropInURL.path.hasPrefix(fixturePath) else {
                throw Failure(description: "The local quota hook must be inside the disposable fixture")
            }

            func read(_ session: Any?, _ weekly: Any?) throws -> ProviderQuota? {
                var payload: [String: Any] = [
                    "sessionResetsAt": sessionReset.ISO8601Format(), "sessionWindowMinutes": 300, "sessionLabel": "Custom Session",
                    "weeklyResetsAt": weeklyReset.ISO8601Format(), "weeklyWindowMinutes": 10_080, "weeklyLabel": "Custom Weekly"
                ]
                payload["sessionLeft"] = session
                payload["weeklyLeft"] = weekly
                try JSONSerialization.data(withJSONObject: payload).write(to: file)
                try FileManager.default.setAttributes([.posixPermissions: 0o600, .modificationDate: now], ofItemAtPath: file.path)
                return StandaloneQuotaFetcher.DropInPolicy.allowed.read(account: account, at: now)
            }

            func storedPlan(_ quota: ProviderQuota) throws -> QuotaResetPlan {
                let snapshot = PaceSnapshot(generatedAt: now, providerQuotas: [quota],
                                            customProviders: provider.isCustom ? [definition] : [])
                let data = try SnapshotStore.encodeNormalized(snapshot)
                guard let restored = SnapshotStore.decodeNormalized(data: data, now: now)?.quota(for: provider) else {
                    throw Failure(description: "The local quota account was lost during cold reload")
                }
                return QuotaResetPlan(quota: restored, now: now)
            }

            for value in [-1, 101, NSNull(), nil] as [Any?] {
                for missingSession in [true, false] {
                    guard let quota = try read(missingSession ? value : 75, missingSession ? 75 : value) else {
                        throw Failure(description: "The local quota hook must keep an independent valid limit")
                    }
                    let unknown = missingSession ? quota.session : quota.weekly
                    let valid = missingSession ? quota.weekly : quota.session
                    let name = missingSession ? "Weekly" : "Session"
                    let plan = try storedPlan(quota)
                    let guidance = plan.circularAccessibilityLabel(settings: settings)
                    var notices: [String] = []
                    let state = QuotaNotificationManager.evaluateReading(
                        quota, previous: previous, notifPrefs: preferences, displaySettings: settings, now: now
                    ) { title, _ in notices.append(title) }
                    if value as? Int == -1 {
                        print("Local JSON \(provider.displayName) \(unknown.label) −1% | \(guidance) | \(notices.joined(separator: ", "))")
                    }
                    matches = matches && unknown.isUnknown && unknown.resetsAt == nil
                        && valid.leftPercent == 75 && valid.label == "Custom \(name)"
                        && valid.resetsAt == (missingSession ? weeklyReset : sessionReset) && quota.updatedAt == now
                        && plan.windows[missingSession ? 0 : 1].state == .unknown
                        && plan.limitingWindow?.metrics.leftPercent == 75 && !guidance.contains("Wait")
                        && notices == ["\(quota.displayTitle) \(name) Reset"]
                        && (missingSession ? state?.sessionLeft : state?.weeklyLeft) == 40
                        && (missingSession ? state?.sessionPaceAlerted : state?.weeklyPaceAlerted) == true
                        && (missingSession ? state?.weeklyLeft : state?.sessionLeft) == 75
                }
            }

            guard let zero = try read(0, 75), let bothInvalid = try read(-1, 101) else {
                throw Failure(description: "The shared hook dropped a typed numeric fixture")
            }
            let zeroPlan = try storedPlan(zero)
            let unknownPlan = try storedPlan(bothInvalid)
            try check(!zero.session.isUnknown && zeroPlan.limitingWindow?.exhausted == true
                      && zeroPlan.guidance(settings: settings).contains("Wait"),
                      "A genuine zero retains dated depletion and wait guidance")
            matches = matches && bothInvalid.session.isUnknown && bothInvalid.weekly.isUnknown
                && unknownPlan.limitingWindow == nil && !unknownPlan.guidance(settings: settings).contains("Wait")
            var unknownNotices: [String] = []
            let newState = QuotaNotificationManager.evaluateReading(
                bothInvalid, previous: nil, notifPrefs: preferences, displaySettings: settings, now: now
            ) { title, _ in unknownNotices.append(title) }
            matches = matches && newState == nil && unknownNotices.isEmpty
            let bothMissing = try read(nil, NSNull())
            let malformed = try read("75", 75)
            try check(bothMissing == nil && malformed == nil,
                      "A wholly missing file and a mistyped percentage still fail the typed file check")
        }

        try check(matches, "The shared local JSON hook must preserve valid limits without false Wait advice or alerts")
    }

    private static func checkCopilotDropIn(in fixture: Fixture) async throws {
        let account = ProviderAccount(id: "copilot", provider: .copilot,
                                      customDropInPath: fixture.root.appendingPathComponent("copilot.json").path)
        let file = account.expandedDropInURL
        let reset = t(24 * 86_400)
        let fixturePath = fixture.root.path.hasSuffix("/") ? fixture.root.path : fixture.root.path + "/"
        guard account.isDefault, account.customDropInPath != nil, file.path.hasPrefix(fixturePath) else {
            throw Failure(description: "The Copilot hook must be inside the disposable fixture")
        }

        var matches = true
        for bad in [-1.0, 101.0, nil] as [Double?] {
            for missingChat in [true, false] {
                var payload: [String: Any] = [
                    "sessionResetsAt": reset.ISO8601Format(), "sessionWindowMinutes": 43_200, "sessionLabel": "Custom Chat",
                    "weeklyResetsAt": reset.ISO8601Format(), "weeklyWindowMinutes": 43_200, "weeklyLabel": "Custom Premium"
                ]
                payload["sessionLeft"] = missingChat ? bad : 75
                payload["weeklyLeft"] = missingChat ? 75 : bad
                try JSONSerialization.data(withJSONObject: payload).write(to: file)
                try FileManager.default.setAttributes([.posixPermissions: 0o600, .modificationDate: now], ofItemAtPath: file.path)
                let fetch = await StandaloneQuotaFetcher.fetchCopilot(
                    account: account, preferences: FetchPreferences(disableKeychainAccess: true), now: now
                )
                guard fetch.source == .localDropIn, let reading = fetch.quota else {
                    throw Failure(description: "The isolated Copilot hook did not load through the production fallback")
                }
                let missing = missingChat ? reading.session : reading.weekly
                let sibling = missingChat ? reading.weekly : reading.session
                let name = missingChat ? "Premium" : "Chat"
                let data = try SnapshotStore.encodeNormalized(snapshot([reading]))
                let saved = SnapshotStore.decodeNormalized(data: data, now: now)?.quota(for: .copilot)
                let plan = QuotaResetPlan(quota: saved, now: now)
                let guidance = plan.circularAccessibilityLabel(settings: .init())
                if bad == -1 {
                    print("Copilot drop-in \(missing.label) −1% | \(guidance)")
                }
                matches = matches && missing.isUnknown && missing.resetsAt == nil && sibling.leftPercent == 75
                    && sibling.label == "Custom \(name)" && sibling.resetsAt == reset && reading.updatedAt == now
                    && plan.windows[missingChat ? 0 : 1].state == .unknown && plan.limitingWindow?.name == name
                    && guidance.contains("\(name), 75% left") && !guidance.contains("Wait")
            }
        }
        try check(matches, "The Copilot legacy file must preserve each valid limit without inventing a dated zero")

        for invalidTiming in [
            #"{"sessionLeft":-1,"sessionResetsAt":"invalid","weeklyLeft":75}"#,
            #"{"sessionLeft":-1,"sessionWindowMinutes":0,"weeklyLeft":75}"#
        ] {
            try Data(invalidTiming.utf8).write(to: file)
            try FileManager.default.setAttributes([.posixPermissions: 0o600, .modificationDate: now], ofItemAtPath: file.path)
            let result = await StandaloneQuotaFetcher.fetchCopilot(
                account: account, preferences: FetchPreferences(disableKeychainAccess: true), now: now
            )
            try check(result.source == .unavailable && result.quota == nil,
                      "A malformed Copilot percentage cannot bypass legacy file timing checks")
        }
    }

    private static func checkImportedAlertWindows(in run: Fixture) throws {
        let account = ProviderAccount.defaultAccount(for: .copilot)
        let model = run.model(accounts: [account])
        let preferences = NotificationPreferences(resetNotifications: true)
        let epoch = Int(now.timeIntervalSince1970)
        var matches = true

        for missing in [ResetWindow.session, .weekly] {
            let sessionMissing = missing == .session
            let raw = """
            {
                "schemaVersion": 1, "generatedAtEpoch": \(epoch),
                "providers": [{
                    "provider": "copilot",
                    "session": {"leftPercent": \(sessionMissing ? -1 : 0), "windowMinutes": 300, "resetsAtEpoch": \(epoch + 120)},
                    "weekly": {"leftPercent": \(sessionMissing ? 75 : 101), "windowMinutes": 10080, "resetsAtEpoch": \(epoch + 120)}
                }]
            }
            """
            guard let imported = SnapshotStore.decodeNormalized(data: Data(raw.utf8), now: now),
                  let quota = imported.quota(for: .copilot) else {
                throw Failure(description: "Malformed Copilot input lost its valid sibling")
            }
            let initial = QuotaNotificationManager.ProviderAlertState(
                sessionLeft: sessionMissing ? 0 : 40, weeklyLeft: sessionMissing ? 8 : 0,
                sessionPaceAlerted: sessionMissing, weeklyPaceAlerted: !sessionMissing
            )
            let fixture = Fixture(root: try run.makeDirectory("imported-\(missing.rawValue)"))
            let studio = model.studioLiveReadingsForAlerts(imported, at: now)
            let results = [result(account, quota, source: .cached)]
            let helper = try StandaloneQuotaFetcher.publishHelperSnapshot(
                imported, results: results, previous: nil,
                accounts: [account], at: now, to: fixture.snapshotURL, forceWrite: true
            )
            for (path, alertSnapshot) in [("Studio", studio), ("Helper", helper.alertSnapshot)] {
                var notices: [String] = []
                let state = alertSnapshot.quota(for: .copilot).flatMap {
                    QuotaNotificationManager.evaluateReading(
                        $0, previous: initial, notifPrefs: preferences,
                        displaySettings: model.displaySettings, now: now
                    ) { title, _ in notices.append(title) }
                }
                let session = state?.sessionLeft.map(String.init) ?? "none"
                let weekly = state?.weeklyLeft.map(String.init) ?? "none"
                let sessionPace = state?.sessionPaceAlerted == true
                let weeklyPace = state?.weeklyPaceAlerted == true
                let decisions = notices.isEmpty ? "none" : notices.joined(separator: ", ")
                print("Imported \(missing.rawValue) | \(path) | \(decisions) | session \(session) | weekly \(weekly) | pace \(sessionPace)/\(weeklyPace)")
                if sessionMissing {
                    matches = matches && notices == ["Copilot Weekly Reset"] && state?.sessionLeft == 0
                        && state?.sessionPaceAlerted == true && state?.weeklyLeft == 75
                } else {
                    matches = matches && notices.contains("Copilot Session Depleted")
                        && notices.allSatisfy { $0 == "Copilot Session Depleted" || $0 == "Copilot Session Over Pace" }
                        && state?.sessionLeft == 0 && state?.weeklyLeft == 0 && state?.weeklyPaceAlerted == true
                }
            }

            let reset = now.addingTimeInterval(120)
            let expiredFixture = Fixture(root: try run.makeDirectory("expired-imported-\(missing.rawValue)"))
            let expired = try StandaloneQuotaFetcher.publishHelperSnapshot(
                imported, results: results, previous: nil,
                accounts: [account], at: reset, to: expiredFixture.snapshotURL, forceWrite: true
            )
            try check(expired.alertSnapshot.providers.isEmpty, "A crossed reset must not become helper alert evidence")

            let later = now.addingTimeInterval(901)
            let staleFixture = Fixture(root: try run.makeDirectory("stale-imported-\(missing.rawValue)"))
            let stale = try StandaloneQuotaFetcher.publishHelperSnapshot(
                imported, results: results, previous: nil,
                accounts: [account], at: later, to: staleFixture.snapshotURL, forceWrite: true
            )
            try check(stale.alertSnapshot.providers.isEmpty, "A stale imported sibling must not become helper alert evidence")
        }
        try check(matches, "Malformed imported Copilot windows must leave alert history and pace flags intact in Studio and the helper")
    }

    nonisolated private static func t(_ seconds: TimeInterval) -> Date {
        now.addingTimeInterval(seconds)
    }

    private static func snapshot(_ readings: [ProviderQuota], at date: Date = now) -> PaceSnapshot {
        PaceSnapshot(generatedAt: date, providers: Dictionary(uniqueKeysWithValues: readings.map { ($0.id, $0) }),
                     isLiveData: !readings.isEmpty)
    }

    private static func quota(
        _ account: ProviderAccount, weekly: Double, observedAt: Date = now, weeklyReset: Date = t(86_400)
    ) -> ProviderQuota {
        ProviderQuota(
            provider: account.provider,
            accountID: account.id,
            accountLabel: account.label,
            session: .make(label: "Session", shortWindow: "5h", windowMinutes: 300, leftPercent: 70,
                           resetsAt: t(3600), now: observedAt),
            weekly: .make(label: "Weekly", shortWindow: "7d", windowMinutes: 10080, leftPercent: weekly,
                          resetsAt: weeklyReset, now: observedAt),
            updatedAt: observedAt
        )
    }

    private static func result(
        _ account: ProviderAccount, _ quota: ProviderQuota?, source: ProviderDataSource
    ) -> ProviderFetchResult {
        ProviderFetchResult(provider: account.provider, accountID: account.id, accountLabel: account.label,
                            quota: quota, source: source, elapsedMs: 1, note: nil)
    }

    private static func accountQuota(_ account: ProviderAccount, in model: StudioViewModel) -> StudioAccountQuota? {
        model.studioAccountQuotas.first { $0.id == account.id }
    }

    private static func codexWindow(minutes: Int, used: Double, reset: Date) -> String {
        #"{"windowDurationMins":\#(minutes),"usedPercent":\#(used),"resetsAt":\#(Int(reset.timeIntervalSince1970))}"#
    }

    private static func codexReply(
        for account: ProviderAccount, plan: ResetPlan, primary: String, secondary: String = "null",
        at date: Date, identified: Bool = true
    ) -> ResetCodexReader.Reading {
        let identity = identified ? #""accountId":"studio-fixture-\#(account.id)","# : ""
        let row = #"{"id":2,"result":{\#(identity)"rateLimits":{"planType":"\#(plan.rawValue)","primary":\#(primary),"secondary":\#(secondary)},"rateLimitResetCredits":{"availableCount":1,"credits":[{"id":"fixture-credit","resetType":"codexRateLimits","status":"available","expiresAt":null}]}}}"#
        return ResetCodexReader.decode(Data(row.utf8), profile: ResetProfileKey(account: account)!, at: date)!
    }

    private static func partialResult(
        _ reading: ResetCodexReader.Reading, account: ProviderAccount, fixture: Fixture, at date: Date
    ) async -> ProviderFetchResult {
        await StandaloneQuotaFetcher.fetchCodex(account: account, preferences: FetchPreferences(),
                                                now: date, defaultCodexRoot: fixture.absentRollouts) { _, _ in reading }
    }

    private static func verifyPlan(
        _ reading: ResetCodexReader.Reading, in ledger: ResetHistoryStore, model: StudioViewModel, at date: Date
    ) throws {
        try ledger.recordCodex(reading, for: reading.scope.profile, at: date)
        model.resetEvidence[codex.id] = try ledger.evidence(for: codex, credentialUseAllowed: true, at: date)
    }

    private static func supersededCodexQuota(
        in fixture: Fixture, plan: ResetPlan, window: ResetWindow, duration: Int
    ) async throws {
        let work = ProviderAccount(id: "codex-work", provider: .codex,
                                   configDirectory: fixture.root.appendingPathComponent("codex-work").path)
        let model = fixture.model(accounts: [codex, work])
        let ledger = ResetHistoryStore(directory: fixture.root.appendingPathComponent("ledger"))
        let old = quota(codex, weekly: 82, observedAt: t(-30))
        let oldReading = result(codex, old, source: .codexAppServer)
        let olderRequest = model.beginStudioQuotaRefresh(accounts: model.accounts)
        model.applyStudioQuotaProgress(oldReading, request: olderRequest, at: now)
        model.applyStudioQuotaProgress(result(work, quota(work, weekly: 68), source: .codexAppServer),
                                       request: olderRequest, at: now)
        model.labAccountID = codex.id
        try check(accountQuota(codex, in: model)?.currentMetric(for: .weekly, at: now)?.leftPercent == 82,
                  "\(plan): work must begin with the actual Plus Weekly balance")

        let reply = codexReply(for: codex, plan: plan, primary: codexWindow(minutes: duration, used: 86, reset: t(300)), at: now)
        try verifyPlan(reply, in: ledger, model: model, at: now)
        let partial = await partialResult(reply, account: codex, fixture: fixture, at: now)
        let request = model.beginStudioQuotaRefresh(accounts: model.accounts)
        model.applyStudioQuotaProgress(partial, request: request, at: now)
        let newQuota = accountQuota(codex, in: model)
        try check(newQuota?.windows == [window] && newQuota?.currentMetric(for: window, at: now)?.leftPercent == 14,
                  "\(plan): Studio must show the supported window and the new balance")
        model.applyStudioQuotaProgress(oldReading, request: olderRequest, at: t(1))
        try check(accountQuota(codex, in: model)?.currentMetric(for: window, at: t(1))?.leftPercent == 14,
                  "\(plan): late progress from the previous refresh must not replace the new balance")
        let finished = model.finishStudioQuotaRefresh(snapshot([old]), results: [partial], request: request, at: now)
        if let finished { model.liveSnapshot = finished }
        try check(finished != nil, "\(plan): the current partial refresh should finish")

        for clock in [t(300), t(660)] {
            model.clockNow = clock
            let row = accountQuota(codex, in: model)
            let projected = model.studioSnapshot.quota(forAccountID: codex.id)
            let expectedLayout: ProviderQuota.PlanWindowLayout = window == .weekly ? .weeklyOnly : .sessionOnly
            try check(model.labAccountID == codex.id && model.studioPartialQuota(for: codex.id) == nil
                      && row?.windows == [window]
                      && accountQuota(work, in: model)?.currentMetric(for: .weekly, at: clock)?.leftPercent == 68,
                      "\(plan): expiry should preserve the selected account and its supported window alongside Work")
            try check((projected == nil || (projected?.planWindowLayout == expectedLayout
                        && projected?.activeWindows.allSatisfy { !(projected?.isKnown($0, at: clock) ?? true) } == true))
                      && row?.currentMetric(for: .session, at: clock) == nil
                      && row?.currentMetric(for: .weekly, at: clock) == nil
                      && row?.currentMetric(for: .monthly, at: clock) == nil,
                      "\(plan): expiry must not revive the superseded Plus balance in any projection")
        }

        model.resetEvidence = [:]
        let waiting = model.beginStudioQuotaRefresh(accounts: model.accounts)
        let unavailable = result(codex, nil, source: .unavailable)
        if let duringReload = model.finishStudioQuotaRefresh(snapshot([old]), results: [unavailable], request: waiting, at: t(660)) {
            model.liveSnapshot = duringReload
        }
        let reloaded = model.studioSnapshot.quota(forAccountID: codex.id)
        let expectedLayout: ProviderQuota.PlanWindowLayout = window == .weekly ? .weeklyOnly : .sessionOnly
        try check((reloaded == nil || (reloaded?.planWindowLayout == expectedLayout
                    && reloaded?.activeWindows.allSatisfy { !(reloaded?.isKnown($0, at: t(660)) ?? true) } == true))
                  && model.labAccountID == codex.id
                  && accountQuota(codex, in: model)?.windows == [window],
                  "\(plan): loading evidence must not revive unbound fallback quota or show unsupported windows")

        model.clockNow = t(720)
        let updated = quota(codex, weekly: 45, observedAt: model.clockNow)
        let newerResult = result(codex, updated, source: .codexAppServer)
        let plus = codexReply(for: codex, plan: .plus, primary: codexWindow(minutes: 300, used: 30, reset: t(3600)),
                              secondary: codexWindow(minutes: 10080, used: 55, reset: t(86_400)), at: model.clockNow)
        try verifyPlan(plus, in: ledger, model: model, at: model.clockNow)
        let recovery = model.beginStudioQuotaRefresh(accounts: model.accounts)
        if let recovered = model.finishStudioQuotaRefresh(snapshot([updated], at: model.clockNow), results: [newerResult],
                                                           request: recovery, at: model.clockNow) {
            model.liveSnapshot = recovered
        }
        let restored = accountQuota(codex, in: model)
        try check(restored?.windows == [.session, .weekly] && restored?.currentMetric(for: .weekly, at: model.clockNow)?.leftPercent == 45,
                  "\(plan): a newer complete Plus reading must restore the correct windows and balance")
    }

    private static func codexRestart(in fixture: Fixture, plan: ResetPlan) async throws {
        let home = try fixture.makeDirectory("codex-root")
        let ledgerURL = fixture.root.appendingPathComponent("ledger", isDirectory: true)
        let ledger = ResetHistoryStore(directory: ledgerURL)
        let profile = ResetProfileKey(account: codex)!
        let work = ProviderAccount(id: "codex-work", provider: .codex,
                                   configDirectory: try fixture.makeDirectory("work-root").path)
        let workQuota = quota(work, weekly: 61, observedAt: t(-30))
        let workResult = result(work, workQuota, source: .codexSessionLog)
        let recent = plan == .pro200
        let checkedAt = t(recent ? 60 : 660)
        let older = t(-30)
        let calendar = Calendar.current

        func writeRollout(weekly: Int, at date: Date) throws {
            let parts = calendar.dateComponents([.year, .month, .day], from: date)
            let name = String(format: "sessions/%04d/%02d/%02d", parts.year!, parts.month!, parts.day!)
            let directory = home.appendingPathComponent(name, isDirectory: true)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let file = directory.appendingPathComponent("personal.jsonl")
            let log = #"{"timestamp":"\#(date.ISO8601Format())","payload":{"rate_limits":{"primary":{"used_percent":15,"window_minutes":300,"resets_at":\#(Int(t(3600).timeIntervalSince1970))},"secondary":{"used_percent":\#(100 - weekly),"window_minutes":10080,"resets_at":\#(Int(t(86_400).timeIntervalSince1970))}}}}"#
            try Data(log.utf8).write(to: file)
            try FileManager.default.setAttributes([.posixPermissions: 0o600, .modificationDate: date], ofItemAtPath: file.path)
        }

        try writeRollout(weekly: 82, at: older)
        let unguarded = await StandaloneQuotaFetcher.fetchCodex(account: codex, preferences: FetchPreferences(),
                                                               now: checkedAt, defaultCodexRoot: home) { _, _ in nil }
        guard let old = unguarded.quota else { throw Failure(description: "The old Plus rollout fixture is invalid") }
        try check(unguarded.source == .codexSessionLog && old.updatedAt == older && old.weekly.leftPercent == 82,
                  "Without newer evidence, the synthetic rollout is eligible and measures 82%")
        let plus = codexReply(for: codex, plan: .plus, primary: codexWindow(minutes: 300, used: 15, reset: t(3600)),
                              secondary: codexWindow(minutes: 10_080, used: 18, reset: t(86_400)), at: older)
        try ledger.recordCodex(plus, for: profile, at: older)
        let creditsOnly = codexReply(for: codex, plan: .plus, primary: "null", at: t(-10))
        try ledger.recordCodex(creditsOnly, for: profile, at: t(-10))
        let samePlan = await StandaloneQuotaFetcher.fetchCodex(account: codex, preferences: FetchPreferences(), now: t(-5),
                           defaultCodexRoot: home, resetHistoryStore: ledger) { _, _ in nil }
        try check(samePlan.quota?.weekly.leftPercent == 82 && samePlan.quota?.updatedAt == older,
                  "A later credit-only check cannot disqualify an eligible full rollout from the same plan")
        let replacement = codexReply(for: codex, plan: plan, primary: codexWindow(minutes: recent ? 10_080 : 43_200,
                                    used: 86, reset: t(recent ? 45 : 300)), at: now)
        let first = fixture.model(accounts: [codex, work])
        try verifyPlan(replacement, in: ledger, model: first, at: now)
        let initial = await partialResult(replacement, account: codex, fixture: fixture, at: now)
        let initialRequest = first.beginStudioQuotaRefresh(accounts: first.accounts)
        first.applyStudioQuotaProgress(initial, request: initialRequest, at: now)
        let window: ResetWindow = recent ? .weekly : .monthly
        try check(accountQuota(codex, in: first)?.currentMetric(for: window, at: now)?.leftPercent == 14,
                  "The first model sees verified \(plan) before the replacement window expires")

        let previous = snapshot([old, workQuota], at: older)
        try await rejectedLedgerStudio(in: Fixture(root: fixture.makeDirectory("rejected-ledger-snapshot")),
                                        ledgerURL: ledgerURL, codexRoot: home, oldResult: unguarded,
                                        at: checkedAt, malformed: recent)
        try fixture.seed(previous)
        let reopenedLedger = ResetHistoryStore(directory: ledgerURL)
        let cutoff = try reopenedLedger.codexFullQuotaCutoff(for: profile)
        try check(cutoff == now && (try reopenedLedger.evidence(for: codex, credentialUseAllowed: true,
                                                               at: checkedAt))?.activeScope?.plan == plan,
                  "Verified single-window evidence and its cutoff survive reopening the ledger")
        try check(try reopenedLedger.codexFullQuotaCutoff(for: ResetProfileKey(account: work)!) == nil,
                  "The replacement cutoff is not shared with a competing profile")

        let reopened = fixture.model(accounts: [codex, work], at: checkedAt)
        reopened.labAccountID = codex.id
        reopened.installUnboundStartupQuota(try fixture.read(at: checkedAt))
        try check(reopened.resetEvidence.isEmpty, "A cold restart begins while display evidence is still loading")
        let request = await reopened.beginStudioQuotaRefresh(accounts: reopened.accounts, historyStore: reopenedLedger)
        reopened.applyStudioQuotaProgress(unguarded, request: request, at: checkedAt)
        try check(reopened.studioSnapshot.quota(forAccountID: codex.id) == nil
                  && accountQuota(codex, in: reopened)?.currentMetric(for: .weekly, at: checkedAt) == nil,
                  "Cold progress cannot briefly display the superseded Plus balance before the provider failure")

        let failed = await StandaloneQuotaFetcher.fetchCodex(account: codex, preferences: FetchPreferences(), now: checkedAt,
                         defaultCodexRoot: home, resetHistoryStore: reopenedLedger) { _, _ in nil }
        try check(failed.quota == nil && failed.source == .unavailable,
                  "\(plan): both the recent-rollout shortcut and failed-server fallback must reach the same cutoff")
        try reopenedLedger.recordCodex(nil, for: profile, at: checkedAt)
        let unavailable = try reopenedLedger.evidence(for: codex, credentialUseAllowed: true, at: checkedAt)
        try check(unavailable?.activeScope == nil && unavailable?.histories.isEmpty == true
                  && (try reopenedLedger.codexFullQuotaCutoff(for: profile)) == cutoff,
                  "A failed provider check clears visible history without advancing the verified cutoff")
        reopened.resetEvidence[codex.id] = unavailable
        let cached = result(codex, old, source: .cached)
        let reused = await StandaloneQuotaFetcher.fetchOrReuse(account: codex, previous: previous,
            recentlyAttempted: true, preferences: FetchPreferences(), now: checkedAt, excludesCachedQuota: false,
            codexFullQuotaCutoff: cutoff) { _, _, _ in failed }
        try check(reused.quota == nil && reused.source == .unavailable,
                  "A reused snapshot cannot supply a full result predating the verified replacement")
        let helper = StandaloneQuotaFetcher.mergedQuotaReadings([cached], previous: previous,
            configuredIDs: [codex.id, work.id], excludingCachedAccountIDs: [], now: checkedAt,
            codexFullQuotaCutoffs: [codex.id: now])
        try check(helper[codex.id] == nil && helper[work.id]?.weekly.leftPercent == 61,
                  "The independent merge rejects both cached and prior Plus values while preserving Work")

        reopened.applyStudioQuotaProgress(failed, request: request, at: checkedAt)
        let results = [failed, workResult]
        guard let verified = reopened.finishStudioQuotaRefresh(previous, results: results, request: request, at: checkedAt) else {
            throw Failure(description: "The reopened refresh did not finish")
        }
        reopened.liveSnapshot = verified
        try check(reopened.studioLiveReadingsForAlerts(verified, at: checkedAt).quota(forAccountID: codex.id) == nil
                  && reopened.studioSnapshot.quota(forAccountID: codex.id) == nil
                  && accountQuota(work, in: reopened)?.currentMetric(for: .weekly, at: checkedAt)?.leftPercent == 61
                  && reopened.labAccountID == codex.id,
                  "Cold completion keeps the selected account and Work without showing or alerting on old Plus")
        _ = try reopened.persistStudioQuotaRefresh(verified, results: results, request: request, at: checkedAt, to: fixture.snapshotURL)
        let persisted = try fixture.read(at: checkedAt)
        try check(persisted.quota(forAccountID: codex.id) == nil && persisted.quota(forAccountID: work.id)?.weekly.leftPercent == 61,
                  "The saved snapshot cannot regain Plus after a failed provider check")

        let secondTime = t(690)
        let again = fixture.model(accounts: [codex, work], at: secondTime)
        again.installUnboundStartupQuota(previous)
        let secondLedger = ResetHistoryStore(directory: ledgerURL)
        let secondRequest = await again.beginStudioQuotaRefresh(accounts: again.accounts, historyStore: secondLedger)
        again.applyStudioQuotaProgress(unguarded, request: secondRequest, at: secondTime)
        try check(again.studioSnapshot.quota(forAccountID: codex.id) == nil,
                  "Another cold restart still rejects the old rollout after the ledger has no active scope")
        let secondResults = [cached, workResult]
        guard let afterCache = again.finishStudioQuotaRefresh(previous, results: secondResults,
                                                              request: secondRequest, at: secondTime) else {
            throw Failure(description: "The second restart did not finish")
        }
        again.liveSnapshot = afterCache
        _ = try again.persistStudioQuotaRefresh(afterCache, results: secondResults, request: secondRequest,
                                                 at: secondTime, to: fixture.snapshotURL)
        try check(again.studioSnapshot.quota(forAccountID: codex.id) == nil
                  && (try fixture.read(at: secondTime)).quota(forAccountID: codex.id) == nil,
                  "A stale cached result cannot reappear in Studio or on disk after a second restart")

        let recoveredAt = t(720)
        let recovery = await again.beginStudioQuotaRefresh(accounts: again.accounts, historyStore: secondLedger)
        try writeRollout(weekly: 46, at: recoveredAt)
        let recovered = await StandaloneQuotaFetcher.fetchCodex(account: codex, preferences: FetchPreferences(), now: recoveredAt,
                            defaultCodexRoot: home, resetHistoryStore: secondLedger) { _, _ in nil }
        guard let full = recovered.quota else { throw Failure(description: "A newer full Codex rollout was suppressed") }
        guard let updated = again.finishStudioQuotaRefresh(snapshot([full, workQuota], at: recoveredAt),
                                                            results: [recovered, workResult], request: recovery, at: recoveredAt) else {
            throw Failure(description: "The newer full Codex refresh did not finish")
        }
        again.clockNow = recoveredAt
        again.liveSnapshot = updated
        _ = try again.persistStudioQuotaRefresh(updated, results: [recovered, workResult], request: recovery,
                                                 at: recoveredAt, to: fixture.snapshotURL)
        try check(accountQuota(codex, in: again)?.currentMetric(for: .weekly, at: recoveredAt)?.leftPercent == 46
                  && (try fixture.read(at: recoveredAt)).quota(forAccountID: codex.id)?.updatedAt == recoveredAt,
                  "A genuinely newer full reading recovers both Studio and the saved snapshot")
    }

    private static func rejectedLedgerStudio(
        in fixture: Fixture, ledgerURL: URL, codexRoot: URL, oldResult: ProviderFetchResult,
        at date: Date, malformed: Bool
    ) async throws {
        guard let old = oldResult.quota else {
            throw Failure(description: "The rejected-ledger fixture needs the actual old rollout")
        }
        let file = ledgerURL.appendingPathComponent("ledger.json")
        let original = try Data(contentsOf: file)
        let invalid = Data("invalid synthetic ledger data".utf8)
        func restore() throws {
            if malformed {
                try original.write(to: file)
            } else {
                try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
            }
        }
        defer { try? restore() }
        if malformed {
            try invalid.write(to: file)
        } else {
            try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: file.path)
        }

        let ledger = ResetHistoryStore(directory: ledgerURL)
        let profile = ResetProfileKey(account: codex)!
        do {
            _ = try ledger.codexFullQuotaCutoff(for: profile)
            throw Failure(description: "The broken fixture unexpectedly returned a readable ledger")
        } catch is DecodingError where malformed {
        } catch ResetHistoryError.untrustedStore where !malformed {
        }

        let unrelated = quota(gemini, weekly: 61, observedAt: date)
        let other = result(gemini, unrelated, source: .manualEntry)
        let previous = snapshot([old, unrelated], at: date)
        try fixture.seed(previous)
        let model = fixture.model(accounts: [codex, gemini], at: date)
        model.installUnboundStartupQuota(try fixture.read(at: date))
        let request = await model.beginStudioQuotaRefresh(accounts: model.accounts, historyStore: ledger)
        try check(request.codexHistoryFailureIDs == [codex.id],
                  "The broken ledger is tracked for Codex only")
        try check(model.studioSnapshot.quota(forAccountID: codex.id) == nil,
                  "Startup must not expose the unbound saved Plus quota during a ledger failure")

        let warm = fixture.model(accounts: [codex, gemini], at: date)
        let initial = warm.beginStudioQuotaRefresh(accounts: warm.accounts)
        warm.applyStudioQuotaProgress(oldResult, request: initial, at: date)
        try check(warm.studioSnapshot.quota(forAccountID: codex.id)?.weekly.leftPercent == 82,
                  "The second model already has the old rollout in memory")
        _ = await warm.beginStudioQuotaRefresh(accounts: warm.accounts, historyStore: ledger)
        try check(warm.studioSnapshot.quota(forAccountID: codex.id) == nil,
                  "Starting a failed-ledger refresh also removes an earlier in-memory reading")

        let staleCache = await StandaloneQuotaFetcher.fetchOrReuse(account: codex, previous: previous,
            recentlyAttempted: true, preferences: FetchPreferences(), now: date) { _, _, _ in
                fatalError("The negative control should use the existing snapshot shortcut")
            }
        let staleHook = result(codex, old, source: .localDropIn)
        for stale in [oldResult, staleCache, staleHook] {
            model.applyStudioQuotaProgress(stale, request: request, at: date)
            try check(model.studioSnapshot.quota(forAccountID: codex.id) == nil,
                      "Progress must never publish an old file, snapshot, or rollout on a failed ledger read")
        }
        let unavailable = await StandaloneQuotaFetcher.fetchCodex(account: codex, preferences: FetchPreferences(),
            now: date, defaultCodexRoot: codexRoot, resetHistoryStore: ledger) { _, _ in nil }
        try check(unavailable.codexHistoryReadFailed && unavailable.source == .unavailable && unavailable.quota == nil,
                  "Neither Codex rollout path may return the old Plus reading after the app-server fails")
        let reused = await StandaloneQuotaFetcher.fetchOrReuse(account: codex, previous: previous,
            recentlyAttempted: true, preferences: FetchPreferences(), now: date,
            codexHistoryReadFailed: unavailable.codexHistoryReadFailed) { _, _, _ in unavailable }
        try check(reused.source == .unavailable && reused.quota == nil,
                  "A history failure bypasses ordinary recent snapshot reuse")
        let merged = StandaloneQuotaFetcher.mergedQuotaReadings([staleCache, other], previous: previous,
            configuredIDs: [codex.id, gemini.id], excludingCachedAccountIDs: [],
            now: date, codexHistoryFailureIDs: [codex.id])
        try check(merged[codex.id] == nil && merged[gemini.id]?.weekly.leftPercent == 61,
                  "The helper merge excludes the failed account and keeps unrelated Gemini quota")

        model.applyStudioQuotaProgress(unavailable, request: request, at: date)
        let rows = [unavailable, other]
        guard let verified = model.finishStudioQuotaRefresh(previous, results: rows, request: request, at: date) else {
            throw Failure(description: "The failed-ledger refresh did not complete")
        }
        model.liveSnapshot = verified
        _ = try model.persistStudioQuotaRefresh(verified, results: rows, request: request, at: date,
                                                 to: fixture.snapshotURL, forceWrite: true)
        try check(model.studioSnapshot.quota(forAccountID: codex.id) == nil
                  && model.studioLiveReadingsForAlerts(verified, at: date).quota(forAccountID: codex.id) == nil
                  && (try fixture.read(at: date)).quota(forAccountID: codex.id) == nil
                  && (try fixture.read(at: date)).quota(forAccountID: gemini.id)?.weekly.leftPercent == 61,
                  "Completion, alerts and persistence must exclude stale Plus while Gemini survives")

        let authorizedAt = date.addingTimeInterval(1)
        let authorized = codexReply(for: codex, plan: .plus,
            primary: codexWindow(minutes: 300, used: 30, reset: t(3600)),
            secondary: codexWindow(minutes: 10_080, used: 51, reset: t(86_400)), at: authorizedAt)
        let direct = await StandaloneQuotaFetcher.fetchCodex(account: codex, preferences: FetchPreferences(),
            now: authorizedAt, defaultCodexRoot: codexRoot, resetHistoryStore: ledger) { _, _ in authorized }
        try check(direct.source == .codexAppServer && direct.quota?.weekly.leftPercent == 49,
                  "An actual authorized app-server result remains usable despite the unreadable ledger")
        let directRequest = await model.beginStudioQuotaRefresh(accounts: model.accounts, historyStore: ledger)
        model.clockNow = authorizedAt
        model.applyStudioQuotaProgress(direct, request: directRequest, at: authorizedAt)
        try check(model.studioSnapshot.quota(forAccountID: codex.id)?.updatedAt == authorizedAt,
                  "The direct provider response carries the current observation into Studio progress")
        guard let fresh = model.finishStudioQuotaRefresh(previous, results: [direct, other], request: directRequest,
                                                         at: authorizedAt) else {
            throw Failure(description: "The authorized request did not complete")
        }
        model.liveSnapshot = fresh
        _ = try model.persistStudioQuotaRefresh(fresh, results: [direct, other], request: directRequest, at: authorizedAt,
                                                 to: fixture.snapshotURL, forceWrite: true)
        try check((try fixture.read(at: authorizedAt)).quota(forAccountID: codex.id)?.weekly.leftPercent == 49,
                  "The approved current response can be saved")
        if malformed {
            try check(try Data(contentsOf: file) == invalid, "The model and fetcher cannot overwrite malformed ledger bytes")
        } else {
            let mode = try FileManager.default.attributesOfItem(atPath: file.path)[.posixPermissions] as? NSNumber
            try check(mode?.intValue == 0, "The fetcher must not change permissions to access an unreadable ledger")
        }
        try restore()
        try check(try Data(contentsOf: file) == original, "The original fixture ledger is still available for recovery")
        let ready = await model.beginStudioQuotaRefresh(accounts: model.accounts, historyStore: ledger)
        try check(ready.codexHistoryFailureIDs.isEmpty, "A later readable request clears the transient read failure")
        let restored = await StandaloneQuotaFetcher.fetchCodex(account: codex, preferences: FetchPreferences(),
            now: authorizedAt, defaultCodexRoot: codexRoot, resetHistoryStore: ledger) { _, _ in nil }
        try check(!restored.codexHistoryReadFailed && restored.quota == nil,
                  "Restored access to the actual cutoff keeps the original rollout superseded")
    }

    private struct CodexHelperInput: Sendable {
        let ledger: ResetHistoryStore
        let ledgerFile: URL
        let codexRoot: URL
        let goodLedger: Data
        let brokenLedger = Data("invalid synthetic Codex history".utf8)

        @MainActor init(in fixture: Fixture) throws {
            let directory = try fixture.makeDirectory("codex-history")
            let store = ResetHistoryStore(directory: directory)
            let path = directory.appendingPathComponent("ledger.json")
            let go = codexReply(for: codex, plan: .go,
                                primary: codexWindow(minutes: 43_200, used: 89, reset: t(86_400)), at: t(-42))
            try store.recordCodex(go, for: go.scope.profile, at: t(-42))
            ledger = store
            ledgerFile = path
            codexRoot = try fixture.makeDirectory("codex-root")
            goodLedger = try Data(contentsOf: path)
        }

        func writeRecentRollout() throws {
            let observed = t(-21)
            let day = Calendar.current.dateComponents([.year, .month, .day], from: observed)
            let relative = String(format: "sessions/%04d/%02d/%02d", day.year!, day.month!, day.day!)
            let directory = codexRoot.appendingPathComponent(relative, isDirectory: true)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let row = #"{"timestamp":"\#(observed.ISO8601Format())","payload":{"rate_limits":{"primary":{"used_percent":30,"window_minutes":300,"resets_at":\#(Int(t(3600).timeIntervalSince1970))},"secondary":{"used_percent":26,"window_minutes":10080,"resets_at":\#(Int(t(86_400).timeIntervalSince1970))}}}}"#
            try Data(row.utf8).write(to: directory.appendingPathComponent("recent.jsonl"))
        }
    }

    private static func currentCodexReply(for account: ProviderAccount, at date: Date, identified: Bool = true)
        -> ResetCodexReader.Reading {
        codexReply(for: account, plan: .plus, primary: codexWindow(minutes: 300, used: 30, reset: t(3600)),
                   secondary: codexWindow(minutes: 10_080, used: 59, reset: t(86_400)), at: date, identified: identified)
    }

    private static func publishCodexHelperSnapshot(in fixture: Fixture) async throws {
        let input = try CodexHelperInput(in: fixture)
        let old = quota(codex, weekly: 82, observedAt: t(-71))
        let unrelated = quota(gemini, weekly: 66, observedAt: t(-10))
        let before = snapshot([old], at: t(-5))
        let emptyLedger = ResetHistoryStore(directory: fixture.root.appendingPathComponent("first-run-history"))
        let accounts = [codex]
        let prefs = FetchPreferences()

        @Sendable func unavailable(
            _ account: ProviderAccount, _ preferences: FetchPreferences, _ date: Date, _ failedHistory: Bool
        ) async -> ProviderFetchResult {
            await StandaloneQuotaFetcher.fetchCodex(account: account, preferences: preferences, now: date,
                defaultCodexRoot: input.codexRoot, resetHistoryStore: input.ledger,
                codexHistoryReadFailed: failedHistory) { _, _ in nil }
        }

        try fixture.seed(before)
        let previous = try fixture.read()
        try input.brokenLedger.write(to: input.ledgerFile)
        let rejected = await StandaloneQuotaFetcher.collectQuotaReadings(accounts: accounts, previous: previous,
            historyStore: input.ledger, preferences: prefs, now: now, recentlyAttempted: true, fetchWithHistory: unavailable)
        try check(rejected.quotas.isEmpty && rejected.results.first?.codexHistoryReadFailed == true
                  && previous.quota(forAccountID: codex.id)?.weekly.leftPercent == 82,
                  "The real collector rejects the sole prior Codex balance after failed history verification")
        let empty = snapshot(Array(rejected.quotas.values))
        let removed = try StandaloneQuotaFetcher.publishHelperSnapshot(empty, results: rejected.results,
            previous: previous, accounts: accounts, at: now, to: fixture.snapshotURL)
        try check(removed.changed && removed.shouldReloadWidgets && removed.alertSnapshot.providers.isEmpty
                  && !FileManager.default.fileExists(atPath: fixture.snapshotURL.path),
                  "Helper removes the only rejected balance and requests widget reload without an alert")
        let repeatRemoval = try StandaloneQuotaFetcher.publishHelperSnapshot(empty, results: rejected.results,
            previous: previous, accounts: accounts, at: now, to: fixture.snapshotURL, forceWrite: true)
        try check(!repeatRemoval.changed && !repeatRemoval.shouldReloadWidgets && repeatRemoval.alertSnapshot.providers.isEmpty,
                  "Repeating the removal has no write or widget reload, including in force mode")
        try check(try Data(contentsOf: input.ledgerFile) == input.brokenLedger,
                  "The helper must not rewrite a broken history file")
        print("Helper ledger failure: collector empty, old 82% removed, widget reload needed once, alerts empty")

        try input.goodLedger.write(to: input.ledgerFile)
        try fixture.seed(before)
        let cutoffPrevious = try fixture.read()
        let superseded = await StandaloneQuotaFetcher.collectQuotaReadings(accounts: accounts, previous: cutoffPrevious,
            historyStore: input.ledger, preferences: prefs, now: now, recentlyAttempted: true, fetchWithHistory: unavailable)
        try check(superseded.quotas.isEmpty && superseded.results.first?.codexFullQuotaCutoff == t(-42)
                  && superseded.results.first?.codexHistoryReadFailed == false,
                  "A readable ledger can prove that the older balance was superseded")
        let cutoffRemoval = try StandaloneQuotaFetcher.publishHelperSnapshot(snapshot(Array(superseded.quotas.values)),
            results: superseded.results, previous: cutoffPrevious, accounts: accounts, at: now, to: fixture.snapshotURL)
        try check(cutoffRemoval.changed && cutoffRemoval.shouldReloadWidgets && cutoffRemoval.alertSnapshot.providers.isEmpty
                  && !FileManager.default.fileExists(atPath: fixture.snapshotURL.path),
                  "A proven cutoff removes the sole older balance when no complete replacement remains")
        print("Helper cutoff: verified Go supersedes old 82%; normalized snapshot removed")

        let aged = quota(codex, weekly: 82, observedAt: t(-1200))
        try fixture.seed(snapshot([aged], at: t(-1200)))
        let ordinaryPrevious = try fixture.read()
        let ordinaryBytes = try Data(contentsOf: fixture.snapshotURL)
        let ordinaryFailure = result(codex, nil, source: .unavailable)
        let outage = await StandaloneQuotaFetcher.collectQuotaReadings(accounts: accounts, previous: ordinaryPrevious,
            historyStore: emptyLedger, preferences: prefs, now: now, recentlyAttempted: false,
            fetchWithHistory: { _, _, _, _ in ordinaryFailure })
        for force in [false, true] {
            let ordinary = try StandaloneQuotaFetcher.publishHelperSnapshot(snapshot(Array(outage.quotas.values)),
                results: outage.results, previous: ordinaryPrevious, accounts: accounts, at: now,
                to: fixture.snapshotURL, forceWrite: force)
            try check(outage.quotas.isEmpty && !ordinary.changed && !ordinary.shouldReloadWidgets
                      && ordinary.alertSnapshot.providers.isEmpty && (try Data(contentsOf: fixture.snapshotURL)) == ordinaryBytes,
                      "An ordinary empty outage retains the exact prior bytes even during a forced sync")
        }

        var metadata = WidgetDisplaySettings.defaultInstance
        metadata.showUsedPercent = true
        let mixed = snapshot([old, unrelated], at: t(-5)).withSettings(metadata)
        try fixture.seed(mixed)
        let mixedPrevious = try fixture.read()
        try input.brokenLedger.write(to: input.ledgerFile)
        let helperScope = await StandaloneQuotaFetcher.collectQuotaReadings(accounts: accounts, previous: mixedPrevious,
            historyStore: input.ledger, preferences: prefs, now: now, recentlyAttempted: true, fetchWithHistory: unavailable)
        let mixedUpdate = try StandaloneQuotaFetcher.publishHelperSnapshot(snapshot(Array(helperScope.quotas.values)),
            results: helperScope.results, previous: mixedPrevious, accounts: accounts, at: now, to: fixture.snapshotURL, forceWrite: true)
        let remaining = try fixture.read()
        try check(mixedUpdate.changed && mixedUpdate.shouldReloadWidgets && mixedUpdate.alertSnapshot.providers.isEmpty
                  && remaining.quota(forAccountID: codex.id) == nil
                  && remaining.quota(forAccountID: gemini.id) == mixedPrevious.quota(forAccountID: gemini.id)
                  && remaining.generatedAt == mixedPrevious.generatedAt && remaining.settings == mixedPrevious.settings,
                  "Pruning the rejected row retains unrelated quota, generation time and display settings")

        let newer = quota(codex, weekly: 41, observedAt: t(-1))
        let incomingGemini = quota(gemini, weekly: 65)
        let cursor = ProviderAccount.defaultAccount(for: .cursor)
        let expiredCursor = quota(cursor, weekly: 58, observedAt: t(-1200))
        let mixedAccounts = [codex, gemini, cursor]
        let geminiReading = result(gemini, incomingGemini, source: .manualEntry)
        let cursorFailure = result(cursor, nil, source: .unavailable)
        for force in [false, true] {
            for otherWriter in [false, true] {
                try fixture.seed(snapshot([old, unrelated, expiredCursor], at: t(-5)).withSettings(metadata))
                let prior = try fixture.read()
                let collected = await StandaloneQuotaFetcher.collectQuotaReadings(accounts: mixedAccounts, previous: prior,
                    historyStore: input.ledger, preferences: prefs, now: now, recentlyAttempted: false,
                    fetchWithHistory: { account, prefs, date, failedHistory in
                        if account.id == geminiReading.accountID { return geminiReading }
                        if account.id == cursorFailure.accountID { return cursorFailure }
                        return await unavailable(account, prefs, date, failedHistory)
                    })
                try check(collected.quotas[codex.id] == nil && collected.quotas[cursor.id] == nil
                          && collected.quotas[gemini.id]?.weekly.leftPercent == 65
                          && prior.quota(forAccountID: cursor.id)?.weekly.leftPercent == 58,
                          "The mixed collector returns fresh Gemini while excluding both rejected Codex and expired Cursor")
                let concurrentBytes: Data?
                if otherWriter {
                    try fixture.seed(snapshot([newer, unrelated], at: t(-1)).withSettings(metadata))
                    concurrentBytes = try Data(contentsOf: fixture.snapshotURL)
                } else {
                    concurrentBytes = nil
                }
                let published = try StandaloneQuotaFetcher.publishHelperSnapshot(snapshot(Array(collected.quotas.values)),
                    results: collected.results, previous: prior, accounts: mixedAccounts, at: now,
                    to: fixture.snapshotURL, forceWrite: force)
                let stored = try fixture.read()
                try check(published.alertSnapshot.quota(forAccountID: codex.id) == nil,
                          "A mixed sync cannot alert from a rejected or concurrently published Codex row")
                if otherWriter {
                    try check(stored.quota(forAccountID: codex.id)?.weekly.leftPercent == 41
                              && stored.quota(forAccountID: codex.id)?.updatedAt == newer.updatedAt,
                              "A mixed sync must preserve the newer Codex publication even in force mode")
                    if !published.changed {
                        try check(!published.shouldReloadWidgets && (try Data(contentsOf: fixture.snapshotURL)) == concurrentBytes,
                                  "A conflicted mixed write that does nothing keeps the exact bytes and skips a reload")
                    }
                } else {
                    try check(published.changed && published.shouldReloadWidgets
                              && published.alertSnapshot.quota(forAccountID: gemini.id)?.weekly.leftPercent == 65
                              && stored.quota(forAccountID: codex.id) == nil
                              && stored.quota(forAccountID: cursor.id) == nil
                              && stored.quota(forAccountID: gemini.id)?.weekly.leftPercent == 65,
                              "A mixed publication drops the rejected and expired rows and publishes only collected Gemini")
                }
            }
        }
        print("Helper mixed sync: current Gemini published in the unchanged file; concurrent Codex 41% survives normal and forced sync")

        let wrongProvider = ProviderQuota(provider: .gemini, accountID: codex.id,
            session: old.session, weekly: old.weekly, updatedAt: old.updatedAt)
        let sameGeneration = quota(codex, weekly: 43, observedAt: t(-8))
        for (replacement, generation) in [(newer, t(-1)), (sameGeneration, t(-5)), (wrongProvider, t(-5))] {
            try fixture.seed(snapshot([replacement, unrelated], at: generation).withSettings(metadata))
            let concurrentBytes = try Data(contentsOf: fixture.snapshotURL)
            let concurrent = try StandaloneQuotaFetcher.publishHelperSnapshot(empty, results: rejected.results,
                previous: previous, accounts: accounts, at: now, to: fixture.snapshotURL, forceWrite: true)
            try check(!concurrent.changed && !concurrent.shouldReloadWidgets && concurrent.alertSnapshot.providers.isEmpty
                      && (try Data(contentsOf: fixture.snapshotURL)) == concurrentBytes,
                      "Force mode cannot remove a concurrently replaced row or a mismatched provider")
        }
        try fixture.seed(before)
        let originalBytes = try Data(contentsOf: fixture.snapshotURL)
        var remapped = codex
        remapped.configDirectory = fixture.root.appendingPathComponent("different-codex-config").path
        let changedMapping = try StandaloneQuotaFetcher.publishHelperSnapshot(empty, results: rejected.results,
            previous: previous, accounts: accounts, at: now, to: fixture.snapshotURL, forceWrite: true,
            currentAccounts: { [remapped] })
        try check(!changedMapping.changed && !changedMapping.shouldReloadWidgets && changedMapping.alertSnapshot.providers.isEmpty
                  && (try Data(contentsOf: fixture.snapshotURL)) == originalBytes,
                  "A remap during collection invalidates the earlier profile's authority to remove the destination row")

        try input.brokenLedger.write(to: input.ledgerFile)
        let current = currentCodexReply(for: codex, at: now)
        let directPrevious = try fixture.read()
        let direct = await StandaloneQuotaFetcher.collectQuotaReadings(accounts: accounts, previous: directPrevious,
            historyStore: input.ledger, preferences: prefs, now: now, recentlyAttempted: true,
            fetchWithHistory: { account, preferences, date, failedHistory in
                await StandaloneQuotaFetcher.fetchCodex(account: account, preferences: preferences, now: date,
                    defaultCodexRoot: input.codexRoot, resetHistoryStore: input.ledger,
                    codexHistoryReadFailed: failedHistory) { _, _ in current }
            })
        let publication = try StandaloneQuotaFetcher.publishHelperSnapshot(snapshot(Array(direct.quotas.values)),
            results: direct.results, previous: directPrevious, accounts: accounts, at: now, to: fixture.snapshotURL)
        let currentOnDisk = try fixture.read().quota(forAccountID: codex.id)
        try check(publication.changed && publication.shouldReloadWidgets
                  && publication.alertSnapshot.quota(forAccountID: codex.id)?.weekly.leftPercent == 41
                  && currentOnDisk?.weekly.leftPercent == 41 && currentOnDisk?.updatedAt == now,
                  "A current authorized 41% reading still reaches widgets and alert selection")
    }

    private enum HelperEdit: String, CaseIterable {
        case emptyRename, mixedRename, changedProfile
        case settings, unrelatedWrite, mixedClear, ordinaryClear, deletedSnapshot
        case lastAccountClear, malformedSnapshot
    }

    private static func reconcileConcurrentHelperEdits(in run: Fixture) async throws {
        var failures: [String] = []
        for edit in HelperEdit.allCases {
            for force in [false, true] {
                let label = "\(edit.rawValue) force=\(force)"
                let fixture = Fixture(root: try run.makeDirectory("helper-\(edit.rawValue)-\(force)"))
                do {
                    switch edit {
                    case .emptyRename, .mixedRename, .changedProfile:
                        try await checkHelperRename(in: fixture, edit: edit, force: force)
                    case .settings, .unrelatedWrite, .mixedClear, .ordinaryClear, .deletedSnapshot,
                         .lastAccountClear, .malformedSnapshot:
                        try await checkHelperWriteRace(in: fixture, edit: edit, force: force)
                    }
                    print("Helper edit \(label) passed")
                } catch {
                    let description = "\(label): \(error)"
                    failures.append(description)
                    print("Helper edit failed: \(description)")
                }
            }
        }
        try check(failures.isEmpty, "\(failures.count) concurrent publication cases failed")
    }

    private static func collectHelperEdit(
        _ input: CodexHelperInput, accounts: [ProviderAccount], previous: PaceSnapshot?,
        incoming: [ProviderFetchResult]
    ) async -> (snapshot: PaceSnapshot, results: [ProviderFetchResult]) {
        let responses = Dictionary(uniqueKeysWithValues: incoming.map { ($0.accountID, $0) })
        let collected = await StandaloneQuotaFetcher.collectQuotaReadings(accounts: accounts, previous: previous,
            historyStore: input.ledger, preferences: FetchPreferences(), now: now, recentlyAttempted: false,
            fetchWithHistory: { account, prefs, date, failedHistory in
                if account.provider == .codex {
                    return await StandaloneQuotaFetcher.fetchCodex(account: account, preferences: prefs, now: date,
                        defaultCodexRoot: input.codexRoot, resetHistoryStore: input.ledger,
                        codexHistoryReadFailed: failedHistory) { _, _ in nil }
                }
                if let response = responses[account.id] { return response }
                return await result(account, nil, source: .unavailable)
            })
        return (snapshot(Array(collected.quotas.values)).withSettings(previous?.settings ?? .defaultInstance), collected.results)
    }

    private static func checkHelperRename(in fixture: Fixture, edit: HelperEdit, force: Bool) async throws {
        let input = try CodexHelperInput(in: fixture)
        try input.brokenLedger.write(to: input.ledgerFile)
        let account = ProviderAccount(id: "rename-fixture", provider: .codex, label: "Before",
                                       configDirectory: input.codexRoot.path)
        let prior = quota(account, weekly: 82, observedAt: t(-71))
        let mixed = edit != .emptyRename
        let accounts = mixed ? [account, gemini] : [account]
        try fixture.seed(snapshot([prior], at: t(-5)).naming(accounts))
        let previous = try fixture.read()
        let geminiReading = result(gemini, quota(gemini, weekly: 65), source: .manualEntry)
        let collected = await collectHelperEdit(input, accounts: accounts, previous: previous,
                                                incoming: mixed ? [geminiReading] : [])
        try check(collected.results.first(where: { $0.accountID == account.id })?.codexHistoryReadFailed == true
                  && Set(collected.snapshot.providers.keys) == (mixed ? [gemini.id] : []),
                  "The collector rejects Codex and returns Gemini only when it was actually read")

        var renamed = account
        renamed.label = "After"
        if edit == .changedProfile {
            renamed.configDirectory = fixture.root.appendingPathComponent("replacement-config").path
        }
        let current = mixed ? [renamed, gemini] : [renamed]
        let profileChanged = ResetProfileKey(account: account) != ResetProfileKey(account: renamed)
        try check(profileChanged == (edit == .changedProfile), "The fixture distinguishes a rename from a new configuration")
        try check(try SnapshotStore.renameReadings(at: fixture.snapshotURL, accounts: current),
                  "The production rename writer changed the label")
        let afterRename = try fixture.read()
        try check(afterRename.generatedAt == previous.generatedAt
                  && afterRename.quota(forAccountID: account.id)?.updatedAt == prior.updatedAt
                  && afterRename.quota(forAccountID: account.id)?.weekly.leftPercent == 82
                  && afterRename.quota(forAccountID: account.id)?.accountLabel == "After",
                  "Renaming changes only the display label, leaving the normalized observation intact")
        let published = try StandaloneQuotaFetcher.publishHelperSnapshot(collected.snapshot, results: collected.results,
            previous: previous, accounts: accounts, at: now, to: fixture.snapshotURL, forceWrite: force,
            currentAccounts: { current })
        let after = SnapshotStore.loadNormalizedSnapshot(at: fixture.snapshotURL, now: now)
        try check(published.alertSnapshot.quota(forAccountID: account.id) == nil,
                  "Rejected history must never enter helper alerts even when the file changed during collection")
        if edit == .changedProfile {
            try check(after?.quota(forAccountID: account.id) == afterRename.quota(forAccountID: account.id),
                      "A genuine change of configuration must not prune a row as a mere rename")
            try check(published.shouldReloadWidgets == published.changed,
                      "A forced no-op profile conflict must not request a reload")
        } else if mixed {
            try check(published.changed && published.shouldReloadWidgets
                      && Set(published.alertSnapshot.providers.keys) == [gemini.id]
                      && after?.quota(forAccountID: account.id) == nil
                      && after?.quota(forAccountID: gemini.id)?.weekly.leftPercent == 65
                      && after?.quota(forAccountID: gemini.id)?.updatedAt == now,
                      "A label-only rename must still drop rejected Codex and publish current Gemini")
        } else {
            try check(published.changed && published.shouldReloadWidgets && published.alertSnapshot.providers.isEmpty
                      && after == nil && !FileManager.default.fileExists(atPath: fixture.snapshotURL.path),
                      "A label-only rename must still remove the sole rejected snapshot")
        }
    }

    private static func checkHelperWriteRace(in fixture: Fixture, edit: HelperEdit, force: Bool) async throws {
        let input = try CodexHelperInput(in: fixture)
        try input.brokenLedger.write(to: input.ledgerFile)
        let cursor = ProviderAccount.defaultAccount(for: .cursor)
        let mixed = edit == .settings || edit == .unrelatedWrite || edit == .mixedClear
        let priorHasCursor = edit == .settings || edit == .unrelatedWrite || edit == .ordinaryClear
        let incomingCursor = edit == .ordinaryClear || edit == .lastAccountClear || edit == .malformedSnapshot
        let hasCursor = priorHasCursor || incomingCursor
        let accounts = (mixed ? [codex, gemini] : [gemini]) + (hasCursor ? [cursor] : [])
        let oldCodex = quota(codex, weekly: 82, observedAt: t(-71))
        let oldGemini = quota(gemini, weekly: 66, observedAt: t(-16))
        let expiredCursor = quota(cursor, weekly: 58, observedAt: t(-1200))
        let priorRows = (mixed ? [oldCodex, oldGemini] : [oldGemini]) + (priorHasCursor ? [expiredCursor] : [])
        try fixture.seed(snapshot(priorRows, at: t(-5)))
        let previous = try fixture.read()
        let newCursor = quota(cursor, weekly: 62, observedAt: t(-1))
        let incoming: [ProviderFetchResult]
        switch edit {
        case .settings, .unrelatedWrite:
            incoming = [result(gemini, quota(gemini, weekly: 65), source: .manualEntry)]
        case .ordinaryClear, .lastAccountClear, .malformedSnapshot:
            incoming = [result(cursor, newCursor, source: .manualEntry)]
        default:
            incoming = []
        }
        let collected = await collectHelperEdit(input, accounts: accounts, previous: previous, incoming: incoming)
        if edit == .lastAccountClear || edit == .malformedSnapshot {
            try check(Set(previous.providers.keys) == [gemini.id]
                      && collected.snapshot.quota(forAccountID: gemini.id)?.weekly.leftPercent == 66
                      && collected.snapshot.quota(forAccountID: cursor.id)?.weekly.leftPercent == 62
                      && collected.results.first(where: { $0.accountID == cursor.id })?.source == .manualEntry,
                      "Collection retains the only saved row and independently obtains current Cursor")
        }
        let studio = fixture.model(accounts: accounts)
        let malformed = Data("invalid synthetic snapshot written during collection".utf8)
        switch edit {
        case .settings:
            studio.displaySettings.showUsedPercent = true
            try check(try studio.persistStudioDisplaySettings(at: now, to: fixture.snapshotURL),
                      "The real settings writer changed the snapshot metadata")
        case .unrelatedWrite:
            try check(try SnapshotStore.updateStudioSnapshot(at: fixture.snapshotURL, now: now) { stored in
                guard let stored else { return nil }
                var providers = stored.providers
                providers[cursor.id] = newCursor
                return PaceSnapshot(generatedAt: stored.generatedAt, providers: providers, settings: stored.settings,
                                    customProviders: stored.customProviders)
            }, "The independent writer published fresh Cursor under the document lock")
        case .mixedClear, .ordinaryClear, .deletedSnapshot, .lastAccountClear:
            try check(collected.snapshot.quota(forAccountID: gemini.id)?.weekly.leftPercent == 66,
                      "Collection has already retained the Gemini reading before Clear")
            try check(try studio.clearStudioQuota(accountID: gemini.id, at: now, to: fixture.snapshotURL),
                      "The real Clear path removed Gemini from the normalized file")
        case .malformedSnapshot:
            try malformed.write(to: fixture.snapshotURL, options: .atomic)
        default:
            throw Failure(description: "Unexpected publication edit")
        }
        let edited = SnapshotStore.loadNormalizedSnapshot(at: fixture.snapshotURL, now: now)
        if edit == .deletedSnapshot || edit == .lastAccountClear {
            try check(edited == nil && !FileManager.default.fileExists(atPath: fixture.snapshotURL.path),
                      "The Clear of the sole row deletes the prior file before publication")
        } else if edit == .malformedSnapshot {
            try check(edited == nil && (try Data(contentsOf: fixture.snapshotURL)) == malformed,
                      "The concurrently replaced file exists but cannot be decoded")
        } else {
            try check(edited?.generatedAt == previous.generatedAt,
                      "The edit preserves the generation used by the in-flight collector")
        }
        if edit == .mixedClear || edit == .ordinaryClear {
            try check(edited?.quota(forAccountID: gemini.id) == nil,
                      "The Clear operation removed Gemini before the helper acquired the publication lock")
        }

        let published = try StandaloneQuotaFetcher.publishHelperSnapshot(collected.snapshot, results: collected.results,
            previous: previous, accounts: accounts, at: now, to: fixture.snapshotURL, forceWrite: force,
            currentAccounts: { accounts })
        let stored = SnapshotStore.loadNormalizedSnapshot(at: fixture.snapshotURL, now: now)
        try check(published.alertSnapshot.quota(forAccountID: codex.id) == nil
                  && stored?.quota(forAccountID: codex.id) == nil, "The matching rejected Codex row is pruned without an alert")
        switch edit {
        case .settings, .unrelatedWrite:
            try check(published.changed && published.shouldReloadWidgets
                      && Set(published.alertSnapshot.providers.keys) == [gemini.id]
                      && stored?.quota(forAccountID: gemini.id)?.weekly.leftPercent == 65
                      && stored?.quota(forAccountID: gemini.id)?.updatedAt == now
                      && stored?.settings == edited?.settings,
                      "Fresh Gemini publishes and alerts without resetting settings or the edited file")
            if edit == .unrelatedWrite {
                try check(stored?.quota(forAccountID: cursor.id) == edited?.quota(forAccountID: cursor.id)
                          && stored?.quota(forAccountID: cursor.id)?.weekly.leftPercent == 62
                          && stored?.quota(forAccountID: cursor.id)?.updatedAt == newCursor.updatedAt,
                          "A fresh unrelated Cursor publication retains its measured value and time")
            } else {
                try check(stored?.settings.showUsedPercent == true && stored?.quota(forAccountID: cursor.id) == nil,
                          "The helper preserves the setting and cannot restore expired Cursor")
            }
        case .mixedClear:
            try check(published.changed && published.shouldReloadWidgets
                      && published.alertSnapshot.providers.isEmpty && stored == nil,
                      "Clear keeps Gemini absent, even when pruning the only other rejected row")
        case .ordinaryClear:
            try check(published.changed && published.shouldReloadWidgets
                      && Set(published.alertSnapshot.providers.keys) == [cursor.id]
                      && stored?.quota(forAccountID: gemini.id) == nil
                      && stored?.quota(forAccountID: cursor.id)?.weekly.leftPercent == 62,
                      "Ordinary helper publication also keeps Clear and admits an unrelated current result")
        case .deletedSnapshot:
            try check(!published.changed && !published.shouldReloadWidgets && published.alertSnapshot.providers.isEmpty
                      && stored == nil && !FileManager.default.fileExists(atPath: fixture.snapshotURL.path),
                      "Even a forced sync cannot recreate the just-cleared file from its retained row")
        case .lastAccountClear:
            let rows = stored?.providers ?? [:]
            print("Last account Clear force=\(force) changed=\(published.changed) reload=\(published.shouldReloadWidgets) disk=\(rows.mapValues { $0.weekly.leftPercent }) alerts=\(published.alertSnapshot.providers.keys.sorted())")
            try check(published.changed && published.shouldReloadWidgets
                      && Set(rows.keys) == [cursor.id]
                      && rows[cursor.id]?.weekly.leftPercent == 62 && rows[cursor.id]?.updatedAt == newCursor.updatedAt
                      && Set(published.alertSnapshot.providers.keys) == [cursor.id],
                      "Clearing the only saved account must still allow independent Cursor publication and alerts")
        case .malformedSnapshot:
            try check(!published.changed && !published.shouldReloadWidgets && published.alertSnapshot.providers.isEmpty
                      && stored == nil && (try Data(contentsOf: fixture.snapshotURL)) == malformed,
                      "A concurrent undecodable file must be preserved byte for byte without alerts or reload")
        default:
            throw Failure(description: "Unexpected publication result")
        }
    }

    private enum HelperSettingsEdit: String, CaseIterable {
        case disableThenClear, clearThenDisable, disabledFirstWrite, settingsOnly, enabledClear
    }

    private static func honorCurrentHelperSettings(in run: Fixture) async throws {
        var failures: [String] = []
        for edit in HelperSettingsEdit.allCases {
            for force in [false, true] {
                let label = "\(edit.rawValue) force=\(force)"
                let fixture = Fixture(root: try run.makeDirectory("helper-settings-\(edit.rawValue)-\(force)"))
                do {
                    try await checkHelperSettings(in: fixture, edit: edit, force: force)
                    print("Helper current settings \(label) passed")
                } catch {
                    let description = "\(label): \(error)"
                    failures.append(description)
                    print("Helper current settings failed: \(description)")
                }
            }
        }
        try check(failures.isEmpty, "\(failures.count) current-settings publication cases failed")
    }

    private static func checkHelperSettings(in fixture: Fixture, edit: HelperSettingsEdit, force: Bool) async throws {
        let input = try CodexHelperInput(in: fixture)
        let cursor = ProviderAccount.defaultAccount(for: .cursor)
        let accounts = [gemini, cursor]
        let oldGemini = quota(gemini, weekly: 66, observedAt: t(-16))
        let newCursor = quota(cursor, weekly: 62, observedAt: t(-1))
        let initialSettings = WidgetDisplaySettings.defaultInstance
        let previous: PaceSnapshot?
        if edit == .disabledFirstWrite {
            previous = nil
        } else {
            try fixture.seed(snapshot([oldGemini], at: t(-5)).withSettings(initialSettings))
            previous = try fixture.read()
        }
        let collected = await collectHelperEdit(input, accounts: accounts, previous: previous,
                                                 incoming: [result(cursor, newCursor, source: .manualEntry)])
        try check(collected.snapshot.settings.isProviderEnabled(.cursor)
                  && collected.snapshot.quota(forAccountID: cursor.id)?.weekly.leftPercent == 62
                  && collected.snapshot.quota(forAccountID: gemini.id)?.weekly.leftPercent
                      == (edit == .disabledFirstWrite ? nil : 66),
                  "Collection sees Cursor enabled and preserves Gemini only when it was previously saved")
        let studio = fixture.model(accounts: accounts)

        func disableCursor(onDisk expectedChange: Bool) throws {
            studio.displaySettings.setProvider(.cursor, enabled: false)
            try check(try studio.persistStudioDisplaySettings(at: now, to: fixture.snapshotURL) == expectedChange,
                      "The synthetic preferences change only writes metadata when a snapshot exists")
        }

        func clearGemini() throws {
            try check(try studio.clearStudioQuota(accountID: gemini.id, at: now, to: fixture.snapshotURL),
                      "The real Clear path removes the prior Gemini row")
            try check(!FileManager.default.fileExists(atPath: fixture.snapshotURL.path),
                      "Clearing the only saved row removes the file before helper publication")
        }

        switch edit {
        case .disableThenClear:
            try disableCursor(onDisk: true)
            try check(try !fixture.read().settings.isProviderEnabled(.cursor),
                      "The temporary file records the disabled setting before Clear")
            try clearGemini()
        case .clearThenDisable:
            try clearGemini()
            try disableCursor(onDisk: false)
        case .disabledFirstWrite:
            try disableCursor(onDisk: false)
        case .settingsOnly:
            try disableCursor(onDisk: true)
        case .enabledClear:
            try clearGemini()
        }

        let expected = studio.displaySettings
        // A concurrent metadata edit should also win against a different settings reader.
        let latestPreferences = edit == .settingsOnly ? initialSettings : expected
        let publication = try StandaloneQuotaFetcher.publishHelperSnapshot(collected.snapshot, results: collected.results,
            previous: previous, accounts: accounts, at: now, to: fixture.snapshotURL, forceWrite: force,
            currentAccounts: { accounts }, currentSettings: { latestPreferences })
        let stored = try fixture.read()
        let shouldShowCursor = edit == .enabledClear
        let shouldKeepGemini = edit == .settingsOnly
        let visible = Set(stored.orderedProviders.map(\.id))
        let alerts = Set(publication.alertSnapshot.providers.keys)
        let rows = stored.allAccounts.map { "\($0.id)=\($0.weekly.leftPercent)" }.sorted()
        print("Current settings \(edit.rawValue) force=\(force) "
              + "cursorEnabled=\(stored.settings.isProviderEnabled(.cursor)) "
              + "alertCursorEnabled=\(publication.alertSnapshot.settings.isProviderEnabled(.cursor)) "
              + "rows=\(rows) visible=\(visible.sorted()) alerts=\(alerts.sorted()) "
              + "changed=\(publication.changed) reload=\(publication.shouldReloadWidgets)")
        try check(stored.settings == expected && publication.alertSnapshot.settings == expected,
                  "Stored and alert settings must match the effective display preferences")
        try check(Set(stored.providers.keys) == (shouldKeepGemini ? [gemini.id, cursor.id] : [cursor.id])
                  && stored.quota(forAccountID: cursor.id)?.weekly.leftPercent == 62
                  && stored.quota(forAccountID: cursor.id)?.updatedAt == newCursor.updatedAt
                  && stored.quota(forAccountID: gemini.id)?.weekly.leftPercent == (shouldKeepGemini ? 66 : nil)
                  && stored.quota(forAccountID: gemini.id)?.updatedAt == (shouldKeepGemini ? oldGemini.updatedAt : nil),
                  "Publication keeps the Cursor observation and cannot restore a cleared Gemini row")
        let expectedVisible: Set<String> = shouldShowCursor ? [cursor.id] : (shouldKeepGemini ? [gemini.id] : [])
        try check(visible == expectedVisible && alerts == (shouldShowCursor ? [cursor.id] : []),
                  "Only enabled readings are visible and only a current enabled result is alert-eligible")
        try check(publication.changed && publication.shouldReloadWidgets,
                  "Publishing the new normalized observation requests a reload even when it is hidden")
    }

    private final class CodexRecoveryTrace: @unchecked Sendable {
        private let lock = NSLock()
        private var carried: [Bool] = []
        private var serverReads = 0
        private var progress: [ProviderFetchResult] = []

        func noteHistory(_ failed: Bool) { lock.withLock { carried.append(failed) } }
        func noteServerRead() { lock.withLock { serverReads += 1 } }
        func noteProgress(_ result: ProviderFetchResult) { lock.withLock { progress.append(result) } }
        var observed: (history: [Bool], reads: Int, progress: [ProviderFetchResult]) {
            lock.withLock { (carried, serverReads, progress) }
        }
    }

    private static func recoverHistoryBeforeCodexFetch(in fixture: Fixture) async throws {
        let input = try CodexHelperInput(in: fixture)
        try input.writeRecentRollout()
        let old = quota(codex, weekly: 82, observedAt: t(-71))
        let fixtureSnapshot = snapshot([old], at: t(-5))
        let wrongAccount = ProviderAccount(id: "different-codex-profile", provider: .codex,
            configDirectory: fixture.root.appendingPathComponent("different-mapping").path)
        let direct = currentCodexReply(for: codex, at: now)
        let anonymous = currentCodexReply(for: codex, at: now, identified: false)
        let wrongProfile = currentCodexReply(for: wrongAccount, at: now)
        let cases = [
            (name: "identified", response: direct, credentials: true, showsQuota: true),
            (name: "credentials disabled", response: direct, credentials: false, showsQuota: false),
            (name: "anonymous", response: anonymous, credentials: true, showsQuota: false),
            (name: "other profile", response: wrongProfile, credentials: true, showsQuota: false),
        ]
        for scenario in cases {
            try fixture.seed(fixtureSnapshot)
            let previous = try fixture.read()
            let model = fixture.model(accounts: [codex])
            model.disableKeychainAccess = !scenario.credentials
            model.installUnboundStartupQuota(previous)
            try input.brokenLedger.write(to: input.ledgerFile)
            let request = await model.beginStudioQuotaRefresh(accounts: model.accounts, historyStore: input.ledger)
            try check(request.codexHistoryFailureIDs == [codex.id] && model.studioSnapshot.providers[codex.id] == nil,
                      "Studio must learn about the failed history read before the file recovers")
            try input.goodLedger.write(to: input.ledgerFile)
            let trace = CodexRecoveryTrace()
            let prefs = FetchPreferences(disableKeychainAccess: !scenario.credentials)
            let collected = await StandaloneQuotaFetcher.collectQuotaReadings(accounts: model.accounts, previous: previous,
                historyStore: input.ledger, preferences: prefs, now: now, recentlyAttempted: true,
                codexHistoryFailureIDs: request.codexHistoryFailureIDs,
                fetchWithHistory: { account, prefs, date, carriedFailure in
                    trace.noteHistory(carriedFailure)
                    return await StandaloneQuotaFetcher.fetchCodex(account: account, preferences: prefs, now: date,
                        defaultCodexRoot: input.codexRoot, resetHistoryStore: input.ledger,
                        codexHistoryReadFailed: carriedFailure) { _, _ in
                            trace.noteServerRead()
                            return scenario.response
                        }
                }, record: { value, account in
                    try? await input.ledger.recordAfterQuotaRefresh(value, for: account, preferences: prefs, at: now,
                        force: false) { _, _ in
                            trace.noteServerRead()
                            return scenario.response
                        }
                }, onPartial: { trace.noteProgress($0) })
            let expected: Double? = scenario.showsQuota ? 41 : nil
            let reported = trace.observed
            try check(reported.history == [true] && reported.reads == (scenario.credentials ? 1 : 0),
                      "\(scenario.name): the initial failure reaches the real nested fetch with no extra credential request")
            try check(reported.progress.count == 1 && reported.progress.first?.quota?.weekly.leftPercent == expected
                      && collected.quotas[codex.id]?.weekly.leftPercent == expected
                      && collected.results.first?.source == (scenario.showsQuota ? .codexAppServer : .unavailable),
                      "\(scenario.name): collection and progress admit only the identified current response")
            for value in reported.progress { model.applyStudioQuotaProgress(value, request: request, at: now) }
            try check(model.studioSnapshot.quota(forAccountID: codex.id)?.weekly.leftPercent == expected,
                      "\(scenario.name): Studio progress cannot restore either the old snapshot or the 74% recent rollout")
            guard let finished = model.finishStudioQuotaRefresh(snapshot(Array(collected.quotas.values)),
                results: collected.results, request: request, at: now) else {
                throw Failure(description: "The restored preflight request did not complete")
            }
            model.liveSnapshot = finished
            try check(finished.quota(forAccountID: codex.id)?.weekly.leftPercent == expected
                      && model.studioLiveReadingsForAlerts(finished, at: now).quota(forAccountID: codex.id)?.weekly.leftPercent == expected,
                      "\(scenario.name): the final view and alerts follow the current authorized result")
        }

        let healthy = await StandaloneQuotaFetcher.collectQuotaReadings(accounts: [codex], previous: nil,
            historyStore: input.ledger, preferences: FetchPreferences(), now: now, recentlyAttempted: false,
            fetchWithHistory: { account, preferences, date, failedHistory in
                guard !failedHistory else { fatalError("The readable fixture must not have a preflight failure") }
                return await StandaloneQuotaFetcher.fetchCodex(account: account, preferences: preferences, now: date,
                    defaultCodexRoot: input.codexRoot, resetHistoryStore: input.ledger,
                    codexHistoryReadFailed: failedHistory) { _, _ in
                        fatalError("The healthy recent rollout should skip app-server")
                    }
            })
        guard let healthyQuota = healthy.quotas[codex.id] else {
            throw Failure(description: "The healthy 21-second rollout was unexpectedly withheld")
        }
        try check(healthy.results.first?.source == .codexSessionLog && healthyQuota.weekly.leftPercent == 74,
                  "An ordinary readable request still uses the recent local quota")
        try fixture.seed(snapshot([healthyQuota], at: t(-5)))
        let cached = await StandaloneQuotaFetcher.collectQuotaReadings(accounts: [codex], previous: try fixture.read(),
            historyStore: input.ledger, preferences: FetchPreferences(), now: now, recentlyAttempted: true,
            fetchWithHistory: { _, _, _, _ in fatalError("Healthy recent snapshot reuse must not read the provider") })
        try check(cached.results.first?.source == .cached && cached.quotas[codex.id]?.weekly.leftPercent == 74,
                  "An eligible normalized snapshot still takes the healthy reuse shortcut")
        print("Recovered preflight: one direct read; 41% in progress, final quota and alerts. Healthy shortcut: 74%.")
    }

    private static func incompletePlus(in fixture: Fixture) async throws {
        let model = fixture.model(accounts: [codex])
        let ledger = ResetHistoryStore(directory: fixture.root.appendingPathComponent("ledger"))
        let reading = codexReply(for: codex, plan: .plus, primary: "null",
                                 secondary: codexWindow(minutes: 10080, used: 77, reset: t(86_400)), at: now)
        try verifyPlan(reading, in: ledger, model: model, at: now)
        let result = await partialResult(reading, account: codex, fixture: fixture, at: now)
        let request = model.beginStudioQuotaRefresh(accounts: [codex])
        model.applyStudioQuotaProgress(result, request: request, at: now)
        guard let row = accountQuota(codex, in: model),
              let evidence = model.studioResetEvidence(for: codex.id),
              let scope = evidence.activeScope, let history = evidence.activeHistory else {
            throw Failure(description: "Incomplete Plus should remain visible with its verified plan")
        }
        try check(row.windows == [.session, .weekly] && row.currentMetric(for: .session, at: now) == nil
                  && row.currentMetric(for: .weekly, at: now)?.leftPercent == 23
                  && !row.matchesAdvice(scope, history: history, at: now),
                  "A genuine incomplete Plus reading must keep its missing Session and withhold advice")
    }

    private static func savedClaude(in fixture: Fixture) throws {
        let home = try fixture.makeDirectory("synthetic-home")
        let config = try fixture.makeDirectory("synthetic-override")
        let account = ProviderAccount(id: claude.id, provider: .claude, configDirectory: config.path)
        let second = ProviderAccount(id: "claude-unconfigured", provider: .claude)
        let sources = StandaloneQuotaFetcher.ClaudeSources(account: account, homeDirectory: home)
        let global = StandaloneQuotaFetcher.ClaudeSources(account: claude, homeDirectory: home)

        func write(_ sources: StandaloneQuotaFetcher.ClaudeSources, left: Double,
                   observedAt: Date, reset: Date) throws {
            guard let url = sources.localCache else { throw Failure(description: "Expected a status-line path") }
            guard url.path.hasPrefix(fixture.root.path + "/") else {
                throw Failure(description: "Refusing to write a status-line fixture outside the disposable directory")
            }
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            let data = #"{"five_hour":{"utilization":35,"resets_at":"\#(t(3600).ISO8601Format())"},"seven_day":{"utilization":\#(100 - left),"resets_at":"\#(reset.ISO8601Format())"}}"#
            try Data(data.utf8).write(to: url)
            try FileManager.default.setAttributes([.posixPermissions: 0o600, .modificationDate: observedAt],
                                                  ofItemAtPath: url.path)
        }

        try write(global, left: 91, observedAt: t(-60), reset: t(86_400))
        try check(StandaloneQuotaFetcher.claudeStatusLineResult(account: account, sources: sources, now: now, lastKnown: true) == nil
                  && StandaloneQuotaFetcher.claudeStatusLineResult(account: second,
                      sources: .init(account: second, homeDirectory: home), now: now, lastKnown: true) == nil,
                  "A global fixture must not supply a custom or unconfigured account")

        let observedAt = t(-660)
        try write(sources, left: 33, observedAt: observedAt, reset: t(86_400))
        try check(StandaloneQuotaFetcher.claudeStatusLineResult(account: account, sources: sources,
                                                               now: now, lastKnown: false) == nil,
                  "An eleven-minute-old status-line file is past the live lookup limit")
        guard let saved = StandaloneQuotaFetcher.claudeStatusLineResult(account: account, sources: sources,
                                                                         now: now, lastKnown: true) else {
            throw Failure(description: "An open week can supply the last-known scoped status-line result")
        }
        let model = fixture.model(accounts: [account, second, gemini])
        model.disableKeychainAccess = true
        model.installUnboundStartupQuota(.unavailable)
        let request = model.beginStudioQuotaRefresh(accounts: model.accounts)
        model.applyStudioQuotaProgress(saved, request: request, at: now)
        let geminiQuota = quota(gemini, weekly: 67)
        let geminiResult = result(gemini, geminiQuota, source: .manualEntry)
        guard let savedQuota = saved.quota,
              let verified = model.finishStudioQuotaRefresh(snapshot([savedQuota, geminiQuota]),
                                                             results: [saved, geminiResult], request: request, at: now) else {
            throw Failure(description: "The credential-free scoped startup result did not finish")
        }
        model.liveSnapshot = verified
        let reading = accountQuota(account, in: model)
        try check(reading?.metric(for: .weekly)?.leftPercent == 33 && reading?.observedAt == observedAt
                  && reading?.isCached == true && reading?.currentMetric(for: .weekly, at: now) == nil,
                  "Scoped Claude must keep the original saved balance and time without live projections")
        try check(accountQuota(second, in: model) == nil, "The saved status-line must stay scoped to the overridden primary")
        let savedCandidates = model.studioLiveReadingsForAlerts(verified, at: now)
        try check(savedCandidates.quota(forAccountID: account.id) == nil
                  && savedCandidates.quota(forAccountID: gemini.id)?.weekly.leftPercent == 67,
                  "The saved Claude balance cannot trigger a reset alert and the unrelated provider stays eligible")

        try write(sources, left: 24, observedAt: t(-60), reset: t(86_400))
        guard let fresh = StandaloneQuotaFetcher.claudeStatusLineResult(account: account, sources: sources,
                                                                         now: now, lastKnown: false),
              let freshQuota = fresh.quota else {
            throw Failure(description: "The fresh scoped Claude fixture was unavailable")
        }
        let refresh = model.beginStudioQuotaRefresh(accounts: model.accounts)
        guard let updated = model.finishStudioQuotaRefresh(snapshot([freshQuota, geminiQuota]), results: [fresh, geminiResult],
                                                            request: refresh, at: now) else {
            throw Failure(description: "The fresh scoped Claude refresh did not finish")
        }
        model.liveSnapshot = updated
        let eligible = model.studioLiveReadingsForAlerts(updated, at: now)
        try check(eligible.quota(forAccountID: account.id)?.weekly.leftPercent == 24
                  && eligible.quota(forAccountID: gemini.id)?.weekly.leftPercent == 67,
                  "Fresh scoped Claude and unrelated provider readings must remain eligible for alerts")

        try write(sources, left: 33, observedAt: observedAt, reset: t(-1))
        try check(StandaloneQuotaFetcher.claudeStatusLineResult(account: account, sources: sources,
                                                               now: now, lastKnown: true) == nil,
                  "A saved Claude week that has already reset is unavailable")
    }

    private static func checkClaudeUtilizationRange(in fixture: Fixture) throws {
        let config = try fixture.makeDirectory("claude-config")
        let account = ProviderAccount(id: claude.id, provider: .claude, configDirectory: config.path)
        let sources = StandaloneQuotaFetcher.ClaudeSources(account: account, homeDirectory: fixture.root)
        let configPath = config.path.hasSuffix("/") ? config.path : config.path + "/"
        guard let file = sources.localCache, file.path.hasPrefix(configPath) else {
            throw Failure(description: "The Claude status-line test requires a disposable config")
        }
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        let sessionReset = t(2 * 3600)
        let weeklyReset = t(4 * 86_400)

        func read(_ session: String?, _ weekly: String?, at date: Date, lastKnown: Bool = false) throws -> ProviderFetchResult? {
            let payload = [
                session.map { "\"five_hour\":{\"utilization\":\($0),\"resets_at\":\"\(sessionReset.ISO8601Format())\"}" },
                weekly.map { "\"seven_day\":{\"utilization\":\($0),\"resets_at\":\"\(weeklyReset.ISO8601Format())\"}" }
            ].compactMap { $0 }.joined(separator: ",")
            try Data("{\(payload)}".utf8).write(to: file)
            try FileManager.default.setAttributes([.posixPermissions: 0o600, .modificationDate: date], ofItemAtPath: file.path)
            return StandaloneQuotaFetcher.claudeStatusLineResult(
                account: account, sources: sources, now: lastKnown ? date.addingTimeInterval(660) : date, lastKnown: lastKnown
            )
        }

        let initialDate = t(-120)
        guard let initial = try read("0", "100", at: initialDate)?.quota else {
            throw Failure(description: "Genuine Claude endpoints must produce a complete reading")
        }
        try check(initial.session.leftPercent == 100 && initial.session.resetsAt == sessionReset
                  && initial.weekly.leftPercent == 0 && initial.weekly.resetsAt == weeklyReset
                  && QuotaResetPlan(quota: initial, now: initialDate).limitingWindow?.exhausted == true,
                  "Zero and 100 percent used retain their genuine full and depleted readings")

        let peer = quota(gemini, weekly: 67, observedAt: initialDate)
        let previous = snapshot([initial, peer], at: initialDate)
        for invalid in ["101", "-1", nil] as [String?] {
            for missing in [ResetWindow.session, .weekly] {
                let missingSession = missing == .session
                let sibling: ResetWindow = missingSession ? .weekly : .session
                let current = try read(missingSession ? invalid : "25", missingSession ? "25" : invalid, at: now)
                guard let current else { throw Failure(description: "A valid Claude sibling must survive") }
                if let wrong = current.quota {
                    let stored = try SnapshotStore.encodeNormalized(snapshot([wrong]))
                    let saved = SnapshotStore.decodeNormalized(data: stored, now: now)?.quota(for: .claude)
                    print("Claude \(missing.rawValue) \(invalid ?? "absent") | \(QuotaResetPlan(quota: saved, now: now).guidance(settings: .init()))")
                }
                guard current.quota == nil, let partial = current.claudePartialQuota else {
                    throw Failure(description: "Unusable Claude utilization must return only the measured sibling")
                }
                let metric = missingSession ? partial.weekly : partial.session
                try check(partial.observedAt == now && current.source == .claudeLocalCache && current.note == nil
                          && (missingSession ? partial.session : partial.weekly) == nil
                          && metric?.leftPercent == 75 && metric?.resetsAt == (missingSession ? weeklyReset : sessionReset),
                          "The partial Claude reading keeps its status-line timestamp, source and valid timing")

                let lane = Fixture(root: try fixture.makeDirectory("\(invalid ?? "absent")-\(missing.rawValue)"))
                let ledger = ResetHistoryStore(directory: lane.root.appendingPathComponent("ledger"))
                try ledger.recordClaude(current, for: account, at: now)
                let samples = try ledger.evidence(for: account, credentialUseAllowed: false, at: now)?.activeHistory?.samples
                try check(samples?.map(\.window) == [sibling] && samples?.first?.leftPercent == 75,
                          "History records only the measured Claude window")

                let model = lane.model(accounts: [account, gemini])
                model.disableKeychainAccess = true
                model.liveSnapshot = previous
                try lane.seed(previous)
                let request = model.beginStudioQuotaRefresh(accounts: model.accounts)
                let refreshed = try finishRefresh(model, request: request, results: [current], previous: previous, in: lane, at: now)
                let row = StudioAccountQuota(account: account, model: model)
                let disk = try lane.read()
                try check(row?.metric(for: missing) == nil && row?.currentMetric(for: sibling, at: now)?.leftPercent == 75
                          && refreshed.quota(for: .claude) == nil && disk.quota(for: .claude) == nil
                          && disk.quota(for: .gemini) != nil
                          && model.studioLiveReadingsForAlerts(refreshed, at: now).quota(for: .claude) == nil,
                          "Studio shows the partial while widgets, alerts and cold reload have no complete Claude quota")

                guard let recovered = try read("25", "40", at: t(60)) else {
                    throw Failure(description: "A subsequent complete Claude reading must recover")
                }
                let next = model.beginStudioQuotaRefresh(accounts: model.accounts)
                _ = try finishRefresh(model, request: next, results: [recovered], previous: refreshed, in: lane, at: t(60))
                let recoveredRow = StudioAccountQuota(account: account, model: model)
                let restored = try lane.read(at: t(60)).quota(for: .claude)
                try check(recoveredRow?.partial == nil && restored?.session.leftPercent == 75 && restored?.weekly.leftPercent == 60,
                          "A newer valid pair replaces the partial and survives cold reload")
            }
        }

        let bothInvalid = try read("101", "-1", at: now)
        let wrongType = try read(#""25""#, "25", at: now)
        let savedWeekMissing = try read("25", "101", at: now, lastKnown: true)
        let savedWeekValid = try read("101", "25", at: now, lastKnown: true)
        try check(bothInvalid == nil && wrongType == nil && savedWeekMissing == nil
                  && savedWeekValid?.quota == nil && savedWeekValid?.claudePartialQuota?.weekly?.leftPercent == 75
                  && savedWeekValid?.note != nil,
                  "Typed rejection and the last-known requirement for a still-open measured week remain in force")
    }

    private static func checkClaudeExpiredWindow(in fixture: Fixture, saved: Bool) throws {
        let config = try fixture.makeDirectory("claude-config")
        let account = ProviderAccount(id: claude.id, provider: .claude, configDirectory: config.path)
        let sources = StandaloneQuotaFetcher.ClaudeSources(account: account, homeDirectory: fixture.root)
        guard let file = sources.localCache, file.path.hasPrefix(config.path + "/") else {
            throw Failure(description: "The Claude status-line test requires a disposable config")
        }
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        let model = fixture.model(accounts: [account])
        model.disableKeychainAccess = true
        let observedAt = saved ? t(-660) : t(-360)
        let expiredReset = t(-300)
        let weeklyReset = t(86_400)

        func refresh(_ session: String, lastKnown: Bool, observed: Date) throws -> PaceSnapshot {
            let payload = #"{"five_hour":\#(session),"seven_day":{"utilization":67,"resets_at":"\#(weeklyReset.ISO8601Format())"}}"#
            try Data(payload.utf8).write(to: file)
            try FileManager.default.setAttributes([.posixPermissions: 0o600, .modificationDate: observed],
                                                  ofItemAtPath: file.path)
            guard let read = StandaloneQuotaFetcher.claudeStatusLineResult(account: account, sources: sources,
                                                                           now: now, lastKnown: lastKnown) else {
                throw Failure(description: "The valid Weekly status-line window was lost")
            }
            let request = model.beginStudioQuotaRefresh(accounts: model.accounts)
            model.applyStudioQuotaProgress(read, request: request, at: now)
            guard let verified = model.finishStudioQuotaRefresh(snapshot([read.quota].compactMap { $0 }),
                                                                results: [read], request: request, at: now) else {
                throw Failure(description: "The scoped Claude refresh did not finish")
            }
            model.liveSnapshot = verified
            _ = try model.persistStudioQuotaRefresh(verified, results: [read], request: request, at: now,
                                                     to: fixture.snapshotURL)
            return verified
        }

        let expired = #"{"utilization":67,"resets_at":"\#(expiredReset.ISO8601Format())"}"#
        let verified = try refresh(expired, lastKnown: saved, observed: observedAt)
        guard let row = accountQuota(account, in: model), let session = row.metric(for: .session) else {
            throw Failure(description: "The Claude observation and its timing were lost")
        }
        try check(row.observedAt == observedAt && row.isCached == saved
                  && session.leftPercent == 33 && session.resetsAt == expiredReset && !row.isKnown(session, at: now)
                  && row.currentMetric(for: .session, at: now) == nil,
                  "An expired Session is unknown and supplies no current or forecast balance")
        try check(row.metric(for: .weekly)?.leftPercent == 33 && row.metric(for: .weekly)?.resetsAt == weeklyReset
                  && row.currentMetric(for: .weekly, at: now)?.leftPercent == (saved ? nil : 33),
                  "The open week remains visible with the correct saved or current status")
        guard case .unavailable = PopoverQuotaReading(quota: row, window: .session, at: now),
              let expiredQuota = verified.quota(forAccountID: account.id) else {
            throw Failure(description: "The expired Session must be unknown in the popover and retained as an original observation")
        }
        let weekMatchesState: Bool
        switch PopoverQuotaReading(quota: row, window: .weekly, at: now) {
        case .saved(let metric, let date): weekMatchesState = saved && metric.leftPercent == 33 && date == observedAt
        case .current(let metric): weekMatchesState = !saved && metric.leftPercent == 33
        case .unavailable: weekMatchesState = false
        }
        try check(weekMatchesState, "The popover keeps the known Weekly value with its appropriate saved or current presentation")

        let styles: [MenuBarDisplayStyle] = [.stackedTwoLine, .singleLine]
        for style in styles {
            model.menuBarPrefs.style = style
            let prefs = model.menuBarPrefs
            let label = model.menuBarLabelPresentation(for: expiredQuota, isDark: false)
            if saved {
                try check(!label.preferences.showPaceDelta && !label.preferences.colorPaceIndicator
                          && label.toolTip.localizedCaseInsensitiveContains("saved")
                          && label.toolTip.contains(observedAt.formatted(date: .abbreviated, time: .shortened))
                          && model.menuBarPrefs == prefs,
                          "A saved Claude week has a saved time and suppresses numeric-label pace")
            } else {
                try check(label.preferences == prefs && !label.toolTip.localizedCaseInsensitiveContains("saved"),
                          "A fresh Claude week remains eligible for pace in the numeric label")
            }
            model.menuBarPrefs.showPaceDelta = false
            model.clockNow = expiredReset.addingTimeInterval(-1)
            let before = model.menuBarLabelPresentation(for: expiredQuota, isDark: false)
            model.clockNow = expiredReset
            let after = model.menuBarLabelPresentation(for: expiredQuota, isDark: false)
            try check(before.renderKey != after.renderKey,
                      "Session expiry invalidates the label even with identical measured percentages and deltas disabled")
            model.clockNow = now
            model.menuBarPrefs = prefs
        }
        try check(model.studioLiveReadingsForAlerts(verified, at: now).quota(forAccountID: account.id) == nil,
                  "An expired Claude Session must never enter live reset alert evaluation")
        if FileManager.default.fileExists(atPath: fixture.snapshotURL.path),
           let persisted = try fixture.read().quota(forAccountID: account.id) {
            try check(persisted.session.leftPercent == 33 && persisted.session.resetsAt == expiredReset
                      && !persisted.isKnown(persisted.session, at: now),
                      "Any saved copy retains the measured value and expired reset rather than a fresh balance")
        }

        let missing = #"{"resets_at":"\#(t(3600).ISO8601Format())"}"#
        let partial = try refresh(missing, lastKnown: saved, observed: saved ? t(-620) : t(-120))
        let partialRow = accountQuota(account, in: model)
        try check(partialRow?.currentMetric(for: .session, at: now) == nil && partialRow?.isCached == saved
                  && partialRow?.metric(for: .weekly)?.leftPercent == 33
                  && partialRow?.currentMetric(for: .weekly, at: now)?.leftPercent == (saved ? nil : 33)
                  && partial.quota(forAccountID: account.id) == nil,
                  "A missing Session does not manufacture quota and saved Weekly remains ineligible for forecasts")
        if FileManager.default.fileExists(atPath: fixture.snapshotURL.path),
           let persisted = try fixture.read().quota(forAccountID: account.id) {
            try check(persisted.updatedAt == observedAt && !persisted.isKnown(persisted.session, at: now),
                      "A partial reading cannot upgrade the older observation on disk")
        }

        let full = #"{"utilization":0,"resets_at":"\#(t(3600).ISO8601Format())"}"#
        let refreshed = try refresh(full, lastKnown: false, observed: t(-60))
        try check(accountQuota(account, in: model)?.currentMetric(for: .session, at: now)?.leftPercent == 100
                  && model.studioLiveReadingsForAlerts(refreshed, at: now).quota(forAccountID: account.id)?.session.leftPercent == 100,
                  "A fresh and complete Claude reading can still report a genuine 100%")
        if let recovered = refreshed.quota(forAccountID: account.id) {
            let label = model.menuBarLabelPresentation(for: recovered, isDark: false)
            try check(label.preferences == model.menuBarPrefs && !label.toolTip.localizedCaseInsensitiveContains("saved"),
                      "A complete fresh Claude response restores the configured live label")
        }
    }

    private enum PersistenceScenario: String, CaseIterable {
        case lastKnownClaude, transientFailure, legacyDropIn

        var age: TimeInterval {
            switch self {
            case .lastKnownClaude: 1200
            case .transientFailure: 300
            case .legacyDropIn: 120
            }
        }
    }

    private static func retainUntouchedReadings(in fixture: Fixture, scenario: PersistenceScenario) throws {
        let geminiReading = quota(gemini, weekly: 67, observedAt: t(-90))
        let claudeAccount: ProviderAccount
        let claudeResult: ProviderFetchResult
        let claudeReading: ProviderQuota
        switch scenario {
        case .lastKnownClaude:
            // Produce a genuine saved source classification via the normal status-line reader.
            let config = try fixture.makeDirectory("claude-source")
            claudeAccount = ProviderAccount(id: claude.id, provider: .claude, configDirectory: config.path)
            let sources = StandaloneQuotaFetcher.ClaudeSources(account: claudeAccount, homeDirectory: fixture.root)
            guard let cache = sources.localCache, cache.path.hasPrefix(fixture.root.path + "/") else {
                throw Failure(description: "The synthetic Claude cache must stay within the disposable directory")
            }
            try FileManager.default.createDirectory(at: cache.deletingLastPathComponent(), withIntermediateDirectories: true)
            let data = #"{"five_hour":{"utilization":30,"resets_at":"\#(t(3600).ISO8601Format())"},"seven_day":{"utilization":59,"resets_at":"\#(t(86_400).ISO8601Format())"}}"#
            try Data(data.utf8).write(to: cache)
            try FileManager.default.setAttributes([.posixPermissions: 0o600, .modificationDate: t(-scenario.age)],
                                                  ofItemAtPath: cache.path)
            guard let scoped = StandaloneQuotaFetcher.claudeStatusLineResult(account: claudeAccount, sources: sources,
                                                                            now: now, lastKnown: true),
                  let quota = scoped.quota else {
                throw Failure(description: "The saved status-line input was unavailable")
            }
            claudeReading = quota
            claudeResult = scoped
        case .transientFailure:
            claudeAccount = claude
            claudeReading = quota(claude, weekly: 41, observedAt: t(-scenario.age))
            claudeResult = result(claude, nil, source: .unavailable)
        case .legacyDropIn:
            claudeAccount = claude
            claudeReading = quota(claude, weekly: 71, observedAt: t(-2 * scenario.age))
            let hookReading = quota(claude, weekly: 41, observedAt: t(-scenario.age))
            claudeResult = result(claude, hookReading, source: .localDropIn)
        }
        let model = fixture.model(accounts: [codex, claudeAccount, gemini])
        model.disableKeychainAccess = true
        let oldCodex = quota(codex, weekly: 82, observedAt: t(-60))
        try fixture.seed(snapshot([oldCodex, claudeReading, geminiReading], at: t(-60)))
        model.installUnboundStartupQuota(try fixture.read())
        try refreshAndCheckStorage(model, fixture: fixture, scenario: scenario, fresh: quota(codex, weekly: 57),
                                   claudeResult: claudeResult)
    }

    private static func refreshAndCheckStorage(
        _ model: StudioViewModel, fixture: Fixture, scenario: PersistenceScenario, fresh: ProviderQuota,
        claudeResult: ProviderFetchResult
    ) throws {
        let request = model.beginStudioQuotaRefresh(accounts: model.accounts)
        let results = [result(codex, fresh, source: .codexAppServer), claudeResult]
        guard let verified = model.finishStudioQuotaRefresh(snapshot([fresh]), results: results, request: request, at: now) else {
            throw Failure(description: "\(scenario.rawValue): the current refresh did not finish")
        }
        model.liveSnapshot = verified
        _ = try model.persistStudioQuotaRefresh(verified, results: results, request: request, at: now,
                                                to: fixture.snapshotURL, forceWrite: false)
        let disk = try fixture.read()
        let savedClaude = disk.quota(forAccountID: claude.id)
        try check(savedClaude?.weekly.leftPercent == 41 && savedClaude?.updatedAt == t(-scenario.age),
                  "\(scenario.rawValue): refreshing Codex must retain the eligible Claude balance and observation on disk")
        try check(disk.quota(forAccountID: codex.id)?.weekly.leftPercent == 57
                  && disk.quota(forAccountID: gemini.id)?.weekly.leftPercent == 67,
                  "\(scenario.rawValue): write the fresh Codex result and preserve unrelated saved quota")
        if scenario != .lastKnownClaude {
            try check(model.studioSnapshot.quota(forAccountID: claude.id) == nil,
                      "\(scenario.rawValue): a retained disk value must not become verified Studio quota")
        }
    }

    private static func persistSettingsAndForget(in fixture: Fixture) throws {
        let model = fixture.model(accounts: [codex, claude, gemini])
        let saved = snapshot([quota(codex, weekly: 82, observedAt: t(-30)), quota(claude, weekly: 41, observedAt: t(-60)),
                              quota(gemini, weekly: 67, observedAt: t(-90))], at: t(-30))
        try fixture.seed(saved)
        model.installUnboundStartupQuota(try fixture.read())
        model.displaySettings.showUsedPercent = true
        _ = try model.persistStudioDisplaySettings(at: now, to: fixture.snapshotURL)
        let settingsDisk = try fixture.read()
        try check(settingsDisk.settings.showUsedPercent && Set(settingsDisk.providers.keys) == Set(saved.providers.keys),
                  "Persisting display settings must not drop profile-filtered quota")
        try check(model.studioSnapshot.quota(forAccountID: claude.id) == nil,
                  "A settings write must not verify an unbound profile")

        let priorRequest = model.beginStudioQuotaRefresh(accounts: model.accounts)
        _ = try model.clearStudioQuota(accountID: codex.id, at: t(5), to: fixture.snapshotURL)
        let diskAfterClear = try fixture.read(at: t(5))
        try check(Set(diskAfterClear.providers.keys) == [claude.id, gemini.id]
                  && diskAfterClear.quota(forAccountID: claude.id)?.weekly.leftPercent == 41,
                  "Forgetting Codex removes only that account from the file")
        let late = result(codex, quota(codex, weekly: 1, observedAt: t(2)), source: .codexAppServer)
        model.applyStudioQuotaProgress(late, request: priorRequest, at: t(6))
        if let finished = model.finishStudioQuotaRefresh(snapshot([late.quota!], at: t(2)), results: [late],
                                                         request: priorRequest, at: t(6)) {
            _ = try model.persistStudioQuotaRefresh(finished, results: [late], request: priorRequest, at: t(6),
                                                    to: fixture.snapshotURL, forceWrite: true)
        }
        try check(try fixture.read(at: t(6)).quota(forAccountID: codex.id) == nil
                  && model.studioSnapshot.quota(forAccountID: codex.id) == nil,
                  "A refresh started before forget cannot restore the cleared profile")
    }

    private static func excludeChangedProfile(in fixture: Fixture) throws {
        let oldAccount = ProviderAccount(id: "codex-work", provider: .codex,
                                         configDirectory: fixture.root.appendingPathComponent("old-config").path)
        var newAccount = oldAccount
        newAccount.configDirectory = fixture.root.appendingPathComponent("new-config").path
        let removed = ProviderAccount(id: "codex-removed", provider: .codex,
                                      configDirectory: fixture.root.appendingPathComponent("removed-config").path)
        let model = fixture.model(accounts: [oldAccount, removed, claude, gemini])
        let old = quota(oldAccount, weekly: 82, observedAt: t(-60))
        let removedQuota = quota(removed, weekly: 24, observedAt: t(-60))
        let expiredClaude = quota(claude, weekly: 41, observedAt: t(-1200), weeklyReset: t(-1))
        try fixture.seed(snapshot([old, removedQuota, expiredClaude, quota(gemini, weekly: 67, observedAt: t(-90))], at: t(-60)))
        model.installUnboundStartupQuota(try fixture.read())
        let staleRequest = model.beginStudioQuotaRefresh(accounts: model.accounts)
        model.accounts = [newAccount, claude, gemini]
        model.applyStudioQuotaProgress(result(oldAccount, old, source: .codexAppServer), request: staleRequest, at: now)
        model.applyStudioQuotaProgress(result(removed, removedQuota, source: .codexAppServer), request: staleRequest, at: now)
        try check(model.studioSnapshot.quota(forAccountID: oldAccount.id) == nil
                  && model.studioSnapshot.quota(forAccountID: removed.id) == nil,
                  "A delayed reply must not reach a remapped profile or revive a removed account")
        let request = model.beginStudioQuotaRefresh(accounts: model.accounts)
        try check(request.excludingCachedAccountIDs.contains(oldAccount.id), "A changed profile must bypass ID-only reuse")
        let missing = result(newAccount, nil, source: .unavailable)
        let other = quota(gemini, weekly: 66)
        let results = [missing, result(gemini, other, source: .manualEntry)]
        guard let verified = model.finishStudioQuotaRefresh(snapshot([other]), results: results, request: request, at: now) else {
            throw Failure(description: "The replacement profile's refresh did not finish")
        }
        _ = try model.persistStudioQuotaRefresh(verified, results: results, request: request, at: now,
                                                to: fixture.snapshotURL, forceWrite: false)
        let disk = try fixture.read()
        try check(Set(disk.providers.keys) == [gemini.id],
                  "A failed refresh cannot preserve a remapped profile, removed account, or expired Claude week")
    }

    private static func retainVerifiedRemap(
        in fixture: Fixture, clearsAnotherAccount: Bool, observedAt: Date = t(-1.1234567)
    ) throws {
        let previous = ProviderAccount(id: "codex-work", provider: .codex,
                                        configDirectory: fixture.root.appendingPathComponent("old-config").path)
        var remapped = previous
        remapped.configDirectory = fixture.root.appendingPathComponent("new-config").path
        let model = fixture.model(accounts: [previous, claude, gemini])
        let claudeQuota = quota(claude, weekly: 41, observedAt: t(-60))
        let geminiQuota = quota(gemini, weekly: 67, observedAt: t(-30))
        let old = quota(previous, weekly: 82, observedAt: t(-90))
        try fixture.seed(snapshot([old, claudeQuota, geminiQuota]))
        model.installUnboundStartupQuota(try fixture.read())
        model.accounts = [remapped, claude, gemini]
        _ = try model.persistStudioDisplaySettings(at: now, to: fixture.snapshotURL)
        try check(try fixture.read().quota(forAccountID: previous.id) == nil,
                  "Legacy quota for the previous profile cannot pass a settings write before re-verification")

        let isOlderThanFallback = now.timeIntervalSince(observedAt) > 15 * 60
        let reset = t(3600.3456789)
        let session = QuotaWindowMetrics.make(label: clearsAnotherAccount ? "Monthly" : "Session",
                                               shortWindow: clearsAnotherAccount ? "30d" : "5h",
                                               windowMinutes: clearsAnotherAccount ? 43_200 : 300,
                                               leftPercent: 70.5, resetsAt: reset, now: observedAt)
        let weekly = QuotaWindowMetrics.make(label: "Weekly", shortWindow: "7d", windowMinutes: 10_080,
                                              leftPercent: 57.25, resetsAt: t(86_400.12567), now: observedAt)
        let verifiedQuota = ProviderQuota(provider: .codex, accountID: remapped.id,
                                          session: session, weekly: weekly, updatedAt: observedAt)
        let request = model.beginStudioQuotaRefresh(accounts: model.accounts)
        let results = [result(remapped, verifiedQuota, source: isOlderThanFallback ? .codexSessionLog : .codexAppServer)]
        guard let verified = model.finishStudioQuotaRefresh(snapshot([verifiedQuota]), results: results,
                                                             request: request, at: now) else {
            throw Failure(description: "The remapped Codex profile's verified refresh did not finish")
        }
        model.liveSnapshot = verified
        _ = try model.persistStudioQuotaRefresh(verified, results: results, request: request, at: now, to: fixture.snapshotURL)
        let first = try fixture.read()
        guard let stored = first.quota(forAccountID: remapped.id) else {
            throw Failure(description: "The verified remap was not written")
        }
        try check(stored.session.label == "Session" && stored.session.windowMinutes == session.windowMinutes
                  && stored.session.leftPercent == 70.5 && stored.weekly.leftPercent == 57.25
                  && stored.updatedAt?.timeIntervalSince1970 == observedAt.timeIntervalSince1970
                  && stored.session.resetsAt?.timeIntervalSince1970 == reset.timeIntervalSince1970
                  && stored.weekly.resetsAt?.timeIntervalSince1970 == weekly.resetsAt?.timeIntervalSince1970,
                  "The file preserves the original balances, durations and fractional times")

        let clearedAccount = clearsAnotherAccount ? (isOlderThanFallback ? gemini : claude) : nil
        if let clearedAccount {
            _ = try model.clearStudioQuota(accountID: clearedAccount.id, at: now, to: fixture.snapshotURL)
        } else {
            model.displaySettings.showUsedPercent = true
            _ = try model.persistStudioDisplaySettings(at: now, to: fixture.snapshotURL)
        }
        let after = try fixture.read()
        try check(after.quota(forAccountID: remapped.id) == stored
                  && after.quota(forAccountID: gemini.id) == (clearedAccount?.id == gemini.id ? nil : first.quota(forAccountID: gemini.id))
                  && after.quota(forAccountID: claude.id) == (clearedAccount?.id == claude.id ? nil : first.quota(forAccountID: claude.id)),
                  "A settings write or clearing another account preserves the exact reverified quota on disk")

        if isOlderThanFallback {
            try check(model.studioSnapshot.quota(forAccountID: remapped.id)?.updatedAt == observedAt,
                      "A non-refresh write cannot advance the 20-minute-old observation in Studio")
            let failedAt = t(5)
            let outage = model.beginStudioQuotaRefresh(accounts: model.accounts)
            let unavailable = result(remapped, nil, source: .unavailable)
            let finished = try finishRefresh(model, request: outage, results: [unavailable],
                                             previous: after, in: fixture, at: failedAt)
            let disk = try fixture.read(at: failedAt)
            let survivor = clearsAnotherAccount ? claude.id : gemini.id
            try check(finished.quota(forAccountID: remapped.id) == nil
                      && model.studioLiveReadingsForAlerts(finished, at: failedAt).quota(forAccountID: remapped.id) == nil
                      && disk.quota(forAccountID: remapped.id) == nil
                      && disk.quota(forAccountID: survivor)?.weekly.leftPercent == (clearsAnotherAccount ? 41 : 67),
                      "A subsequent outage still drops an expired Codex fallback without affecting another account")
            return
        }

        let similar = ProviderQuota(provider: .codex, accountID: remapped.id, session: session, weekly: weekly,
                                    updatedAt: observedAt.addingTimeInterval(-0.0002))
        let changedWeek = QuotaWindowMetrics.make(label: "Weekly", shortWindow: "7d", windowMinutes: 10_080,
                                                   leftPercent: 82, resetsAt: weekly.resetsAt, now: observedAt)
        let differentBalance = ProviderQuota(provider: .codex, accountID: remapped.id, session: session,
                                             weekly: changedWeek, updatedAt: observedAt)
        for different in [similar, differentBalance] {
            try fixture.seed(snapshot([different, geminiQuota]))
            _ = try model.persistStudioDisplaySettings(at: now, to: fixture.snapshotURL)
            let rejected = try fixture.read()
            try check(rejected.quota(forAccountID: remapped.id) == nil
                      && rejected.quota(forAccountID: gemini.id)?.weekly.leftPercent == 67,
                      "Even a similar timestamp or different weekly balance cannot impersonate the verified reading")
        }
    }

    private static func retainReconnectedCopilot(in fixture: Fixture) throws {
        let account = ProviderAccount.defaultAccount(for: .copilot)
        let model = fixture.model(accounts: [account, gemini])
        let prior = quota(account, weekly: 82, observedAt: t(-90))
        let unrelated = quota(gemini, weekly: 67, observedAt: t(-60))
        try fixture.seed(snapshot([prior, unrelated]))
        model.installUnboundStartupQuota(try fixture.read())
        _ = try model.clearStudioQuota(accountID: account.id, at: t(-30), to: fixture.snapshotURL)
        try check(try fixture.read().quota(forAccountID: account.id) == nil, "Forget must remove the previous Copilot reading")

        let observedAt = t(-1.1234567)
        let reset = t(86_400.12567)
        let chat = QuotaWindowMetrics.make(label: "Chat", shortWindow: "30d", windowMinutes: 43_200,
                                            leftPercent: 40, resetsAt: reset, now: observedAt)
        let premium = QuotaWindowMetrics.make(label: "Premium", shortWindow: "30d", windowMinutes: 43_200,
                                               leftPercent: 58, resetsAt: reset, now: observedAt)
        let reconnected = ProviderQuota(provider: .copilot, session: chat, weekly: premium, updatedAt: observedAt)

        func refresh(_ read: ProviderFetchResult, at date: Date) throws {
            let request = model.beginStudioQuotaRefresh(accounts: model.accounts)
            let results = [read, result(gemini, unrelated, source: .manualEntry)]
            guard let verified = model.finishStudioQuotaRefresh(snapshot([read.quota, unrelated].compactMap { $0 }, at: date),
                                                                 results: results, request: request, at: date) else {
                throw Failure(description: "The Copilot refresh did not finish")
            }
            model.liveSnapshot = verified
            _ = try model.persistStudioQuotaRefresh(verified, results: results, request: request, at: date, to: fixture.snapshotURL)
        }

        try refresh(result(account, reconnected, source: .copilotAPI), at: now)
        let initial = try fixture.read()
        try check(initial.quota(forAccountID: account.id)?.updatedAt?.timeIntervalSince1970 == observedAt.timeIntervalSince1970
                  && initial.quota(forAccountID: account.id)?.session.resetsAt?.timeIntervalSince1970 == reset.timeIntervalSince1970
                  && initial.quota(forAccountID: account.id)?.session.leftPercent == 40
                  && initial.quota(forAccountID: account.id)?.weekly.leftPercent == 58,
                  "The reconnected Copilot account is saved with both original measurements")
        try refresh(result(account, nil, source: .unavailable), at: t(5))
        let after = try fixture.read(at: t(5))
        try check(after.quota(forAccountID: account.id)?.updatedAt == initial.quota(forAccountID: account.id)?.updatedAt
                  && after.quota(forAccountID: account.id)?.session.resetsAt == initial.quota(forAccountID: account.id)?.session.resetsAt
                  && after.quota(forAccountID: account.id)?.weekly.leftPercent == 58
                  && after.quota(forAccountID: gemini.id)?.weekly.leftPercent == 67,
                  "A transient outage after reconnect preserves the same stored Copilot reading and unrelated quota")
        try check(model.result(for: .copilot)?.source == .unavailable
                  && model.studioLiveReadingsForAlerts(model.liveSnapshot, at: t(5)).quota(forAccountID: account.id) == nil,
                  "Preserving the verified Copilot file row after an outage cannot make it a live reading")

        model.displaySettings.showUsedPercent = true
        _ = try model.persistStudioDisplaySettings(at: t(10), to: fixture.snapshotURL)
        let afterSettings = try fixture.read(at: t(10))
        try check(afterSettings.settings.showUsedPercent && afterSettings.quota(forAccountID: account.id)?.weekly.leftPercent == 58
                  && afterSettings.quota(forAccountID: account.id)?.updatedAt == after.quota(forAccountID: account.id)?.updatedAt
                  && afterSettings.quota(forAccountID: gemini.id)?.weekly.leftPercent == 67,
                  "Changing settings during an outage preserves both verified Copilot and unrelated Gemini quota")

        try refresh(result(account, nil, source: .unavailable), at: t(15))
        let secondFailure = try fixture.read(at: t(15))
        try check(secondFailure.quota(forAccountID: account.id)?.session.leftPercent == 40
                  && secondFailure.quota(forAccountID: account.id)?.weekly.leftPercent == 58
                  && secondFailure.quota(forAccountID: account.id)?.updatedAt == after.quota(forAccountID: account.id)?.updatedAt
                  && secondFailure.quota(forAccountID: gemini.id)?.weekly.leftPercent == 67,
                  "A second transient failure retains the original Copilot observation")

        _ = try model.clearStudioQuota(accountID: account.id, at: t(20), to: fixture.snapshotURL)
        let cleared = try fixture.read(at: t(20))
        try check(cleared.quota(forAccountID: account.id) == nil && cleared.quota(forAccountID: gemini.id)?.weekly.leftPercent == 67,
                  "Clearing during the outage removes only the Copilot reading")
        try refresh(result(account, nil, source: .unavailable), at: t(25))
        let afterClearOutage = try fixture.read(at: t(25))
        try check(afterClearOutage.quota(forAccountID: account.id) == nil
                  && afterClearOutage.quota(forAccountID: gemini.id)?.weekly.leftPercent == 67,
                  "A failed refresh cannot restore Copilot after its retained reading was cleared")
    }

    private static func finishRefresh(
        _ model: StudioViewModel, request: StudioQuotaRefresh, results: [ProviderFetchResult],
        previous: PaceSnapshot?, in fixture: Fixture, at date: Date
    ) throws -> PaceSnapshot {
        let merged = StandaloneQuotaFetcher.mergedQuotaReadings(results, previous: previous,
            configuredIDs: Set(model.accounts.map(\.id)), excludingCachedAccountIDs: request.excludingCachedAccountIDs, now: date)
        guard let verified = model.finishStudioQuotaRefresh(snapshot(Array(merged.values), at: date), results: results,
                                                            request: request, at: date) else {
            throw Failure(description: "The active fixture refresh did not finish")
        }
        model.clockNow = date
        model.liveSnapshot = verified
        _ = try model.persistStudioQuotaRefresh(verified, results: results, request: request, at: date, to: fixture.snapshotURL)
        return verified
    }

    private static func reuseReverifiedCopilot(in fixture: Fixture) async throws {
        let account = ProviderAccount.defaultAccount(for: .copilot)
        let model = fixture.model(accounts: [account, gemini])
        let observedAt = t(-0.1234567)
        let resetsAt = t(86_400.12567)
        let chat = QuotaWindowMetrics.make(label: "Chat", shortWindow: "30d", windowMinutes: 43_200,
                                            leftPercent: 40, resetsAt: resetsAt, now: observedAt)
        let premium = QuotaWindowMetrics.make(label: "Premium", shortWindow: "30d", windowMinutes: 43_200,
                                               leftPercent: 58, resetsAt: resetsAt, now: observedAt)
        let fresh = ProviderQuota(provider: .copilot, session: chat, weekly: premium, updatedAt: observedAt)
        let unrelated = quota(gemini, weekly: 67)
        let other = result(gemini, unrelated, source: .manualEntry)
        _ = try model.clearStudioQuota(accountID: account.id, at: t(-30), to: fixture.snapshotURL)
        let connect = model.beginStudioQuotaRefresh(accounts: model.accounts)
        _ = try finishRefresh(model, request: connect, results: [result(account, fresh, source: .copilotAPI), other],
                              previous: nil, in: fixture, at: now)
        let labelStyles: [MenuBarDisplayStyle] = [.stackedTwoLine, .singleLine, .iconOnly, .appIcon]
        var currentLabelKeys: [MenuBarDisplayStyle: String] = [:]
        for style in labelStyles {
            model.menuBarPrefs.style = style
            let label = model.menuBarLabelPresentation(for: fresh, isDark: false)
            try check(label.preferences == model.menuBarPrefs,
                      "A fresh quota reading retains the configured menu bar pace indicators")
            currentLabelKeys[style] = label.renderKey
        }
        let onDisk = try fixture.read()
        try check(onDisk.quota(forAccountID: account.id)?.weekly.leftPercent == 58
                  && onDisk.quota(forAccountID: account.id)?.weekly.label == "Weekly",
                  "The cache input must be the normalized disk reading after reconnect")

        func reuse(_ previous: PaceSnapshot, at date: Date) async -> ProviderFetchResult {
            await StandaloneQuotaFetcher.fetchOrReuse(account: account, previous: previous, recentlyAttempted: true,
                preferences: FetchPreferences(disableKeychainAccess: true), now: date) { _, _, _ in
                    fatalError("The synthetic cache hit unexpectedly tried a provider read")
                }
        }
        func isVerified(_ quota: ProviderQuota) -> Bool {
            quota.id == account.id && quota.provider == .copilot && quota.updatedAt == observedAt
                && quota.session.leftPercent == 40 && quota.session.label == "Chat"
                && quota.weekly.leftPercent == 58 && quota.weekly.label == "Premium"
                && quota.weekly.resetsAt == resetsAt
        }

        let reusedAt = t(5)
        let cached = await reuse(onDisk, at: reusedAt)
        try check(cached.source == .cached && cached.quota?.weekly.leftPercent == 58,
                  "The actual fetcher reuses the saved Copilot reading five seconds after reconnect")
        let cacheRefresh = model.beginStudioQuotaRefresh(accounts: model.accounts)
        model.clockNow = reusedAt
        model.applyStudioQuotaProgress(cached, request: cacheRefresh, at: reusedAt)
        try check(model.result(for: .copilot)?.source == .cached
                  && model.studioSnapshot.quota(forAccountID: account.id).map(isVerified) == true,
                  "Cache progress preserves the original 58% observation and its verified display labels")
        let afterCache = try finishRefresh(model, request: cacheRefresh, results: [cached, other],
                                           previous: onDisk, in: fixture, at: reusedAt)
        guard let savedRow = accountQuota(account, in: model), let savedWeekly = savedRow.metric(for: .weekly) else {
            throw Failure(description: "The restored Copilot reading is missing from Pacing")
        }
        try check(savedRow.isCached && savedRow.observedAt == observedAt && savedWeekly.leftPercent == 58
                  && savedRow.isKnown(savedWeekly, at: reusedAt)
                  && savedRow.currentMetric(for: .weekly, at: reusedAt) == nil,
                  "Pacing shows the known saved 58% with its observation time but cannot use it in a current forecast")
        let savedWindows: [(ResetWindow, Double)] = [(.session, 40), (.weekly, 58)]
        for (window, expected) in savedWindows {
            guard case .saved(let metric, let checkedAt) = PopoverQuotaReading(quota: savedRow, window: window, at: reusedAt) else {
                throw Failure(description: "The production popover should choose a saved-only window after a cache hit")
            }
            try check(metric.leftPercent == expected && checkedAt == observedAt,
                      "A saved popover window shows only its measured amount and original time")
        }
        for style in labelStyles {
            model.menuBarPrefs.style = style
            let stored = model.menuBarPrefs
            let label = model.menuBarLabelPresentation(for: fresh, isDark: false)
            if style == .iconOnly || style == .appIcon {
                try check(label.preferences == stored && label.renderKey == currentLabelKeys[style],
                          "Icon-only modes keep their existing presentation on a cache hit")
            } else {
                try check(label.preferences.style == style && !label.preferences.showPaceDelta
                          && !label.preferences.colorPaceIndicator && label.toolTip.localizedCaseInsensitiveContains("saved")
                          && label.toolTip.contains(observedAt.formatted(date: .abbreviated, time: .shortened))
                          && label.renderKey != currentLabelKeys[style] && model.menuBarPrefs == stored,
                          "Saved menu bar labels suppress pace and show the original time without changing stored preferences")
            }
        }
        try check(afterCache.quota(forAccountID: account.id).map(isVerified) == true
                  && model.isCached(fresh)
                  && model.studioLiveReadingsForAlerts(afterCache, at: reusedAt).quota(forAccountID: account.id) == nil,
                  "Normal cache reuse stays visible as saved and cannot count as a new alert reading")
        try check((try fixture.read(at: reusedAt)).quota(forAccountID: account.id)?.updatedAt == onDisk.quota(forAccountID: account.id)?.updatedAt,
                  "Reusing the saved quota does not change the stored observation date")

        let wrongPremium = QuotaWindowMetrics.make(label: "Premium", shortWindow: "30d", windowMinutes: 43_200,
                                                    leftPercent: 19, resetsAt: resetsAt, now: observedAt)
        let mismatched = [
            ProviderQuota(provider: .copilot, session: chat, weekly: wrongPremium, updatedAt: observedAt),
            ProviderQuota(provider: .copilot, session: chat, weekly: premium, updatedAt: t(2)),
            ProviderQuota(provider: .gemini, accountID: account.id, session: chat, weekly: premium, updatedAt: observedAt),
            ProviderQuota(provider: .copilot, accountID: "copilot-other", session: chat, weekly: premium, updatedAt: observedAt),
        ]
        let mismatchFixture = Fixture(root: try fixture.makeDirectory("mismatch"))
        for invalid in mismatched {
            try mismatchFixture.seed(snapshot([invalid]))
            let decoded = try mismatchFixture.read()
            guard let diskReading = decoded.quota(forAccountID: invalid.id) else {
                throw Failure(description: "The mismatched quota did not survive the fixture round trip")
            }
            let previous = invalid.id == account.id ? decoded
                : PaceSnapshot(generatedAt: now, providers: [account.id: diskReading])
            let bad = await reuse(previous, at: t(6))
            try check(bad.source == .cached, "A mismatching fixture must reach Studio as cached input")
            let request = model.beginStudioQuotaRefresh(accounts: model.accounts)
            model.clockNow = t(6)
            model.applyStudioQuotaProgress(bad, request: request, at: t(6))
            let progress = model.studioSnapshot.quota(forAccountID: account.id)
            try check(progress.map(isVerified) ?? true, "Mismatching cached quota cannot reach progress")
            let final = try finishRefresh(model, request: request, results: [bad, other],
                                          previous: onDisk, in: fixture, at: t(6))
            try check(final.quota(forAccountID: account.id).map(isVerified) ?? true,
                      "Completion may retain only the original verified reading")
            let saved = try fixture.read(at: t(6))
            let diskQuota = saved.quota(forAccountID: account.id)
            try check(diskQuota?.weekly.leftPercent == 58 && diskQuota?.session.leftPercent == 40
                      && diskQuota?.updatedAt == onDisk.quota(forAccountID: account.id)?.updatedAt,
                      "A mismatched cached reading cannot replace verified Copilot quota on disk")
        }

        let failedAt = t(70)
        let failure = model.beginStudioQuotaRefresh(accounts: model.accounts)
        let failed = try finishRefresh(model, request: failure, results: [result(account, nil, source: .unavailable), other],
                                       previous: try fixture.read(at: failedAt), in: fixture, at: failedAt)
        guard let outageRow = accountQuota(account, in: model), let outageWeekly = outageRow.metric(for: .weekly) else {
            throw Failure(description: "The production merge supplied eligible saved Copilot quota during the outage")
        }
        guard case .saved(let outageMetric, let outageTime) = PopoverQuotaReading(quota: outageRow, window: .weekly, at: failedAt) else {
            throw Failure(description: "The production popover must show a saved observation during the outage")
        }
        try check(outageMetric.leftPercent == 58 && outageTime == observedAt,
                  "A failed refresh must not promote the cached quota into a live popover window")
        try check(model.result(for: .copilot)?.source == .unavailable
                  && failed.quota(forAccountID: account.id).map(isVerified) == true
                  && outageRow.isCached && outageRow.observedAt == observedAt && outageWeekly.leftPercent == 58
                  && outageRow.isKnown(outageWeekly, at: failedAt) && outageRow.currentMetric(for: .weekly, at: failedAt) == nil
                  && model.studioLiveReadingsForAlerts(failed, at: failedAt).quota(forAccountID: account.id) == nil
                  && (try fixture.read(at: failedAt)).quota(forAccountID: account.id)?.weekly.leftPercent == 58,
                  "An actual failure keeps the known observation in Pacing and on disk as saved quota")
        let freshAt = t(75)
        let renewed = ProviderQuota(provider: .copilot, session: chat, weekly: premium, updatedAt: freshAt)
        let refresh = model.beginStudioQuotaRefresh(accounts: model.accounts)
        _ = try finishRefresh(model, request: refresh, results: [result(account, renewed, source: .copilotAPI), other],
                              previous: try fixture.read(at: freshAt), in: fixture, at: freshAt)
        let renewedRow = accountQuota(account, in: model)
        try check(renewedRow?.observedAt == freshAt && renewedRow?.isCached == false
                  && renewedRow?.currentMetric(for: .weekly, at: freshAt)?.leftPercent == 58,
                  "A new Copilot API observation restores the current Pacing projection")
        guard case .current(let current) = PopoverQuotaReading(quota: renewedRow, window: .weekly, at: freshAt) else {
            throw Failure(description: "A current provider observation must restore the live popover window")
        }
        model.menuBarPrefs.style = .stackedTwoLine
        let liveLabel = model.menuBarLabelPresentation(for: renewed, isDark: false)
        try check(current.leftPercent == 58 && liveLabel.preferences == model.menuBarPrefs,
                  "Fresh Copilot quota restores the popover and menu bar's configured live behavior")
        let freshDisk = try fixture.read(at: freshAt)
        let laterCache = await reuse(freshDisk, at: t(80))
        let expiredAt = t(976)
        let expiryRequest = model.beginStudioQuotaRefresh(accounts: model.accounts)
        model.clockNow = expiredAt
        model.applyStudioQuotaProgress(laterCache, request: expiryRequest, at: expiredAt)
        try check(model.result(for: .copilot)?.source != .cached,
                  "A delayed result cannot register as a cache hit after the ordinary reuse window expires")
        let expired = try finishRefresh(model, request: expiryRequest, results: [laterCache, other],
                                         previous: freshDisk, in: fixture, at: expiredAt)
        try check(expired.quota(forAccountID: account.id) == nil, "Completion also rejects an aged Copilot cache hit")

        _ = try model.clearStudioQuota(accountID: account.id, at: t(980), to: fixture.snapshotURL)
        let afterClear = model.beginStudioQuotaRefresh(accounts: model.accounts)
        model.applyStudioQuotaProgress(laterCache, request: afterClear, at: t(981))
        let cleared = try finishRefresh(model, request: afterClear, results: [laterCache, other],
                                        previous: freshDisk, in: fixture, at: t(981))
        try check(cleared.quota(forAccountID: account.id) == nil
                  && (try fixture.read(at: t(981))).quota(forAccountID: account.id) == nil,
                  "Ever having verified a cache row does not let it restore cleared quota")
    }

    private static func retainHelperPublication(in fixture: Fixture, provider: TrackedProvider, remaps: Bool) async throws {
        let account = ProviderAccount(id: "\(provider.rawValue)-work", provider: provider,
                                       configDirectory: fixture.root.appendingPathComponent("config-new").path)
        var originalAccount = account
        if remaps { originalAccount.configDirectory = fixture.root.appendingPathComponent("config-old").path }
        let unrelated = ProviderAccount.defaultAccount(for: .cursor)
        let model = fixture.model(accounts: [originalAccount, gemini, unrelated])
        let native: ProviderDataSource = provider == .copilot ? .copilotAPI : .openRouterAPI
        if remaps {
            model.accounts = [account, gemini, unrelated]
        } else {
            _ = try model.clearStudioQuota(accountID: account.id, at: t(-30), to: fixture.snapshotURL)
        }
        let initialGemini = quota(gemini, weekly: 67)
        let initialCursor = quota(unrelated, weekly: 64)
        let verified = quota(account, weekly: 57)
        let fresh = model.beginStudioQuotaRefresh(accounts: model.accounts)
        _ = try finishRefresh(model, request: fresh,
                              results: [result(account, verified, source: native),
                                        result(gemini, initialGemini, source: .manualEntry),
                                        result(unrelated, initialCursor, source: .manualEntry)],
                              previous: nil, in: fixture, at: now)

        let publishedAt = t(200)
        let helper = quota(account, weekly: 56, observedAt: publishedAt)
        try fixture.seed(snapshot([helper, initialGemini, initialCursor], at: publishedAt))
        let published = try Data(contentsOf: fixture.snapshotURL)

        func checkSnapshot(at date: Date) throws {
            let disk = try fixture.read(at: date)
            let helperRecord = SnapshotStore.decodeNormalized(data: published, now: date)?.quota(forAccountID: account.id)
            try check(disk.quota(forAccountID: account.id) == helperRecord
                      && disk.quota(forAccountID: account.id)?.updatedAt == publishedAt
                      && disk.quota(forAccountID: gemini.id)?.weekly.leftPercent == 67,
                      "The shared file keeps the helper's exact newer reading and an unrelated account")
        }

        for (date, outage) in [(t(220), false), (t(240), true), (t(250), false)] {
            let previous = try fixture.read(at: date)
            let request = model.beginStudioQuotaRefresh(accounts: model.accounts)
            let fetched: ProviderFetchResult
            if outage {
                fetched = result(account, nil, source: .unavailable)
            } else {
                fetched = await StandaloneQuotaFetcher.fetchOrReuse(account: account, previous: previous,
                    recentlyAttempted: true, preferences: FetchPreferences(disableKeychainAccess: true), now: date,
                    excludesCachedQuota: request.excludingCachedAccountIDs.contains(account.id)) { _, _, _ in
                        fatalError("A helper cache conflict must not start another provider read")
                    }
                try check(fetched.source == .cached && fetched.quota?.weekly.leftPercent == 56,
                          "The helper row must reach Studio through real snapshot reuse")
            }
            model.clockNow = date
            model.applyStudioQuotaProgress(fetched, request: request, at: date)
            try check(model.studioSnapshot.quota(forAccountID: account.id)?.weekly.leftPercent != 56,
                      "A different on-disk reading cannot become verified Studio progress")
            let finished = try finishRefresh(model, request: request, results: [fetched],
                                             previous: previous, in: fixture, at: date)
            let row = accountQuota(account, in: model)
            try check(row?.observedAt == now && row?.metric(for: .weekly)?.leftPercent == 57
                      && row?.isCached == true && row?.currentMetric(for: .weekly, at: date) == nil
                      && model.studioLiveReadingsForAlerts(finished, at: date).quota(forAccountID: account.id) == nil,
                      "Studio keeps its original timestamp and verified 57% as a saved-only fallback")
            guard case .saved(let metric, let observed) = PopoverQuotaReading(quota: row, window: .weekly, at: date) else {
                throw Failure(description: "The helper conflict must use the production saved-only display mode")
            }
            try check(metric.leftPercent == 57 && observed == now,
                      "The popover receives the same saved measurement when another writer publishes a newer row")
            try checkSnapshot(at: date)
            if !outage && date == t(220) {
                model.displaySettings.showUsedPercent = true
                _ = try model.persistStudioDisplaySettings(at: t(225), to: fixture.snapshotURL)
                try check(try fixture.read(at: t(225)).settings.showUsedPercent, "The settings update was saved")
                try checkSnapshot(at: t(225))
                _ = try model.clearStudioQuota(accountID: unrelated.id, at: t(230), to: fixture.snapshotURL)
                try check(try fixture.read(at: t(230)).quota(forAccountID: unrelated.id) == nil,
                          "An unrelated account can be cleared independently")
                try checkSnapshot(at: t(230))
                print("Helper publication \(provider.rawValue), \(remaps ? "remap" : "clear"): saved 57% in popover; newer 56% on disk after settings and unrelated Clear")
            }
        }

        let recoveredAt = t(260)
        let real = quota(account, weekly: 43, observedAt: recoveredAt)
        let recovery = model.beginStudioQuotaRefresh(accounts: model.accounts)
        _ = try finishRefresh(model, request: recovery, results: [result(account, real, source: native)],
                              previous: try fixture.read(at: recoveredAt), in: fixture, at: recoveredAt)
        try check(accountQuota(account, in: model)?.currentMetric(for: .weekly, at: recoveredAt)?.leftPercent == 43
                  && (try fixture.read(at: recoveredAt)).quota(forAccountID: account.id)?.updatedAt == recoveredAt,
                  "A later native response restores current Studio quota and supersedes the helper's disk row")
        _ = try model.clearStudioQuota(accountID: account.id, at: t(270), to: fixture.snapshotURL)
        let afterClear = model.beginStudioQuotaRefresh(accounts: model.accounts)
        model.applyStudioQuotaProgress(result(account, real, source: native), request: recovery, at: t(275))
        _ = try finishRefresh(model, request: afterClear, results: [result(account, helper, source: .cached)],
                              previous: try fixture.read(at: t(275)), in: fixture, at: t(275))
        try check(model.studioSnapshot.quota(forAccountID: account.id) == nil
                  && (try fixture.read(at: t(275))).quota(forAccountID: account.id) == nil,
                  "Explicit Clear removes the account and late or cached results cannot restore it")
    }

    private static func rejectUntrustedHelperPublications(in fixture: Fixture) throws {
        let account = ProviderAccount(id: "copilot-work", provider: .copilot,
                                       configDirectory: fixture.root.appendingPathComponent("first-config").path)
        let verified = quota(account, weekly: 57)
        let newer = quota(account, weekly: 56, observedAt: t(200))
        let sameDate = quota(account, weekly: 56)
        let future = quota(account, weekly: 56, observedAt: t(221))
        let wrongProvider = ProviderQuota(provider: .gemini, accountID: account.id, session: newer.session,
                                           weekly: newer.weekly, updatedAt: newer.updatedAt)
        let negatives = [(newer, t(100)), (sameDate, t(200)), (future, t(200)), (wrongProvider, t(200))]
            .map { (reading: $0.0, generation: $0.1, remap: false) }
            + [(reading: newer, generation: t(200), remap: true)]
        for invalid in negatives {
            let model = fixture.model(accounts: [account, gemini])
            let unrelated = quota(gemini, weekly: 67)
            try fixture.seed(snapshot([unrelated]))
            _ = try model.clearStudioQuota(accountID: account.id, at: t(-30), to: fixture.snapshotURL)
            let fresh = model.beginStudioQuotaRefresh(accounts: model.accounts)
            _ = try finishRefresh(model, request: fresh, results: [result(account, verified, source: .copilotAPI)],
                                  previous: try fixture.read(), in: fixture, at: now)
            try fixture.seed(snapshot([invalid.reading, unrelated], at: invalid.generation))
            if invalid.remap {
                var replacement = account
                replacement.configDirectory = fixture.root.appendingPathComponent("replacement-config").path
                model.accounts = [replacement, gemini]
            }
            _ = try model.persistStudioDisplaySettings(at: t(220), to: fixture.snapshotURL)
            let disk = try fixture.read(at: t(220))
            try check(disk.quota(forAccountID: account.id) == nil && disk.quota(forAccountID: gemini.id)?.weekly.leftPercent == 67,
                      "Old generation, equal observation, future date, wrong provider and previous mapping cannot pass as a helper update")
        }
    }

    private static func writeGeminiDropIn(for account: ProviderAccount, in fixture: Fixture, observedAt: Date) throws {
        let file = account.expandedDropInURL
        guard account.customDropInPath != nil, file.path.hasPrefix(fixture.root.path + "/") else {
            throw Failure(description: "The Gemini hook must be inside the disposable fixture")
        }
        let payload = #"{"sessionLeft":62,"sessionWindowMinutes":300,"sessionResetsAt":"\#(t(3600).ISO8601Format())","weeklyLeft":32,"weeklyWindowMinutes":10080,"weeklyResetsAt":"\#(t(86_400).ISO8601Format())"}"#
        try Data(payload.utf8).write(to: file)
        try FileManager.default.setAttributes([.posixPermissions: 0o600, .modificationDate: observedAt],
                                              ofItemAtPath: file.path)
    }

    private static func allowGeminiDropInAfterClear(in fixture: Fixture) async throws {
        let account = ProviderAccount(id: gemini.id, provider: .gemini,
                                      customDropInPath: fixture.root.appendingPathComponent("gemini.json").path)
        let copilot = ProviderAccount.defaultAccount(for: .copilot)
        let model = fixture.model(accounts: [account, copilot])
        let otherQuota = quota(copilot, weekly: 58)
        let other = result(copilot, otherQuota, source: .copilotAPI)
        try fixture.seed(snapshot([quota(account, weekly: 67, observedAt: t(-30)), otherQuota]))
        model.installUnboundStartupQuota(try fixture.read())
        _ = try model.clearStudioQuota(accountID: account.id, at: now, to: fixture.snapshotURL)
        let cleared = try fixture.read()
        try check(cleared.quota(forAccountID: account.id) == nil, "The original Gemini file row was cleared")

        let checkAt = t(10)
        for observed in [t(-1), now, t(11)] {
            try writeGeminiDropIn(for: account, in: fixture, observedAt: observed)
            let request = model.beginStudioQuotaRefresh(accounts: model.accounts)
            guard let cutoff = request.dropInCutoffs[account.id], cutoff == now else {
                throw Failure(description: "The Gemini refresh request did not carry its actual Clear boundary")
            }
            let refused = StandaloneQuotaFetcher.fetchInAppOrDropIn(account: account, now: checkAt,
                dropInPolicy: .after(cutoff)) { _, _ in nil }
            try check(refused.source == .unavailable && refused.quota == nil,
                      "The actual hook route rejects data before Clear, at Clear, and after the clock")

            let late = StandaloneQuotaFetcher.fetchInAppOrDropIn(account: account, now: max(checkAt, observed),
                dropInPolicy: .after(t(-60))) { _, _ in nil }
            try check(late.source == .localDropIn && late.quota?.updatedAt == observed,
                      "The test also supplies a parsed reading from a less restrictive request")
            model.clockNow = checkAt
            model.applyStudioQuotaProgress(late, request: request, at: checkAt)
            try check(model.studioSnapshot.quota(forAccountID: account.id) == nil,
                      "Progress independently rejects a stale, equal, or future drop-in reading")
            let rejected = try finishRefresh(model, request: request, results: [late, other], previous: cleared,
                                             in: fixture, at: checkAt)
            try check(rejected.quota(forAccountID: account.id) == nil
                      && (try fixture.read(at: checkAt)).quota(forAccountID: account.id) == nil,
                      "Completion and persistence cannot revive a rejected hook reading")
        }

        let observedAt = t(5)
        try writeGeminiDropIn(for: account, in: fixture, observedAt: observedAt)
        let request = model.beginStudioQuotaRefresh(accounts: model.accounts)
        guard let cutoff = request.dropInCutoffs[account.id], cutoff == now else {
            throw Failure(description: "The model did not retain the post-Clear hook boundary")
        }
        let update = StandaloneQuotaFetcher.fetchInAppOrDropIn(account: account, now: checkAt,
            dropInPolicy: .after(cutoff)) { _, _ in nil }
        try check(update.source == .localDropIn && update.quota?.updatedAt == observedAt,
                  "The actual hook route accepts a file observation strictly after Clear")
        model.applyStudioQuotaProgress(update, request: request, at: checkAt)
        let progress = model.studioSnapshot.quota(forAccountID: account.id)
        try check(progress?.weekly.leftPercent == 32 && progress?.updatedAt == observedAt,
                  "Studio shows the newly observed Gemini balance during progress")
        let finished = try finishRefresh(model, request: request, results: [update, other], previous: cleared,
                                         in: fixture, at: checkAt)
        try check(finished.quota(forAccountID: account.id)?.weekly.leftPercent == 32
                  && model.studioSnapshot.quota(forAccountID: account.id)?.weekly.resetsAt == t(86_400),
                  "The completed refresh shows the real Gemini quota with its original reset")

        model.displaySettings.showUsedPercent = true
        _ = try model.persistStudioDisplaySettings(at: t(11), to: fixture.snapshotURL)
        let saved = try fixture.read(at: t(11))
        try check(saved.settings.showUsedPercent && saved.quota(forAccountID: account.id)?.weekly.leftPercent == 32
                  && saved.quota(forAccountID: account.id)?.updatedAt == observedAt
                  && saved.quota(forAccountID: account.id)?.weekly.resetsAt == t(86_400)
                  && saved.quota(forAccountID: copilot.id)?.weekly.leftPercent == 58,
                  "A settings write retains the verified Gemini file timing and unrelated quota")

        let cached = await StandaloneQuotaFetcher.fetchOrReuse(account: account, previous: saved, recentlyAttempted: true,
            preferences: FetchPreferences(disableKeychainAccess: true), now: t(12)) { _, _, _ in
                fatalError("The new Gemini drop-in should be reused from the matching saved snapshot")
            }
        let cacheRefresh = model.beginStudioQuotaRefresh(accounts: model.accounts)
        let reused = try finishRefresh(model, request: cacheRefresh, results: [cached, other], previous: saved,
                                       in: fixture, at: t(12))
        try check(cached.source == .cached && reused.quota(forAccountID: account.id)?.weekly.leftPercent == 32
                  && reused.quota(forAccountID: account.id)?.updatedAt == observedAt,
                  "The genuinely new observation survives ordinary reuse without a new timestamp")
    }

    private static func rejectDropInAfterMappingChange(in fixture: Fixture, removesAccount: Bool) throws {
        let account = ProviderAccount(id: gemini.id, provider: .gemini,
                                      customDropInPath: fixture.root.appendingPathComponent("gemini-original.json").path)
        let copilot = ProviderAccount.defaultAccount(for: .copilot)
        let model = fixture.model(accounts: [account, copilot])
        let unrelated = quota(copilot, weekly: 58)
        let other = result(copilot, unrelated, source: .copilotAPI)
        try fixture.seed(snapshot([unrelated]))
        _ = try model.clearStudioQuota(accountID: account.id, at: now, to: fixture.snapshotURL)
        let pending = model.beginStudioQuotaRefresh(accounts: model.accounts)
        guard let cutoff = pending.dropInCutoffs[account.id] else {
            throw Failure(description: "The request before the change needs an authorized post-Clear cutoff")
        }
        try writeGeminiDropIn(for: account, in: fixture, observedAt: t(5))
        let delayed = StandaloneQuotaFetcher.fetchInAppOrDropIn(account: account, now: t(6),
            dropInPolicy: .after(cutoff)) { _, _ in nil }
        guard let delayedQuota = delayed.quota, delayedQuota.weekly.leftPercent == 32 else {
            throw Failure(description: "The delayed answer needs genuine file data for the original mapping")
        }

        var current = account
        if removesAccount {
            model.accounts = [copilot]
        } else {
            current.customDropInPath = fixture.root.appendingPathComponent("gemini-remapped.json").path
        }
        model.accounts = [current, copilot]
        model.clockNow = t(7)
        model.applyStudioQuotaProgress(delayed, request: pending, at: t(7))
        try check(model.studioSnapshot.quota(forAccountID: account.id) == nil,
                  "A late progress callback cannot reach a remapped or removed and re-added account")
        if let old = model.finishStudioQuotaRefresh(snapshot([unrelated, delayedQuota], at: t(7)),
                                                     results: [delayed, other], request: pending, at: t(7)) {
            model.liveSnapshot = old
            _ = try model.persistStudioQuotaRefresh(old, results: [delayed, other], request: pending, at: t(7),
                                                     to: fixture.snapshotURL)
        }
        let saved = try fixture.read(at: t(7))
        try check(saved.quota(forAccountID: account.id) == nil, "A late completion cannot publish quota for the old mapping")

        let replacement = model.beginStudioQuotaRefresh(accounts: model.accounts)
        try check(replacement.dropInCutoffs[account.id] == nil,
                  "A remap or removal must revoke the earlier file cutoff")
        let rejected = try finishRefresh(model, request: replacement, results: [delayed, other], previous: saved,
                                         in: fixture, at: t(7))
        try check(rejected.quota(forAccountID: account.id) == nil
                  && (try fixture.read(at: t(7))).quota(forAccountID: account.id) == nil,
                  "Even a matching account ID cannot make the delayed hook eligible for the replacement")
    }

    private static func rejectObsoleteSaves(in fixture: Fixture) throws {
        let model = fixture.model(accounts: [codex])
        let prior = model.beginStudioQuotaRefresh(accounts: [codex])
        let oldQuota = quota(codex, weekly: 82)
        let oldResults = [result(codex, oldQuota, source: .codexAppServer)]
        guard let old = model.finishStudioQuotaRefresh(snapshot([oldQuota]), results: oldResults, request: prior, at: now) else {
            throw Failure(description: "The first refresh did not finish")
        }
        let current = model.beginStudioQuotaRefresh(accounts: [codex])
        let freshQuota = quota(codex, weekly: 45, observedAt: t(60))
        let freshResults = [result(codex, freshQuota, source: .codexAppServer)]
        guard let fresh = model.finishStudioQuotaRefresh(snapshot([freshQuota], at: t(60)), results: freshResults,
                                                         request: current, at: t(60)) else {
            throw Failure(description: "The new refresh did not finish")
        }
        _ = try model.persistStudioQuotaRefresh(fresh, results: freshResults, request: current, at: t(60),
                                                to: fixture.snapshotURL, forceWrite: false)
        let oldWrite = try model.persistStudioQuotaRefresh(old, results: oldResults, request: prior, at: t(61),
                                                          to: fixture.snapshotURL, forceWrite: true)
        let disk = try fixture.read(at: t(61))
        try check(!oldWrite && disk.quota(forAccountID: codex.id)?.weekly.leftPercent == 45,
                  "An obsolete completion cannot overwrite a newer disk snapshot, even with a forced save")
    }

    private static func checkCodexPublicResetSignals() throws {
        // 1. Off by default and backward-compatible decoding.
        let defaults = GeneralPreferences()
        try check(!defaults.codexPublicResetSignalsEnabled, "Public Codex reset signals must be off by default")
        let legacyJSON = Data(#"{"refreshInterval":180,"lowPowerModeThrottle":true,"httpServerEnabled":false,"httpServerPort":8765,"autoCheckUpdates":false}"#.utf8)
        let decodedLegacy = try JSONDecoder().decode(GeneralPreferences.self, from: legacyJSON)
        try check(!decodedLegacy.codexPublicResetSignalsEnabled, "Legacy GeneralPreferences without the key must decode as off")

        // 2. Strict external URL allowlist.
        let allowed = [
            "https://codex-reset.com/",
            "https://codex-reset.com/banked-reset",
            "https://codex-reset.com:443/timeline",
            "https://x.com/thsottiaux/status/2138805081932001443"
        ]
        for raw in allowed {
            guard let url = URL(string: raw) else { throw Failure(description: "Invalid test URL \(raw)") }
            try check(CodexPublicSignalsClient.isAllowedExternalURL(url), "Expected allowed URL: \(raw)")
        }
        let blocked = [
            "http://codex-reset.com/",
            "https://codex-reset.com:8443/",
            "https://user:pass@codex-reset.com/",
            "https://evil.example/codex-reset.com",
            "https://x.com/otheruser/status/12345",
            "https://x.com/thsottiaux/status/not-digits",
            "https://x.com/thsottiaux/",
            "javascript:alert(1)"
        ]
        for raw in blocked {
            if let url = URL(string: raw) {
                try check(!CodexPublicSignalsClient.isAllowedExternalURL(url), "Expected rejected URL: \(raw)")
            }
        }

        // 3. Realistic quiet baseline + operational status decoding.
        let fetchedAt = ISO8601DateFormatter().date(from: "2027-01-01T23:00:00Z")!
        let quietForecast = Data(#"""
        {
          "updated_at": "2027-01-01T22:58:51.432Z",
          "confidence": "medium",
          "last_reset_at": "2027-01-01T01:09:01.000Z",
          "time_window": { "label": "11 PM - 2 AM", "timezone": "UTC" },
          "context": { "state": "QUIET" },
          "context_copy": { "en": "No new hint since Jan 1." },
          "latest_alert": {
            "kind": "reset",
            "state": "confirmed",
            "source_at": "2027-01-01T01:09:01.000Z",
            "confirmed_at": "2027-01-01T01:10:43.000Z",
            "summary": "Reset observed\tand confirmed\nby Tibo.",
            "confirmation_url": "https://x.com/thsottiaux/status/2138805081932001443"
          },
          "reset_outlook": {
            "updated_at": "2027-01-01T22:58:51.432Z",
            "probabilities": {
              "rounded_24h": 46,
              "rounded_48h": 71,
              "baseline_cap_24h": 46,
              "baseline_cap_48h": 71
            },
            "last_opportunity": { "at": "2027-01-01T01:09:01.000Z", "types": ["global"] },
            "pace": { "copy": { "en": { "chip": "pace ≈ every 1.5d" } } }
          }
        }
        """#.utf8)
        let operationalStatus = Data(#"""
        {
          "checked_at": "2027-01-01T22:51:01.817Z",
          "current": {
            "indicator": "none",
            "description": "All Systems Operational",
            "codex": "operational",
            "degraded": false
          }
        }
        """#.utf8)
        let quiet = try CodexPublicSignalsClient.decode(
            forecastData: quietForecast,
            statusData: operationalStatus,
            fetchedAt: fetchedAt
        )
        try check(quiet.outlook24hPercent == 46 && quiet.outlook48hPercent == 71 && quiet.isBaselineCapped,
                  "Quiet baseline should parse rounded 24h/48h and baseline-cap state")
        try check(quiet.paceChip == "pace ≈ every 1.5d" && quiet.peakWindowUTC == "11 PM - 2 AM UTC",
                  "Quiet baseline should parse pace chip and peak UTC window")
        try check(quiet.notice.kind == .quiet && quiet.notice.sourceURL?.absoluteString == "https://x.com/thsottiaux/status/2138805081932001443",
                  "Quiet notice should preserve validated Tibo link")
        try check(quiet.notice.detail?.contains("\n") == false && quiet.notice.detail?.contains("\t") == false,
                  "Control characters must be stripped from public text")
        try check(quiet.serviceStatus?.health == .operational, "Operational Codex status should decode cleanly")

        // 4. Out-of-range percentages, untrusted URLs, degraded status, and banked drop.
        let bankedDegradedForecast = Data(#"""
        {
          "updated_at": "2027-01-01T22:58:51Z",
          "last_reset_at": "2027-01-01T20:00:00Z",
          "probabilities": { "rounded_24h": -5, "rounded_48h": 140 },
          "latest_alert": {
            "kind": "banked",
            "source_at": "2027-01-01T21:30:00Z",
            "summary": "Banked reset online",
            "url": "https://phishing.example/claim"
          }
        }
        """#.utf8)
        let degradedStatus = Data(#"""
        {
          "checked_at": "2027-01-01T22:55:00Z",
          "current": {
            "indicator": "minor",
            "description": "Degraded Performance",
            "codex": "degraded_performance",
            "degraded": true,
            "active_incident": { "name": "Elevated Codex API errors" }
          }
        }
        """#.utf8)
        let banked = try CodexPublicSignalsClient.decode(
            forecastData: bankedDegradedForecast,
            statusData: degradedStatus,
            fetchedAt: fetchedAt
        )
        try check(banked.outlook24hPercent == nil && banked.outlook48hPercent == nil,
                  "Out-of-range forecast percentages must become nil rather than clamped")
        try check(banked.notice.kind == .bankedDrop && banked.notice.sourceURL == nil,
                  "Banked drop must classify cleanly and drop unallowlisted URLs")
        try check(banked.serviceStatus?.health == .degraded && banked.serviceStatus?.description == "Elevated Codex API errors",
                  "Degraded Codex status must surface active incident name")

        // 5. Missing/corrupt status data must not fail forecast decoding; empty forecast must throw.
        let noStatus = try CodexPublicSignalsClient.decode(
            forecastData: quietForecast,
            statusData: Data("not-json".utf8),
            fetchedAt: fetchedAt
        )
        try check(noStatus.serviceStatus == nil && noStatus.outlook24hPercent == 46,
                  "Corrupt status payload must gracefully omit service status")
        var threwInvalid = false
        do {
            _ = try CodexPublicSignalsClient.decode(forecastData: Data("{}".utf8), statusData: nil, fetchedAt: fetchedAt)
        } catch CodexPublicSignalsError.invalidResponse {
            threwInvalid = true
        }
        try check(threwInvalid, "Empty forecast payload must throw invalidResponse")

        // 6. StudioViewModel opt-in behavior stays off by default and avoids network in test/demo mode.
        let model = StudioViewModel(loadStoredState: false, startBackgroundServices: false)
        try check(!model.generalPrefs.codexPublicResetSignalsEnabled && model.codexPublicSignalState == .disabled,
                  "StudioViewModel must start with public signals disabled")
        model.setCodexPublicResetSignalsEnabled(true)
        try check(model.generalPrefs.codexPublicResetSignalsEnabled && model.codexPublicSignalState.latestSignals != nil,
                  "Enabling public signals in non-live mode populates synthetic demo state without network")
        model.setCodexPublicResetSignalsEnabled(false)
        try check(!model.generalPrefs.codexPublicResetSignalsEnabled && model.codexPublicSignalState == .disabled,
                  "Disabling public signals resets state back to disabled")
        print("Studio Codex public reset signals regressions passed")
    }

    private static func checkAdaptivePlansAndPaceDotsMenuBar() throws {
        // 1. Legacy MenuBarPreferences JSON without paceDotAccountIDs decodes cleanly.
        let legacyJSON = Data(#"""
        {
          "enabled": true,
          "style": "Stacked (Session + Weekly)",
          "showPaceDelta": true,
          "colorPaceIndicator": true,
          "reserveIsPositive": true,
          "refreshWhenMenuOpens": true,
          "selectedProviderRaw": "codex"
        }
        """#.utf8)
        let decodedLegacy = try JSONDecoder().decode(MenuBarPreferences.self, from: legacyJSON)
        try check(decodedLegacy.paceDotAccountIDs == nil && decodedLegacy.style == .stackedTwoLine,
                  "Legacy MenuBarPreferences JSON must decode with nil paceDotAccountIDs")

        // 2. Pace Dots style opens all-accounts popover, supports per-account selection, and renders single + dual windows.
        let model = StudioViewModel(loadStoredState: false, startBackgroundServices: false)
        model.clockNow = now
        let weeklyOnlyCodex = ProviderQuota(
            provider: .codex,
            accountID: "codex",
            session: QuotaWindowMetrics.make(label: "Session", shortWindow: "5h", windowMinutes: 300, leftPercent: 100, resetsAt: nil, now: now).markingUnknown(),
            weekly: QuotaWindowMetrics.make(label: "Weekly", shortWindow: "7d", windowMinutes: 10_080, leftPercent: 60, resetsAt: now.addingTimeInterval(6 * 86_400), now: now),
            updatedAt: now,
            planWindowLayout: .weeklyOnly
        )
        let dualClaude = ProviderQuota(
            provider: .claude,
            accountID: "claude",
            session: QuotaWindowMetrics.make(label: "Session", shortWindow: "5h", windowMinutes: 300, leftPercent: 88, resetsAt: now.addingTimeInterval(4 * 3_600), now: now),
            weekly: QuotaWindowMetrics.make(label: "Weekly", shortWindow: "7d", windowMinutes: 10_080, leftPercent: 20, resetsAt: now.addingTimeInterval(2 * 86_400), now: now),
            updatedAt: now
        )
        let dualAgy = ProviderQuota(
            provider: .antigravity,
            accountID: "antigravity",
            session: QuotaWindowMetrics.make(label: "Session", shortWindow: "5h", windowMinutes: 300, leftPercent: 96, resetsAt: now.addingTimeInterval(2 * 3_600), now: now),
            weekly: QuotaWindowMetrics.make(label: "Weekly", shortWindow: "7d", windowMinutes: 10_080, leftPercent: 92, resetsAt: now.addingTimeInterval(5 * 86_400), now: now),
            updatedAt: now
        )
        model.accounts = [
            ProviderAccount.defaultAccount(for: .codex),
            ProviderAccount.defaultAccount(for: .claude),
            ProviderAccount.defaultAccount(for: .antigravity),
        ]
        model.liveSnapshot = PaceSnapshot(
            generatedAt: now,
            providers: [
                weeklyOnlyCodex.id: weeklyOnlyCodex,
                dualClaude.id: dualClaude,
                dualAgy.id: dualAgy,
            ],
            isLiveData: true,
            settings: model.displaySettings
        )

        // Single-window menu bar alerts must never fire on the unused session slot.
        var alertFired: [String] = []
        let notifPrefs = NotificationPreferences(quotaDepletedAndRestored: true, thresholdWarnings: true, paceWarnings: true, resetNotifications: false, playSound: false)
        _ = QuotaNotificationManager.evaluateReading(
            weeklyOnlyCodex,
            previous: .init(sessionLeft: 50, weeklyLeft: 65, sessionPaceAlerted: false, weeklyPaceAlerted: false),
            notifPrefs: notifPrefs,
            displaySettings: model.displaySettings,
            now: now
        ) { title, _ in alertFired.append(title) }
        try check(!alertFired.contains(where: { $0.contains("Session") }),
                  "Single-window weeklyOnly quota must never emit Session alerts")

        // Pace Dots defaults to all live accounts and respects explicit selection toggles.
        model.menuBarPrefs.style = .paceDots
        try check(model.menuBarPrefs.style.showsAllAccounts && model.menuBarPrefs.style.isMultiAccountPace && !model.menuBarPrefs.style.usesAppIcon,
                  "paceDots must open all-accounts popover without using monochrome app icon mode")
        let allDots = model.menuBarPaceDotsPresentation(isDark: true)
        try check(allDots.entries.count == 3, "Pace Dots should default to all 3 live accounts")
        try check(allDots.toolTip.contains("Codex: Weekly 60%") && !allDots.toolTip.contains("Codex: Session"),
                  "Pace Dots tooltip must omit unused Session window for weeklyOnly Codex")
        let fullImage = MenuBarLabelRenderer.renderMultiAccountPaceDots(
            entries: allDots.entries,
            prefs: model.menuBarPrefs,
            displaySettings: model.displaySettings,
            now: now,
            forDarkBackground: true
        )
        try check(fullImage.size.width > 60 && fullImage.size.height == 22,
                  "Pace Dots renderer must produce a compact 22pt menu bar image")

        let defaultIDs = model.defaultPaceDotAccountIDs
        model.menuBarPrefs.setAccountShownInPaceDots("claude", shown: false, defaultVisibleIDs: defaultIDs)
        let filteredDots = model.menuBarPaceDotsPresentation(isDark: true)
        try check(filteredDots.entries.map(\.account.id) == ["codex", "antigravity"],
                  "Deselecting Claude must hide only Claude from Pace Dots")
        try check(filteredDots.renderKey != allDots.renderKey,
                  "Changing selected Pace Dots accounts must invalidate the render key")
        let narrowerImage = MenuBarLabelRenderer.renderMultiAccountPaceDots(
            entries: filteredDots.entries,
            prefs: model.menuBarPrefs,
            displaySettings: model.displaySettings,
            now: now,
            forDarkBackground: true
        )
        try check(narrowerImage.size.width < fullImage.size.width,
                  "Fewer selected accounts must produce a narrower menu bar image")

        // 3. Reordering accounts preserves exact left-to-right order in the menu bar and Settings list.
        model.menuBarPrefs.paceDotAccountIDs = ["codex", "claude", "antigravity"]
        model.menuBarPrefs.moveAccountInPaceDots("antigravity", offset: -2, defaultVisibleIDs: defaultIDs)
        try check(model.orderedPaceDotAccountIDs == ["antigravity", "codex", "claude"],
                  "Moving an account left must preserve its exact left-to-right menu bar order")
        try check(model.paceDotSelectableAccounts.prefix(3).map(\.id) == ["antigravity", "codex", "claude"],
                  "Settings account picker must reflect the user's left-to-right menu bar order")

        // 4. All 3 Pace Dots indicator modes (Single Dot, Session + Weekly, Mini Pace Bars) render distinct keys & valid widths.
        try check(decodedLegacy.paceDotMode == .windowDots, "Legacy preferences without paceDotModeRaw must default to windowDots")
        model.menuBarPrefs.paceDotMode = .singleDot
        let singleDotPres = model.menuBarPaceDotsPresentation(isDark: true)
        let singleDotImg = MenuBarLabelRenderer.renderMultiAccountPaceDots(
            entries: singleDotPres.entries, prefs: model.menuBarPrefs,
            displaySettings: model.displaySettings, now: now, forDarkBackground: true
        )
        model.menuBarPrefs.paceDotMode = .miniBars
        let miniBarsPres = model.menuBarPaceDotsPresentation(isDark: true)
        let miniBarsImg = MenuBarLabelRenderer.renderMultiAccountPaceDots(
            entries: miniBarsPres.entries, prefs: model.menuBarPrefs,
            displaySettings: model.displaySettings, now: now, forDarkBackground: true
        )
        try check(singleDotPres.renderKey != miniBarsPres.renderKey,
                  "Switching paceDotMode must invalidate the menu bar render key")
        try check(miniBarsImg.size.width > singleDotImg.size.width && singleDotImg.size.height == 22 && miniBarsImg.size.height == 22,
                  "Mini Pace Bars should render wider than Single Dot at 22pt height")
        print("Studio adaptive plan and Pace Dots menu bar regressions passed")
    }

    private static func checkSyntheticAccountSwitching(in fixture: Fixture) async throws {
        // 1. Same Codex config directory switching between Login A (Pro 100, 2 credits) -> Login B (Plus, 0 credits)
        //    -> unidentified login -> back to Login A. Strictly synthetic, zero live account access.
        let dirA = try fixture.makeDirectory("codex-profile-a")
        let dirB = try fixture.makeDirectory("codex-profile-b")
        let accountA = ProviderAccount(id: "codex", provider: .codex, label: "Personal", configDirectory: dirA.path)
        let profileA = ResetProfileKey(account: accountA)!
        let ledger = ResetHistoryStore(directory: fixture.root.appendingPathComponent("switch-ledger"))

        func decodeLogin(
            accountId: String?, plan: String, primary: String, secondary: String = "null",
            creditsCount: Int, at date: Date
        ) -> ResetCodexReader.Reading {
            let idField = accountId.map { #""accountId":"\#($0)","# } ?? ""
            let creditDetails = (0..<creditsCount).map { idx in
                #"{"id":"syn-credit-\#(idx)","resetType":"codexRateLimits","status":"available","expiresAt":null}"#
            }.joined(separator: ",")
            let row = #"{"id":2,"result":{\#(idField)"rateLimits":{"planType":"\#(plan)","primary":\#(primary),"secondary":\#(secondary)},"rateLimitResetCredits":{"availableCount":\#(creditsCount),"credits":[\#(creditDetails)]}}}"#
            return ResetCodexReader.decode(Data(row.utf8), profile: profileA, at: date)!
        }

        let loginA1 = decodeLogin(
            accountId: "synthetic-login-alpha", plan: "pro100",
            primary: codexWindow(minutes: 10_080, used: 86, reset: t(3 * 86_400)),
            creditsCount: 2, at: now
        )
        try ledger.recordCodex(loginA1, for: profileA, at: now)
        let evA1 = try ledger.evidence(for: accountA, credentialUseAllowed: true, at: now)
        try check(evA1?.activeScope?.plan == .pro100 && evA1?.availableResetCreditCount(at: now) == 2,
                  "Synthetic Login A (Pro 100) must establish its own scope and 2 credits")

        let loginB = decodeLogin(
            accountId: "synthetic-login-beta", plan: "plus",
            primary: codexWindow(minutes: 300, used: 12, reset: t(4 * 3_600)),
            secondary: codexWindow(minutes: 10_080, used: 38, reset: t(5 * 86_400)),
            creditsCount: 0, at: t(60)
        )
        try ledger.recordCodex(loginB, for: profileA, at: t(60))
        let evB = try ledger.evidence(for: accountA, credentialUseAllowed: true, at: t(60))
        try check(evB?.activeScope?.plan == .plus
                  && evB?.activeScope?.providerAccountKey != evA1?.activeScope?.providerAccountKey
                  && evB?.histories.count == 1
                  && evB?.availableResetCreditCount(at: t(60)) == 0,
                  "Switching to synthetic Login B must isolate history to Login B only and drop Login A credits")

        let anonymous = decodeLogin(
            accountId: nil, plan: "plus",
            primary: codexWindow(minutes: 300, used: 1, reset: t(4 * 3_600)),
            secondary: codexWindow(minutes: 10_080, used: 1, reset: t(5 * 86_400)),
            creditsCount: 1, at: t(120)
        )
        try ledger.recordCodex(anonymous, for: profileA, at: t(120))
        let evAnon = try ledger.evidence(for: accountA, credentialUseAllowed: true, at: t(120))
        try check(evAnon?.activeScope == nil && evAnon?.histories.isEmpty == true,
                  "An unidentified reply after a switch must clear activeScope and hide prior login histories")

        let loginA2 = decodeLogin(
            accountId: "synthetic-login-alpha", plan: "pro100",
            primary: codexWindow(minutes: 10_080, used: 88, reset: t(3 * 86_400)),
            creditsCount: 2, at: t(180)
        )
        try ledger.recordCodex(loginA2, for: profileA, at: t(180))
        let evA2 = try ledger.evidence(for: accountA, credentialUseAllowed: true, at: t(180))
        try check(evA2?.activeScope == evA1?.activeScope
                  && evA2?.activeHistory?.samples.last?.continuity == .gap
                  && evA2?.availableResetCreditCount(at: t(180)) == 2,
                  "Returning to Login A restores its scope and credits with an explicit continuity gap")

        // 2. Profile configDirectory switch while Pace Dots (Mini Pace Bars) is active in StudioViewModel.
        let workAccount = ProviderAccount(id: "codex-work", provider: .codex, label: "Work", configDirectory: dirB.path)
        let model = fixture.model(accounts: [accountA, workAccount], at: now)
        model.menuBarPrefs.style = .paceDots
        model.menuBarPrefs.paceDotMode = .miniBars
        model.menuBarPrefs.paceDotAccountIDs = [accountA.id, workAccount.id]

        let reqA = model.beginStudioQuotaRefresh(accounts: model.accounts)
        let resA = await partialResult(loginA1, account: accountA, fixture: fixture, at: now)
        model.applyStudioQuotaProgress(resA, request: reqA, at: now)
        let beforeSwitch = model.menuBarPaceDotsPresentation(isDark: true)
        try check(beforeSwitch.entries.first?.quota?.planWindowLayout == .weeklyOnly
                  && beforeSwitch.toolTip.contains("Weekly 14%"),
                  "Pace Dots must show the active Pro 100 Weekly-only balance before switching profiles")

        // Render duplicate-provider Pace Dots (Personal + Work) cleanly across all 3 indicator modes.
        for mode in MenuBarPaceDotMode.allCases {
            model.menuBarPrefs.paceDotMode = mode
            let pres = model.menuBarPaceDotsPresentation(isDark: true)
            let img = MenuBarLabelRenderer.renderMultiAccountPaceDots(
                entries: pres.entries, prefs: model.menuBarPrefs,
                displaySettings: model.displaySettings, now: now, forDarkBackground: true
            )
            try check(img.size.height == 22 && img.size.width > 40,
                      "Duplicate-provider Pace Dots (\(mode.rawValue)) must render cleanly at 22pt")
        }

        // Re-point primary account to a new synthetic configDirectory (simulated profile switch).
        let dirC = try fixture.makeDirectory("codex-profile-c")
        let switchedPrimary = ProviderAccount(id: "codex", provider: .codex, label: "Personal", configDirectory: dirC.path)
        model.accounts = [switchedPrimary, workAccount]
        let duringSwitch = model.menuBarPaceDotsPresentation(isDark: true)
        try check(duringSwitch.entries.first?.quota == nil
                  && duringSwitch.toolTip.contains("No reading")
                  && duringSwitch.renderKey != beforeSwitch.renderKey,
                  "Switching a profile directory must immediately clear its old reading from Pace Dots")

        // Late in-flight progress from the old profile request must be rejected.
        model.applyStudioQuotaProgress(resA, request: reqA, at: t(10))
        try check(model.menuBarPaceDotsPresentation(isDark: true).entries.first?.quota == nil,
                  "Late progress from a superseded profile must not revive the old balance in Pace Dots")

        // Fresh verified reading from the new profile (Go Monthly-only) populates Pace Dots cleanly.
        let reqC = model.beginStudioQuotaRefresh(accounts: model.accounts)
        let profileC = ResetProfileKey(account: switchedPrimary)!
        let goRow = #"{"id":2,"result":{"accountId":"synthetic-login-gamma","rateLimits":{"planType":"go","primary":\#(codexWindow(minutes: 43_200, used: 25, reset: t(20 * 86_400))),"secondary":null},"rateLimitResetCredits":{"availableCount":0,"credits":[]}}}"#
        let goReading = ResetCodexReader.decode(Data(goRow.utf8), profile: profileC, at: t(20))!
        let resC = await partialResult(goReading, account: switchedPrimary, fixture: fixture, at: t(20))
        model.clockNow = t(20)
        model.applyStudioQuotaProgress(resC, request: reqC, at: t(20))
        let afterSwitch = model.menuBarPaceDotsPresentation(isDark: true)
        try check(afterSwitch.entries.first?.quota?.planWindowLayout == .sessionOnly
                  && afterSwitch.toolTip.contains("Monthly 75%")
                  && !afterSwitch.toolTip.contains("Weekly 14%"),
                  "New profile reading must cleanly replace old window layout and balance in Pace Dots")

        // Reorder and remove the secondary Work account; Pace Dots order & membership must stay consistent.
        model.menuBarPrefs.moveAccountInPaceDots(workAccount.id, offset: -1, defaultVisibleIDs: model.defaultPaceDotAccountIDs)
        try check(model.orderedPaceDotAccountIDs == [workAccount.id, switchedPrimary.id],
                  "Moving Work ahead of Personal must update left-to-right order")
        // Drag Work above Personal in the popover, then drag Personal back above Work.
        model.reorderPopoverAccount(from: workAccount.id, to: switchedPrimary.id)
        try check(model.orderedPopoverAccounts.map(\.id) == [workAccount.id, switchedPrimary.id]
                  && model.orderedPaceDotAccountIDs == [workAccount.id, switchedPrimary.id],
                  "Dragging Work to top in the popover must sync both popover and Pace Dots order")
        model.reorderPopoverAccount(from: switchedPrimary.id, to: workAccount.id)
        try check(model.orderedPopoverAccounts.map(\.id) == [switchedPrimary.id, workAccount.id]
                  && model.orderedPaceDotAccountIDs == [switchedPrimary.id, workAccount.id],
                  "Dragging Personal back to top must sync both popover and Pace Dots order")
        model.accounts = [switchedPrimary]
        try check(model.orderedPaceDotAccountIDs == [switchedPrimary.id],
                  "Removing an account must drop it cleanly from Pace Dots without disrupting remaining accounts")
        print("Studio synthetic account-switching regressions passed")
    }
}
