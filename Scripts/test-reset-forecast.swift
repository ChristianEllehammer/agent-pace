import Foundation

// Compile with App/Reset{CodexReader,Evidence,Forecast,ForecastHistory,HistoryStore}.swift,
// Shared/{SnapshotModel,SnapshotStore,StandaloneFetchers}.swift and -enable-bare-slash-regex.
@main
enum ResetForecastTests {
    typealias Forecast = ResetForecast

    static let day: TimeInterval = 86_400
    static let target = Date(timeIntervalSince1970: 20_020 * day)
    static let scope = Forecast.Scope(providerID: "demo-provider", planID: "demo-plan", accountID: "demo-account")

    static func main() throws {
        let stable = history(weeklyBonus: { $0 % 6 != 0 })
        let forecast = predict(stable)
        expect(forecast.outcome == .probability(0.75), "show a rounded probability for a stable, informative pattern")
        expect(forecast.training == Forecast.Coverage(eligibleDays: 84, possibleDays: 84, bonusDays: 10),
               "report full training coverage")
        expect(forecast.matchingValidation == Forecast.Coverage(eligibleDays: 12, possibleDays: 12, bonusDays: 10),
               "report coverage for the forecast weekday")
        if let evaluation = forecast.evaluation {
            let rate = 10.0 / 84
            expect(abs(evaluation.modelBrierScore - 1.75 / 84) < 0.000_001, "score 10 hits and 2 misses at 0.75")
            expect(abs(evaluation.historicalBrierScore - rate * (1 - rate)) < 0.000_001,
                   "score the frozen pooled training rate")
            expect(abs(evaluation.noBonusBrierScore - rate) < 0.000_001, "score zero probability on every day")
            expect(abs(evaluation.maximumCalibrationError - (10.0 / 12 - 0.75)) < 0.000_001,
                   "measure the maximum weekday calibration error")
            expect(abs(evaluation.falsePositiveRate - 2.0 / 74) < 0.000_001, "measure false positives among negatives")
            expect(abs(evaluation.falseAlarmShare - 2.0 / 12) < 0.000_001, "measure false alarms among alarms")
        } else {
            fatalError("missing holdout evaluation")
        }

        let split = date(-84)
        let lateTrainingRevisions = stable.prefix(84).map {
            Forecast.ObservedDay(scope: scope, start: $0.start, recordedAt: split.addingTimeInterval(1),
                                 reliable: false, events: [])
        }
        let futureRecords = [
            record(-1, events: [event(-1, .unknown)], recordedAt: target.addingTimeInterval(1)),
            record(0, events: [event(0, .confirmedAutomaticBonus)]),
            record(0, events: [event(0, .confirmedAutomaticBonus)], recordedAt: target)
        ]
        let duplicates = stable.flatMap { reading in
            [reading, Forecast.ObservedDay(scope: reading.scope, start: reading.start,
                                           recordedAt: reading.recordedAt, reliable: reading.reliable,
                                           events: reading.events + reading.events)]
        }
        expect(predict(stable + lateTrainingRevisions + futureRecords) == forecast,
               "freeze training labels at the split and ignore future knowledge and incomplete days")
        let splitDelayed = stable.filter { $0.start != date(-85) } + [
            record(-85, events: [], recordedAt: split.addingTimeInterval(1))
        ]
        let delayed = predict(splitDelayed)
        expect(delayed.training.eligibleDays == 83 && delayed.validation == forecast.validation,
               "exclude a day with no evidence at the split even if known by the forecast")
        let holdoutCorrection = record(-7, events: [event(-7, .unknown)], recordedAt: target)
        let revisedHoldout = predict(stable + [holdoutCorrection])
        expect(revisedHoldout.training == forecast.training && revisedHoldout.validation.eligibleDays == 83 &&
               revisedHoldout.validation.bonusDays == 9,
               "apply a holdout revision available at query time to scoring only")
        expect(predict(Array(duplicates.reversed())) == forecast, "deduplicate both observations and events")

        let otherScopes = [
            Forecast.Scope(providerID: "other", planID: scope.planID, accountID: scope.accountID),
            Forecast.Scope(providerID: scope.providerID, planID: "previous-plan", accountID: scope.accountID),
            Forecast.Scope(providerID: scope.providerID, planID: scope.planID, accountID: "other")
        ]
        let unrelated = otherScopes.flatMap { other in
            stable.map {
                Forecast.ObservedDay(scope: other, start: $0.start, recordedAt: $0.recordedAt,
                                     reliable: false, events: [event(-7, .unknown, id: "event--7")])
            }
        }
        expect(predict(stable + unrelated) == forecast, "isolate provider, plan and account even when event IDs collide")
        expect(predict(unrelated).outcome == .suppressed(.insufficientCoverage), "never borrow evidence from another scope")

        let excluded = [
            record(-1, events: [event(-1, .grant)]),
            record(-2, events: [event(-2, .redemption)]),
            record(-3, events: [event(-3, .scheduledRenewal), event(-3, .confirmedAutomaticBonus, id: "other")]),
            record(-4, events: [event(-4, .unknown)]),
            record(-5, reliable: false, events: [event(-5, .confirmedAutomaticBonus)]),
            record(-6, events: [event(-7, .confirmedAutomaticBonus)]),
            record(-8, events: [event(-8, .confirmedAutomaticBonus, id: "event--91")])
        ]
        let contaminated = stable.filter { original in !excluded.contains { $0.start == original.start } } + excluded
        let filtered = predict(contaminated)
        expect(filtered.training == forecast.training, "a holdout event ID conflict must leave training intact")
        expect(filtered.validation == Forecast.Coverage(eligibleDays: 77, possibleDays: 84, bonusDays: 10),
               "exclude gaps, competing causes, mistimed events and conflicted IDs from both labels and denominator")
        let tied = predict(stable + [record(-1, events: [event(-1, .unknown)])])
        expect(tied.validation.eligibleDays == 83, "discard equally recent contradictory records")

        let previousEvening = target.addingTimeInterval(-3_600)
        let partial = predict(stable + [record(-1, events: [event(-1, .confirmedAutomaticBonus)],
                                              recordedAt: previousEvening)], asOf: previousEvening)
        expect(partial.validation.possibleDays == 83 && partial.validation.eligibleDays == 83,
               "do not sample the currently incomplete UTC day")

        expect(predict(stable, schedule: .unknown).outcome == .suppressed(.unknownSchedule),
               "require a known provider renewal schedule")
        expect(predict(stable, schedule: .nextRenewal(date(-1))).outcome == .suppressed(.unknownSchedule),
               "ignore stale renewal timestamps")
        expect(predict(stable, schedule: .nextRenewal(target)).outcome == .suppressed(.scheduledRenewal),
               "exclude scheduled renewals at the start of the target day")
        expect(predict(stable, schedule: .nextRenewal(date(1))) == forecast,
               "the next renewal after the target span does not affect the forecast")

        expect(predict(Array(stable.suffix(30))).outcome == .suppressed(.insufficientCoverage), "suppress sparse history")
        expect(predict(history(weeklyBonus: { _ in false })).outcome == .suppressed(.insufficientCoverage),
               "suppress a history without confirmed bonuses")
        expect(predict(stable.filter { $0.start < date(-7) }).outcome == .suppressed(.insufficientCoverage),
               "suppress stale coverage")
        expect(predict(stable.filter { $0.start < date(-3) }).outcome == forecast.outcome,
               "retain a stable forecast with four eligible days in the last week")
        expect(predict(stable.filter { $0.start < date(-4) }).outcome == .suppressed(.insufficientCoverage),
               "suppress when a recent gap leaves only three eligible days in the last week")
        let announcementsOnly = stable.filter { !$0.events.isEmpty }
        let announcementResult = predict(announcementsOnly)
        expect(announcementResult.outcome == .suppressed(.insufficientCoverage) &&
               announcementResult.training == Forecast.Coverage(eligibleDays: 10, possibleDays: 84, bonusDays: 10) &&
               announcementResult.evaluation == nil,
               "a list of even confirmed positives supplies no negatives or estimate")

        let drifted = history(weeklyBonus: { $0 < 12 ? $0 % 6 != 0 : $0 < 20 })
        expect(predict(drifted).outcome == .suppressed(.driftingHistory), "suppress a pattern that vanished recently")
        let uniform = (-168..<0).map { offset in
            record(offset, events: ((offset + 168) / 7) % 3 == 0 ? [event(offset, .confirmedAutomaticBonus)] : [])
        }
        expect(predict(uniform).outcome == .suppressed(.uninformative), "suppress when the weekday adds no value")

        let miscalibrated = history(weeklyBonus: { $0 < 12 ? $0 % 3 != 0 : $0 % 6 != 0 })
        let calibration = predict(miscalibrated)
        expect(calibration.outcome == .suppressed(.poorCalibration) &&
               (calibration.evaluation?.maximumCalibrationError ?? 0) > 0.15,
               "suppress when predicted probabilities disagree with held-out frequencies")
        let falseAlarms = history(weeklyBonus: { $0 % 3 != 0 })
        let falseAlarmResult = predict(falseAlarms)
        expect(falseAlarmResult.outcome == .suppressed(.excessiveFalseAlarms) &&
               (falseAlarmResult.evaluation?.falseAlarmShare ?? 0) > 0.30,
               "suppress an informative, calibrated signal that still raises too many false alarms")

        try dailySummary()
        print("Reset forecast checks passed.")
    }

