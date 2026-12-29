import Foundation

/// Read-only advice for the active account and plan. Recompute from fresh evidence
/// whenever the user comes back to the decision.
enum ResetAdvice {
    enum Action: Equatable, Sendable {
        case wait, checkAgain, checkProvider, considerUsing
    }

    enum Confidence: Equatable, Sendable {
        case low, moderate, high
    }

    enum Reason: Equatable, Sendable {
        case planUnsupported, quotaNeedsRefresh, workEnded, sparseUsage, ratesDisagree, zeroBurn
        case refillOrWorkEndsFirst, refillDueSoon, alreadyDepleted, restoresAccess, noCredits, balanceUnavailable, creditDetailsMissing
        case coverageMismatch, competingWindow, eligibilityThreshold, expiryUnknown, verifyAvailability
        case scheduleMayChange, lessRunway, teamLimits, possibleShortfall, bridgesShortfall, delaysShortfall

        var message: String {
            switch self {
            case .planUnsupported: "Confirm the current plan in the provider’s usage settings."
            case .quotaNeedsRefresh: "Refresh all of this plan’s usage limits before deciding."
            case .workEnded: "Your planned work time has ended."
            case .sparseUsage: "There’s too little recent or comparable usage to estimate when you’ll run out."
            case .ratesDisagree: "Your recent usage and comparable past usage point to different times."
            case .zeroBurn: "The observed periods show no quota use at either pace."
            case .refillOrWorkEndsFirst: "The scheduled refill or the end of your work comes before the estimated shortfall."
            case .refillDueSoon: "The scheduled refill is close enough to wait for."
            case .alreadyDepleted: "At least one usage limit has already run out."
            case .restoresAccess: "This reset can restore access. There’s too little usage data to estimate how long it would last."
            case .noCredits: "There are no known resets available to use now."
            case .balanceUnavailable: "Check the provider for a fresh reset balance."
            case .creditDetailsMissing: "Check the provider for the coverage and deadlines of any unlisted resets."
            case .coverageMismatch: "The known resets don’t cover the limit that could block you first."
            case .competingWindow: "Another limit could still block work after this reset."
            case .eligibilityThreshold: "The covered usage limits don’t meet the provider’s redemption threshold."
            case .expiryUnknown: "Check the reset’s deadline in the provider’s usage settings."
            case .verifyAvailability: "Confirm the reset is still listed for this account and plan."
            case .scheduleMayChange: "Check the next refill time in the provider’s usage settings after using a reset."
            case .lessRunway: "Using this reset now could leave you with less work time before a limit runs out."
            case .teamLimits: "Check shared team limits in Claude. Individual resets don’t clear them."
            case .possibleShortfall: "A shortfall depends on how quickly you use the remaining quota."
            case .bridgesShortfall: "This reset is estimated to keep work going through the comparison period."
            case .delaysShortfall: "This reset could extend your work time. Check the other limits before using it."
            }
        }
    }

    struct Velocity: Equatable, Sendable {
        let pointsPerHour: Double?
        let intervalCount: Int
        let observedDuration: TimeInterval
        let dayCount: Int
    }

    struct WindowEstimate: Equatable, Sendable {
        let window: ResetWindow
        let observedAt: Date
        let leftPercent: Double
        let scheduledRefill: Date
        let recent: Velocity
        let comparable: Velocity
        /// Estimates at the observed paces if there were no refill. A nil upper bound can mean zero burn.
        let earliestEmpty: Date?
        let latestEmpty: Date?

        var ratesDisagree: Bool {
            guard let recent = recent.pointsPerHour, let typical = comparable.pointsPerHour else { return false }
            return abs(recent - typical) > 1 && max(recent, typical) > 1.5 * min(recent, typical)
        }
    }

    enum Eligibility: Equatable, Sendable {
        case eligible, belowRequiredUse, needsProviderCheck, unknownCoverage
    }

    enum Benefit: Int, Equatable, Sendable {
        case none, possible, restoresAccess, delays, bridges
    }

    struct Candidate: Equatable, Sendable {
        let credit: ResetCredit
        let eligibility: Eligibility
        let benefit: Benefit
        let mayChangeSchedule: Set<ResetWindow>
        let reasons: [Reason]
    }

