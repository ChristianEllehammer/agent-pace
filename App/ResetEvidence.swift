import CryptoKit
import Foundation

enum ResetProvider: String, Codable, Sendable {
    case codex, claude
}

enum ResetPlan: String, Codable, CaseIterable, Sendable {
    case unknown, free, go, plus, pro, pro100, pro200, pro500, business, businessStandard, businessPremium
    case team, enterprise, edu, max, max5x, max20x, ultra

    init(providerValue: String?) {
        self = providerValue.flatMap { value in
            Self(rawValue: value.lowercased().filter { $0.isASCII && ($0.isLetter || $0.isNumber) })
        } ?? .unknown
    }
}

enum ResetWindow: String, Codable, CaseIterable, Sendable {
    case session, weekly, monthly

    init?(codexDurationMinutes: Int) {
        switch codexDurationMinutes {
        case 300: self = .session
        case 10080: self = .weekly
        case (28 * 1440)...(31 * 1440): self = .monthly
        default: return nil
        }
    }
}

enum ResetCoverage: String, Codable, CaseIterable, Sendable {
    case unknown, session, weekly, monthly, sessionAndWeekly, fableWeekly, sessionAndFableWeekly

    var windows: Set<ResetWindow> {
        switch self {
        case .session, .sessionAndFableWeekly: [.session]
        case .weekly: [.weekly]
        case .monthly: [.monthly]
        case .sessionAndWeekly: [.session, .weekly]
        case .unknown, .fableWeekly: []
        }
    }

    init(window: ResetWindow) {
        switch window {
        case .session: self = .session
        case .weekly: self = .weekly
        case .monthly: self = .monthly
        }
    }
}

enum ResetExpiry: Codable, Equatable, Sendable {
    case unknown
    case none
    case deadline(Date)

    var date: Date? {
        if case .deadline(let date) = self { return date }
        return nil
    }

    func hasPassed(at now: Date) -> Bool {
        date.map { $0 <= now } ?? false
    }
}

enum ResetEvidenceSource: String, Codable, Sendable {
    case codexAppServer, claudeCode, claudeOAuth, claudeStatusLine
    case scheduledWindow, manual, knownDeadline
}

struct ResetProfileKey: Codable, Hashable, Sendable {
    let provider: ResetProvider
    let key: String

    init?(account: ProviderAccount) {
        guard let provider = ResetProvider(rawValue: account.provider.rawValue) else { return nil }
        self.provider = provider
        let config = account.expandedConfigDirectoryURL?.standardizedFileURL.path ?? ""
        key = resetEvidenceKey("profile", provider.rawValue, account.id, config)
    }
}

struct ResetScope: Codable, Equatable, Hashable, Sendable {
    let profile: ResetProfileKey
    let providerAccountKey: String?
    let plan: ResetPlan
    // Keeps provider plans that AgentPace cannot name separate without preserving the raw string.
    var unrecognizedPlanKey: String? = nil

    var provider: ResetProvider { profile.provider }
}

func resetEvidenceKey(_ parts: String...) -> String {
    let encoded = parts.map { "\($0.utf8.count):\($0)" }.joined()
    return SHA256.hash(data: Data(encoded.utf8)).map { String(format: "%02x", $0) }.joined()
}

struct ResetCredit: Codable, Equatable, Sendable, Identifiable {
    let id: String
    let coverage: ResetCoverage
    let grantedAt: Date?
    let expiry: ResetExpiry
    let source: ResetEvidenceSource
}

enum ResetCreditDetailCompleteness: String, Codable, Sendable {
    case unavailable, partial, complete
}

/// The available count is a provider claim at checkedAt. Use availableDetails(at:) to
/// evaluate individual credits at decision time, and recheck with the provider before use.
struct ResetCreditCheck: Codable, Equatable, Sendable {
    let checkedAt: Date
    let availableCount: Int?
    let detailCompleteness: ResetCreditDetailCompleteness
    let details: [ResetCredit]

    static func unavailable(at checkedAt: Date) -> Self {
        Self(checkedAt: checkedAt, availableCount: nil, detailCompleteness: .unavailable, details: [])
    }

    var countOnly: Self {
        Self(checkedAt: checkedAt, availableCount: availableCount, detailCompleteness: .unavailable, details: [])
    }

    static let freshFor: TimeInterval = 5 * 60

