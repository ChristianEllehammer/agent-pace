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
            let root = FileManager.default.temporaryDirectory
                .appendingPathComponent("AgentPace-Studio-\(UUID().uuidString)", isDirectory: true)
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false,
                                                    attributes: [.posixPermissions: 0o700])
            defer { try? FileManager.default.removeItem(at: root) }
            let run = Fixture(root: root)
            try await supersededCodexQuota(in: Fixture(root: run.makeDirectory("go")), plan: .go,
                                           window: .monthly, duration: 43_200)
            try await supersededCodexQuota(in: Fixture(root: run.makeDirectory("pro")), plan: .pro200,
                                           window: .weekly, duration: 10080)
            try await incompletePlus(in: Fixture(root: run.makeDirectory("incomplete-plus")))
            print("Studio reset regressions passed for plan changes, partial expiry, and recovery")

            try savedClaude(in: Fixture(root: run.makeDirectory("claude")))
            print("Studio reset regressions passed for scoped Claude startup and alert eligibility")

            for scenario in PersistenceScenario.allCases {
                try retainUntouchedReadings(in: Fixture(root: run.makeDirectory(scenario.rawValue)), scenario: scenario)
            }
            try persistSettingsAndForget(in: Fixture(root: run.makeDirectory("settings-forget")))
            try excludeChangedProfile(in: Fixture(root: run.makeDirectory("remap")))
            try rejectObsoleteSaves(in: Fixture(root: run.makeDirectory("out-of-order")))
            print("Studio reset regressions passed for refresh, settings, and forget snapshot writes")
        } catch {
            FileHandle.standardError.write(Data("Studio regression failed — \(error)\n".utf8))
            exit(1)
        }
    }

    private static func check(_ condition: Bool, _ message: String, line: Int = #line) throws {
        guard condition else { throw Failure(description: "Line \(line): \(message)") }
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
        for account: ProviderAccount, plan: ResetPlan, primary: String, secondary: String = "null", at date: Date
    ) -> ResetCodexReader.Reading {
        let row = #"{"id":2,"result":{"accountId":"studio-fixture-\#(account.id)","rateLimits":{"planType":"\#(plan.rawValue)","primary":\#(primary),"secondary":\#(secondary)},"rateLimitResetCredits":{"availableCount":1,"credits":[{"id":"fixture-credit","resetType":"codexRateLimits","status":"available","expiresAt":null}]}}}"#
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
            try check(model.labAccountID == codex.id && model.studioPartialQuota(for: codex.id) == nil
                      && row?.windows == [window]
                      && accountQuota(work, in: model)?.currentMetric(for: .weekly, at: clock)?.leftPercent == 68,
                      "\(plan): expiry should preserve the selected account and its supported window alongside Work")
            try check(model.studioSnapshot.quota(forAccountID: codex.id) == nil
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
        try check(model.studioSnapshot.quota(forAccountID: codex.id) == nil && model.labAccountID == codex.id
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
            let data = #"{"seven_day":{"utilization":59,"resets_at":"\#(t(86_400).ISO8601Format())"}}"#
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
}
