import Foundation

@main
struct WidgetResetPlanTests {
    private static let now = Date(timeIntervalSince1970: 1_798_626_600)

    static func main() {
        let session = window(left: 30, minutes: 300, seconds: 3 * 3600)
        let weekly = window(left: 12, minutes: 10_080, seconds: 4 * 86_400)
        let normal = plan(session, weekly)
        expect(normal.hasCurrentPair, "dated fresh windows are current")
        expect(normal.limitingWindow?.metrics == weekly, "least relative headroom wins")
        expect(normal.compactGuidance(settings: .init()) == "7d budget · ≤3%/24h", "24-hour budget")
        expect(normal.guidance(settings: .init()).contains("3% per 24 hours"), "units describe an elapsed 24-hour average")

        let equalWeekly = window(left: 30, minutes: 10_080, seconds: 6_048 * 60)
        expect(plan(session, equalWeekly).headline == "Both limits have equal headroom", "equal headroom is a tie")

        let tightSession = window(left: 5, minutes: 300, seconds: 3 * 3600)
        let sessionPlan = plan(tightSession, weekly)
        expect(sessionPlan.limitingWindow?.metrics == tightSession, "the session can be tighter")
        expect(sessionPlan.compactGuidance(settings: .init()) == "5h budget · ≤\(1.6.formatted(.number))%/h", "fractional budget rounds down")

        let short = window(left: 4, minutes: 300, seconds: 1500)
        let shortPlan = plan(short, window(left: 99, minutes: 10_080, seconds: 200_000))
        expect(shortPlan.compactGuidance(settings: .init()) == "5h budget · ≤4% to reset", "short remaining windows use a total")

        let tiny = window(left: 0.02, minutes: 300, seconds: 7200)
        let tinyPlan = plan(tiny, weekly)
        expect(tinyPlan.limitingWindow?.exhausted == false, "positive fraction is never treated as exhaustion")
        expect(tinyPlan.windows[0].percent(showUsed: false) == "<1%", "nonzero remainder displays distinctly")
        expect(tinyPlan.windows[0].percent(showUsed: true) == ">99%", "partial use displays distinctly")
        expect(tinyPlan.compactGuidance(settings: .init()).contains("<\(0.1.formatted(.number))%/h"), "small budget does not round to zero")
        expect(tinyPlan.windows[0].depletionForecast(schedule: .calendar7) == nil, "the legacy forecast must not call a positive remainder depleted")

        let exhaustedSession = window(left: 0, minutes: 300, seconds: 3600)
        let exhaustedWeekly = window(left: 0, minutes: 10_080, seconds: 86_400)
        let singleExhaustion = plan(exhaustedSession, weekly)
        expect(singleExhaustion.limitingWindow?.metrics == exhaustedSession, "confirmed zero takes priority")
        expect(singleExhaustion.windows[0].percent(showUsed: false) == "0%", "known zero remains visible")
        expect(singleExhaustion.windows[0].depletionForecast(schedule: .calendar7) == "Depleted", "the forecast can report exact zero")
        let doubleExhaustion = plan(exhaustedSession, exhaustedWeekly)
        expect(doubleExhaustion.limitingWindow?.metrics == exhaustedWeekly, "check both after the later reset")
        expect(doubleExhaustion.headline == "Both limits used up", "both exhausted limits are named")
        expect(doubleExhaustion.guidance(settings: .init()).contains("Refresh to confirm"), "waiting does not promise a refill")

        let passed = window(left: 0, minutes: 300, seconds: 0)
        let partial = plan(passed, weekly)
        expect(partial.windows[0].state == .crossedReset, "exact reset boundary invalidates the reading")
        expect(partial.windows[0].depletionForecast(schedule: .calendar7) == nil, "passed resets cannot yield projections")
        expect(partial.limitingWindow?.metrics == weekly, "a crossed reset cannot be treated as zero")
        expect(partial.guidance(settings: .init()).contains("Check the other limit"), "partial plans carry a caveat")

        let unknown = window(left: 100, minutes: 10_080, seconds: nil)
        let partialUnknown = plan(session, unknown)
        expect(partialUnknown.windows[1].state == .unknown, "a no-reset 100% placeholder stays unknown")
        expect(partialUnknown.windows[1].percent(showUsed: false) == "—", "unknown does not look full")
        expect(partialUnknown.compactGuidance(settings: .init()).contains("5h budget only"), "the compact view signals partial coverage")
        expect(partialUnknown.compactGuidance(settings: .init(), dense: true).contains("5h only · ≤"), "dense rows keep the partial warning and budget")
        let noSchedule = plan(window(left: 0, minutes: 300, seconds: nil), unknown)
        expect(noSchedule.limitingWindow == nil, "no dated window means no budget or exhaustion advice")
        expect(noSchedule.windows[0].state == .unscheduled && noSchedule.windows[0].percent(showUsed: false) == "0%",
               "known zero without a reset remains visible")
        expect(noSchedule.headline == "Reset timing unknown", "missing schedule has its own state")
        let noReset = plan(window(left: 42, minutes: 300, seconds: nil), weekly)
        expect(noReset.windows[0].status == "42% left · Reset unknown", "known percentages survive a missing reset")
        expect(noReset.limitingWindow?.metrics == weekly, "an undated window cannot yield a budget")

        let stale = plan(session, weekly, observedAt: now.addingTimeInterval(-2701))
        expect(stale.limitingWindow == nil && stale.windows.allSatisfy { $0.state == .stale }, "old observations cannot yield a budget")
        expect(stale.windows[0].depletionForecast(schedule: .calendar7) == nil, "stale readings cannot yield projections")
        expect(stale.staleAge == "45m old" && stale.guidance(settings: .init()) == "Refresh before planning.", "age and recovery are explicit")
        expect(plan(passed, weekly, observedAt: now.addingTimeInterval(-3000)).windows[0].state == .crossedReset,
               "a passed schedule stays explicit on an old reading")
        expect(plan(session, weekly, observedAt: now.addingTimeInterval(-2700)).hasCurrentPair, "existing freshness boundary is inclusive")
        expect(plan(session, weekly, observedAt: now.addingTimeInterval(30)).limitingWindow == nil, "future observations cannot yield a budget")
        expect(plan(session, weekly, observedAt: nil).windows.allSatisfy { $0.state == .unavailable }, "unknown timestamps cannot yield a budget")
        expect(QuotaResetPlan(quota: nil, now: now).headline == "Quota unavailable", "missing account gets an unavailable state")

        var settings = WidgetDisplaySettings()
        settings.showResetTime = false
        expect(doubleExhaustion.compactGuidance(settings: settings) == "Both used up", "hidden clock style hides the time")

        let full = window(left: 100, minutes: 10_080, seconds: 345_600)
        for provider in [TrackedProvider.copilot, .antigravity, .codex, .claude] {
            let quota = ProviderQuota(provider: provider, session: full, weekly: full, updatedAt: now)
            let ambiguous = QuotaResetPlan(quota: quota, now: now)
            expect(ambiguous.limitingWindow == nil && ambiguous.windows.allSatisfy { $0.state == .unverified },
                   "legacy 100% readings with reset dates do not establish a finite limit")
            expect(ambiguous.windows[0].status == "100% reported · Check limit", "the reported amount remains visible with its caveat")
            expect(ambiguous.windows[0].depletionForecast(schedule: .calendar7) == nil, "ambiguous full readings cannot yield a forecast")
            expect(ambiguous.windows[0].shortName != ambiguous.windows[1].shortName, "matching durations still identify different limits")
        }
        testDelayedWidgetTimeline()
        testObservedDepletionForecast()
        testPaceTickBadge()
        testMobileUsageParsing()
        testAntigravityBucketClassification()
        testAntigravityFieldAliases()
        testImportedPercentageRange()
        testWidgetStatusSettings()
        testMatrixResetAccessibility()
        testMediumMatrixHeaderVisibility()
        testRectangularLockScreenHeaders()
        testWeeklyPaceBadge()
        testCircularAccessibilityLabel()
        testAdaptiveSingleWindowPlans()

        print("PASS widget reset planning")
    }

