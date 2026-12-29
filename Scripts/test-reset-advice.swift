import Foundation

// From the repo root, compile this fixture with swiftc -parse-as-library -enable-bare-slash-regex,
// App/Reset{Advice,Evidence,HistoryStore,CodexReader}.swift,
// and Shared/{SnapshotModel,SnapshotStore,StandaloneFetchers}.swift. Run the resulting binary.
@main
struct ResetAdviceTests {
    private static let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        return calendar
    }()
    private static let now = calendar.date(from: DateComponents(year: 2026, month: 12, day: 28, hour: 14))!
    private static let codex = scope(.codex, .plus)
    private static let claude = scope(.claude, .max20x)

    private struct Failure: Error, CustomStringConvertible {
        let description: String
    }

    private struct Trajectory {
        let window: ResetWindow
        let left: Double
        let recent: Double
        let past: Double
        let refill: Date

        var durationMinutes: Int {
            switch window {
            case .session: 300
            case .weekly: 10080
            case .monthly: 43200
            }
        }

        init(_ window: ResetWindow, left: Double, recent: Double, past: Double, refill: Date) {
            self.window = window
            self.left = left
            self.recent = recent
            self.past = past
            self.refill = refill
        }
    }

    static func main() throws {
        try issueExample()
        try eligibilityAndExpiry()
        try minimumBenefitAndWorkEnd()
        try burstAndZeroBurn()
        try simultaneousLimits()
        try renewalSideEffects()
        try scopeAndFreshness()
        try claudeManualCredits()
        try modeledCoverage()
        print("Reset advice synthetic regressions passed")
    }

    private static func check(_ condition: Bool, _ message: String, line: Int = #line) throws {
        guard condition else { throw Failure(description: "Line \(line): \(message)") }
    }

    private static func time(_ minutes: Double) -> Date {
        now.addingTimeInterval(minutes * 60)
    }

    private static func scope(_ provider: ResetProvider, _ plan: ResetPlan, login: String = "fixture-a") -> ResetScope {
        let account = ProviderAccount.defaultAccount(for: provider == .codex ? .codex : .claude)
        return ResetScope(profile: ResetProfileKey(account: account)!, providerAccountKey: login, plan: plan)
    }

    private static func session(_ left: Double = 12, recent: Double = 8, past: Double = 4,
                                refill: Date = time(300)) -> Trajectory {
        Trajectory(.session, left: left, recent: recent, past: past, refill: refill)
    }

    private static func weekly(_ left: Double = 90, recent: Double = 0, past: Double = 0,
                               refill: Date = time(3 * 1440)) -> Trajectory {
        Trajectory(.weekly, left: left, recent: recent, past: past, refill: refill)
    }

    private static func credit(
        _ id: String = "credit", _ coverage: ResetCoverage = .sessionAndWeekly, _ expiry: ResetExpiry = .none,
        source: ResetEvidenceSource = .codexAppServer
    ) -> ResetCredit {
        ResetCredit(id: id, coverage: coverage, grantedAt: time(-60), expiry: expiry, source: source)
    }

    private static func history(
        _ windows: [Trajectory], scope: ResetScope = codex, pastDays: [Int] = [14, 7],
        recentOffsets: [Double] = [-30, -15, 0], gaps: Set<Double> = [], changedSchedule: Bool = false,
        confirmedRefill: Bool = false
    ) throws -> ResetHistory {
        var history = ResetHistory(scope: scope)
        let source: ResetEvidenceSource = scope.provider == .codex ? .codexAppServer : .claudeCode
        let allWindows = Set(windows.map(\.window))

        for day in pastDays {
            for before in [-30.0, -15.0, 0.0] {
                let date = time(-Double(day * 1440) + before)
                let readings = windows.map {
                    ResetWindowReading(window: $0.window, leftPercent: 35 - before / 60 * $0.past,
                        windowMinutes: $0.durationMinutes, resetsAt: time(-Double(day * 1440) + 60), observedAt: date)!
                }
                history.observe(readings, at: date, source: source, activeSince: time(-45 * 1440),
                                continuousWindows: allWindows)
            }
        }
        for before in recentOffsets {
            let date = time(before)
            let readings = windows.map {
                let reset = changedSchedule && before < 0 && $0.window == .session ? time(270) : $0.refill
                return ResetWindowReading(window: $0.window, leftPercent: $0.left - before / 60 * $0.recent,
                    windowMinutes: $0.durationMinutes, resetsAt: reset, observedAt: date)!
            }
            history.observe(readings, at: date, source: source, activeSince: time(-45 * 1440),
                            continuousWindows: gaps.contains(before) ? [] : allWindows)
        }
        if confirmedRefill {
            try history.confirm(.providerRefill, id: UUID(), coverage: .session, from: time(-20), through: time(-20),
                                recordedAt: now, creditID: nil, replacing: nil)
        }
        return history
    }

    private static func evidence(
        _ history: ResetHistory, _ credits: [ResetCredit] = [], other: [ResetHistory] = [], count: Int? = nil,
        checkAt: Date = now, completeness: ResetCreditDetailCompleteness = .complete
    ) -> ResetAccountEvidence {
        let balance: ResetCreditAvailability = history.scope.provider == .claude ? .manualOnly
            : .current(ResetCreditCheck(checkedAt: checkAt, availableCount: count ?? credits.count,
                                       detailCompleteness: completeness, details: credits))
        return ResetAccountEvidence(activeScope: history.scope, histories: [history] + other, providerCredits: balance)
    }

    private static func advice(
        _ evidence: ResetAccountEvidence, at date: Date = now, workUntil: Date? = nil,
        verified: [String: Date] = [:]
    ) -> ResetAdvice.Result {
        ResetAdvice.recommend(from: evidence, at: date, workUntil: workUntil, calendar: calendar,
                              manualCreditsVerifiedAt: verified)
    }

    private static func issueExample() throws {
        let expiring = credit("expiring", .sessionAndWeekly, .deadline(time(120)))
        let early = advice(evidence(try history([session(refill: time(60)), weekly()]), [expiring]))
        let estimates = early.windows.first { $0.window == .session }!
        try check(estimates.earliestEmpty == time(90) && estimates.latestEmpty == time(180), "14:00 example should span 15:30 to 17:00")
        try check(estimates.recent.pointsPerHour == 8 && estimates.comparable.pointsPerHour == 4, "Both velocities come from the scoped observations")
        try check(estimates.recent.intervalCount == 2 && estimates.recent.observedDuration == 1800
                  && estimates.comparable.intervalCount == 4 && estimates.comparable.dayCount == 2
                  && estimates.comparable.observedDuration == 3600, "Expose actual observed intervals, duration and days")
        try check(early.action == .wait && early.nextCheckAt == time(60) && early.selectedCredit == nil,
                  "Wait for the 15:00 refill")

        let late = try history([session(), weekly()])
        let nearer = credit("later", .sessionAndWeekly, .deadline(time(240)))
        let checkAgain = advice(evidence(late, [nearer, expiring, credit("no-deadline")]))
        try check(checkAgain.action == .checkAgain && checkAgain.nextCheckAt == time(75), "Check again at 15:15 for the 19:00 refill")
        try check(checkAgain.selectedCredit?.credit.id == expiring.id && checkAgain.selectedCredit?.benefit == .bridges,
                  "Prefer the earliest deadline for equivalent useful resets")
        try check(checkAgain.limitingWindows == [.session] && checkAgain.reasons.contains(.ratesDisagree)
                  && checkAgain.confidence == .moderate && checkAgain.compareThrough == time(300),
                  "Expose the session limit, pace disagreement and refill horizon")

        let weeklyOnly = advice(evidence(late, [credit("weekly", .weekly, .deadline(time(2)))]))
        try check(weeklyOnly.reasons.contains(.coverageMismatch) && weeklyOnly.selectedCredit == nil
                  && weeklyOnly.nextCheckAt == time(75), "An expiring weekly reset cannot save the session")
    }

    private static func eligibilityAndExpiry() throws {
        let at80 = try history([session(80, recent: 24, past: 24), weekly(100)])
        let at79 = try history([session(79, recent: 24, past: 24), weekly(100)])
        let at100 = try history([session(100, recent: 0, past: 30), weekly(100)])
        try check(advice(evidence(at80, [credit()])).candidates.first?.eligibility == .belowRequiredUse, "80% is ineligible")
        try check(advice(evidence(at79, [credit()])).candidates.first?.eligibility == .eligible, "Below 80% qualifies")
        let within48 = credit("within-48", .sessionAndWeekly, .deadline(time(48 * 60)))
        let outside48 = credit("outside-48", .sessionAndWeekly, .deadline(time(48 * 60 + 1.0 / 60)))
        try check(advice(evidence(at80, [within48])).candidates.first?.eligibility == .eligible, "Exactly 48 hours qualifies for the relaxed threshold")
        try check(advice(evidence(at80, [outside48])).candidates.first?.eligibility == .belowRequiredUse, "The relaxed threshold does not start early")
        try check(advice(evidence(at100, [within48])).candidates.first?.eligibility == .belowRequiredUse, "A full allowance never qualifies")
        let at90WithWeeklyUse = try history([session(90, recent: 20, past: 20), weekly(55)])
        try check(advice(evidence(at90WithWeeklyUse, [credit()])).candidates.first?.eligibility == .eligible,
                  "One qualifying covered window makes the full reset eligible")

        let near = try history([session(1, recent: 8, past: 8), weekly(100)])
        let action = advice(evidence(near, [credit()]))
        try check(action.action == .considerUsing && action.nextCheckAt == now,
                  "A fresh usable reset can bridge imminent depletion")
        try check(action.selectedCredit?.mayChangeSchedule == [.session], "A full Codex weekly allowance is not restarted")
        let unknownExpiry = advice(evidence(near, [credit("unknown", .sessionAndWeekly, .unknown)]))
        try check(unknownExpiry.action == .checkProvider && unknownExpiry.reasons.contains(.expiryUnknown)
                  && unknownExpiry.selectedCredit?.credit.expiry == .unknown, "Unknown expiry needs provider verification")
        let unknownTerms = advice(evidence(at80, [credit("unknown", .sessionAndWeekly, .unknown)]))
        try check(unknownTerms.candidates.first?.eligibility == .needsProviderCheck, "Missing expiry cannot prove that the 48-hour exception applies")
        let expiring = credit("expiring", .sessionAndWeekly, .deadline(time(1)))
        try check(advice(evidence(near, [expiring])).action == .considerUsing, "A useful expiring credit can bring the decision forward")
        let expired = advice(evidence(near, [expiring]), at: time(1))
        try check(expired.candidates.isEmpty && expired.reasons.contains(.noCredits), "The deadline is exclusive at decision time")
        try check(advice(evidence(near, [credit()], count: 0)).candidates.isEmpty, "A confirmed zero cannot supply a reset")
    }

    private static func minimumBenefitAndWorkEnd() throws {
        let small = try history([session(0, refill: time(10)), weekly(100)])
        let shortWait = advice(evidence(small, [credit()]))
        try check(shortWait.action == .wait && shortWait.selectedCredit == nil && shortWait.nextCheckAt == time(10),
                  "A nearly due refill needs no reset")
        let workEnds = advice(evidence(try history([session(), weekly()]), [credit()]), workUntil: time(89))
        try check(workEnds.action == .wait && workEnds.nextCheckAt == time(89), "Don't use a reset after the work will finish")
        let shortWork = advice(evidence(try history([session(), weekly()]), [credit()]), workUntil: time(120))
        try check(shortWork.compareThrough == time(120) && shortWork.selectedCredit?.benefit == .possible,
                  "Remaining work can make a reset useful only at the fast pace")
        let equality = advice(evidence(try history([session(12, recent: 8, past: 8, refill: time(90)), weekly()]), [credit()]))
        try check(equality.action == .wait, "A natural refill exactly when the quota would run out needs no reset")
        let end = advice(evidence(small, [credit()]), workUntil: now)
        try check(end.reasons == [.workEnded] && end.action == .wait, "Work already ended")

        let incurred = try history([session(0), weekly(100)], pastDays: [], recentOffsets: [0])
        let restored = advice(evidence(incurred, [credit()]))
        try check(restored.action == .considerUsing && restored.selectedCredit?.benefit == .restoresAccess
                  && restored.confidence == .low, "An observed zero can justify restoring access with no claim about duration")
        let brief = advice(evidence(incurred, [credit()]), workUntil: time(10))
        try check(brief.action == .considerUsing && brief.compareThrough == time(10),
                  "A short planned task can still justify restoring already-blocked access")
        let unavailable = advice(evidence(incurred))
        try check(unavailable.action == .wait && unavailable.nextCheckAt == time(300),
                  "With no credits and an exhausted allowance, check at the scheduled refill")
    }

    private static func burstAndZeroBurn() throws {
        let burst = advice(evidence(try history([session(12, recent: 24, past: 0), weekly()]), [credit()]))
        let estimate = burst.windows.first { $0.window == .session }!
        try check(estimate.earliestEmpty == time(30) && estimate.latestEmpty == nil
                  && burst.action == .checkAgain && burst.nextCheckAt == time(15) && burst.selectedCredit?.benefit == .possible,
                  "A fast burst after a quiet week triggers a check with no finite slow bound")
        let zero = advice(evidence(try history([session(2, recent: 0, past: 0), weekly()]),
                                   [credit("soon", .session, .deadline(time(1)))]))
        try check(zero.action == .wait && zero.reasons.contains(.zeroBurn) && zero.selectedCredit == nil
                  && zero.nextCheckAt == time(300), "No projected shortfall means no urgent expiry message")
    }

    private static func simultaneousLimits() throws {
        let both = try history([session(0), weekly(0, recent: 3, past: 3)])
        let single = advice(evidence(both, [credit("session", .session), credit("weekly", .weekly)]))
        try check(Set(single.limitingWindows) == [.session, .weekly] && single.selectedCredit == nil
                  && single.reasons.contains(.competingWindow), "Two exhausted limits need shared coverage")
        let full = advice(evidence(both, [credit("session", .session), credit()]))
        try check(full.action == .considerUsing && full.selectedCredit?.credit.coverage == .sessionAndWeekly,
                  "A combined reset can restore both")
        let close = try history([session(2, recent: 8, past: 8), weekly(3, recent: 8, past: 8)])
        let marginal = advice(evidence(close, [credit("session", .session)]))
        try check(marginal.selectedCredit == nil && marginal.reasons.contains(.competingWindow),
                  "Another limit only minutes later makes the reset's gain too small")
        let later = try history([session(1, recent: 6, past: 6), weekly(12, recent: 6, past: 6)])
        let extends = advice(evidence(later, [credit("session", .session)]))
        try check(extends.selectedCredit?.benefit == .delays && extends.reasons.contains(.delaysShortfall),
                  "A later competing limit can make a reset helpful for a shorter period")
    }

    private static func renewalSideEffects() throws {
        let windows = [session(36, recent: 24, past: 24), weekly(35, recent: 90, past: 90, refill: time(15))]
        let current = try history(windows, recentOffsets: [-20, -10, 0])
        let codexAdvice = advice(evidence(current, [credit(), credit("session", .session)]))
        try check(codexAdvice.candidates.first { $0.credit.id == "credit" }?.reasons.contains(.lessRunway) == true,
                  "A full Codex reset can cost useful weekly runway when it moves the next refill")
        try check(codexAdvice.selectedCredit == nil && codexAdvice.nextCheckAt == time(15),
                  "Check again at the earlier scheduled weekly renewal")
        let changed = advice(evidence(try history([session(), weekly()], changedSchedule: true), [credit()]))
        try check(changed.windows.first?.recent.intervalCount == 0 && changed.windows.first?.scheduledRefill == time(300)
                  && changed.action == .checkAgain && changed.selectedCredit?.benefit == .possible,
                  "Use the new timestamp and discard the earlier schedule's recent intervals")
        let refill = advice(evidence(try history([session(), weekly()], confirmedRefill: true), [credit()]))
        try check(refill.windows.first?.recent.intervalCount == 1 && refill.windows.first?.recent.pointsPerHour == nil
                  && refill.action == .checkAgain, "An explicit intervening provider refill breaks recent velocity")
    }

    private static func scopeAndFreshness() throws {
        let old = try history([session(), weekly()])
        let sparse = try history([weekly(12, recent: 8, past: 4)], scope: scope(.codex, .pro200), pastDays: [7])
        let planChange = advice(evidence(sparse, [credit("weekly", .weekly)], other: [old]))
        try check(planChange.windows.map(\.window) == [.weekly] && planChange.windows.first?.comparable.pointsPerHour == nil
                  && planChange.confidence == .low && planChange.action == .checkAgain,
                  "Other plans do not supply coverage for a sparse new plan")
        let newLogin = try history([session(), weekly()], scope: scope(.codex, .plus, login: "fixture-b"), pastDays: [])
        let switched = advice(evidence(newLogin, [credit()], other: [old]))
        try check(switched.windows.first?.comparable.intervalCount == 0 && switched.confidence == .low,
                  "The same plan on another login cannot borrow history")
        let gap = advice(evidence(try history([session(), weekly()], gaps: [0]), [credit()]))
        try check(gap.windows.first?.recent.intervalCount == 0 && gap.action == .checkAgain, "No rate crosses a gap")
        let weekend = advice(evidence(try history([session(), weekly()], pastDays: [2, 1]), [credit()]))
        try check(weekend.windows.first?.comparable.intervalCount == 0, "A weekday does not borrow weekend paces")
        let staleBalance = advice(evidence(old, [credit()]), at: time(6))
        try check(staleBalance.candidates.isEmpty && staleBalance.reasons.contains(.balanceUnavailable),
                  "A snapshot marked current cannot bypass the decision-time credit freshness check")
        let staleQuota = advice(evidence(old, [credit()]), at: time(11))
        try check(staleQuota.reasons == [.quotaNeedsRefresh], "Do not give advice on stale quota")
        let missingWindow = advice(evidence(try history([session()]), [credit()]))
        try check(missingWindow.reasons == [.quotaNeedsRefresh], "An omitted plan window blocks credit advice")
        let missingRows = advice(evidence(old, [], count: 3, completeness: .partial))
        try check(missingRows.reasons.contains(.creditDetailsMissing) && missingRows.candidates.isEmpty,
                  "A partial balance cannot supply unlisted credit terms")
        let partial = advice(evidence(old, [credit()], count: 3, completeness: .partial))
        try check(partial.candidates.count == 1, "An explicit usable detail survives a partial list")
        let unmatched = advice(evidence(old, [credit()], checkAt: time(-1)))
        try check(unmatched.candidates.isEmpty, "A current balance must agree with the latest Codex quota batch")
    }

    private static func claudeManualCredits() throws {
        var ledger = try history([session(1, recent: 6, past: 6), weekly(1, recent: 6, past: 6, refill: time(45))],
                                 scope: claude)
        let grant = try ledger.recordGrant(id: UUID(), coverage: .weekly, expiry: .none, grantedAt: time(-60), recordedAt: now)
        let weeklyOnly = advice(evidence(ledger))
        try check(weeklyOnly.candidates.first?.mayChangeSchedule.isEmpty == true
                  && weeklyOnly.reasons.contains(.competingWindow), "Claude's weekly reset keeps its schedule and cannot restore a session")
        let full = try ledger.recordGrant(id: UUID(), coverage: .sessionAndWeekly, expiry: .none, grantedAt: time(-60), recordedAt: now)
        let unverified = advice(evidence(ledger))
        try check(unverified.action == .checkProvider && unverified.selectedCredit?.credit.id == full.id
                  && unverified.reasons.contains(.verifyAvailability), "A manual grant needs current provider confirmation")
        let verified = advice(evidence(ledger), verified: [full.id: now])
        try check(verified.action == .considerUsing && verified.selectedCredit?.mayChangeSchedule == [.session],
                  "A verified Claude reset preserves the weekly schedule")
        let staleVerification = advice(evidence(ledger), verified: [full.id: time(-6)])
        try check(staleVerification.action == .checkProvider, "Stale manual verification is insufficient")

        try ledger.confirm(.confirmedUse, id: UUID(), coverage: .sessionAndWeekly, from: now, through: now,
                           recordedAt: now, creditID: full.id, replacing: nil)
        try check(advice(evidence(ledger), verified: [full.id: now]).candidates.map { $0.credit.id } == [grant.id],
                  "A confirmed use cannot remain an eligible reset")
    }

    private static func modeledCoverage() throws {
        let go = scope(.codex, .go)
        let monthly = Trajectory(.monthly, left: 1, recent: 6, past: 6, refill: time(24 * 60))
        let result = advice(evidence(try history([monthly], scope: go), [credit("monthly", .monthly)]))
        try check(result.action == .considerUsing && result.selectedCredit?.mayChangeSchedule == [.monthly],
                  "Codex Go can use a documented monthly reset")

        var fable = try history([session(1, recent: 6, past: 6), weekly(100)], scope: claude)
        let fableOnly = try fable.recordGrant(id: UUID(), coverage: .fableWeekly, expiry: .none, grantedAt: time(-60), recordedAt: now)
        let withSession = try fable.recordGrant(id: UUID(), coverage: .sessionAndFableWeekly, expiry: .none, grantedAt: time(-60), recordedAt: now)
        let claudeResult = advice(evidence(fable), verified: [fableOnly.id: now, withSession.id: now])
        try check(claudeResult.action == .considerUsing && claudeResult.selectedCredit?.credit.id == withSession.id
                  && claudeResult.candidates.first { $0.credit.id == fableOnly.id }?.benefit == ResetAdvice.Benefit.none,
                  "Only the documented session part of the Fable offer can help these measured windows")

        var team = try history([session(1, recent: 6, past: 6), weekly(100)], scope: scope(.claude, .team))
        let teamGrant = try team.recordGrant(id: UUID(), coverage: .session, expiry: .none, grantedAt: time(-60), recordedAt: now)
        let teamResult = advice(evidence(team), verified: [teamGrant.id: now])
        try check(teamResult.action == .checkProvider && teamResult.reasons.contains(.teamLimits),
                  "Unmeasured team limits require checking Claude")
    }
}