    struct Result: Equatable, Sendable {
        let action: Action
        let confidence: Confidence
        let nextCheckAt: Date
        let limitingWindows: [ResetWindow]
        let windows: [WindowEstimate]
        let compareThrough: Date?
        let selectedCredit: Candidate?
        let candidates: [Candidate]
        let reasons: [Reason]
    }

    private static let minute: TimeInterval = 60
    private static let hour: TimeInterval = 3600
    private static let quotaFreshFor = 10 * minute
    private static let decisionLead = 15 * minute
    private static let retryAfter = 5 * minute

    /// A manual verification means the user just saw this credit listed for the active scope.
    /// Omit it when all Studio has is a locally tracked grant. Work end, if supplied, caps the
    /// comparison at that time. Otherwise the first threatened window's scheduled refill caps it.
    static func recommend(
        from evidence: ResetAccountEvidence, at now: Date, workUntil: Date? = nil,
        calendar: Calendar = .current, manualCreditsVerifiedAt: [String: Date] = [:]
    ) -> Result {
        func fallback(_ action: Action, _ reason: Reason, check: Date? = nil) -> Result {
            Result(action: action, confidence: .low, nextCheckAt: check ?? now,
                   limitingWindows: [], windows: [], compareThrough: nil, selectedCredit: nil,
                   candidates: [], reasons: [reason])
        }

        if let workUntil, workUntil <= now { return fallback(.wait, .workEnded, check: now) }
        guard let scope = evidence.activeScope, let expected = expectedWindows(for: scope) else {
            return fallback(.checkProvider, .planUnsupported)
        }
        guard let history = evidence.activeHistory,
              let latest = history.samples.last?.observedAt,
              (0...quotaFreshFor).contains(now.timeIntervalSince(latest)),
              !evidence.histories.contains(where: {
                  $0.scope != scope && $0.samples.last.map { $0.observedAt > latest } == true
              }) else { return fallback(.checkAgain, .quotaNeedsRefresh) }

        let readings = history.samples.filter { $0.observedAt == latest }
        guard expected.isSubset(of: Set(readings.map(\.window))), readings.allSatisfy({ $0.resetsAt > now }) else {
            return fallback(.checkAgain, .quotaNeedsRefresh)
        }

        let models = readings.map { reading in
            WindowModel(reading: reading, history: history, at: now, calendar: calendar)
        }
        let usable = models.allSatisfy(\.hasBothRates)
        let disagreement = models.contains { $0.estimate.ratesDisagree }
        let depleted = models.filter { $0.estimate.leftPercent == 0 }
        let teamLimits = scope.provider == .claude && (scope.plan == .team || scope.plan == .enterprise)
        var reasons: [Reason] = []
        if !usable { reasons.append(.sparseUsage) }
        if disagreement { reasons.append(.ratesDisagree) }
        if !depleted.isEmpty { reasons.append(.alreadyDepleted) }
        if teamLimits { reasons.append(.teamLimits) }

        let nextRefill = models.map(\.estimate.scheduledRefill).min() ?? now
        let reviewAt = min(workUntil ?? nextRefill, nextRefill)
        let threats = models.compactMap { model -> (ResetWindow, Date, Date)? in
            let window = model.estimate
            guard let empty = window.earliestEmpty, empty < min(workUntil ?? window.scheduledRefill, window.scheduledRefill)
            else { return nil }
            return (window.window, empty, window.scheduledRefill)
        }
        let first = threats.map { $0.1 }.min()
        let limiting = threats.filter { $0.1 == first }.map { $0.0 }
        let wellObserved = models.allSatisfy {
            $0.estimate.recent.observedDuration >= 30 * minute && $0.estimate.comparable.dayCount >= 3
                && $0.estimate.comparable.observedDuration >= 90 * minute
        }
        let confidence: Confidence = !usable || teamLimits ? .low : (disagreement || !wellObserved ? .moderate : .high)

        func result(
            _ action: Action, check: Date, through: Date? = nil, selected: Candidate? = nil,
            candidates: [Candidate] = [], because: Reason? = nil
        ) -> Result {
            let explanation = reasons + (because.map { [$0] } ?? []) + (selected?.reasons ?? [])
            return Result(action: action, confidence: confidence, nextCheckAt: check, limitingWindows: limiting,
                          windows: models.map(\.estimate), compareThrough: through, selectedCredit: selected,
                          candidates: candidates, reasons: explanation)
        }

        guard let first, let refill = threats.filter({ $0.1 == first }).map({ $0.2 }).min() else {
            if !usable { return result(.checkAgain, check: min(now.addingTimeInterval(retryAfter), reviewAt)) }
            let zeroBurn = models.allSatisfy { $0.rates == [0] }
            return result(.wait, check: reviewAt, because: zeroBurn ? .zeroBurn : .refillOrWorkEndsFirst)
        }

        let end = min(workUntil ?? refill, refill)
        // A shorter, explicitly planned work period can still be worth restoring when access is already blocked.
        let minimumGain = !depleted.isEmpty && end == workUntil
            ? min(decisionLead, end.timeIntervalSince(now)) : decisionLead
        let balance = evidence.providerCredits
        let providerCheck: ResetCreditCheck? = {
            guard scope.provider == .codex, case .current(let check) = balance, check.isFresh(at: now),
                  check.checkedAt == latest else { return nil }
            return check
        }()
        let providerDetails = (providerCheck?.availableCount ?? 0) > 0
            ? evidence.providerCreditDetails(at: now).filter { $0.source == .codexAppServer } : []
        let manualDetails = providerCheck == nil ? evidence.manualCredits(at: now) : []
        let scenarios = usageScenarios(for: models)
        let waiting = scenarios.map { rates in uninterruptedUntil(models, rates: rates, from: now, through: end) }
        let candidates = (providerDetails + manualDetails).map { credit in
            assess(credit, scope: scope, expected: expected, models: models, scenarios: scenarios, waiting: waiting,
                   limiting: limiting, at: now, through: end, minimumGain: minimumGain, usable: usable,
                   manualVerifiedAt: manualCreditsVerifiedAt[credit.id])
        }.sorted(by: preferred)
        let best = candidates.first { $0.benefit != .none }

        guard let best else {
            if end == refill, end.timeIntervalSince(first) < decisionLead {
                return result(.wait, check: reviewAt, through: end, candidates: candidates, because: .refillDueSoon)
            }
            let reason: Reason
            if candidates.contains(where: { $0.reasons.contains(.lessRunway) }) {
                reason = .lessRunway
            } else if let explanation = candidates.lazy.flatMap(\.reasons).first(where: {
                $0 == .coverageMismatch || $0 == .competingWindow || $0 == .creditDetailsMissing
            }) {
                reason = explanation
            } else if !candidates.isEmpty {
                reason = .possibleShortfall
            } else if providerCheck?.availableCount == 0 || providerCheck?.detailCompleteness == .complete {
                reason = .noCredits
            } else if providerCheck != nil {
                reason = .creditDetailsMissing
            } else {
                reason = .balanceUnavailable
            }
            if !depleted.isEmpty && [.noCredits, .coverageMismatch, .competingWindow].contains(reason) {
                return result(.wait, check: reviewAt, through: end, candidates: candidates, because: reason)
            }
            return result(.checkAgain, check: nextCheck(before: first, at: now, noLaterThan: reviewAt),
                          through: end, candidates: candidates, because: reason)
        }

        let decisionBy = min(first, best.credit.expiry.date ?? first)
        let imminent = decisionBy.timeIntervalSince(now) <= decisionLead
        let checkAt = nextCheck(before: decisionBy, at: now, noLaterThan: reviewAt)
        if best.eligibility == .belowRequiredUse || best.benefit == .possible {
            return result(.checkAgain, check: checkAt, through: end, selected: best, candidates: candidates)
        }
        if imminent {
            let verify = best.eligibility == .needsProviderCheck || best.credit.expiry == .unknown || teamLimits
            return result(verify ? .checkProvider : .considerUsing, check: now,
                          through: end, selected: best, candidates: candidates)
        }
        return result(.checkAgain, check: checkAt, through: end, selected: best, candidates: candidates)
    }