    private static func testImportedPercentageRange() {
        let sessionReset = now.addingTimeInterval(7200)
        let weeklyReset = now.addingTimeInterval(4 * 86_400)
        var settings = WidgetDisplaySettings()
        settings.showForecastText = true
        settings.showPaceLabels = true
        settings.showPercentageText = true
        settings.showUsedPercent = false
        settings.paceSchedule = .calendar7

        func decode(_ session: Double, _ weekly: Double, sessionMinutes: Int = 300,
                    sessionEpoch: Double? = nil, observedAt: Date = now,
                    provider: TrackedProvider = .codex, weeklyMinutes: Int = 10_080,
                    undatedSession: Bool = false, undatedWeekly: Bool = false, encodeNullReset: Bool = false) -> PaceSnapshot? {
            var sessionWindow: [String: Any] = [
                "leftPercent": session, "resetsAtEpoch": sessionEpoch ?? sessionReset.timeIntervalSince1970,
                "windowMinutes": sessionMinutes,
            ]
            var weeklyWindow: [String: Any] = [
                "leftPercent": weekly, "resetsAtEpoch": weeklyReset.timeIntervalSince1970, "windowMinutes": weeklyMinutes,
            ]
            if undatedSession { sessionWindow["resetsAtEpoch"] = encodeNullReset ? NSNull() : nil }
            if undatedWeekly { weeklyWindow["resetsAtEpoch"] = encodeNullReset ? NSNull() : nil }
            let account: [String: Any] = [
                "provider": provider.rawValue,
                "accountId": provider.rawValue,
                "accountLabel": " Synthetic import ",
                "updatedAtEpoch": observedAt.timeIntervalSince1970,
                "session": sessionWindow,
                "weekly": weeklyWindow,
            ]
            let raw: [String: Any] = [
                "schemaVersion": 1,
                "generatedAtEpoch": now.timeIntervalSince1970,
                "providers": [account],
            ]
            return SnapshotStore.decodeNormalized(data: try! JSONSerialization.data(withJSONObject: raw), now: now)
        }

        // Feed raw schema-1 numbers directly to the decoder before any model initializer can clamp them.
        for provider in [TrackedProvider.codex, .copilot] {
            for invalid in [-1.0, 100.01] {
                for invalidSession in [true, false] {
                    let snapshot = decode(invalidSession ? invalid : 25, invalidSession ? 75 : invalid, provider: provider)!
                    let quota = snapshot.quota(for: provider)!
                    let corrupt = invalidSession ? quota.session : quota.weekly
                    let sibling = invalidSession ? quota.weekly : quota.session
                    let siblingName = invalidSession ? "Weekly" : "Session"
                    let plan = QuotaResetPlan(quota: quota, now: now)
                    let reading = plan.windows[invalidSession ? 0 : 1]
                    expect(corrupt.leftPercent == 100 && corrupt.resetsAt == nil && reading.state == .unknown,
                           "imported \(invalid) in \(reading.name) is unknown and gets no reset")
                    expect(!quota.isKnown(corrupt, at: now) && quota.isKnown(sibling, at: now),
                           "Mac Studio and menu reject the corrupt \(provider.rawValue) window and retain its sibling")
                    expect(sibling.leftPercent == (invalidSession ? 75 : 25)
                           && sibling.resetsAt == (invalidSession ? weeklyReset : sessionReset),
                           "the independent valid window preserves its percentage and timing")
                    expect(quota.accountID == provider.rawValue && quota.accountBadgeLabel == "Synthetic import",
                           "the account is preserved and its label still goes through normalization")
                    expect(!plan.hasCurrentPair && plan.limitingWindow?.metrics == sibling && plan.headline == "\(siblingName) plan",
                           "invalid usage cannot become a comparable or limiting reading")
                    expect(!reading.exhausted && reading.depletionForecast(schedule: .calendar7) == nil
                           && plan.weeklyPaceBadge(settings: settings) == nil,
                           "unknown usage cannot produce false exhaustion, depletion or a weekly badge")
                    expect(plan.compactGuidance(settings: settings).hasPrefix(invalidSession ? "7d budget only" : "5h budget only")
                           && !plan.guidance(settings: settings).contains("Wait"),
                           "rectangular advice only budgets the valid sibling")
                    let label = plan.circularAccessibilityLabel(settings: settings)
                    expect(label.contains(invalidSession ? "Weekly, 75% left" : "Session, 25% left") && !label.contains("Wait"),
                           "circular advice describes the valid sibling instead of telling users to wait")

                    let stored = roundTrip(quota)
                    expect(corrupt.isUnknown && !sibling.isUnknown
                           && stored.session == quota.session && stored.weekly == quota.weekly,
                           "the unknown marker and valid sibling survive normalized encoding and decoding")
                    let displayAt = now.addingTimeInterval(15 * 60)
                    let projected = snapshot.projected(at: displayAt).quota(for: provider)!
                    let projectedPlan = QuotaResetPlan(quota: projected, now: displayAt)
                    let projectedUnknown = invalidSession ? projected.session : projected.weekly
                    let projectedSibling = invalidSession ? projected.weekly : projected.session
                    expect(projectedPlan.windows[invalidSession ? 0 : 1].state == .unknown
                           && projectedUnknown.isUnknown && !projected.isKnown(projectedUnknown, at: displayAt)
                           && projected.isKnown(projectedSibling, at: displayAt)
                           && (projectedPlan.limitingWindow?.metrics.timeLeftPercent ?? 100) < sibling.timeLeftPercent,
                           "projection keeps unknown usage undated while advancing the valid reset countdown")
                }
            }
        }

        let bothUnknown = QuotaResetPlan(quota: decode(-1, 101)!.quota(for: .codex), now: now)
        expect(bothUnknown.windows.allSatisfy { $0.state == .unknown && !$0.exhausted }
               && bothUnknown.limitingWindow == nil && bothUnknown.headline == "Quota reading incomplete",
               "two invalid amounts cannot create a wait instruction or a budget")

        let controls = roundTrip(decode(0, 100)!.quota(for: .codex)!)
        let controlsPlan = QuotaResetPlan(quota: controls, now: now)
        expect(controls.session.leftPercent == 0 && controls.session.resetsAt == sessionReset
               && controlsPlan.limitingWindow?.exhausted == true
               && controlsPlan.guidance(settings: settings).contains("Wait"),
               "a valid zero still triggers real wait guidance")
        expect(controls.weekly.leftPercent == 100 && controls.weekly.resetsAt == weeklyReset
               && controls.isKnown(controls.weekly, at: now) && !controls.weekly.isUnknown
               && controlsPlan.windows[1].state == .unverified,
               "a valid full amount retains its scheduled reset and existing caution")
        let fractional = roundTrip(decode(0.125, -1)!.quota(for: .codex)!)
        let fractionalPlan = QuotaResetPlan(quota: fractional, now: now)
        expect(fractional.session.leftPercent == 0.125 && fractionalPlan.windows[0].percent(showUsed: false) == "<1%"
               && fractionalPlan.limitingWindow?.exhausted == false,
               "a tiny valid fraction retains precision and never becomes zero")

        let staleSnapshot = decode(-1, 75, observedAt: now.addingTimeInterval(-2701))!
        let stale = QuotaResetPlan(quota: staleSnapshot.quota(for: .codex), now: now)
        expect(stale.windows.allSatisfy { $0.state == .stale } && stale.limitingWindow == nil
               && stale.guidance(settings: settings) == "Refresh before planning.",
               "invalid usage cannot make a stale sibling current")
        expect(decode(-1, 75, sessionMinutes: 0) == nil && decode(-1, 75, sessionEpoch: 0) == nil
               && decode(-1, 75, observedAt: Date(timeIntervalSince1970: 0)) == nil,
               "invalid amounts cannot bypass window duration, reset timestamp or observation timestamp validation")

        for provider in TrackedProvider.builtInCases {
            let weeklyMinutes = provider == .openrouter ? 43_200 : 10_080
            let snapshot = decode(25, 101, provider: provider, weeklyMinutes: weeklyMinutes, undatedSession: true)!
            let decoded = snapshot.quota(for: provider)!
            expect(decoded.weekly.isUnknown && !decoded.isKnown(decoded.weekly, at: now),
                   "the raw invalid amount is unknown for \(provider.rawValue)")
            let quota = roundTrip(decoded)
            expect(quota.weekly.isUnknown && !quota.isKnown(quota.weekly, at: now),
                   "the decoded unknown flag survives normalization for \(provider.rawValue)")
            expect(!quota.session.isUnknown && quota.isKnown(quota.session, at: now) && quota.session.leftPercent == 25,
                   "a valid undated sibling stays usable for \(provider.rawValue)")
        }

        let legacy = roundTrip(decode(100, 75, provider: .copilot, undatedSession: true)!.quota(for: .copilot)!)
        expect(legacy.session.isUnknown && !legacy.isKnown(legacy.session, at: now),
               "an ambiguous legacy Copilot 100% without a reset stays unknown")

        let openRouterSession = QuotaWindowMetrics.make(label: "Today", shortWindow: "24h", windowMinutes: 1440,
                                                        leftPercent: 60, resetsAt: sessionReset, now: now)
        let liveNoCap = QuotaWindowMetrics.make(label: "No cap", shortWindow: "$0.00", windowMinutes: 43_200,
                                               leftPercent: 100, resetsAt: nil, now: now)
        let liveOpenRouter = ProviderQuota(provider: .openrouter, session: openRouterSession, weekly: liveNoCap, updatedAt: now)
        expect(!liveOpenRouter.weekly.isUnknown && liveOpenRouter.isKnown(liveOpenRouter.weekly, at: now),
               "a verified live OpenRouter no-cap observation remains usable")
        let storedNoCap = roundTrip(liveOpenRouter)
        expect(storedNoCap.weekly.isUnknown && !storedNoCap.isKnown(storedNoCap.weekly, at: now)
               && storedNoCap.isKnown(storedNoCap.session, at: now),
               "the stored no-cap shape is ambiguous but its daily sibling survives")

        for explicitNull in [false, true] {
            let fromWriter = decode(25, 100, sessionMinutes: 1440, provider: .openrouter, weeklyMinutes: 43_200,
                                    undatedSession: true, undatedWeekly: true, encodeNullReset: explicitNull)!
            let quota = fromWriter.quota(for: .openrouter)!
            expect(quota.session.leftPercent == 25 && quota.session.resetsAt == nil && !quota.session.isUnknown
                   && quota.isKnown(quota.session, at: now),
                   "null and omitted dates both retain valid undated sub-100 readings")
            expect(quota.weekly == storedNoCap.weekly && !quota.isKnown(quota.weekly, at: now),
                   "null and omitted dates have the same meaning for saved OpenRouter no-cap")
        }
    }