    func isFresh(at now: Date) -> Bool {
        let age = now.timeIntervalSince(checkedAt)
        return availableCount != nil && (0...Self.freshFor).contains(age)
    }

    func availableDetails(at now: Date) -> [ResetCredit] {
        details.filter { !$0.expiry.hasPassed(at: now) }
    }
}

enum ResetCreditExpirySummary: Equatable, Sendable {
    case unavailable
    case noneAvailable
    case noExpiry
    case unknown
    case nearestKnown(Date)
}

enum ResetCreditAvailability: Equatable, Sendable {
    case unchecked
    case manualOnly
    case credentialAccessDisabled
    case unavailable(checkedAt: Date)
    case stale(ResetCreditCheck)
    case current(ResetCreditCheck)
}

struct ResetWindowReading: Sendable {
    let window: ResetWindow
    let leftPercent: Double
    let windowMinutes: Int
    let resetsAt: Date

    init?(window: ResetWindow, leftPercent: Double, windowMinutes: Int, resetsAt: Date?, observedAt: Date) {
        guard (0...100).contains(leftPercent),
              let resetsAt, resetsAt > observedAt,
              QuotaWindowMetrics.hasValidTiming(windowMinutes: windowMinutes, resetEpoch: resetsAt.timeIntervalSince1970, at: observedAt),
              resetsAt.timeIntervalSince(observedAt) <= Double(windowMinutes) * 60 + 3600 else { return nil }
        self.window = window
        self.leftPercent = leftPercent
        self.windowMinutes = windowMinutes
        self.resetsAt = resetsAt
    }
}

enum ResetSampleContinuity: String, Codable, Sendable {
    case start, continuous, gap, windowChanged, refill
}

struct ResetUsageSample: Codable, Equatable, Sendable {
    let window: ResetWindow
    let observedAt: Date
    let leftPercent: Double
    let windowMinutes: Int
    let resetsAt: Date
    let source: ResetEvidenceSource
    let continuity: ResetSampleContinuity
}

struct ResetUsageInterval: Equatable, Sendable {
    let start: ResetUsageSample
    let end: ResetUsageSample

    var percentagePointsPerHour: Double {
        (start.leftPercent - end.leftPercent) * 3600 / end.observedAt.timeIntervalSince(start.observedAt)
    }
}

struct ResetHistoryEvent: Codable, Equatable, Sendable, Identifiable {
    enum Kind: String, Codable, Sendable {
        case scheduledRenewal, observedRefill, providerRefill, grant, confirmedUse, expiration
    }

    enum ID: Codable, Equatable, Hashable, Sendable {
        case recorded(UUID)
        case deadline(String)
    }

    let id: ID
    let kind: Kind
    let coverage: ResetCoverage
    let from: Date
    let through: Date
    let recordedAt: Date
    let source: ResetEvidenceSource
    let creditID: String?
}

struct ResetTrackedCredit: Codable, Equatable, Sendable {
    var credit: ResetCredit
    let firstSeenAt: Date
    var missingAt: Date?
    var confirmedUsedAt: Date?
}

struct ResetHistory: Codable, Equatable, Sendable {
    private struct ArchivedUsage: Codable, Equatable, Sendable {
        let window: ResetWindow
        let from: Date
        let through: Date
        let leftAtStart: Double
        let leftAtEnd: Double
        let windowMinutes: Int
        let resetsAt: Date
        let source: ResetEvidenceSource

        init(start: ResetUsageSample, end: ResetUsageSample) {
            window = end.window
            from = start.observedAt
            through = end.observedAt
            leftAtStart = start.leftPercent
            leftAtEnd = end.leftPercent
            windowMinutes = end.windowMinutes
            resetsAt = end.resetsAt
            source = end.source
        }

        var interval: ResetUsageInterval {
            let start = ResetUsageSample(window: window, observedAt: from, leftPercent: leftAtStart,
                                         windowMinutes: windowMinutes, resetsAt: resetsAt, source: source, continuity: .start)
            let end = ResetUsageSample(window: window, observedAt: through, leftPercent: leftAtEnd,
                                       windowMinutes: windowMinutes, resetsAt: resetsAt, source: source, continuity: .continuous)
            return ResetUsageInterval(start: start, end: end)
        }
    }

    private struct ArchiveKey: Hashable {
        let window: ResetWindow
        let bucket: Double
    }

