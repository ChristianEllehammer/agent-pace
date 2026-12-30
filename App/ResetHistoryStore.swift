import Darwin
import Foundation

struct ResetAccountEvidence: Sendable {
    let activeScope: ResetScope?
    let histories: [ResetHistory]
    let providerCredits: ResetCreditAvailability

    var activeHistory: ResetHistory? { histories.first { $0.scope == activeScope } }

    func providerCreditDetails(at now: Date) -> [ResetCredit] {
        guard case .current(let check) = providerCredits, check.isFresh(at: now) else { return [] }
        let used = activeHistory?.confirmedUsedCreditIDs ?? []
        return check.availableDetails(at: now).filter { !used.contains($0.id) }
    }

    func manualCredits(at now: Date) -> [ResetCredit] {
        activeHistory?.manualAvailableCredits(at: now) ?? []
    }

    func providerExpiry(at now: Date) -> ResetCreditExpirySummary {
        guard case .current(let check) = providerCredits, check.isFresh(at: now),
              let count = check.availableCount else { return .unavailable }
        let remainingDetails = providerCreditDetails(at: now)
        if let nearest = remainingDetails.compactMap(\.expiry.date).min() { return .nearestKnown(nearest) }
        if count == 0 { return .noneAvailable }
        guard check.detailCompleteness == .complete else { return .unknown }
        if remainingDetails.isEmpty { return .noneAvailable }
        return remainingDetails.allSatisfy { $0.expiry == .none } ? .noExpiry : .unknown
    }
}

/// A separate, owner-only macOS ledger. Both the app and its sync helper may open it.
struct ResetHistoryStore: Sendable {
    private struct Ledger: Codable {
        var version = 1
        var profiles: [Profile] = []
    }

    private struct Profile: Codable, Equatable {
        let key: ResetProfileKey
        var active: ResetScope?
        var activeSince: Date?
        var histories: [ResetHistory] = []
        var codexCheck: ResetCreditCheck?
        var lastAttemptAt: Date?
        var lastObservationAt: Date?
        var continuousWindows: Set<ResetWindow> = []
        var touchedAt: Date

        mutating func activate(_ scope: ResetScope?, at now: Date) {
            guard active != scope else { return }
            active = scope
            activeSince = now
            continuousWindows.removeAll()
            if let scope, let index = histories.firstIndex(where: { $0.scope == scope }) {
                histories[index].beginForecastObservations(at: now)
            }
        }

        mutating func editHistory<T>(_ scope: ResetScope, _ edit: (inout ResetHistory) throws -> T) rethrows -> T {
            let existing = histories.firstIndex { $0.scope == scope }.map { histories.remove(at: $0) }
            var history = existing ?? ResetHistory(scope: scope)
            let result = try edit(&history)
            histories.append(history)
            return result
        }
    }

    static let shared = ResetHistoryStore(directory: {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support")
        return support.appendingPathComponent(AppVariant.supportDirectoryName, isDirectory: true)
            .appendingPathComponent("ResetHistory", isDirectory: true)
    }())

    private let directory: URL
    private var file: URL { directory.appendingPathComponent("ledger.json") }
    private static let maximumBytes = 12 * 1024 * 1024
    private static let retention: TimeInterval = 45 * 86_400
    private static let codexPollInterval: TimeInterval = 3 * 60
    private static let codexForcedPollInterval: TimeInterval = 30

    init(directory: URL) {
        self.directory = directory
    }

    /// The latest verified observation that supersedes a two-window reading for this profile.
    /// Failed checks can clear the active identity without changing what was previously observed.
    func codexFullQuotaCutoff(for key: ResetProfileKey) throws -> Date? {
        guard key.provider == .codex else { return nil }
        let profile = try withLock { try load().profiles.first { $0.key == key } }
        guard let profile, let lastVerified = profile.lastObservationAt else { return nil }
        return profile.histories.compactMap { history -> Date? in
            guard history.scope.providerAccountKey != nil,
                  let expected = ResetAdvice.expectedWindows(for: history.scope), expected.count == 1,
                  let window = expected.first else { return nil }
            let observations = Dictionary(grouping: history.samples.filter {
                $0.source == .codexAppServer && $0.observedAt <= lastVerified
            }, by: \.observedAt)
            return observations.filter { Set($0.value.map(\.window)) == [window] }.keys.max()
        }.max()
    }