    private static func testRectangularLockScreenHeaders() {
        let off = WidgetDisplaySettings()
        var on = off
        on.showColumnHeaders = true
        var hiddenStyle = on
        hiddenStyle.windowLabelStyle = .hidden

        let session = window(left: 25, minutes: 300, seconds: 7200)
        let weekly = window(left: 70, minutes: 10_080, seconds: 4 * 86_400)
        let fresh = plan(session, weekly)
        expect(fresh.hasCurrentPair, "the fresh fixture has both limits")
        expect(fresh.windows.map { $0.rectangularRowLabels(settings: on).header } == ["5h", "7d"],
               "enabled headers with the default label style name both windows")
        expect(fresh.windows.allSatisfy { $0.rectangularRowLabels(settings: off).header == nil },
               "turning off headers removes each row heading")
        expect(fresh.windows.allSatisfy { $0.rectangularRowLabels(settings: hiddenStyle).header == nil },
               "the hidden label style takes precedence over enabled headings")
        for settings in [off, on, hiddenStyle] {
            expect(fresh.windows.map { $0.rectangularRowLabels(settings: settings).accessibilityLabel }
                   == ["Session, 25% left", "Weekly, 70% left"],
                   "visual heading preferences do not remove window identity from spoken labels")
        }

        let partial = plan(window(left: 25, minutes: 300, seconds: nil), weekly)
        var used = off
        used.showUsedPercent = true
        let undated = partial.windows[0].rectangularRowLabels(settings: used)
        expect(undated.header == nil && undated.status == "75% used · Reset unknown"
               && undated.accessibilityLabel == "Session, 75% used · Reset unknown",
               "an undated row can show used percentage independently of headings")
        expect(partial.windows[0].rectangularRowLabels(settings: on).header == "5h",
               "an undated row still has a duration when headings are enabled")
        expect(partial.compactGuidance(settings: used).hasPrefix("7d budget only"),
               "the independent weekly budget retains its scope with headings off")

        let unverified = plan(window(left: 100, minutes: 300, seconds: 7200), weekly).windows[0]
        var hiddenPercent = hiddenStyle
        hiddenPercent.showPercentageText = false
        let noNumbers = unverified.rectangularRowLabels(settings: hiddenPercent)
        expect(noNumbers.header == nil && noNumbers.status == "Limit unverified"
               && noNumbers.accessibilityLabel == "Session, Limit unverified",
               "an unverified amount stays hidden without losing the limit warning")
        hiddenPercent.windowLabelStyle = off.windowLabelStyle
        let headingOnly = unverified.rectangularRowLabels(settings: hiddenPercent)
        expect(headingOnly.header == "5h" && headingOnly.accessibilityLabel == noNumbers.accessibilityLabel,
               "turning on an unverified row heading does not reveal the amount")
    }

    private static func testWidgetStatusSettings() {
        var left = WidgetDisplaySettings()
        left.showPercentageText = true
        left.showUsedPercent = false
        var used = left
        used.showUsedPercent = true
        var hiddenLeft = left
        hiddenLeft.showPercentageText = false
        var hiddenUsed = used
        hiddenUsed.showPercentageText = false

        let current = window(left: 25, minutes: 300, seconds: 7200)
        let staleAt = now.addingTimeInterval(-2701)
        let cases: [(QuotaResetPlan.Window, String, String, String)] = [
            (.init(window(left: 100, minutes: 300, seconds: 7200), observedAt: now, now: now),
             "100% reported · Check limit", "100% reported · Check limit", "Limit unverified"),
            (.init(window(left: 25, minutes: 300, seconds: nil), observedAt: now, now: now),
             "25% left · Reset unknown", "75% used · Reset unknown", "Reset unknown"),
            (.init(current, observedAt: now, now: now), "25% left", "75% used", "Current"),
            (.init(window(left: 0, minutes: 300, seconds: 7200), observedAt: now, now: now),
             "0% left", "100% used", "Used up"),
            (.init(window(left: 100, minutes: 300, seconds: nil), observedAt: now, now: now),
             "Usage unknown", "Usage unknown", "Usage unknown"),
            (.init(current, observedAt: staleAt, now: now), "Stale reading", "Stale reading", "Stale reading"),
            (.init(current, observedAt: nil, now: now), "Reading unavailable", "Reading unavailable", "Reading unavailable"),
            (.init(window(left: 25, minutes: 300, seconds: 0), observedAt: now, now: now),
             "Reset passed", "Reset passed", "Reset passed"),
        ]
        for (reading, leftStatus, usedStatus, hiddenStatus) in cases {
            expect(reading.status(settings: left) == leftStatus, "\(reading.state): show the amount left when known")
            expect(reading.status(settings: used) == usedStatus, "\(reading.state): show the amount used when known")
            expect(reading.status(settings: hiddenLeft) == hiddenStatus && reading.status(settings: hiddenUsed) == hiddenStatus,
                   "\(reading.state): hiding percentages keeps status independent of direction")
            let mobileLeft = reading.exhausted ? "0% left · Used up" : leftStatus
            let mobileUsed = reading.exhausted ? "100% used · Used up" : usedStatus
            expect(reading.status(settings: left, includeExhaustion: true) == mobileLeft
                   && reading.status(settings: used, includeExhaustion: true) == mobileUsed,
                   "\(reading.state): mobile plan uses the selected amount and labels confirmed exhaustion")
            expect(reading.status(settings: hiddenLeft, includeExhaustion: true) == hiddenStatus
                   && reading.status(settings: hiddenUsed, includeExhaustion: true) == hiddenStatus,
                   "\(reading.state): mobile plan hides amounts without losing status")
            if reading.state != .current {
                for showResetTime in [true, false] {
                    var matrix = used
                    matrix.showResetTime = showResetTime
                    expect(reading.matrixAccessibilityLabel(settings: matrix) == "Session, \(usedStatus)",
                           "\(reading.state): Matrix reports status once without a reset time")
                }
            }
        }
    }