    let scope: ResetScope
    var observationsBeganAt: Date?
    private(set) var samples: [ResetUsageSample] = []
    private(set) var events: [ResetHistoryEvent] = []
    private(set) var credits: [ResetTrackedCredit] = []
    private(set) var creditObservationsBeganAt: Date?
    private var lastCreditCheckAt: Date?
    private var forecastHistory: ResetForecastHistory?
    private var forecastActiveSince: Date?
    private var archivedUsage: [ArchivedUsage]?

    // A longer silence is a gap even for the 15-minute refresh option.
    static let maximumSampleGap: TimeInterval = 30 * 60
    private static let archiveBucketLength: TimeInterval = 4 * 3_600
    // Include a spare day for local calendar boundaries in the 28-day advice lookback.
    private static let archiveRetention: TimeInterval = 29 * 86_400

    init(scope: ResetScope) {
        self.scope = scope
    }

    func weeklyBonusForecast(at now: Date) -> ResetForecast.Result {
        let forecastScope = ResetForecast.Scope(
            providerID: scope.provider.rawValue,
            planID: scope.unrecognizedPlanKey ?? scope.plan.rawValue,
            accountID: resetEvidenceKey("forecast-account", scope.profile.key, scope.providerAccountKey ?? "")
        )
        let latestWeekly = samples.last { sample in
            sample.window == .weekly && (forecastActiveSince.map { sample.observedAt >= $0 } ?? true)
        }
        return (forecastHistory ?? ResetForecastHistory()).predict(scope: forecastScope, asOf: now, latestWeekly: latestWeekly)
    }

    mutating func beginForecastObservations(at date: Date) {
        forecastActiveSince = date
        lastCreditCheckAt = nil
    }

    func manualAvailableCredits(at now: Date) -> [ResetCredit] {
        credits.compactMap { row in
            guard row.credit.source == .manual, row.firstSeenAt <= now, row.confirmedUsedAt == nil,
                  row.credit.grantedAt.map({ $0 <= now }) ?? true,
                  !row.credit.expiry.hasPassed(at: now) else { return nil }
            return row.credit
        }
    }

    func history(at now: Date) -> [ResetHistoryEvent] {
        let deadlines = credits.compactMap { row -> ResetHistoryEvent? in
            guard let date = row.credit.expiry.date, date <= now, row.firstSeenAt <= now,
                  row.credit.source == .manual || row.firstSeenAt < date,
                  row.missingAt.map({ $0 >= date }) ?? true,
                  row.confirmedUsedAt.map({ $0 >= date }) ?? true else { return nil }
            // This establishes that a known deadline passed. Availability between reads is unknown.
            return ResetHistoryEvent(id: .deadline(row.credit.id), kind: .expiration, coverage: row.credit.coverage,
                                     from: date, through: date, recordedAt: max(date, row.firstSeenAt),
                                     source: .knownDeadline, creditID: row.credit.id)
        }
        return (events.filter { $0.recordedAt <= now } + deadlines).sorted { $0.through > $1.through }
    }

    func validUsageIntervals(for window: ResetWindow) -> [ResetUsageInterval] {
        let archived = (archivedUsage ?? []).filter { $0.window == window }.map(\.interval)
        let matching = samples.filter { $0.window == window }
        let detailed = zip(matching, matching.dropFirst()).compactMap { start, end -> ResetUsageInterval? in
            guard Self.continues(from: start, to: end) else { return nil }
            return ResetUsageInterval(start: start, end: end)
        }
        return (archived + detailed).filter { interval in
            !events.contains { Self.interrupts($0, window: window, from: interval.start.observedAt, through: interval.end.observedAt) }
        }
    }

    private static func continues(from start: ResetUsageSample, to end: ResetUsageSample) -> Bool {
        let duration = end.observedAt.timeIntervalSince(start.observedAt)
        return end.continuity == .continuous && duration > 0 && duration <= maximumSampleGap
            && end.leftPercent <= start.leftPercent && start.resetsAt == end.resetsAt
            && start.source == end.source && start.windowMinutes == end.windowMinutes
    }

    private static func interrupts(_ event: ResetHistoryEvent, window: ResetWindow, from: Date, through: Date) -> Bool {
        (event.kind == .confirmedUse || event.kind == .providerRefill)
            && (event.coverage == .unknown || event.coverage.windows.contains(window))
            && event.through > from && event.from <= through
    }