    func evidence(for account: ProviderAccount, credentialUseAllowed: Bool, at now: Date = Date()) throws -> ResetAccountEvidence? {
        guard let key = ResetProfileKey(account: account) else { return nil }
        let profile = try withLock { try load().profiles.first { $0.key == key } }
        let scope: ResetScope?
        if key.provider == .codex {
            scope = profile?.active.flatMap { $0.providerAccountKey == nil ? nil : $0 }
        } else {
            scope = profile?.active ?? ResetScope(profile: key, providerAccountKey: nil, plan: .unknown)
        }
        let availability: ResetCreditAvailability
        if key.provider == .claude || (!account.isDefault && account.expandedConfigDirectoryURL == nil) {
            availability = .manualOnly
        } else if !credentialUseAllowed {
            availability = .credentialAccessDisabled
        } else if let storedCheck = profile?.codexCheck {
            let check = scope == nil ? storedCheck.countOnly : storedCheck
            if check.availableCount == nil {
                availability = .unavailable(checkedAt: check.checkedAt)
            } else {
                availability = check.isFresh(at: now) ? .current(check) : .stale(check)
            }
        } else {
            availability = .unchecked
        }
        let histories = (profile?.histories ?? []).filter { history in
            guard key.provider == .codex else { return true }
            guard let login = scope?.providerAccountKey else { return false }
            return history.scope.providerAccountKey == login
        }
        return ResetAccountEvidence(activeScope: scope, histories: histories, providerCredits: availability)
    }

    /// Set the plan reported by the user. A new login in the same Claude config can be tracked separately.
    func configureClaudeAccount(_ account: ProviderAccount, plan: ResetPlan, newLogin: Bool = false,
                               at now: Date = Date(), expectedScope: ResetScope? = nil) throws -> ResetScope {
        guard let key = ResetProfileKey(account: account), key.provider == .claude else {
            throw ResetHistoryError.invalidEvidence
        }
        return try update(key, at: now) { profile in
            if let expectedScope { try Self.validateActive(scope: expectedScope, in: profile) }
            guard profile.activeSince.map({ $0 <= now }) ?? true,
                  profile.lastObservationAt.map({ $0 <= now }) ?? true else { throw ResetHistoryError.invalidEvidence }
            let identity = newLogin ? UUID().uuidString : profile.active?.providerAccountKey
            let scope = ResetScope(profile: key, providerAccountKey: identity, plan: plan)
            profile.activate(scope, at: now)
            return scope
        }
    }

    func recordManualGrant(in scope: ResetScope, id: UUID, coverage: ResetCoverage, expiry: ResetExpiry,
                           grantedAt: Date, now: Date = Date(), confirmedDuplicateID: String? = nil) throws -> ResetCredit {
        guard grantedAt <= now, expiry.date.map({ $0 > grantedAt }) ?? true else {
            throw ResetHistoryError.invalidEvidence
        }
        return try update(scope.profile, at: now) { profile in
            try Self.validateActive(scope: scope, in: profile)
            let knownAt = max(now, profile.touchedAt)
            return try profile.editHistory(scope) {
                try $0.recordGrant(id: id, coverage: coverage, expiry: expiry, grantedAt: grantedAt, recordedAt: knownAt,
                                   confirmedDuplicateID: confirmedDuplicateID)
            }
        }
    }

    func correctClaudeGrantExpiry(in scope: ResetScope, credit: ResetCredit, to expiry: ResetExpiry,
                                  now: Date = Date()) throws {
        try update(scope.profile, at: now) { profile in
            try Self.validateActive(scope: scope, in: profile)
            try profile.editHistory(scope) { try $0.correctClaudeGrantExpiry(credit, to: expiry) }
        }
    }

    /// Confirmation is a local annotation. Pass the observation ID to classify a detected refill in place.
    func confirm(in scope: ResetScope, kind: ResetHistoryEvent.Kind, id: UUID, coverage: ResetCoverage,
                 from: Date, through: Date, creditID: String? = nil, observationID: ResetHistoryEvent.ID? = nil,
                 now: Date = Date()) throws {
        guard from <= through, through <= now else { throw ResetHistoryError.invalidEvidence }
        try update(scope.profile, at: now) { profile in
            try Self.validateActive(scope: scope, in: profile)
            let knownAt = max(now, profile.touchedAt)
            try profile.editHistory(scope) {
                try $0.confirm(kind, id: id, coverage: coverage, from: from, through: through, recordedAt: knownAt,
                               creditID: creditID, replacing: observationID)
            }
        }
    }