    private static func testMatrixResetAccessibility() {
        let session = window(left: 25, minutes: 300, seconds: 7200)
        let weekly = window(left: 70, minutes: 10_080, seconds: 4 * 86_400)
        let readings = plan(session, weekly).windows
        var settings = WidgetDisplaySettings()
        settings.showResetTime = true
        settings.showPercentageText = true
        settings.showUsedPercent = false
        settings.resetTimeStyle = .countdownOnly
        expect(readings.map { $0.matrixAccessibilityLabel(settings: settings) }
               == ["Session, 25% left, 2h 0m", "Weekly, 70% left, 4d 0h"],
               "Matrix countdowns identify both windows and their remaining quota")

        let resetting = plan(window(left: 0, minutes: 300, seconds: 15), weekly).windows[0]
        expect(resetting.matrixAccessibilityLabel(settings: settings) == "Session, 0% left, Resetting",
               "Matrix preserves the visible countdown at the reset boundary")

        settings.showUsedPercent = true
        for timeStyle in [ResetTimeStyle.clockOnly, .both] {
            settings.resetTimeStyle = timeStyle
            for use24Hour in [true, false] {
                settings.use24HourClock = use24Hour
                let sessionTime = session.resetClockString(from: now, use24Hour: use24Hour)
                let weeklyTime = weekly.resetClockString(from: now, use24Hour: use24Hour)
                expect(weeklyTime != weekly.resetShortDayOrTime(from: now, use24Hour: use24Hour),
                       "the weekly fixture has a shorter fallback")
                expect(readings.map { $0.matrixAccessibilityLabel(settings: settings) }
                       == ["Session, 75% used, \(sessionTime)", "Weekly, 30% used, \(weeklyTime)"],
                       "Matrix speaks the full clock format even when the visible label fits only the day")
            }
        }

        let chat = window(left: 25, minutes: 43_200, seconds: 7200)
        let premium = window(left: 70, minutes: 43_200, seconds: 4 * 86_400)
        let copilot = ProviderQuota(provider: .copilot, session: chat, weekly: premium, updatedAt: now)
        let alternate = QuotaResetPlan(quota: copilot, now: now).windows
        settings.showColumnHeaders = false
        settings.windowLabelStyle = .hidden
        settings.showResetTime = false
        expect(alternate.map { $0.matrixAccessibilityLabel(settings: settings) }
               == ["Chat, 75% used", "Premium, 30% used"],
               "Matrix keeps alternate window names when headings and reset times are hidden")

        settings.showResetTime = true
        settings.showPercentageText = false
        settings.resetTimeStyle = .countdownOnly
        expect(alternate.map { $0.matrixAccessibilityLabel(settings: settings) }
               == ["Chat, Current, 2h 0m", "Premium, Current, 4d 0h"],
               "Matrix can speak reset times while keeping percentages hidden")
    }

    private static func testMediumMatrixHeaderVisibility() {
        let chat = window(left: 25, minutes: 43_200, seconds: 7200)
        let premium = window(left: 70, minutes: 43_200, seconds: 4 * 86_400)
        let copilot = ProviderQuota(provider: .copilot, session: chat, weekly: premium, updatedAt: now)
        let windows = QuotaResetPlan(quota: copilot, now: now).windows
        let unavailable = QuotaResetPlan.Window(chat, observedAt: nil, now: now, distinguishingName: "Chat")
        let ordinary = plan(window(left: 25, minutes: 300, seconds: 7200), premium).windows[0]
        for showHeaders in [true, false] {
            for labelStyle in WindowLabelStyle.allCases {
                for showResetTime in [true, false] {
                    for showPercentage in [true, false] {
                        var settings = WidgetDisplaySettings()
                        settings.showColumnHeaders = showHeaders
                        settings.windowLabelStyle = labelStyle
                        settings.showResetTime = showResetTime
                        settings.showPercentageText = showPercentage
                        settings.resetTimeStyle = .countdownOnly
                        let showsHeadings = showHeaders && labelStyle != .hidden
                        let showsDetails = showResetTime || showPercentage
                        let cells = windows.map { CompactAllWidgetView.cellPresentation($0, settings: settings) }
                        expect(CompactAllWidgetView.showsWindowHeadings(settings: settings) == showsHeadings,
                               "the Medium header row honors both heading settings")
                        expect(cells.map(\.heading) == (showsHeadings ? ["Chat", "Premium"] : [nil, nil]),
                               "the Medium cell headings follow the header row settings")
                        expect(cells.allSatisfy { $0.showsDetails == showsDetails },
                               "current cells retain selected values or show only a bar and any enabled heading")
                        expect(CompactAllWidgetView.cellPresentation(ordinary, settings: settings).heading == nil,
                               "ordinary windows use the column headings only")
                        expect(CompactAllWidgetView.cellPresentation(unavailable, settings: settings).showsDetails,
                               "unavailable cells keep their status even when percentages and clocks are hidden")
                        let amounts = showPercentage ? ["25% left", "70% left"] : ["Current", "Current"]
                        let times = showResetTime ? [", 2h 0m", ", 4d 0h"] : ["", ""]
                        expect(windows.map { $0.matrixAccessibilityLabel(settings: settings) }
                               == ["Chat, \(amounts[0])\(times[0])", "Premium, \(amounts[1])\(times[1])"],
                               "spoken labels retain both window names independently of visual headings")
                    }
                }
            }
        }
    }

    private static func testWeeklyPaceBadge() {
        let session = window(left: 5, minutes: 300, seconds: 7200)
        let weekly = window(left: 35, minutes: 10_080, seconds: 4 * 86_400)
        let current = plan(session, weekly)
        var settings = WidgetDisplaySettings()
        settings.paceSchedule = .calendar7
        let budget = current.compactGuidance(settings: settings)
        expect(budget.hasPrefix("5h budget"), "the weekly pace fixture has an independent session budget")

        for showsHeaders in [false, true] {
            for showsPace in [false, true] {
                settings.showColumnHeaders = showsHeaders
                settings.showPaceLabels = showsPace
                expect((current.windows[1].rectangularRowLabels(settings: settings).header != nil) == showsHeaders,
                       "pace labels do not change header visibility")
                let badge = current.weeklyPaceBadge(settings: settings)
                expect(badge?.text == (showsPace ? "Weekly · −22% over" : nil),
                       "the weekly badge follows its own switch and names its window")
                expect(current.compactGuidance(settings: settings) == budget, "pace labels do not change budget guidance")
            }
        }

        settings.showProviderNames = false
        settings.showPaceLabels = true
        settings.showPercentageText = false
        settings.showUsedPercent = true
        settings.windowLabelStyle = .hidden
        let hiddenNumbers = current.weeklyPaceBadge(settings: settings)
        expect(hiddenNumbers?.text == "Weekly · Over pace" && hiddenNumbers?.status == .hot,
               "hidden percentages still allow a scoped warning without revealing a number")
        settings.showProviderNames = true
        expect(current.weeklyPaceBadge(settings: settings)?.text == hiddenNumbers?.text,
               "provider-name visibility does not change the weekly pace reading")

        let depletedSession = window(left: 0, minutes: 300, seconds: 7200)
        let depletedWeekly = window(left: 0, minutes: 10_080, seconds: 4 * 86_400)
        let missingWeekly = window(left: 100, minutes: 10_080, seconds: nil)
        let uncertainWeekly = window(left: 100, minutes: 10_080, seconds: 4 * 86_400)
        let passedWeekly = window(left: 35, minutes: 10_080, seconds: 0)
        let undatedWeekly = window(left: 35, minutes: 10_080, seconds: nil)
        let uncertainSession = window(left: 100, minutes: 300, seconds: 7200)
        let waiting = plan(depletedSession, weekly)
        expect(waiting.compactGuidance(settings: settings).hasPrefix("5h used up"), "the waiting instruction remains visible")
        for unavailable in [waiting, plan(session, depletedWeekly), plan(session, missingWeekly),
                            plan(session, uncertainWeekly), plan(session, passedWeekly), plan(session, undatedWeekly),
                            plan(uncertainSession, weekly), plan(session, weekly, observedAt: now.addingTimeInterval(-2701)),
                            plan(session, weekly, observedAt: nil), QuotaResetPlan(quota: nil, now: now)] {
            expect(unavailable.weeklyPaceBadge(settings: settings) == nil,
                   "waiting or incomplete readings cannot produce a weekly pace badge: \(unavailable.headline)")
        }

        let observedAt = Calendar.current.date(from: DateComponents(year: 2026, month: 12, day: 30, hour: 12))!
        let scheduledSession = window(left: 5, minutes: 300, seconds: 7200, at: observedAt)
        let scheduledWeekly = window(left: 57, minutes: 10_080, seconds: 4 * 86_400, at: observedAt)
        let quota = ProviderQuota(provider: .codex, session: scheduledSession, weekly: scheduledWeekly, updatedAt: observedAt)
        let scheduled = QuotaResetPlan(quota: quota, now: observedAt)
        expect(scheduled.weeklyPaceBadge(settings: settings)?.text == "Weekly · On pace", "calendar days include the weekend")
        settings.paceSchedule = .workdays5
        expect(scheduled.weeklyPaceBadge(settings: settings)?.text == "Weekly · Under pace", "the badge uses the chosen workday schedule")

        let borderline = window(left: 51.5, minutes: 10_080, seconds: 4 * 86_400, at: observedAt)
        let borderlineQuota = ProviderQuota(provider: .codex, session: scheduledSession, weekly: borderline, updatedAt: observedAt)
        let later = QuotaResetPlan(quota: borderlineQuota, now: observedAt.addingTimeInterval(44 * 60))
        settings.paceSchedule = .calendar7
        expect(later.weeklyPaceBadge(settings: settings)?.status == .hot,
               "waiting without a new observation cannot make an overdue reading look on pace")
    }

