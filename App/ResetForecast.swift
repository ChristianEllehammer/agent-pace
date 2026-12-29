import Foundation

/// Experimental probability of an automatic bonus in the next full UTC day.
/// Keep this result out of decisions about whether quota will last.
enum ResetForecast {
    struct Scope: Hashable {
        let providerID: String
        let planID: String
        let accountID: String
    }

    struct Event: Hashable {
        enum Kind: Hashable {
            case confirmedAutomaticBonus
            case scheduledRenewal
            case redemption
            case grant
            case unknown
        }

        /// Stable provider event identity within the scope, shared by duplicate readings.
        let id: String
        let occurredAt: Date
        let kind: Kind
    }

    struct ObservedDay {
        let scope: Scope
        /// UTC midnight at the beginning of a fully observed 24-hour span.
        let start: Date
        /// When this immutable version of coverage and classification was known.
        /// Keep prior versions if a later reading changes the classification.
        let recordedAt: Date
        /// True only when the same account and plan were reliably observed for the whole day.
        let reliable: Bool
        /// Include any known scheduled renewal in the span using its provider timestamp.
        let events: [Event]
    }

    enum RenewalSchedule {
        case unknown
        /// The provider schedule confirms there is no renewal in the target day.
        case noRenewalDuringForecast
        case nextRenewal(Date)
    }

    enum Suppression: Equatable {
        case invalidForecastTime
        case unknownSchedule
        case scheduledRenewal
        case insufficientCoverage
        case driftingHistory
        case uninformative
        case poorCalibration
        case excessiveFalseAlarms
    }

    enum Outcome: Equatable {
        case probability(Double)
        case suppressed(Suppression)
    }

    struct Coverage: Equatable {
        let eligibleDays: Int
        let possibleDays: Int
        let bonusDays: Int
    }

    struct Evaluation: Equatable {
        let modelBrierScore: Double
        let historicalBrierScore: Double
        let noBonusBrierScore: Double
        let maximumCalibrationError: Double
        let falsePositiveRate: Double
        let falseAlarmShare: Double
    }

    struct Result: Equatable {
        let outcome: Outcome
        let training: Coverage
        let validation: Coverage
        let matchingValidation: Coverage
        let evaluation: Evaluation?
    }

    private struct DayEvidence: Hashable {
        let reliable: Bool
        let events: Set<Event>
    }

    private struct Sample {
        let start: Date
        let bonus: Bool

        var weekday: Int { ResetForecast.weekday(start) }
    }

    private static let day: TimeInterval = 86_400
    private static let halfLookbackDays = 84
    private static let alarmThreshold = 0.25