    @discardableResult
    mutating func observe(
        _ readings: [ResetWindowReading], at date: Date, source: ResetEvidenceSource,
        activeSince: Date, continuousWindows: Set<ResetWindow>, knownAt: Date? = nil
    ) -> Bool {
        let knownAt = knownAt ?? date
        var changed = false
        for reading in readings {
            let previous = samples.last { $0.window == reading.window }
            guard previous.map({ $0.observedAt < date }) ?? true else { continue }
            let continuity = continuity(of: reading, after: previous, at: date, source: source, activeSince: activeSince,
                                        uninterrupted: continuousWindows.contains(reading.window), knownAt: knownAt)
            let sample = ResetUsageSample(window: reading.window, observedAt: date, leftPercent: reading.leftPercent,
                                          windowMinutes: reading.windowMinutes, resetsAt: reading.resetsAt,
                                          source: source, continuity: continuity)
            samples.append(sample)
            if sample.window == .weekly {
                let prior = previous.flatMap { $0.observedAt >= activeSince ? $0 : nil }
                if forecastHistory == nil { forecastHistory = ResetForecastHistory() }
                forecastHistory?.observe(previous: prior, sample: sample, knownAt: knownAt)
            }
            observationsBeganAt = observationsBeganAt ?? date
            changed = true
        }
        return changed
    }

    private mutating func continuity(
        of reading: ResetWindowReading, after previous: ResetUsageSample?, at date: Date,
        source: ResetEvidenceSource, activeSince: Date, uninterrupted: Bool, knownAt: Date
    ) -> ResetSampleContinuity {
        guard let previous else { return .start }
        guard previous.observedAt >= activeSince,
              previous.source == source, previous.windowMinutes == reading.windowMinutes else { return .gap }
        let gap = !uninterrupted || date.timeIntervalSince(previous.observedAt) > Self.maximumSampleGap
        guard reading.leftPercent > previous.leftPercent else {
            if gap { return .gap }
            return previous.resetsAt == reading.resetsAt ? .continuous : .windowChanged
        }

        let crossesExpectedRenewal = !gap && previous.resetsAt <= date && reading.resetsAt > previous.resetsAt
        let expectedNext = previous.resetsAt.addingTimeInterval(Double(reading.windowMinutes) * 60)
        let fitsSchedule = abs(reading.resetsAt.timeIntervalSince(expectedNext)) <= 3600
        let scheduled = crossesExpectedRenewal && fitsSchedule
        events.append(ResetHistoryEvent(id: .recorded(UUID()), kind: scheduled ? .scheduledRenewal : .observedRefill,
                                         coverage: ResetCoverage(window: reading.window), from: previous.observedAt,
                                         through: date, recordedAt: knownAt,
                                         source: scheduled ? .scheduledWindow : source, creditID: nil))
        return gap ? .gap : .refill
    }

    mutating func observe(_ check: ResetCreditCheck, knownAt: Date? = nil) {
        guard let count = check.availableCount else { return }
        let date = check.checkedAt
        let knownAt = knownAt ?? date
        let visible = Set(check.details.map(\.id))
        if count == 0 || check.detailCompleteness == .complete {
            for index in credits.indices where credits[index].credit.source == .codexAppServer
                && credits[index].missingAt == nil && !visible.contains(credits[index].credit.id) {
                credits[index].missingAt = date
            }
        }
        for detail in check.details {
            if let index = credits.firstIndex(where: { $0.credit.id == detail.id }) {
                credits[index].credit = detail
                credits[index].missingAt = nil
            } else {
                credits.append(ResetTrackedCredit(credit: detail, firstSeenAt: date))
                if let prior = lastCreditCheckAt, let grant = detail.grantedAt, prior < grant, grant <= date {
                    recordCompetingEvent(ResetHistoryEvent(id: .recorded(UUID()), kind: .grant, coverage: detail.coverage,
                                                          from: grant, through: grant, recordedAt: knownAt,
                                                          source: .codexAppServer, creditID: detail.id))
                }
            }
        }
        creditObservationsBeganAt = creditObservationsBeganAt ?? date
        lastCreditCheckAt = date
    }

