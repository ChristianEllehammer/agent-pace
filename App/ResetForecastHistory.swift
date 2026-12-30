import Foundation

/// Store one summary alongside each ResetHistory, in the same transaction.
/// The surrounding ledger supplies scope. The summary contains no account or event IDs.
struct ResetForecastHistory: Codable, Equatable, Sendable {
    enum Classification: String, Codable, Equatable, Sendable {
        case confirmedAutomaticBonus
        case excluded
    }

    private struct Revision: Codable, Equatable, Sendable {
        let knownAt: Date
        let classification: Classification
    }

    private struct Candidate: Codable, Equatable, Sendable {
        let from: Date
        let through: Date
        let knownAt: Date
        var revisions: [Revision] = []
    }

    private struct Day: Codable, Equatable, Sendable {
        var coveredAt: Date?
        var blockedAt: Date?
        var candidate: Candidate?

        mutating func block(at knownAt: Date) {
            blockedAt = min(blockedAt ?? knownAt, knownAt)
        }
    }

    // The horizon is 168 complete UTC days plus the current partial day.
    private static let retainedDays = 169
    private static let secondsPerDay: TimeInterval = 86_400
    private var days: [Int: Day] = [:]
    private var latestObservation: Date?
    private var latestObservationKnownAt: Date?
    private var uninterruptedSince: Date?
    private var watermark: Date?

    init() {}

    private enum CodingKeys: String, CodingKey {
        case days, latestObservation, latestObservationKnownAt, uninterruptedSince, watermark
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        days = try container.decode([Int: Day].self, forKey: .days)
        latestObservation = try container.decodeIfPresent(Date.self, forKey: .latestObservation)
        latestObservationKnownAt = try container.decodeIfPresent(Date.self, forKey: .latestObservationKnownAt)
        uninterruptedSince = try container.decodeIfPresent(Date.self, forKey: .uninterruptedSince)
        watermark = try container.decodeIfPresent(Date.self, forKey: .watermark)

        let timestamps = [latestObservation, latestObservationKnownAt, uninterruptedSince, watermark].compactMap { $0 }
        let newest = watermark.flatMap { Self.valid($0) ? Self.dayIndex($0) : nil }
        guard timestamps.allSatisfy(Self.valid), days.count <= Self.retainedDays,
              days.allSatisfy({ index, row in
                  guard let newest, index <= newest, index > newest - Self.retainedDays else { return false }
                  return (row.candidate?.revisions.count ?? 0) <= 2
              }) else {
            throw DecodingError.dataCorruptedError(forKey: .days, in: container,
                                                   debugDescription: "Invalid rolling forecast history")
        }
    }

    /// Fold the newly appended weekly sample and its predecessor before trimming the detailed ledger.
    /// knownAt is the transaction time, which can be later than the sample's provider timestamp.
    mutating func observe(previous: ResetUsageSample?, sample: ResetUsageSample, knownAt: Date) {
        guard sample.window == .weekly, Self.valid(knownAt), Self.valid(sample.observedAt),
              sample.observedAt <= knownAt, latestObservation.map({ $0 < sample.observedAt }) ?? true,
              advance(to: knownAt) else { return }
        let priorObservation = latestObservation
        latestObservation = sample.observedAt
        latestObservationKnownAt = knownAt
        guard let previous, previous.window == .weekly,
              previous.observedAt == priorObservation || priorObservation == nil,
              Self.valid(previous.observedAt), previous.observedAt < sample.observedAt else {
            uninterruptedSince = sample.observedAt
            return
        }

        let from = previous.observedAt
        let through = sample.observedAt
        let first = Self.dayIndex(from)
        let last = Self.dayIndex(through)
        let crossedSchedule = previous.resetsAt > from && previous.resetsAt <= through
        if crossedSchedule {
            block(previous.resetsAt...previous.resetsAt, knownAt: knownAt)
        }
        guard through.timeIntervalSince(from) <= ResetHistory.maximumSampleGap,
              previous.source == sample.source, previous.windowMinutes == sample.windowMinutes,
              sample.continuity == .continuous || sample.continuity == .refill else {
            if sample.leftPercent > previous.leftPercent || sample.resetsAt != previous.resetsAt {
                block(from...through, knownAt: knownAt)
            }
            uninterruptedSince = through
            return
        }
        if sample.continuity == .refill {
            let expectedNext = previous.resetsAt.addingTimeInterval(Double(sample.windowMinutes) * 60)
            let scheduled = crossedSchedule && abs(sample.resetsAt.timeIntervalSince(expectedNext)) <= 3_600
            if !scheduled {
                if first != last {
                    block(from...through, knownAt: knownAt)
                } else if retained(first, at: knownAt) {
                    var row = days[first, default: Day()]
                    if row.candidate == nil {
                        row.candidate = Candidate(from: from, through: through, knownAt: knownAt)
                    } else {
                        row.block(at: knownAt)
                    }
                    days[first] = row
                }
            }
        }

        let start = uninterruptedSince ?? from
        uninterruptedSince = start
        if first < last, start <= Self.midnight(first), retained(first, at: knownAt) {
            var row = days[first, default: Day()]
            row.coveredAt = row.coveredAt ?? knownAt
            days[first] = row
        }
    }