    private static func validateActive(scope: ResetScope, in profile: Profile) throws {
        let active = profile.active ?? ResetScope(profile: profile.key, providerAccountKey: nil, plan: .unknown)
        guard scope == active, profile.key.provider != .codex || active.providerAccountKey != nil else { throw ResetHistoryError.scopeChanged }
    }

    typealias CodexRead = @Sendable (ProviderAccount, Date) async -> ResetCodexReader.Reading?

    func recordAfterQuotaRefresh(
        _ result: ProviderFetchResult, for account: ProviderAccount, preferences: FetchPreferences,
        at now: Date, force: Bool,
        readCodex: CodexRead = { account, date in await ResetCodexReader.read(account: account, at: date) }
    ) async throws {
        if result.source == .codexAppServer { return }
        if account.provider == .codex {
            try await refreshCodexIfNeeded(account: account, preferences: preferences, at: now, force: force, read: readCodex)
        } else if account.provider == .claude {
            try recordClaude(result, for: account, at: now)
        }
    }

    // The throttle is shared across the app and LaunchAgent, including quota-cache hits.
    @discardableResult
    func refreshCodexIfNeeded(
        account: ProviderAccount, preferences: FetchPreferences, at now: Date, force: Bool,
        read: CodexRead
    ) async throws -> Bool {
        guard !AppVariant.isDev, preferences.credentialUseAllowed,
              account.isDefault || account.expandedConfigDirectoryURL != nil,
              let key = ResetProfileKey(account: account), key.provider == .codex else { return false }
        let interval = force ? Self.codexForcedPollInterval : Self.codexPollInterval
        let claimed = try update(key, at: now) { profile in
            guard profile.lastAttemptAt.map({ now.timeIntervalSince($0) >= interval }) ?? true else { return false }
            profile.lastAttemptAt = now
            return true
        }
        guard claimed else { return false }
        let reading = await read(account, now)
        try recordCodex(reading, for: key, at: now)
        return true
    }

    func recordCodex(_ reading: ResetCodexReader.Reading?, for key: ResetProfileKey, at now: Date) throws {
        guard key.provider == .codex else { throw ResetHistoryError.invalidEvidence }
        if let reading, reading.scope.profile != key || reading.credits.checkedAt != now {
            throw ResetHistoryError.invalidEvidence
        }
        try update(key, at: now) { profile in
            guard profile.codexCheck.map({ $0.checkedAt < now }) ?? true else { return }
            profile.lastAttemptAt = max(profile.lastAttemptAt ?? now, now)
            guard let reading, reading.scope.providerAccountKey != nil else {
                profile.codexCheck = reading?.credits.countOnly ?? .unavailable(at: now)
                profile.activate(nil, at: now)
                return
            }
            profile.codexCheck = reading.credits
            profile.activate(reading.scope, at: now)
            let continuousWindows = profile.continuousWindows
            let activeSince = profile.activeSince ?? now
            let readings = reading.quotaReadings
            let knownAt = max(now, profile.touchedAt)
            let observed = profile.editHistory(reading.scope) { history in
                history.observe(reading.credits, knownAt: knownAt)
                return history.observe(readings, at: now, source: .codexAppServer,
                                       activeSince: activeSince, continuousWindows: continuousWindows, knownAt: knownAt)
            }
            profile.continuousWindows = Set(readings.map(\.window))
            if observed { profile.lastObservationAt = now }
        }
    }

    func recordClaude(_ result: ProviderFetchResult, for account: ProviderAccount, at now: Date) throws {
        guard let key = ResetProfileKey(account: account), key.provider == .claude,
              result.provider == account.provider, result.accountID == account.id else { return }
        let source: ResetEvidenceSource
        switch result.source {
        case .claudeCodeUsage: source = .claudeCode
        case .claudeOAuthAPI: source = .claudeOAuth
        case .claudeLocalCache where result.note == nil: source = .claudeStatusLine
        default: return
        }
        let partial = result.claudePartialQuota.flatMap { $0.profile == key ? $0 : nil }
        guard let date = result.quota?.updatedAt ?? partial?.observedAt,
              (0...600).contains(now.timeIntervalSince(date)) else { return }
        let pairs: [(ResetWindow, QuotaWindowMetrics?)] = [
            (.session, result.quota?.session ?? partial?.session), (.weekly, result.quota?.weekly ?? partial?.weekly),
        ]
        let readings = pairs.compactMap { window, value -> ResetWindowReading? in
            guard let metric = value, metric.resetsAt.map({ $0 > now }) ?? true else { return nil }
            return ResetWindowReading(window: window, leftPercent: metric.leftPercent, windowMinutes: metric.windowMinutes,
                                      resetsAt: metric.resetsAt, observedAt: date)
        }
        guard !readings.isEmpty else { return }
        try update(key, at: now) { profile in
            guard profile.lastObservationAt.map({ $0 < date }) ?? true,
                  profile.activeSince.map({ $0 <= date }) ?? true else { return }
            let scope = profile.active ?? ResetScope(profile: key, providerAccountKey: nil, plan: .unknown)
            profile.activate(scope, at: date)
            let continuousWindows = profile.continuousWindows
            let activeSince = profile.activeSince ?? date
            let knownAt = max(now, profile.touchedAt)
            profile.editHistory(scope) {
                _ = $0.observe(readings, at: date, source: source, activeSince: activeSince,
                               continuousWindows: continuousWindows, knownAt: knownAt)
            }
            profile.continuousWindows = Set(readings.map(\.window))
            profile.lastObservationAt = date
        }
    }