    @discardableResult
    mutating func recordGrant(
        id: UUID, coverage: ResetCoverage, expiry: ResetExpiry, grantedAt: Date, recordedAt: Date,
        confirmedDuplicateID: String? = nil
    ) throws -> ResetCredit {
        let credit = ResetCredit(id: id.uuidString, coverage: coverage, grantedAt: grantedAt, expiry: expiry, source: .manual)
        if let existing = credits.first(where: { $0.credit.id == credit.id }) {
            guard existing.credit == credit else { throw ResetHistoryError.invalidEvidence }
            return credit
        }
        if scope.provider == .claude, let matching = credits.last(where: { row in
            let existing = row.credit
            guard existing.source == .manual, existing.coverage == coverage,
                  let existingGrant = existing.grantedAt else { return false }
            let sameGrant = Self.sameEntryMinute(existingGrant, grantedAt)
            if let existingDeadline = existing.expiry.date, let deadline = expiry.date {
                return sameGrant || Self.sameEntryMinute(existingDeadline, deadline)
            }
            return sameGrant && (existing.expiry == expiry || existing.expiry == .unknown || expiry == .unknown)
        }), matching.credit.id != confirmedDuplicateID {
            throw ResetHistoryError.possibleDuplicateGrant(matching.credit)
        }
        credits.append(ResetTrackedCredit(credit: credit, firstSeenAt: recordedAt))
        recordCompetingEvent(ResetHistoryEvent(id: .recorded(id), kind: .grant, coverage: coverage, from: grantedAt,
                                              through: grantedAt, recordedAt: recordedAt, source: .manual,
                                              creditID: credit.id))
        return credit
    }

    private static func sameEntryMinute(_ first: Date, _ second: Date) -> Bool {
        floor(first.timeIntervalSince1970 / 60) == floor(second.timeIntervalSince1970 / 60)
    }

    mutating func correctClaudeGrantExpiry(_ credit: ResetCredit, to expiry: ResetExpiry) throws {
        guard scope.provider == .claude, credit.source == .manual,
              let grantedAt = credit.grantedAt, expiry.date.map({ $0 > grantedAt }) ?? true,
              let index = credits.firstIndex(where: { $0.credit == credit && $0.confirmedUsedAt == nil })
        else { throw ResetHistoryError.invalidEvidence }
        credits[index].credit = ResetCredit(id: credit.id, coverage: credit.coverage, grantedAt: grantedAt,
                                           expiry: expiry, source: .manual)
    }

    mutating func confirm(
        _ kind: ResetHistoryEvent.Kind, id: UUID, coverage: ResetCoverage,
        from: Date, through: Date, recordedAt: Date, creditID: String?, replacing observationID: ResetHistoryEvent.ID?
    ) throws {
        guard kind == .providerRefill || kind == .confirmedUse else { throw ResetHistoryError.invalidEvidence }
        if events.contains(where: { $0.id == .recorded(id) }) { return }
        let observationIndex = events.firstIndex { $0.id == observationID }
        if observationID != nil {
            guard let observationIndex, events[observationIndex].kind == .observedRefill,
                  from >= events[observationIndex].from, through <= events[observationIndex].through,
                  coverage == .unknown || events[observationIndex].coverage.windows.isSubset(of: coverage.windows)
            else { throw ResetHistoryError.invalidEvidence }
        }
        if let creditID {
            guard kind == .confirmedUse,
                  let index = credits.firstIndex(where: { $0.credit.id == creditID }),
                  credits[index].confirmedUsedAt == nil,
                  credits[index].credit.grantedAt.map({ $0 <= through }) ?? true,
                  !credits[index].credit.expiry.hasPassed(at: from) else { throw ResetHistoryError.invalidEvidence }
            credits[index].confirmedUsedAt = through
        }
        let previousEvent = observationIndex.map { events.remove(at: $0) }
        let event = ResetHistoryEvent(id: .recorded(id), kind: kind, coverage: coverage, from: from,
                                      through: through, recordedAt: recordedAt, source: .manual, creditID: creditID)
        archivedUsage?.removeAll {
            Self.interrupts(event, window: $0.window, from: $0.from, through: $0.through)
        }
        if let previousEvent, previousEvent.coverage.windows.contains(.weekly) {
            events.append(event)
            let classification: ResetForecastHistory.Classification = kind == .providerRefill
                ? .confirmedAutomaticBonus : .excluded
            forecastHistory?.classify(previousEvent: previousEvent, as: classification, knownAt: recordedAt)
        } else {
            recordCompetingEvent(event)
        }
    }