    static func predict(
        scope: Scope,
        asOf: Date,
        schedule: RenewalSchedule,
        history: [ObservedDay]
    ) -> Result {
        let seconds = asOf.timeIntervalSince1970
        guard seconds.isFinite, asOf >= .distantPast, asOf <= .distantFuture else {
            let empty = Coverage(eligibleDays: 0, possibleDays: 0, bonusDays: 0)
            return Result(outcome: .suppressed(.invalidForecastTime), training: empty,
                          validation: empty, matchingValidation: empty, evaluation: nil)
        }

        let target = Date(timeIntervalSince1970: ceil(seconds / day) * day)
        let targetWeekday = weekday(target)
        let split = target.addingTimeInterval(-Double(halfLookbackDays) * day)
        let start = split.addingTimeInterval(-Double(halfLookbackDays) * day)
        let lastCompleteDayEnd = Date(timeIntervalSince1970: floor(seconds / day) * day)
        let scoped = history.filter { $0.scope == scope }
        // Freeze both the model and its labels at the start of the holdout.
        let trainingDays = observedDays(scoped, from: start, until: split, knownBy: split)
        let validationDays = observedDays(scoped, from: split, until: lastCompleteDayEnd, knownBy: asOf)
        let trainingIDs = eventVersions(in: trainingDays)
        let training = samples(from: trainingDays, eventVersions: trainingIDs)
        // A conflicting copy learned during validation cannot change the frozen model.
        let validationIDs = eventVersions(in: validationDays).merging(trainingIDs) { $0.union($1) }
        let validation = samples(from: validationDays, eventVersions: validationIDs)
        let matchingTraining = training.filter { $0.weekday == targetWeekday }
        let matchingValidation = validation.filter { $0.weekday == targetWeekday }
        let possibleValidationDays = asOf == target ? halfLookbackDays : halfLookbackDays - 1
        let trainingCoverage = coverage(training, possible: halfLookbackDays)
        let validationCoverage = coverage(validation, possible: possibleValidationDays)
        // The unfinished UTC day is always the weekday immediately before the target.
        let matchingCoverage = coverage(matchingValidation, possible: halfLookbackDays / 7)

        func result(_ outcome: Outcome, _ evaluation: Evaluation? = nil) -> Result {
            Result(outcome: outcome, training: trainingCoverage, validation: validationCoverage,
                   matchingValidation: matchingCoverage, evaluation: evaluation)
        }

        switch schedule {
        case .unknown:
            return result(.suppressed(.unknownSchedule))
        case .nextRenewal(let next):
            guard next >= asOf, next.timeIntervalSince1970.isFinite else {
                return result(.suppressed(.unknownSchedule))
            }
            guard next >= target.addingTimeInterval(day) else {
                return result(.suppressed(.scheduledRenewal))
            }
        case .noRenewalDuringForecast:
            break
        }

        let midpoint = split.addingTimeInterval(Double(halfLookbackDays / 2) * day)
        let earlyValidation = validation.filter { $0.start < midpoint }
        let recentValidation = validation.filter { $0.start >= midpoint }
        let earlyMatching = matchingValidation.filter { $0.start < midpoint }
        let recentMatching = matchingValidation.filter { $0.start >= midpoint }
        let recentWeekStart = lastCompleteDayEnd.addingTimeInterval(-7 * day)
        guard matchingTraining.count >= 8, earlyMatching.count >= 4, recentMatching.count >= 4,
              earlyValidation.count >= 28, recentValidation.count >= 28,
              validation.filter({ $0.start >= recentWeekStart }).count >= 4,
              hasEnoughOutcomes(trainingCoverage), hasEnoughOutcomes(validationCoverage) else {
            return result(.suppressed(.insufficientCoverage))
        }

        let baseRate = rate(training)
        let matchingRate = rate(matchingValidation)
        guard abs(baseRate - rate(validation)) <= 0.12,
              abs(rate(matchingTraining) - matchingRate) <= 0.20,
              abs(rate(earlyValidation) - rate(recentValidation)) <= 0.15,
              abs(rate(earlyMatching) - rate(recentMatching)) <= 0.30 else {
            return result(.suppressed(.driftingHistory))
        }

        let trainingByWeekday = Dictionary(grouping: training, by: \.weekday)
        let probabilities = (0..<7).map { weekday in
            let bucket = trainingByWeekday[weekday, default: []]
            guard bucket.count >= 8 else { return baseRate }
            // Shrink toward the pooled rate and round down to five percentage points.
            let estimate = (Double(bonusDays(bucket)) + baseRate) / Double(bucket.count + 1)
            return floor(estimate * 20) / 20
        }
        let probability = probabilities[targetWeekday]
        let evaluation = evaluate(validation, probabilities: probabilities, baseRate: baseRate)
        guard probability >= alarmThreshold, probability >= baseRate + 0.10,
              evaluation.modelBrierScore + 0.01 <= evaluation.historicalBrierScore,
              evaluation.modelBrierScore + 0.01 <= evaluation.noBonusBrierScore else {
            return result(.suppressed(.uninformative), evaluation)
        }
        guard evaluation.maximumCalibrationError <= 0.15 else {
            return result(.suppressed(.poorCalibration), evaluation)
        }
        guard evaluation.falsePositiveRate <= 0.10, evaluation.falseAlarmShare <= 0.30,
              1 - matchingRate <= 0.30 else {
            return result(.suppressed(.excessiveFalseAlarms), evaluation)
        }
        return result(.probability(probability), evaluation)
    }

    private static func weekday(_ start: Date) -> Int {
        let days = floor(start.timeIntervalSince1970 / day)
        return (Int(days.truncatingRemainder(dividingBy: 7)) + 7) % 7
    }