    private static func testCircularAccessibilityLabel() {
        var left = WidgetDisplaySettings()
        left.showPercentageText = true
        left.showUsedPercent = false
        var used = left
        used.showUsedPercent = true
        var hidden = used
        hidden.showPercentageText = false

        let session = window(left: 25, minutes: 300, seconds: 7200)
        let weekly = window(left: 70, minutes: 10_080, seconds: 4 * 86_400)
        let unknown = window(left: 100, minutes: 10_080, seconds: nil)
        let current = plan(session, weekly)

        func checkLabel(_ plan: QuotaResetPlan, _ settings: WidgetDisplaySettings, amount: String? = nil) {
            let title = plan.quota.map { "\($0.displayTitle). " } ?? ""
            let quota = amount.map { "\($0). " } ?? ""
            let expected = "\(title)\(plan.headline). \(quota)\(plan.guidance(settings: settings))"
            expect(plan.circularAccessibilityLabel(settings: settings) == expected,
                   "circular widget announces the visible amount separately from its guidance: \(expected)")
        }

        expect(current.limitingWindow?.metrics == session, "the current fixture selects the session")
        checkLabel(current, left, amount: "Session, 25% left")
        checkLabel(current, used, amount: "Session, 75% used")
        checkLabel(current, hidden)

        let partial = plan(session, unknown)
        expect(partial.headline == "Session plan" && partial.guidance(settings: left).contains("Check the other limit"),
               "the partial fixture keeps the scope and caveat")
        checkLabel(partial, left, amount: "Session, 25% left")
        checkLabel(partial, hidden)
        checkLabel(plan(window(left: 100, minutes: 300, seconds: nil), weekly), used, amount: "Weekly, 30% used")

        let equalWeekly = window(left: 50, minutes: 10_080, seconds: 8064 * 60)
        let tied = plan(session, equalWeekly)
        expect(tied.headline == "Both limits have equal headroom", "the equal-headroom fixture preserves the tie")
        let displayedLimit = tied.limitingWindow!
        checkLabel(tied, left, amount: "\(displayedLimit.name), \(displayedLimit.percent(showUsed: false)) left")

        let exhaustedSession = window(left: 0, minutes: 300, seconds: 7200)
        let exhausted = plan(exhaustedSession, weekly)
        expect(exhausted.headline == "Session used up", "the exhausted fixture names the blocked window")
        checkLabel(exhausted, left)
        checkLabel(exhausted, used)
        checkLabel(exhausted, hidden)
        checkLabel(plan(exhaustedSession, window(left: 0, minutes: 10_080, seconds: 4 * 86_400)), used)
        checkLabel(plan(window(left: 100, minutes: 300, seconds: 7200), unknown), used)
        checkLabel(plan(window(left: 100, minutes: 300, seconds: nil), unknown), used)
        checkLabel(plan(window(left: 25, minutes: 300, seconds: nil), unknown), used)
        checkLabel(plan(session, weekly, observedAt: now.addingTimeInterval(-2701)), used)
        checkLabel(QuotaResetPlan(quota: nil, now: now), used)
    }

    private static func testPaceTickBadge() {
        let observedAt = parseAgentPaceISO8601Date("2026-12-30T12:00:00Z")!
        var detailed = WidgetDisplaySettings().applyingPreset(.detailedPreset)
        detailed.paceSchedule = .calendar7
        detailed.showForecastText = true
        let boundary = window(left: 75, minutes: 300, seconds: 4 * 3600, at: observedAt)
        let reviewed = QuotaResetPlan.Window(boundary, observedAt: observedAt, now: observedAt)
        let badge = reviewed.paceTickBadge(settings: detailed)
        expect(reviewed.depletionForecast(schedule: .calendar7) == "5% deficit · Runs out in 3h 0m",
               "the reviewed reading still has the same forecast")
        expect(boundary.status(at: observedAt) == .pace && badge.text == "At risk" && badge.status == .hot,
               "only the visible badge overrides the neutral threshold when the forecast warns")

        let withinTolerance = window(left: 77, minutes: 300, seconds: 4 * 3600, at: observedAt)
        let slightDeficit = QuotaResetPlan.Window(withinTolerance, observedAt: observedAt, now: observedAt)
        expect(slightDeficit.depletionForecast(schedule: .calendar7)?.hasPrefix("Runs out in ") == true
               && slightDeficit.paceTickBadge(settings: detailed).text == "At risk",
               "a forecast can warn even when there is no explicit deficit text")

        var hidden = detailed
        hidden.showForecastText = false
        let hiddenBadge = reviewed.paceTickBadge(settings: hidden)
        expect(hiddenBadge.text == "On pace" && hiddenBadge.status == .pace, "hidden forecasts preserve the normal badge")

        let onTarget = window(left: 80, minutes: 300, seconds: 4 * 3600, at: observedAt)
        let normal = QuotaResetPlan.Window(onTarget, observedAt: observedAt, now: observedAt).paceTickBadge(settings: detailed)
        expect(normal.text == "On pace" && normal.status == .pace, "a projection to the reset is on target")

        let overPace = window(left: 74, minutes: 300, seconds: 4 * 3600, at: observedAt)
        let over = QuotaResetPlan.Window(overPace, observedAt: observedAt, now: observedAt).paceTickBadge(settings: detailed)
        expect(over.text == "−6% over" && over.status == .hot, "the existing over-pace label remains beyond the threshold")
        let smallReserve = window(left: 85, minutes: 300, seconds: 4 * 3600, at: observedAt)
        let reserve = QuotaResetPlan.Window(smallReserve, observedAt: observedAt, now: observedAt).paceTickBadge(settings: detailed)
        expect(reserve.text == "On pace" && reserve.status == .pace, "a five-point reserve stays within the threshold")
        let underPace = window(left: 86, minutes: 300, seconds: 4 * 3600, at: observedAt)
        let under = QuotaResetPlan.Window(underPace, observedAt: observedAt, now: observedAt).paceTickBadge(settings: detailed)
        expect(under.text == "Under pace" && under.status == .good, "the existing under-pace label remains beyond the threshold")

        // 96 points used in 280 minutes puts the estimated depletion 700 seconds away.
        // The scheduled reset is 1200 seconds away, so the reading remains current then.
        let soon = window(left: 4, minutes: 300, seconds: 1200, at: observedAt)
        let active = QuotaResetPlan.Window(soon, observedAt: observedAt, now: observedAt.addingTimeInterval(699))
        let expired = QuotaResetPlan.Window(soon, observedAt: observedAt, now: observedAt.addingTimeInterval(700))
        expect(active.paceTickBadge(settings: detailed).text == "At risk", "the warning stays until forecast expiry")
        let expiredBadge = expired.paceTickBadge(settings: detailed)
        expect(expired.state == .current && expired.depletionForecast(schedule: .calendar7) == nil
               && expiredBadge.text == "On pace" && expiredBadge.status == .pace,
               "an expired forecast cannot leave behind a warning badge")
    }

