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
        expect(normal.compactGuidance(settings: .init()) == "7d budget · ≤3%/d", "calendar-day budget")
        expect(normal.guidance(settings: .init()).contains("3% per calendar day"), "units describe the limit's share")

        let equalWeekly = window(left: 30, minutes: 10_080, seconds: 6_048 * 60)
        expect(plan(session, equalWeekly).headline == "Both limits have equal headroom", "equal headroom is a tie")

        let tightSession = window(left: 5, minutes: 300, seconds: 3 * 3600)
        let sessionPlan = plan(tightSession, weekly)
        expect(sessionPlan.limitingWindow?.metrics == tightSession, "the session can be tighter")
        expect(sessionPlan.compactGuidance(settings: .init()) == "5h budget · ≤\(1.6.formatted(.number))%/h", "fractional budget rounds down")

        let short = window(left: 4, minutes: 300, seconds: 1500)
        let shortPlan = plan(short, window(left: 100, minutes: 10_080, seconds: 200_000))
        expect(shortPlan.compactGuidance(settings: .init()) == "5h budget · ≤4% to reset", "short remaining windows use a total")

        let tiny = window(left: 0.02, minutes: 300, seconds: 7200)
        let tinyPlan = plan(tiny, weekly)
        expect(tinyPlan.limitingWindow?.exhausted == false, "positive fraction is never treated as exhaustion")
        expect(tinyPlan.windows[0].percent(showUsed: false) == "<1%", "nonzero remainder displays distinctly")
        expect(tinyPlan.windows[0].percent(showUsed: true) == ">99%", "partial use displays distinctly")
        expect(tinyPlan.compactGuidance(settings: .init()).contains("<\(0.1.formatted(.number))%/h"), "small budget does not round to zero")

        let exhaustedSession = window(left: 0, minutes: 300, seconds: 3600)
        let exhaustedWeekly = window(left: 0, minutes: 10_080, seconds: 86_400)
        let singleExhaustion = plan(exhaustedSession, weekly)
        expect(singleExhaustion.limitingWindow?.metrics == exhaustedSession, "confirmed zero takes priority")
        expect(singleExhaustion.windows[0].percent(showUsed: false) == "0%", "known zero remains visible")
        let doubleExhaustion = plan(exhaustedSession, exhaustedWeekly)
        expect(doubleExhaustion.limitingWindow?.metrics == exhaustedWeekly, "check both after the later reset")
        expect(doubleExhaustion.headline == "Both limits used up", "both exhausted limits are named")
        expect(doubleExhaustion.guidance(settings: .init()).contains("Refresh to confirm"), "waiting does not promise a refill")

        let passed = window(left: 0, minutes: 300, seconds: 0)
        let partial = plan(passed, weekly)
        expect(partial.windows[0].state == .crossedReset, "exact reset boundary invalidates the reading")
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
        expect(noSchedule.headline == "Reset timing unknown", "missing schedule has its own state")

        let stale = plan(session, weekly, observedAt: now.addingTimeInterval(-2701))
        expect(stale.limitingWindow == nil && stale.windows.allSatisfy { $0.state == .stale }, "old observations cannot yield a budget")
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

        print("PASS widget reset planning")
    }

    private static func window(left: Double, minutes: Int, seconds: TimeInterval?) -> QuotaWindowMetrics {
        let weekly = minutes >= 7_200
        return QuotaWindowMetrics.make(
            label: weekly ? "Weekly" : "Session", shortWindow: weekly ? "7d" : "5h",
            windowMinutes: minutes, leftPercent: left,
            resetsAt: seconds.map { now.addingTimeInterval($0) }, now: now
        )
    }

    private static func plan(_ session: QuotaWindowMetrics, _ weekly: QuotaWindowMetrics, observedAt: Date? = now) -> QuotaResetPlan {
        QuotaResetPlan(quota: ProviderQuota(provider: .codex, session: session, weekly: weekly, updatedAt: observedAt), now: now)
    }

    private static func expect(_ predicate: @autoclosure () -> Bool, _ message: String) {
        precondition(predicate(), message)
    }
}