    private static func expectedWindows(for scope: ResetScope) -> Set<ResetWindow>? {
        switch (scope.provider, scope.plan) {
        case (.codex, .go):
            [.monthly]
        case (.codex, .plus), (.codex, .businessStandard),
             (.claude, .pro), (.claude, .max), (.claude, .max5x), (.claude, .max20x), (.claude, .ultra),
             (.claude, .team), (.claude, .enterprise):
            [.session, .weekly]
        case (.codex, .pro100), (.codex, .pro200), (.codex, .pro500), (.codex, .businessPremium):
            [.weekly]
        default:
            nil
        }
    }

    private static func nextCheck(before decision: Date, at now: Date, noLaterThan reviewAt: Date) -> Date {
        let lead = decision.addingTimeInterval(-decisionLead)
        if lead > now {
            let rounded = floor(lead.timeIntervalSinceReferenceDate / retryAfter) * retryAfter
            return min(max(now, Date(timeIntervalSinceReferenceDate: rounded)), reviewAt)
        }
        let retry = now.addingTimeInterval(retryAfter)
        if decision > now, decision <= retry { return now }
        return min(retry, reviewAt)
    }

    private struct WindowModel {
        let estimate: WindowEstimate
        let rates: [Double]
        var hasBothRates: Bool { estimate.recent.pointsPerHour != nil && estimate.comparable.pointsPerHour != nil }