    private func update<T>(_ key: ResetProfileKey, at now: Date, _ edit: (inout Profile) throws -> T) throws -> T {
        try withLock {
            var ledger = try load()
            let index = ledger.profiles.firstIndex { $0.key == key }
            let previous = index.map { ledger.profiles[$0] } ?? Profile(key: key, touchedAt: now)
            var profile = previous
            let result = try edit(&profile)
            guard profile != previous else { return result }
            profile.touchedAt = max(profile.touchedAt, now)
            let cutoff = now.addingTimeInterval(-Self.retention)
            for historyIndex in profile.histories.indices { profile.histories[historyIndex].trim(before: cutoff, now: now) }
            if let active = profile.active, let activeIndex = profile.histories.firstIndex(where: { $0.scope == active }) {
                profile.histories.append(profile.histories.remove(at: activeIndex))
            }
            profile.histories = Array(profile.histories.suffix(4))
            if let index { ledger.profiles.remove(at: index) }
            ledger.profiles.append(profile)
            ledger.profiles = Array(ledger.profiles.filter { $0.touchedAt >= cutoff }.suffix(16))
            let encoder = JSONEncoder()
            var data = try encoder.encode(ledger)
            if data.count > Self.maximumBytes {
                // Preserve the rolling forecast and recent records under the existing file cap.
                for profileIndex in ledger.profiles.indices {
                    for historyIndex in ledger.profiles[profileIndex].histories.indices {
                        ledger.profiles[profileIndex].histories[historyIndex].limitSamples(to: 384, archiveAfter: now.addingTimeInterval(-29 * 86_400))
                    }
                }
                data = try encoder.encode(ledger)
            }
            if data.count > Self.maximumBytes {
                // Inactive scopes are already ordered oldest first, with the active scope last.
                for index in ledger.profiles.indices {
                    ledger.profiles[index].histories = Array(ledger.profiles[index].histories.suffix(2))
                }
                data = try encoder.encode(ledger)
            }
            guard data.count <= Self.maximumBytes else { throw ResetHistoryError.storeLimitExceeded }
            try SecureFile.writeAtomic(data, to: file, excludeFromBackup: true)
            return result
        }
    }

    private func load() throws -> Ledger {
        var info = stat()
        if lstat(file.path, &info) == -1 {
            guard errno == ENOENT else { throw ResetHistoryError.untrustedStore }
            return Ledger()
        }
        guard (info.st_mode & S_IFMT) == S_IFREG,
              let stored = SecureFile.read(at: file, maxBytes: Self.maximumBytes, policy: .ownerOnlyFile) else {
            throw ResetHistoryError.untrustedStore
        }
        let ledger = try JSONDecoder().decode(Ledger.self, from: stored.data)
        guard ledger.version == 1 else { throw ResetHistoryError.unsupportedStoreVersion }
        return ledger
    }

    private func withLock<T>(_ body: () throws -> T) throws -> T {
        try SecureFile.ensureSecureDirectory(directory)
        let lock = directory.appendingPathComponent("ledger.lock")
        let fd = open(lock.path, O_RDWR | O_CREAT | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK, mode_t(0o600))
        guard fd >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        defer { close(fd) }
        var info = stat()
        guard fstat(fd, &info) == 0, (info.st_mode & S_IFMT) == S_IFREG,
              info.st_uid == getuid(), (info.st_mode & 0o077) == 0 else { throw ResetHistoryError.untrustedStore }
        while flock(fd, LOCK_EX) != 0 {
            if errno == EINTR { continue }
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
        defer { _ = flock(fd, LOCK_UN) }
        return try body()
    }
}