    private static func testDelayedWidgetTimeline() {
        let observedAt = parseAgentPaceISO8601Date("2026-12-30T12:00:00Z")!
        let reset = observedAt.addingTimeInterval(35 * 60)
        let stale = observedAt.addingTimeInterval(45 * 60 + 1)
        let weekly = window(left: 12, minutes: 10_080, seconds: 4 * 86_400, at: observedAt)
        let session = window(left: 25, minutes: 300, seconds: 35 * 60, at: observedAt)
        let quota = ProviderQuota(provider: .codex, session: session, weekly: weekly, updatedAt: observedAt)
        let dates = QuotaResetPlan.timelineDates(now: observedAt, quotas: [quota], settings: .init())
        expect(dates.contains(reset) && dates.contains(stale) && dates.contains(weekly.resetsAt!),
               "both reset dates and freshness transitions remain scheduled beyond minute 28")

        func displayedPlan(at date: Date) -> QuotaResetPlan {
            let entry = dates.last { $0 <= date }!
            return QuotaResetPlan(quota: quota.projected(at: entry), now: entry)
        }
        expect(displayedPlan(at: reset.addingTimeInterval(-1)).windows[0].state == .current,
               "just before reset the last entry still has a current session")
        expect(displayedPlan(at: reset).windows[0].state == .crossedReset, "the exact reset no longer shows a session budget")
        let delayed = displayedPlan(at: reset.addingTimeInterval(2 * 60))
        expect(delayed.windows[0].state == .crossedReset && delayed.limitingWindow?.metrics.resetsAt == weekly.resetsAt,
               "a delayed reload retains only the unaffected weekly budget")
        expect(displayedPlan(at: stale.addingTimeInterval(-1)).limitingWindow != nil, "the weekly budget stays through 45 minutes")
        expect(displayedPlan(at: stale).limitingWindow == nil && displayedPlan(at: stale).windows[1].state == .stale,
               "the fallback entry removes the remaining budget when the reading goes stale")

        let nearby = ProviderQuota(provider: .codex,
            session: window(left: 25, minutes: 300, seconds: 28 * 60 - 1, at: observedAt),
            weekly: window(left: 12, minutes: 10_080, seconds: 28 * 60 + 1, at: observedAt), updatedAt: observedAt)
        let exact = ProviderQuota(provider: .claude,
            session: window(left: 25, minutes: 300, seconds: 28 * 60, at: observedAt), weekly: weekly, updatedAt: observedAt)
        let merged = QuotaResetPlan.timelineDates(now: observedAt, quotas: [nearby, exact, quota], settings: .init())
        let lastRegular = observedAt.addingTimeInterval(28 * 60)
        expect(merged.filter { $0 == lastRegular }.count == 1, "an exact reset and a regular entry share one date")
        expect(merged.contains(lastRegular.addingTimeInterval(-1)) && merged.contains(lastRegular.addingTimeInterval(1)),
               "nearby transitions on either side of a regular entry are kept")
        expect(merged == Set(merged).sorted(), "merged entries are ordered and unique across accounts")
        expect(merged.filter { $0 == stale }.count == 1, "shared freshness transitions are deduplicated")

        // 75 points used in 90 minutes leaves 30 minutes at the same rate.
        let shortForecast = ProviderQuota(provider: .claude,
            session: window(left: 25, minutes: 300, seconds: 210 * 60, at: observedAt), weekly: weekly, updatedAt: observedAt)
        let expiry = observedAt.addingTimeInterval(30 * 60)
        var detailed = WidgetDisplaySettings()
        detailed.showForecastText = true
        let forecastDates = QuotaResetPlan.timelineDates(now: observedAt, quotas: [shortForecast], settings: detailed)
        expect(forecastDates.contains(expiry), "fallback entries remove a forecast expiring after minute 28")
        expect(!QuotaResetPlan.timelineDates(now: observedAt, quotas: [shortForecast], settings: .init()).contains(expiry),
               "hidden forecasts need no separate expiry entry")
        let beforeExpiry = QuotaResetPlan(quota: shortForecast, now: expiry.addingTimeInterval(-1))
        let atExpiry = QuotaResetPlan(quota: shortForecast, now: expiry)
        expect(beforeExpiry.windows[0].depletionForecast(schedule: .calendar7)?.contains("under 1m") == true,
               "a forecast under one minute stays available without overstating the countdown")
        expect(atExpiry.windows[0].depletionForecast(schedule: .calendar7) == nil && !atExpiry.windows[0].exhausted,
               "a passed projection disappears without confirming exhaustion")
    }

    private static func testObservedDepletionForecast() {
        let observedAt = parseAgentPaceISO8601Date("2026-12-30T12:00:00Z")!
        let session = window(left: 75, minutes: 300, seconds: 4 * 3600, at: observedAt)
        let weekly = window(left: 25, minutes: 10_080, seconds: 4 * 86_400, at: observedAt)
        let quota = ProviderQuota(provider: .codex, session: session, weekly: weekly, updatedAt: observedAt)
        let observed = QuotaResetPlan(quota: quota, now: observedAt)
        let aged = QuotaResetPlan(quota: quota, now: observedAt.addingTimeInterval(44 * 60))
        // The window began at 11:00. Spending 25 points in one hour leaves
        // three hours at that rate, or two hours and sixteen minutes at 12:44.
        expect(observed.windows[0].depletionForecast(schedule: .calendar7) == "5% deficit · Runs out in 3h 0m",
               "infer the depletion time from the 12:00 reading")
        expect(aged.windows[0].depletionForecast(schedule: .calendar7) == "5% deficit · Runs out in 2h 16m",
               "aging to 12:44 shortens the countdown without improving the measured rate")

        let early = window(left: 75, minutes: 300, seconds: 5 * 3600 - 20, at: observedAt)
        let unsupported = ProviderQuota(provider: .codex, session: early, weekly: weekly, updatedAt: observedAt)
        expect(QuotaResetPlan(quota: unsupported, now: observedAt.addingTimeInterval(44 * 60))
            .windows[0].depletionForecast(schedule: .calendar7) == nil, "elapsed display time cannot create an observed rate")

        // A seven-day window ending Sunday at noon has five working days;
        // at Wednesday noon 2.5 have elapsed. 25/75 of 2.5 days is 20 hours.
        let wednesday = Calendar.current.date(from: DateComponents(year: 2026, month: 12, day: 30, hour: 12))!
        let scheduled = window(left: 25, minutes: 10_080, seconds: 4 * 86_400, at: wednesday)
        let rec = QuotaResetPlan.Window(scheduled, observedAt: wednesday, now: wednesday)
        expect(rec.depletionForecast(schedule: .workdays5)?.contains("Runs out in 20h 0m") == true,
               "the selected workday schedule counts consumption against work time")
        expect(rec.depletionForecast(schedule: .calendar7)?.contains("Runs out in 1d 0h") == true,
               "the calendar schedule instead uses the three elapsed calendar days")
        let friday = Calendar.current.date(from: DateComponents(year: 2027, month: 1, day: 1, hour: 18))!
        let weekend = window(left: 20, minutes: 10_080, seconds: 90 * 3600, at: friday)
        let monday = Calendar.current.date(from: DateComponents(year: 2027, month: 1, day: 4, hour: 13, minute: 30))!
        let deadline = weekend.observedDepletionForecast(at: friday, schedule: .workdays5)?.depletionAt
        expect(deadline.map { abs($0.timeIntervalSince(monday)) <= 0.25 } == true,
               "19.5 hours of projected work spans Friday evening and Monday, skipping the weekend")
    }