        init(reading: ResetUsageSample, history: ResetHistory, at now: Date, calendar: Calendar) {
            let matching = history.validUsageIntervals(for: reading.window).filter {
                let elapsed = $0.end.observedAt.timeIntervalSince($0.start.observedAt)
                return elapsed > 0 && elapsed <= ResetHistory.maximumSampleGap
                    && $0.end.observedAt <= reading.observedAt && $0.end.observedAt < $0.end.resetsAt
                    && $0.start.source == reading.source && $0.end.source == reading.source
                    && $0.start.windowMinutes == reading.windowMinutes && $0.end.windowMinutes == reading.windowMinutes
                    && $0.percentagePointsPerHour.isFinite
            }
            var recent: [ResetUsageInterval] = []
            var endpoint = reading
            let lookback = reading.observedAt.addingTimeInterval(-hour)
            for interval in matching.reversed() {
                guard interval.end == endpoint, interval.start.observedAt >= lookback else { break }
                recent.append(interval)
                endpoint = interval.start
            }
            let reference = reading.observedAt
            let referenceDay = calendar.startOfDay(for: reference)
            let oldest = calendar.date(byAdding: .day, value: -28, to: referenceDay) ?? referenceDay
            let past = matching.filter {
                let midpoint = $0.start.observedAt.addingTimeInterval($0.end.observedAt.timeIntervalSince($0.start.observedAt) / 2)
                return $0.start.observedAt >= oldest && $0.end.observedAt < referenceDay
                    && calendar.isDateInWeekend(midpoint) == calendar.isDateInWeekend(reference)
                    && abs(Self.minuteOfDay(midpoint, calendar) - Self.minuteOfDay(reference, calendar)) <= 120
            }
            let daily = Dictionary(grouping: past) { calendar.startOfDay(for: $0.end.observedAt) }.values.filter {
                Self.duration($0) >= 15 * minute
            }
            let comparable = daily.flatMap { $0 }
            let recentDuration = Self.duration(recent)
            let pastDuration = Self.duration(comparable)
            let recentRate = recent.count >= 2 && recentDuration >= 20 * minute ? Self.rate(recent) : nil
            let dailyRates = daily.map { Self.rate($0) }.sorted()
            let pastRate: Double? = comparable.count >= 3 && pastDuration >= 45 * minute && dailyRates.count >= 2
                ? (dailyRates[(dailyRates.count - 1) / 2] + dailyRates[dailyRates.count / 2]) / 2 : nil
            rates = Set([recentRate, pastRate].compactMap { $0 }).sorted()

            func empty(at rate: Double?) -> Date? {
                if reading.leftPercent == 0 { return now }
                guard let rate, rate > 0 else { return nil }
                let seconds = reading.leftPercent / rate * hour
                guard seconds.isFinite else { return nil }
                return max(now, reference.addingTimeInterval(seconds))
            }

            estimate = WindowEstimate(window: reading.window, observedAt: reference, leftPercent: reading.leftPercent,
                scheduledRefill: reading.resetsAt,
                recent: Velocity(pointsPerHour: recentRate, intervalCount: recent.count,
                                 observedDuration: recentDuration, dayCount: recent.isEmpty ? 0 : 1),
                comparable: Velocity(pointsPerHour: pastRate, intervalCount: comparable.count,
                                     observedDuration: pastDuration, dayCount: daily.count),
                earliestEmpty: empty(at: rates.last),
                latestEmpty: empty(at: recentRate != nil && pastRate != nil ? rates.first : nil))
        }