    private mutating func recordCompetingEvent(_ event: ResetHistoryEvent) {
        events.append(event)
        if event.coverage == .unknown || event.coverage.windows.contains(.weekly) {
            if forecastHistory == nil { forecastHistory = ResetForecastHistory() }
            forecastHistory?.recordCompetingEvent(event, knownAt: event.recordedAt)
        }
    }

    var confirmedUsedCreditIDs: Set<String> {
        Set(credits.filter { $0.confirmedUsedAt != nil }.map { $0.credit.id })
    }

    mutating func trim(before cutoff: Date, now: Date? = nil) {
        samples = samples.filter { $0.observedAt >= cutoff }
        let archiveCutoff = max(cutoff, (now ?? samples.last?.observedAt ?? cutoff).addingTimeInterval(-Self.archiveRetention))
        archivedUsage?.removeAll { $0.from < archiveCutoff }
        // Compact in batches so an uninterrupted run can supply a full interval.
        if samples.count > 768 { limitSamples(to: 576, archiveAfter: archiveCutoff) }
        events = Array(events.filter { $0.through >= cutoff }.sorted { $0.through < $1.through }.suffix(128))
        credits = Array(credits.filter {
            $0.confirmedUsedAt.map { $0 >= cutoff } ?? $0.missingAt.map { $0 >= cutoff }
                ?? $0.credit.expiry.date.map { $0 >= cutoff } ?? true
        }.suffix(64))
    }

    mutating func limitSamples(to limit: Int, archiveAfter cutoff: Date) {
        let removeCount = samples.count - limit
        guard removeCount > 0 else { return }
        let older = samples.prefix(removeCount)
        var archive = Dictionary((archivedUsage ?? []).filter { $0.from >= cutoff }.map {
            (ArchiveKey(window: $0.window, bucket: Self.archiveBucket(for: $0.from)), $0)
        }, uniquingKeysWith: { first, _ in first })
        for window in ResetWindow.allCases {
            let readings = older.filter { $0.window == window && $0.observedAt >= cutoff }
            var first = 0
            for index in readings.indices.dropFirst() {
                let previous = readings[index - 1]
                let current = readings[index]
                let bucket = Self.archiveBucket(for: current.observedAt)
                guard Self.continues(from: previous, to: current),
                      Self.archiveBucket(for: previous.observedAt) == bucket,
                      !events.contains(where: {
                          Self.interrupts($0, window: window, from: previous.observedAt, through: current.observedAt)
                      }) else {
                    first = index
                    continue
                }
                while current.observedAt.timeIntervalSince(readings[first].observedAt) > Self.maximumSampleGap {
                    first += 1
                }
                let candidate = ArchivedUsage(start: readings[first], end: current)
                let key = ArchiveKey(window: window, bucket: bucket)
                if archive[key].map({ Self.prefers(candidate, to: $0, in: bucket) }) ?? true {
                    archive[key] = candidate
                }
            }
        }
        archivedUsage = archive.values.sorted {
            $0.from == $1.from ? $0.window.rawValue < $1.window.rawValue : $0.from < $1.from
        }
        samples.removeFirst(removeCount)
    }

    private static func archiveBucket(for date: Date) -> Double {
        floor(date.timeIntervalSince1970 / archiveBucketLength)
    }

    private static func prefers(_ candidate: ArchivedUsage, to existing: ArchivedUsage, in bucket: Double) -> Bool {
        let duration = candidate.through.timeIntervalSince(candidate.from)
        let existingDuration = existing.through.timeIntervalSince(existing.from)
        if duration != existingDuration { return duration > existingDuration }
        let center = (bucket + 0.5) * archiveBucketLength
        let candidateMidpoint = candidate.from.timeIntervalSince1970 + duration / 2
        let existingMidpoint = existing.from.timeIntervalSince1970 + existingDuration / 2
        return abs(candidateMidpoint - center) < abs(existingMidpoint - center)
    }
}

enum ResetHistoryError: Error {
    case scopeChanged
    case invalidEvidence
    case possibleDuplicateGrant(ResetCredit)
    case untrustedStore
    case unsupportedStoreVersion
    case storeLimitExceeded
}