    private static func observedDays(
        _ history: [ObservedDay], from start: Date, until end: Date, knownBy cutoff: Date
    ) -> [Date: DayEvidence] {
        let eligible = history.filter {
            $0.start >= start && $0.start < end &&
                $0.start.timeIntervalSince1970.truncatingRemainder(dividingBy: day) == 0 &&
                $0.recordedAt >= $0.start.addingTimeInterval(day) && $0.recordedAt <= cutoff
        }

        return Dictionary(grouping: eligible, by: \.start).compactMapValues { versions in
            guard let newest = versions.map(\.recordedAt).max() else { return nil }
            let latest = Set(versions.filter { $0.recordedAt == newest }.map {
                DayEvidence(reliable: $0.reliable, events: Set($0.events))
            })
            // Equally recent conflicting records cannot establish coverage or a label.
            return latest.count == 1 ? latest.first : nil
        }
    }

    private static func eventVersions(in days: [Date: DayEvidence]) -> [String: Set<Event>] {
        var versions: [String: Set<Event>] = [:]
        for (start, evidence) in days {
            for event in evidence.events where event.occurredAt >= start && event.occurredAt < start.addingTimeInterval(day) {
                versions[event.id, default: []].insert(event)
            }
        }
        return versions
    }

    private static func samples(
        from days: [Date: DayEvidence], eventVersions: [String: Set<Event>]
    ) -> [Sample] {
        days.compactMap { start, evidence in
            guard evidence.reliable, evidence.events.allSatisfy({ event in
                event.kind == .confirmedAutomaticBonus && !event.id.isEmpty &&
                    event.occurredAt >= start && event.occurredAt < start.addingTimeInterval(day) &&
                    eventVersions[event.id]?.count == 1
            }) else { return nil }
            return Sample(start: start, bonus: !evidence.events.isEmpty)
        }
    }

    private static func coverage(_ samples: [Sample], possible: Int) -> Coverage {
        Coverage(eligibleDays: samples.count, possibleDays: possible, bonusDays: bonusDays(samples))
    }

    private static func bonusDays(_ samples: [Sample]) -> Int {
        samples.reduce(0) { $0 + ($1.bonus ? 1 : 0) }
    }

    private static func rate(_ samples: [Sample]) -> Double {
        Double(bonusDays(samples)) / Double(samples.count)
    }

    private static func hasEnoughOutcomes(_ coverage: Coverage) -> Bool {
        coverage.eligibleDays >= 56 && coverage.bonusDays >= 8 &&
            coverage.eligibleDays - coverage.bonusDays >= 8
    }

    private static func evaluate(
        _ samples: [Sample], probabilities: [Double], baseRate: Double
    ) -> Evaluation {
        let buckets = Dictionary(grouping: samples, by: \.weekday)
        var modelLoss = 0.0
        var historicalLoss = 0.0
        var predictionTotal = 0.0
        var alarms = 0
        var falseAlarms = 0

        for weekday in 0..<7 {
            let bucket = buckets[weekday, default: []]
            let predicted = probabilities[weekday]
            let positives = Double(bonusDays(bucket))
            let negatives = Double(bucket.count) - positives
            modelLoss += positives * (1 - predicted) * (1 - predicted) + negatives * predicted * predicted
            historicalLoss += positives * (1 - baseRate) * (1 - baseRate) + negatives * baseRate * baseRate
            predictionTotal += Double(bucket.count) * predicted
            if predicted >= alarmThreshold {
                alarms += bucket.count
                falseAlarms += Int(negatives)
            }
        }

        let count = Double(samples.count)
        let actualRate = rate(samples)
        let bucketErrors = buckets.compactMap { weekday, bucket in
            bucket.count >= 8 ? abs(rate(bucket) - probabilities[weekday]) : nil
        }
        return Evaluation(
            modelBrierScore: modelLoss / count,
            historicalBrierScore: historicalLoss / count,
            noBonusBrierScore: actualRate,
            maximumCalibrationError: max(abs(actualRate - predictionTotal / count), bucketErrors.max() ?? 0),
            falsePositiveRate: Double(falseAlarms) / Double(samples.count - bonusDays(samples)),
            falseAlarmShare: alarms == 0 ? 0 : Double(falseAlarms) / Double(alarms)
        )
    }
}