        private static func minuteOfDay(_ date: Date, _ calendar: Calendar) -> Int {
            let time = calendar.dateComponents([.hour, .minute], from: date)
            return (time.hour ?? 0) * 60 + (time.minute ?? 0)
        }

        private static func duration(_ intervals: [ResetUsageInterval]) -> TimeInterval {
            intervals.reduce(0) { $0 + $1.end.observedAt.timeIntervalSince($1.start.observedAt) }
        }

        private static func rate(_ intervals: [ResetUsageInterval]) -> Double {
            intervals.reduce(0) { $0 + $1.start.leftPercent - $1.end.leftPercent } * hour / duration(intervals)
        }
    }

    private static func usageScenarios(for models: [WindowModel]) -> [[Double]] {
        models.reduce([[]]) { scenarios, model in
            // Sparse models are never used to assert projected benefit.
            let rates = model.rates.isEmpty ? [0] : model.rates
            return scenarios.flatMap { scenario in rates.map { scenario + [$0] } }
        }
    }

    private static func uninterruptedUntil(
        _ models: [WindowModel], rates: [Double], from now: Date, through end: Date,
        restoring: Set<ResetWindow> = [], changingSchedule: Set<ResetWindow> = []
    ) -> Date {
        zip(models, rates).reduce(end) { firstBlock, pair in
            let (model, rate) = pair
            let window = model.estimate
            let restored = restoring.contains(window.window)
            let left = restored ? 100 : window.leftPercent
            if left == 0 { return now }
            guard rate > 0 else { return firstBlock }
            let start = restored ? now : window.observedAt
            let empty = max(now, start.addingTimeInterval(left / rate * hour))
            let refill = window.scheduledRefill
            if changingSchedule.contains(window.window) || empty < refill {
                return min(firstBlock, empty)
            }
            return min(firstBlock, refill.addingTimeInterval(100 / rate * hour))
        }
    }