    private struct Fixture {
        var detailed = ResetHistory(scope: ResetScope(profile: ResetProfileKey(account: .defaultAccount(for: .codex))!,
                                                      providerAccountKey: nil, plan: .plus))
        var summary = ResetForecastHistory()
        var latest: ResetUsageSample?
        var lastConfirmed: ResetHistoryEvent?
    }

    private static let evaluationTime = target.addingTimeInterval(-4 * 60)

    private static func dailySummary() throws {
        var stable = try observedHistory(starting: -176, confirm: true)
        let result = stable.summary.predict(scope: scope, asOf: evaluationTime, latestWeekly: stable.latest)
        expect(result.outcome == .probability(0.75), "a strong weekly pattern survives realistic observations and ledger trimming")
        expect(result.training.eligibleDays == 71 && result.validation.eligibleDays == 71,
               "exclude weekly renewals and the training day closed after the cutoff, while retaining session renewals")
        expect(stable.detailed.samples.count <= 768, "the detailed ledger remains subject to its existing sample limit")
        let records = stable.summary.observedDays(scope: scope)
        expect(Set(records.map(\.start)).count <= 169, "retain only the rolling UTC-day horizon")
        let boundary = records.first { $0.start == date(-2) && $0.events.isEmpty }
        expect(boundary?.recordedAt == date(-1).addingTimeInterval(8 * 60),
               "an observation after midnight establishes coverage using the transaction time")
        expect(records.allSatisfy { $0.start < date(-1) }, "do not finalize the current partial UTC day")

        let encoded = try JSONEncoder().encode(stable.summary)
        let restored = try JSONDecoder().decode(ResetForecastHistory.self, from: encoded)
        expect(restored == stable.summary && encoded.count < 40_000, "roundtrip compact history without raw samples")
        expect(restored.predict(scope: scope, asOf: evaluationTime, latestWeekly: stable.latest) == result,
               "persistence preserves the forecast")
        expect(restored.predict(scope: scope, asOf: target.addingTimeInterval(3_600), latestWeekly: stable.latest)
            .outcome == .suppressed(.unknownSchedule), "require a fresh provider timestamp at query time")
        expect(restored.predict(scope: scope, asOf: stable.latest!.observedAt, latestWeekly: stable.latest)
            .outcome == .suppressed(.unknownSchedule), "a provider timestamp is unavailable until it was received")

        if let detected = stable.lastConfirmed {
            let correction = evaluationTime.addingTimeInterval(60)
            stable.summary.classify(previousEvent: detected, as: .excluded, knownAt: correction)
            expect(stable.summary.predict(scope: scope, asOf: evaluationTime, latestWeekly: stable.latest) == result,
                   "a correction cannot revise the label before it became known")
            let corrected = stable.summary.predict(scope: scope, asOf: correction, latestWeekly: stable.latest)
            expect(corrected.validation.bonusDays == result.validation.bonusDays - 1 &&
                   corrected.validation.eligibleDays == result.validation.eligibleDays - 1,
                   "a correction removes the day from both outcomes and coverage")
        } else {
            fatalError("missing weekly bonus fixture")
        }

        let sparse = try observedHistory(starting: -40, confirm: true)
        expect(sparse.summary.predict(scope: scope, asOf: evaluationTime, latestWeekly: sparse.latest)
            .outcome == .suppressed(.insufficientCoverage), "bounded summary suppresses sparse histories")
        let noisy = try observedHistory(starting: -176, confirm: false)
        let unknown = noisy.summary.predict(scope: scope, asOf: evaluationTime, latestWeekly: noisy.latest)
        expect(unknown.outcome == .suppressed(.insufficientCoverage) && unknown.training.bonusDays == 0 &&
               unknown.training.eligibleDays < result.training.eligibleDays,
               "unconfirmed weekly increases and observation gaps never become negative examples")
        let noisyRecords = noisy.summary.observedDays(scope: scope)
        for offset in [-31, -30] {
            expect(noisyRecords.contains { $0.start == date(offset) && $0.events.first?.kind == .unknown },
                   "a refill straddling UTC midnight makes both possible days ambiguous")
        }
    }

