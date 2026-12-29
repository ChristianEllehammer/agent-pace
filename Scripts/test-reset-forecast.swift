import Foundation

// Run with swiftc App/ResetForecast.swift Scripts/test-reset-forecast.swift -o <temp>/test-reset-forecast.
@main
enum ResetForecastTests {
    typealias Forecast = ResetForecast

    static let day: TimeInterval = 86_400
    static let target = Date(timeIntervalSince1970: 20_020 * day)
    static let scope = Forecast.Scope(providerID: "demo-provider", planID: "demo-plan", accountID: "demo-account")

    static func main() {
        let stable = history(weeklyBonus: { $0 % 6 != 0 })
        let forecast = predict(stable)
        expect(forecast.outcome == .probability(0.75), "show a rounded probability for a stable, informative pattern")
        expect(forecast.training == Forecast.Coverage(eligibleDays: 84, possibleDays: 84, bonusDays: 10),
               "report full training coverage")
        expect(forecast.matchingValidation == Forecast.Coverage(eligibleDays: 12, possibleDays: 12, bonusDays: 10),
               "report coverage for the forecast weekday")
        if let evaluation = forecast.evaluation {
            expect(evaluation.modelBrierScore < evaluation.historicalBrierScore, "beat the frozen historical rate")
            expect(evaluation.modelBrierScore < evaluation.noBonusBrierScore, "beat assuming no bonus")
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

        let drifted = history(weeklyBonus: { $0 < 12 ? $0 % 6 != 0 : $0 < 20 })
        expect(predict(drifted).outcome == .suppressed(.driftingHistory), "suppress a pattern that vanished recently")
        let uniform = (-168..<0).map { offset in
            record(offset, events: ((offset + 168) / 7) % 3 == 0 ? [event(offset, .confirmedAutomaticBonus)] : [])
        }
        expect(predict(uniform).outcome == .suppressed(.uninformative), "suppress when the weekday adds no value")

        let miscalibrated = history(weeklyBonus: { $0 < 12 ? $0 % 3 != 0 : $0 % 6 != 0 })
        expect(predict(miscalibrated).outcome == .suppressed(.poorCalibration),
               "suppress when predicted probabilities disagree with held-out frequencies")
        let falseAlarms = history(weeklyBonus: { $0 % 3 != 0 })
        expect(predict(falseAlarms).outcome == .suppressed(.excessiveFalseAlarms),
               "suppress an informative, calibrated signal that still raises too many false alarms")

        print("Reset forecast checks passed.")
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