    private static func assess(
        _ credit: ResetCredit, scope: ResetScope, expected: Set<ResetWindow>, models: [WindowModel],
        scenarios: [[Double]], waiting: [Date], limiting: [ResetWindow], at now: Date, through end: Date,
        minimumGain: TimeInterval, usable: Bool, manualVerifiedAt: Date?
    ) -> Candidate {
        // Fable-only weekly relief cannot be applied to Claude's aggregate weekly bar.
        let coverage = credit.coverage.windows
        let knownCoverage = credit.coverage != .unknown && coverage.isSubset(of: expected)
            && (scope.provider == .claude || (credit.coverage != .sessionAndFableWeekly && credit.coverage != .fableWeekly))
        let affected = models.map(\.estimate).filter { coverage.contains($0.window) && $0.leftPercent < 100 }
        let restoring = Set(affected.map(\.window))
        // OpenAI Help Center 20001498 and Claude Help Center 17007452.
        let changing = scope.provider == .codex ? restoring : restoring.subtracting([.weekly])
        let manuallyVerified = credit.source != .manual || manualVerifiedAt.map {
            (0...ResetCreditCheck.freshFor).contains(now.timeIntervalSince($0))
        } == true
        let eligibility: Eligibility
        if !knownCoverage {
            eligibility = .unknownCoverage
        } else if scope.provider == .codex {
            let final48Hours = credit.expiry.date.map { $0.timeIntervalSince(now) <= 48 * hour } == true
            let threshold: Double = final48Hours ? 100 : 80
            if affected.contains(where: { $0.leftPercent < threshold }) {
                eligibility = manuallyVerified ? .eligible : .needsProviderCheck
            } else if credit.expiry == .unknown && !affected.isEmpty {
                eligibility = .needsProviderCheck
            } else {
                eligibility = .belowRequiredUse
            }
        } else {
            eligibility = manuallyVerified ? .eligible : .needsProviderCheck
        }

        var reasons: [Reason] = []
        func candidate(_ benefit: Benefit) -> Candidate {
            Candidate(credit: credit, eligibility: eligibility, benefit: benefit,
                      mayChangeSchedule: knownCoverage ? changing : [], reasons: reasons)
        }

        guard knownCoverage else {
            reasons.append(credit.coverage == .unknown ? .creditDetailsMissing : .coverageMismatch)
            return candidate(.none)
        }
        let benefit: Benefit
        if usable {
            let outcomes = scenarios.map {
                uninterruptedUntil(models, rates: $0, from: now, through: end, restoring: restoring,
                                   changingSchedule: changing)
            }
            let changes = zip(waiting, outcomes).map { before, after in after.timeIntervalSince(before) }
            guard !changes.contains(where: { $0 < 0 }) else {
                reasons.append(.lessRunway)
                return candidate(.none)
            }
            guard changes.contains(where: { $0 >= minimumGain }) else {
                if restoring.isDisjoint(with: limiting) {
                    reasons.append(.coverageMismatch)
                } else if models.contains(where: {
                    !restoring.contains($0.estimate.window) && $0.estimate.earliestEmpty.map { $0 < end } == true
                }) {
                    reasons.append(.competingWindow)
                }
                return candidate(.none)
            }
            if changes.allSatisfy({ $0 >= minimumGain }) {
                benefit = outcomes.allSatisfy { $0 == end } ? .bridges : .delays
            } else {
                benefit = .possible
            }
        } else {
            guard !restoring.isDisjoint(with: limiting) else {
                reasons.append(.coverageMismatch)
                return candidate(.none)
            }
            let depleted = Set(models.map(\.estimate).filter { $0.leftPercent == 0 }.map(\.window))
            if !depleted.isSubset(of: restoring) {
                reasons.append(.competingWindow)
                return candidate(.none)
            }
            if !depleted.isEmpty && models.contains(where: {
                !restoring.contains($0.estimate.window)
                    && $0.estimate.earliestEmpty.map { $0.timeIntervalSince(now) < minimumGain } == true
            }) {
                reasons.append(.competingWindow)
                return candidate(.none)
            }
            // Fresh zeroes prove an interruption even before we have a reliable pace.
            // Avoid spending for a short wait or asserting how long the refill would last.
            guard end.timeIntervalSince(now) >= minimumGain else { return candidate(.none) }
            benefit = depleted.isEmpty ? .possible : .restoresAccess
        }

        switch benefit {
        case .bridges: reasons.append(.bridgesShortfall)
        case .delays: reasons.append(.delaysShortfall)
        case .possible: reasons.append(.possibleShortfall)
        case .restoresAccess: reasons.append(.restoresAccess)
        case .none: break
        }
        if eligibility == .belowRequiredUse { reasons.append(.eligibilityThreshold) }
        if credit.expiry == .unknown { reasons.append(.expiryUnknown) }
        if !manuallyVerified { reasons.append(.verifyAvailability) }
        if !changing.isEmpty { reasons.append(.scheduleMayChange) }
        return candidate(benefit)
    }

    private static func preferred(_ lhs: Candidate, _ rhs: Candidate) -> Bool {
        func certainty(_ candidate: Candidate) -> Int {
            switch (candidate.eligibility, candidate.credit.expiry) {
            case (.eligible, .deadline), (.eligible, .none): 2
            case (.eligible, .unknown), (.needsProviderCheck, _): 1
            case (.belowRequiredUse, _), (.unknownCoverage, _): 0
            }
        }
        if certainty(lhs) != certainty(rhs) { return certainty(lhs) > certainty(rhs) }
        if lhs.benefit != rhs.benefit { return lhs.benefit.rawValue > rhs.benefit.rawValue }
        if lhs.credit.expiry.date != rhs.credit.expiry.date {
            return (lhs.credit.expiry.date ?? .distantFuture) < (rhs.credit.expiry.date ?? .distantFuture)
        }
        return lhs.credit.id < rhs.credit.id
    }
}