    private static func testMobileUsageParsing() {
        let reset = now.addingTimeInterval(3600)
        let iso = ISO8601DateFormatter().string(from: reset)
        let rejected: [Any?] = [nil, NSNull(), true, false, "invalid", "NaN", Double.nan, Double.infinity, -Double.infinity, -0.5, 101]
        for value in rejected {
            var primary: [String: Any] = ["reset_at": reset.timeIntervalSince1970]
            primary["used_percent"] = value
            let codex = MobileQuotaService.parseCodexUsage([
                "primary_window": primary,
                "secondary_window": ["used_percent": 60, "reset_at": reset.timeIntervalSince1970],
            ], now: now)!
            assertPartial(codex)

            var fiveHour: [String: Any] = ["resets_at": iso]
            fiveHour["utilization"] = value
            let claude = MobileQuotaService.parseClaudeUsage(
                fiveHour: fiveHour, sevenDay: ["utilization": "60", "resets_at": iso], now: now
            )
            assertPartial(claude)

            var session: [String: Any] = ["window": "5h", "resetTime": iso]
            session["remainingFraction"] = value
            let antigravity = MobileQuotaService.parseAntigravityUsage([
                session, ["window": "weekly", "remaining_fraction": 0.4, "reset_time": iso],
            ], now: now)
            assertPartial(antigravity)
        }

        let codex = MobileQuotaService.parseCodexUsage([
            "primary_window": ["used_percent": 0, "reset_at": reset.timeIntervalSince1970,
                               "limit_window_seconds": Double.infinity, "window_duration_mins": Double.greatestFiniteMagnitude],
            "secondary_window": ["used_percent": 100, "reset_at": reset.timeIntervalSince1970],
        ], now: now)!
        assertFullAndUsedUp(codex, reset: reset)
        expect(codex.session.windowMinutes == 300, "unusable durations cannot cause unsafe integer conversion")
        assertFullAndUsedUp(
            MobileQuotaService.parseClaudeUsage(fiveHour: ["utilization": 0, "resets_at": iso],
                                               sevenDay: ["utilization": 100, "resets_at": iso], now: now),
            reset: reset
        )
        assertFullAndUsedUp(
            MobileQuotaService.parseAntigravityUsage([
                ["window": "5h", "remainingFraction": 1, "resetTime": iso],
                ["window": "weekly", "remaining_fraction": 0, "reset_time": iso],
            ], now: now), reset: reset
        )
        let agy = MobileQuotaService.parseAntigravityUsage([
            ["window": "5h", "remainingFraction": 1.01, "resetTime": iso],
            ["window": "weekly", "remaining_fraction": 0.4, "reset_time": iso],
        ], now: now)
        assertPartial(agy)

        let undated = MobileQuotaService.parseClaudeUsage(fiveHour: ["utilization": 25], sevenDay: nil, now: now)
        let undatedPlan = QuotaResetPlan(quota: roundTrip(undated), now: now)
        expect(undatedPlan.windows[0].state == .unscheduled && undatedPlan.windows[0].percent(showUsed: false) == "75%",
               "an unscheduled valid reading survives export and is still shown")
        expect(undatedPlan.windows[1].state == .unknown, "missing buckets are distinct from undated valid readings")
    }

    private static func roundTrip(_ quota: ProviderQuota) -> ProviderQuota {
        let snapshot = PaceSnapshot(generatedAt: now, providers: [quota.accountID: quota])
        let data = try! SnapshotStore.encodeNormalized(snapshot)
        return SnapshotStore.decodeNormalized(data: data, now: now)!.quota(for: quota.provider)!
    }

    private static func testAntigravityBucketClassification() {
        let reset = ISO8601DateFormatter().string(from: now.addingTimeInterval(7200))
        let conflict: [String: Any] = ["window": "5h", "bucketId": "weekly", "remainingFraction": 0.25, "resetTime": reset]
        let weekly: [String: Any] = ["bucket_id": "gemini-weekly", "remaining_fraction": 0.4, "reset_time": reset]
        let session: [String: Any] = ["window": "5h", "bucketId": "gemini_5h", "remainingFraction": 0.75, "resetTime": reset]

        let bad = roundTrip(MobileQuotaService.parseAntigravityUsage([conflict], now: now))
        let empty = QuotaResetPlan(quota: bad, now: now)
        expect(empty.windows.allSatisfy { $0.state == .unknown } && empty.limitingWindow == nil,
               "one contradictory bucket cannot become two current windows")
        assertPartial(MobileQuotaService.parseAntigravityUsage([conflict, weekly], now: now))

        var conflictingAliases = session
        conflictingAliases["bucket_id"] = "gemini-weekly"
        assertPartial(MobileQuotaService.parseAntigravityUsage([conflictingAliases, weekly], now: now))
        var twoMarkers = session
        twoMarkers["bucketId"] = "gemini-5h-weekly"
        assertPartial(MobileQuotaService.parseAntigravityUsage([twoMarkers, weekly], now: now))

        var duplicate = session
        duplicate["remainingFraction"] = 0.15
        assertPartial(MobileQuotaService.parseAntigravityUsage([session, duplicate, weekly], now: now))
        assertPartial(MobileQuotaService.parseAntigravityUsage([duplicate, weekly, session], now: now))
        let duplicatedWeekly = MobileQuotaService.parseAntigravityUsage([weekly, weekly, session], now: now)
        let partial = QuotaResetPlan(quota: roundTrip(duplicatedWeekly), now: now)
        expect(partial.windows[1].state == .unknown && partial.limitingWindow?.metrics.leftPercent == 75,
               "duplicate weekly claims do not discard a unique valid session")

        let paired = QuotaResetPlan(quota: roundTrip(MobileQuotaService.parseAntigravityUsage([weekly, session], now: now)), now: now)
        expect(paired.hasCurrentPair, "agreeing explicit and ID markers and a unique legacy identifier still supply two readings")
    }

    private static func testAntigravityFieldAliases() {
        let reset = now.addingTimeInterval(7200)
        let formatter = ISO8601DateFormatter()
        let iso = formatter.string(from: reset)
        let otherISO = formatter.string(from: reset.addingTimeInterval(7200))
        formatter.formatOptions.insert(.withFractionalSeconds)
        formatter.timeZone = TimeZone(secondsFromGMT: 3600)
        let equivalentISO = formatter.string(from: reset)
        let weekly: [String: Any] = ["window": "weekly", "remaining_fraction": 0.4,
                                    "reset_time": formatter.string(from: now.addingTimeInterval(4 * 86_400))]

        func check(_ fractions: (Any?, Any?), _ dates: (Any?, Any?), left: Double?, reset: Date?, _ story: String) {
            var session: [String: Any] = ["window": "5h", "bucketId": "gemini-5h"]
            session["remainingFraction"] = fractions.0
            session["remaining_fraction"] = fractions.1
            session["resetTime"] = dates.0
            session["reset_time"] = dates.1
            let parsed = MobileQuotaService.parseAntigravityUsage([weekly, session], now: now)
            let quota = roundTrip(parsed)
            let plan = QuotaResetPlan(quota: quota, now: now)
            let reading = plan.windows[0]
            let expectedPercent = left ?? 100
            expect(parsed.session.leftPercent == expectedPercent && parsed.session.resetsAt == reset,
                   "\(story): parse the resolved usage and timing")
            expect(quota.session.leftPercent == expectedPercent && quota.session.resetsAt == reset,
                   "\(story): preserve resolved fields through the snapshot")
            expect(plan.windows[1].state == .current && quota.weekly.leftPercent == 40,
                   "\(story): the independent weekly input survives")
            if let left, reset != nil {
                expect(plan.hasCurrentPair && reading.exhausted == (left == 0),
                       "\(story): both readings can inform the plan, including confirmed zero")
            } else {
                expect(reading.state == (left == nil ? .unknown : .unscheduled) && !reading.exhausted
                       && reading.depletionForecast(schedule: .calendar7) == nil,
                       "\(story): an incomplete session cannot trigger depletion advice")
                expect(!plan.hasCurrentPair && plan.limitingWindow?.metrics == quota.weekly && plan.headline == "Weekly plan"
                       && plan.compactGuidance(settings: .init()).hasPrefix("7d budget only"),
                       "\(story): show weekly advice without comparing against the session")
            }
        }

        check((0, 0.75), (iso, nil), left: nil, reset: nil, "use zero only when aliases support it")
        check((0.75, 0), (nil, iso), left: nil, reset: nil, "reversing a zero conflict cannot pick the other value")
        check((0.25, 0.75), (iso, equivalentISO), left: nil, reset: nil, "agreeing dates cannot resolve conflicting usage")
        check((0, "0"), (iso, equivalentISO), left: 0, reset: reset, "equivalent numbers and offsets agree")
        check(("0.75", 0.75), (equivalentISO, iso), left: 75, reset: reset, "agreement is independent of spelling")
        check((0.25, nil), (iso, otherISO), left: 25, reset: nil, "conflicting dates preserve reliable usage")
        check((nil, 0.25), (otherISO, iso), left: 25, reset: nil, "date conflict has no precedence in either direction")
        check((0, 0), (iso, otherISO), left: 0, reset: nil, "zero without reliable timing stays undated")
        check((0.75, nil), (iso, nil), left: 75, reset: reset, "single camelCase fields")
        check((nil, 0.75), (nil, iso), left: 75, reset: reset, "single snake_case fields")
        check((true, 0.75), ("invalid", iso), left: 75, reset: reset, "valid secondary data survives invalid primary fields")
        check((0.75, 1.01), (iso, NSNull()), left: 75, reset: reset, "valid primary data survives invalid secondary fields")
        check((NSNull(), 0.75), ("2040-01-01T00:00:00Z", iso), left: 75, reset: reset, "out-of-range dates are invalid before reconciliation")
        check((0.75, nil), ("bad date", 123), left: 75, reset: nil, "invalid dates preserve reliable usage")
        check((0.75, nil), (nil, nil), left: 75, reset: nil, "absent dates preserve reliable usage")
        check((nil, nil), (iso, iso), left: nil, reset: nil, "dates alone cannot restore absent usage")
        check((false, "bad number"), (iso, otherISO), left: nil, reset: nil, "invalid usage and disagreeing dates remain unknown")
    }