    private static func observedHistory(starting start: Int, confirm: Bool) throws -> Fixture {
        var fixture = Fixture()
        var weeklyReset = date(-172).addingTimeInterval(12 * 3_600)
        var sessionReset = date(start).addingTimeInterval(5 * 3_600)
        var weeklyLeft = 65.0
        var sessionLeft = 75.0
        var pending: ResetHistoryEvent?
        var previousTimestamp: Date?

        for offset in start..<0 {
            for tick in 0..<96 {
                if offset == -1 && tick == 95 && !confirm { break }
                if !confirm && offset == -85 && (10...18).contains(tick) { continue }
                let observedAt = date(offset).addingTimeInterval(Double(tick * 15 + 7) * 60)
                let knownAt = observedAt.addingTimeInterval(60)
                let priorWeek = fixture.detailed.samples.last { $0.window == .weekly }
                weeklyLeft -= 0.015
                sessionLeft -= 0.5
                var scheduled = false
                while weeklyReset <= observedAt {
                    weeklyReset = weeklyReset.addingTimeInterval(7 * day)
                    weeklyLeft = 92
                    scheduled = true
                }
                while sessionReset <= observedAt {
                    sessionReset = sessionReset.addingTimeInterval(5 * 3_600)
                    sessionLeft = 88
                }
                let weeklyBonus = offset % 7 == 0 && (offset + 168) / 7 % 6 != 0 && tick == 56
                let ambiguousMidnightRefill = !confirm && offset == -30 && tick == 0
                if !scheduled && (weeklyBonus || ambiguousMidnightRefill) {
                    weeklyLeft += 2
                }

                let weekly = ResetWindowReading(window: .weekly, leftPercent: weeklyLeft, windowMinutes: 10_080,
                                                resetsAt: weeklyReset, observedAt: observedAt)!
                let session = ResetWindowReading(window: .session, leftPercent: sessionLeft, windowMinutes: 300,
                                                 resetsAt: sessionReset, observedAt: observedAt)!
                let contiguous: Set<ResetWindow> = previousTimestamp == nil ? [] : [.session, .weekly]
                _ = fixture.detailed.observe([weekly, session], at: observedAt, source: .codexAppServer,
                                             activeSince: date(start), continuousWindows: contiguous)
                previousTimestamp = observedAt
                let latest = fixture.detailed.samples.last { $0.window == .weekly }!
                fixture.summary.observe(previous: priorWeek, sample: latest, knownAt: knownAt)
                fixture.latest = latest

                if let detected = fixture.detailed.events.last(where: {
                    $0.kind == .observedRefill && $0.coverage == .weekly && $0.through == observedAt
                }), confirm {
                    pending = detected
                }
                if let detected = pending, observedAt.timeIntervalSince(detected.through) >= 2 * 3_600 {
                    try fixture.detailed.confirm(.providerRefill, id: UUID(), coverage: .weekly,
                                                 from: detected.from, through: detected.through, recordedAt: knownAt,
                                                 creditID: nil, replacing: detected.id)
                    fixture.summary.classify(previousEvent: detected, as: .confirmedAutomaticBonus, knownAt: knownAt)
                    fixture.lastConfirmed = fixture.detailed.events.last
                    pending = nil
                }
            }
            fixture.detailed.trim(before: date(offset).addingTimeInterval(-45 * day))
        }
        return fixture
    }