    /// Pass the original detected refill on confirmation, or the stored linked classification
    /// on correction. knownAt is the time the new classification was recorded.
    mutating func classify(previousEvent: ResetHistoryEvent, as classification: Classification, knownAt: Date) {
        guard previousEvent.coverage.windows.contains(.weekly),
              Self.valid(previousEvent.from), Self.valid(previousEvent.through),
              previousEvent.from <= previousEvent.through, Self.valid(knownAt),
              previousEvent.recordedAt <= knownAt, previousEvent.through <= knownAt,
              advance(to: knownAt) else { return }
        let index = Self.dayIndex(previousEvent.from)
        guard index == Self.dayIndex(previousEvent.through), var row = days[index],
              var candidate = row.candidate, knownAt >= candidate.knownAt, row.blockedAt == nil else { return }
        switch previousEvent.kind {
        case .observedRefill:
            guard candidate.from == previousEvent.from, candidate.through == previousEvent.through,
                  candidate.revisions.isEmpty else { return }
        case .providerRefill, .confirmedUse:
            guard candidate.from <= previousEvent.from, candidate.through >= previousEvent.through,
                  candidate.revisions.last?.knownAt == previousEvent.recordedAt else { return }
        default:
            return
        }
        if let latest = candidate.revisions.last {
            guard latest.classification != classification else { return }
            if knownAt <= latest.knownAt || candidate.revisions.count == 2 {
                row.block(at: knownAt)
                days[index] = row
                return
            }
        }
        candidate.revisions.append(Revision(knownAt: knownAt, classification: classification))
        row.candidate = candidate
        days[index] = row
    }

    /// Fold newly recorded grants and uses, including unknown coverage. An unlinked provider
    /// refill cannot establish an automatic bonus and makes its possible days ambiguous.
    mutating func recordCompetingEvent(_ event: ResetHistoryEvent, knownAt: Date) {
        guard event.coverage == .unknown || event.coverage.windows.contains(.weekly),
              event.kind == .grant || event.kind == .confirmedUse || event.kind == .providerRefill,
              Self.valid(event.from), Self.valid(event.through), event.from <= event.through,
              Self.valid(knownAt), event.through <= knownAt, advance(to: knownAt) else { return }
        block(event.from...event.through, knownAt: knownAt)
    }

    /// Query with the active scope's newest weekly sample. A stale or missing provider timestamp
    /// cannot authorize a forecast, even when the daily history would otherwise pass.
    func predict(scope: ResetForecast.Scope, asOf: Date, latestWeekly: ResetUsageSample?) -> ResetForecast.Result {
        var schedule = ResetForecast.RenewalSchedule.unknown
        if let latestWeekly, let latestObservationKnownAt, latestObservationKnownAt <= asOf,
           latestWeekly.window == .weekly, latestWeekly.observedAt == latestObservation,
           (0...ResetHistory.maximumSampleGap).contains(asOf.timeIntervalSince(latestWeekly.observedAt)) {
            schedule = .nextRenewal(latestWeekly.resetsAt)
        }
        return ResetForecast.predict(scope: scope, asOf: asOf, schedule: schedule, history: observedDays(scope: scope))
    }

    func observedDays(scope: ResetForecast.Scope) -> [ResetForecast.ObservedDay] {
        days.flatMap { index, row -> [ResetForecast.ObservedDay] in
            guard let coveredAt = row.coveredAt else { return [] }
            let start = Self.midnight(index)
            let revisions = row.candidate?.revisions ?? []
            let changes = [coveredAt, row.candidate?.knownAt, row.blockedAt] + revisions.map { Optional($0.knownAt) }
            return Set(changes.compactMap { $0 }.filter { $0 >= coveredAt }).map { timestamp in
                var events: [ResetForecast.Event] = []
                if let blockedAt = row.blockedAt, blockedAt <= timestamp {
                    events = [.init(id: "blocked-\(index)", occurredAt: start, kind: .unknown)]
                } else if let candidate = row.candidate, candidate.knownAt <= timestamp {
                    let classification = revisions.last { $0.knownAt <= timestamp }?.classification
                    let kind: ResetForecast.Event.Kind = classification == .confirmedAutomaticBonus
                        ? .confirmedAutomaticBonus : .unknown
                    events = [.init(id: "candidate-\(index)", occurredAt: candidate.through, kind: kind)]
                }
                return .init(scope: scope, start: start, recordedAt: timestamp, reliable: true, events: events)
            }
        }
    }

    private mutating func advance(to knownAt: Date) -> Bool {
        guard watermark.map({ $0 <= knownAt }) ?? true else { return false }
        let oldest = Self.dayIndex(knownAt) - Self.retainedDays + 1
        if watermark.map({ Self.dayIndex($0) != Self.dayIndex(knownAt) }) ?? false {
            days = days.filter { $0.key >= oldest }
        }
        watermark = knownAt
        return true
    }

    private func retained(_ index: Int, at knownAt: Date) -> Bool {
        index >= Self.dayIndex(knownAt) - Self.retainedDays + 1
    }

    private mutating func block(_ span: ClosedRange<Date>, knownAt: Date) {
        let first = max(Self.dayIndex(span.lowerBound), Self.dayIndex(knownAt) - Self.retainedDays + 1)
        let last = Self.dayIndex(span.upperBound)
        guard first <= last else { return }
        for index in first...last {
            days[index, default: Day()].block(at: knownAt)
        }
    }

    private static func valid(_ date: Date) -> Bool {
        date.timeIntervalSince1970.isFinite && date >= .distantPast && date <= .distantFuture
    }

    private static func dayIndex(_ date: Date) -> Int {
        Int(floor(date.timeIntervalSince1970 / secondsPerDay))
    }

    private static func midnight(_ index: Int) -> Date {
        Date(timeIntervalSince1970: Double(index) * secondsPerDay)
    }
}