    private static func assertPartial(_ quota: ProviderQuota) {
        expect(quota.session.resetsAt == nil, "an invalid usage field cannot carry a real reset into planning")
        let partial = QuotaResetPlan(quota: roundTrip(quota), now: now)
        expect(partial.windows[0].state == .unknown, "invalid readings remain unknown after snapshot encoding")
        expect(partial.limitingWindow?.metrics.leftPercent == 40, "an independent valid bucket still supplies scoped advice")
    }

    private static func assertFullAndUsedUp(_ quota: ProviderQuota, reset: Date) {
        expect(quota.session.leftPercent == 100 && quota.session.resetsAt == reset, "true full usage keeps its reading and reset")
        let decoded = roundTrip(quota)
        expect(decoded.session.leftPercent == 100 && decoded.session.resetsAt == reset, "true full values survive snapshot encoding")
        expect(decoded.weekly.leftPercent == 0 && decoded.weekly.resetsAt == reset, "true zero keeps its reading and reset")
        expect(QuotaResetPlan(quota: decoded, now: now).limitingWindow?.exhausted == true, "confirmed zero still takes priority")
    }

    private static func window(left: Double, minutes: Int, seconds: TimeInterval?, at observedAt: Date = now) -> QuotaWindowMetrics {
        let weekly = minutes >= 7_200
        return QuotaWindowMetrics.make(
            label: weekly ? "Weekly" : "Session", shortWindow: weekly ? "7d" : "5h",
            windowMinutes: minutes, leftPercent: left,
            resetsAt: seconds.map { observedAt.addingTimeInterval($0) }, now: observedAt
        )
    }

    private static func plan(_ session: QuotaWindowMetrics, _ weekly: QuotaWindowMetrics, observedAt: Date? = now) -> QuotaResetPlan {
        QuotaResetPlan(quota: ProviderQuota(provider: .codex, session: session, weekly: weekly, updatedAt: observedAt), now: now)
    }

    private static func testAdaptiveSingleWindowPlans() {
        // 1. iOS MobileQuotaService.parseCodexUsage classifies ChatGPT Pro 100 Weekly-only by duration.
        let weeklyReset = now.addingTimeInterval(6 * 86_400 + 3_600)
        let pro100Payload: [String: Any] = [
            "primary_window": [
                "used_percent": 40,
                "limit_window_seconds": 604_800,
                "reset_at": Int(weeklyReset.timeIntervalSince1970),
            ]
        ]
        let pro100 = MobileQuotaService.parseCodexUsage(pro100Payload, now: now)
        expect(pro100 != nil, "Pro 100 Weekly-only payload must parse")
        expect(pro100?.planWindowLayout == ProviderQuota.PlanWindowLayout.weeklyOnly && pro100?.isSingleWindow == true,
               "Pro 100 single 7d window must decode as weeklyOnly")
        expect(pro100?.session.isUnknown == true, "Pro 100 unused session slot must stay unknown")
        expect(pro100?.weekly.leftPercent == 60 && pro100?.weekly.windowMinutes == 10_080 && pro100?.weekly.shortWindow == "7d",
               "Pro 100 weekly window must keep 60% left and 7d duration")
        expect(pro100?.activeWindows.count == 1 && pro100?.activeWindows.first?.label == "Weekly",
               "Pro 100 activeWindows must contain only Weekly")

        // 2. SnapshotStore round-trips planWindowLayout cleanly without fabricating Session.
        let roundTrippedPro = roundTrip(pro100!)
        expect(roundTrippedPro.planWindowLayout == .weeklyOnly && roundTrippedPro.session.isUnknown,
               "SnapshotStore must preserve weeklyOnly layout across encode/decode")
        expect(roundTrippedPro.weekly.leftPercent == 60 && roundTrippedPro.weekly.windowMinutes == 10_080,
               "SnapshotStore must preserve Pro 100 weekly reading")

        // 3. QuotaResetPlan renders single-window plans cleanly without missing-sibling caveats.
        let proPlan = QuotaResetPlan(quota: roundTrippedPro, now: now)
        expect(proPlan.windows.count == 1 && proPlan.windows[0].metrics.label == "Weekly",
               "Single-window plan must expose only its active window")
        expect(proPlan.hasCurrentPair, "Single-window current reading is complete, not partial")
        expect(proPlan.headline == "Weekly plan", "Single-window headline names the active window")
        expect(!proPlan.guidance(settings: .init()).contains("Check the other limit"),
               "Single-window guidance must not warn about a nonexistent sibling window")
        expect(!proPlan.compactGuidance(settings: .init()).contains("only"),
               "Single-window compact guidance must not include a partial-coverage caveat")

        // 4. Go Monthly-only (30d) decodes as sessionOnly with Monthly label.
        let monthlyReset = now.addingTimeInterval(20 * 86_400)
        let goPayload: [String: Any] = [
            "primary_window": [
                "used_percent": 25,
                "limit_window_seconds": 2_592_000,
                "reset_at": Int(monthlyReset.timeIntervalSince1970),
            ]
        ]
        let go = MobileQuotaService.parseCodexUsage(goPayload, now: now)
        expect(go?.planWindowLayout == ProviderQuota.PlanWindowLayout.sessionOnly && go?.weekly.isUnknown == true,
               "Go Monthly-only must decode as sessionOnly with unknown weekly slot")
        expect(go?.session.label == "Monthly" && go?.session.shortWindow == "30d" && go?.session.leftPercent == 75,
               "Go Monthly window must keep Monthly label, 30d shortWindow, and 75% left")
        let roundTrippedGo = roundTrip(go!)
        expect(roundTrippedGo.planWindowLayout == .sessionOnly && roundTrippedGo.session.label == "Monthly",
               "SnapshotStore must preserve sessionOnly and Monthly label")

        // 5. Swapped dual-window order (7d primary, 5h secondary) still normalizes cleanly to Session + Weekly.
        let sessionReset = now.addingTimeInterval(3 * 3_600)
        let swappedPayload: [String: Any] = [
            "primary_window": [
                "used_percent": 35,
                "limit_window_seconds": 604_800,
                "reset_at": Int(weeklyReset.timeIntervalSince1970),
            ],
            "secondary_window": [
                "used_percent": 10,
                "limit_window_seconds": 18_000,
                "reset_at": Int(sessionReset.timeIntervalSince1970),
            ],
        ]
        let swapped = MobileQuotaService.parseCodexUsage(swappedPayload, now: now)
        expect(swapped?.planWindowLayout == ProviderQuota.PlanWindowLayout.dual, "Two windows must decode as dual")
        expect(swapped?.session.windowMinutes == 300 && swapped?.session.leftPercent == 90,
               "Swapped 5h secondary window must map to Session")
        expect(swapped?.weekly.windowMinutes == 10_080 && swapped?.weekly.leftPercent == 65,
               "Swapped 7d primary window must map to Weekly")

        // 6. Dual-window encoding omits planWindowLayout for backward compatibility.
        let encodedDual = try! SnapshotStore.encodeNormalized(PaceSnapshot(generatedAt: now, providers: [swapped!.id: swapped!], isLiveData: true))
        let dualText = String(decoding: encodedDual, as: UTF8.self)
        expect(!dualText.contains("planWindowLayout"), "Dual-window snapshots must omit planWindowLayout for backward compatibility")
    }

    private static func expect(_ predicate: @autoclosure () -> Bool, _ message: String) {
        precondition(predicate(), message)
    }
}