    private static func predict(
        _ history: [Forecast.ObservedDay],
        asOf: Date = target,
        schedule: Forecast.RenewalSchedule = .noRenewalDuringForecast
    ) -> Forecast.Result {
        Forecast.predict(scope: scope, asOf: asOf, schedule: schedule, history: history)
    }

    private static func history(weeklyBonus: (Int) -> Bool) -> [Forecast.ObservedDay] {
        (-168..<0).map { offset in
            let week = (offset + 168) / 7
            let bonus = offset % 7 == 0 && weeklyBonus(week)
            return record(offset, events: bonus ? [event(offset, .confirmedAutomaticBonus)] : [])
        }
    }

    private static func date(_ offset: Int) -> Date {
        target.addingTimeInterval(Double(offset) * day)
    }

    private static func record(
        _ offset: Int, reliable: Bool = true, events: [Forecast.Event], recordedAt: Date? = nil
    ) -> Forecast.ObservedDay {
        Forecast.ObservedDay(scope: scope, start: date(offset), recordedAt: recordedAt ?? date(offset + 1),
                             reliable: reliable, events: events)
    }

    private static func event(
        _ offset: Int, _ kind: Forecast.Event.Kind, id: String? = nil
    ) -> Forecast.Event {
        Forecast.Event(id: id ?? "event-\(offset)", occurredAt: date(offset).addingTimeInterval(14 * 3_600), kind: kind)
    }

    private static func expect(_ passes: @autoclosure () -> Bool, _ message: String, line: UInt = #line) {
        guard passes() else { fatalError(message, line: line) }
    }
}
