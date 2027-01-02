import Foundation
import LocalAuthentication
import OSLog
import Security

// MARK: - Provider Data Source Attribution

public enum ProviderDataSource: String, Codable, Sendable {
    case codexAppServer = "codex app-server"
    case codexSessionLog = "codex session log"
    case antigravityCLI = "agy usage"
    case claudeOAuthAPI = "Claude OAuth API"
    case claudeLocalCache = "Claude local cache"
    case claudeCodeUsage = "Claude Code usage"
    case copilotAPI = "GitHub Copilot API"
    case openRouterAPI = "OpenRouter API"
    case manualEntry = "In-app usage"
    case localDropIn = "Local JSON hook"
    case cached = "Recent snapshot"
    case unavailable = "Unavailable"

    public var isStandalone: Bool {
        self != .unavailable && self != .cached
    }
}

/// A macOS observation whose sibling window was unavailable.
struct ProviderPartialQuota: Sendable {
    let profile: ResetProfileKey
    let session: QuotaWindowMetrics?
    let weekly: QuotaWindowMetrics?
    let observedAt: Date
    let source: ProviderDataSource
}

typealias CodexPartialQuota = ProviderPartialQuota

struct CodexQuotaHistoryCheck: Sendable {
    var cutoff: Date?
    var readFailed = false

    static func read(for profile: ResetProfileKey, store: ResetHistoryStore?) -> Self {
        do {
            return Self(cutoff: try store?.codexFullQuotaCutoff(for: profile))
        } catch {
            return Self(readFailed: true)
        }
    }

    mutating func combine(_ latest: Self) {
        cutoff = [cutoff, latest.cutoff].compactMap { $0 }.max()
        readFailed = readFailed || latest.readFailed
    }
}

public struct ProviderFetchResult: Sendable {
    public let provider: TrackedProvider
    public let accountID: String
    public let accountLabel: String?
    public let quota: ProviderQuota?
    public let source: ProviderDataSource
    public let elapsedMs: Double
    public let note: String?
    fileprivate(set) var codexPartialQuota: CodexPartialQuota?
    fileprivate(set) var claudePartialQuota: ProviderPartialQuota?
    fileprivate(set) var codexFullQuotaCutoff: Date?
    fileprivate(set) var codexHistoryReadFailed = false
    fileprivate(set) var verifiedCodexServerProfile: ResetProfileKey?

    public init(
        provider: TrackedProvider,
        accountID: String? = nil,
        accountLabel: String? = nil,
        quota: ProviderQuota?,
        source: ProviderDataSource,
        elapsedMs: Double,
        note: String?
    ) {
        self.provider = provider
        self.accountID = accountID ?? provider.rawValue
        self.accountLabel = accountLabel
        self.quota = quota
        self.source = source
        self.elapsedMs = elapsedMs
        self.note = note
    }

    public var displayTitle: String {
        guard accountID != provider.rawValue, let accountLabel, !accountLabel.isEmpty else {
            return provider.displayName
        }
        return "\(provider.displayName) · \(accountLabel)"
    }
}

public struct FetchPreferences: Sendable {
    public var allowClaudeKeychainOAuth: Bool
    public var disableKeychainAccess: Bool

    public init(
        allowClaudeKeychainOAuth: Bool = false,
        disableKeychainAccess: Bool = false
    ) {
        self.allowClaudeKeychainOAuth = allowClaudeKeychainOAuth
        self.disableKeychainAccess = disableKeychainAccess
    }

    public var credentialUseAllowed: Bool {
        !disableKeychainAccess
    }

    public var effectiveClaudeOAuth: Bool {
        credentialUseAllowed && allowClaudeKeychainOAuth
    }

    public static func loadFromDefaults() -> FetchPreferences {
        let d = UserDefaults.standard
        let defaults = FetchPreferences()
        let claude = d.object(forKey: "allowClaudeKeychainOAuth") as? Bool ?? defaults.allowClaudeKeychainOAuth
        let disableKC = d.object(forKey: "disableKeychainAccess") as? Bool ?? defaults.disableKeychainAccess
        return FetchPreferences(
            allowClaudeKeychainOAuth: claude,
            disableKeychainAccess: disableKC
        )
    }

    public func saveToDefaults() {
        let d = UserDefaults.standard
        d.set(allowClaudeKeychainOAuth, forKey: "allowClaudeKeychainOAuth")
        d.set(disableKeychainAccess, forKey: "disableKeychainAccess")
    }
}

// MARK: - Provider Connections (Keychain Credentials & In-App Usage)

/// In-app connection mode for each provider, used by both fetching and Settings UI.
public enum ProviderConnectionStyle: Sendable, Equatable {
    /// One-click browser sign-in (OpenRouter OAuth PKCE), with an API-key fallback.
    case openRouterSignIn
    /// Existing first-party CLI / local login with setup instructions.
    case firstPartyCLI
    /// No personal usage API yet: edit session/weekly values with native controls.
    case inAppUsage
}

public extension TrackedProvider {
    var connectionStyle: ProviderConnectionStyle {
        switch rawValue {
        case "openrouter": return .openRouterSignIn
        case "gemini", "cursor", "windsurf": return .inAppUsage
        case "codex", "claude", "antigravity", "copilot": return .firstPartyCLI
        default: return .firstPartyCLI
        }
    }

    var usesInAppConnection: Bool {
        connectionStyle != .firstPartyCLI
    }

    var inAppConnectTitle: String {
        switch connectionStyle {
        case .openRouterSignIn: return "Connect \(displayName)"
        case .inAppUsage: return "Set usage"
        case .firstPartyCLI: return "Check again"
        }
    }
}

/// Tokens live only in the macOS Keychain, keyed by provider + opaque account ID.
/// No credential is ever written to UserDefaults, snapshots, or provider JSON files.
public enum ProviderCredentialStore {
    private static let service = "com.christian.agentpace\(AppVariant.idSuffix).provider-credentials"

    private static func key(for account: ProviderAccount) -> String {
        "\(account.provider.rawValue):\(account.id)"
    }

    private static func baseQuery(for account: ProviderAccount) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key(for: account),
        ]
    }

    public static func token(for account: ProviderAccount) -> String? {
        guard !AppVariant.isDev else { return nil }
        var query = baseQuery(for: account)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data,
              let token = String(data: data, encoding: .utf8)?
                .trimmingCharacters(in: .whitespacesAndNewlines),
              !token.isEmpty else {
            return nil
        }
        return token
    }

    public static func hasToken(for account: ProviderAccount) -> Bool {
        token(for: account) != nil
    }

    @discardableResult
    public static func saveToken(_ token: String, for account: ProviderAccount) -> Bool {
        guard !AppVariant.isDev else { return false }
        let trimmed = token.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let data = trimmed.data(using: .utf8) else { return false }
        let query = baseQuery(for: account)
        let attributes: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlock,
        ]
        let updateStatus = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
        if updateStatus == errSecSuccess { return true }
        guard updateStatus == errSecItemNotFound else { return false }
        var addQuery = query
        addQuery.merge(attributes) { _, new in new }
        return SecItemAdd(addQuery as CFDictionary, nil) == errSecSuccess
    }

    public static func deleteToken(for account: ProviderAccount) {
        guard !AppVariant.isDev else { return }
        SecItemDelete(baseQuery(for: account) as CFDictionary)
    }
}

/// In-app usage values for providers without a personal usage API, stored in UserDefaults.
public struct InAppUsageEntry: Codable, Sendable, Equatable {
    public var sessionLeft: Double
    public var sessionResetsAt: Date
    public var weeklyLeft: Double
    public var weeklyResetsAt: Date
    public var updatedAt: Date

    public init(
        sessionLeft: Double,
        sessionResetsAt: Date,
        weeklyLeft: Double,
        weeklyResetsAt: Date,
        updatedAt: Date = Date()
    ) {
        self.sessionLeft = max(0, min(100, sessionLeft))
        self.weeklyLeft = max(0, min(100, weeklyLeft))
        self.sessionResetsAt = sessionResetsAt
        self.weeklyResetsAt = weeklyResetsAt
        self.updatedAt = updatedAt
    }
}

public enum InAppUsageStore {
    public static let defaultsKey = "agentpace.inAppUsage.v1"
    private static let lock = NSLock()

    public static func loadAll() -> [String: InAppUsageEntry] {
        lock.lock(); defer { lock.unlock() }
        guard let data = UserDefaults.standard.data(forKey: defaultsKey),
              let decoded = try? JSONDecoder().decode([String: InAppUsageEntry].self, from: data) else {
            return [:]
        }
        return decoded
    }

    public static func entry(for accountID: String) -> InAppUsageEntry? {
        loadAll()[accountID]
    }

    public static func save(_ entry: InAppUsageEntry, for accountID: String) {
        lock.lock(); defer { lock.unlock() }
        var all = (UserDefaults.standard.data(forKey: defaultsKey)
            .flatMap { try? JSONDecoder().decode([String: InAppUsageEntry].self, from: $0) }) ?? [:]
        all[accountID] = entry
        if let data = try? JSONEncoder().encode(all) {
            UserDefaults.standard.set(data, forKey: defaultsKey)
        }
    }

    public static func clear(for accountID: String) {
        lock.lock(); defer { lock.unlock() }
        var all = (UserDefaults.standard.data(forKey: defaultsKey)
            .flatMap { try? JSONDecoder().decode([String: InAppUsageEntry].self, from: $0) }) ?? [:]
        all.removeValue(forKey: accountID)
        if let data = try? JSONEncoder().encode(all) {
            UserDefaults.standard.set(data, forKey: defaultsKey)
        }
    }
}

// MARK: - Hardened Binary Resolution & Subprocess Execution (No Shell, Ownership Checked)

enum SecureSubprocess {
    private static let trustedDirectories: [String] = [
        "/opt/homebrew/bin",
        "/usr/local/bin",
        "/usr/bin",
        (NSHomeDirectory() as NSString).appendingPathComponent(".local/bin"),
    ]

    /// Resolves a CLI binary strictly within trusted directories, rejecting world-writable paths.
    static func resolveTrustedBinary(_ name: String) -> URL? {
        guard !name.contains("/"), !name.contains(".."), !name.isEmpty else { return nil }
        let fm = FileManager.default
        let myUID = getuid()

        for dir in trustedDirectories {
            let candidate = (dir as NSString).appendingPathComponent(name)
            guard fm.isExecutableFile(atPath: candidate) else { continue }
            let resolved = URL(fileURLWithPath: candidate).resolvingSymlinksInPath()
            var st = stat()
            guard stat(resolved.path, &st) == 0 else { continue }
            let isRegularFile = (st.st_mode & S_IFMT) == S_IFREG
            let isGroupOrWorldWritable = (st.st_mode & (S_IWGRP | S_IWOTH)) != 0
            let isTrustedOwner = (st.st_uid == 0 || st.st_uid == myUID)
            let isExecutable = (st.st_mode & (S_IXUSR | S_IXGRP | S_IXOTH)) != 0

            // Verify every ancestor directory of the resolved binary is trusted and not world-writable.
            var ancestorsSafe = true
            var cursor = resolved.deletingLastPathComponent()
            while true {
                var dirSt = stat()
                guard lstat(cursor.path, &dirSt) == 0,
                      (dirSt.st_mode & S_IFMT) == S_IFDIR,
                      (dirSt.st_mode & S_IWOTH) == 0,
                      (dirSt.st_uid == 0 || dirSt.st_uid == myUID),
                      !(dirSt.st_uid == 0 && (dirSt.st_mode & S_IWGRP) != 0) else {
                    ancestorsSafe = false
                    break
                }
                let parent = cursor.deletingLastPathComponent()
                if parent.path == cursor.path { break }
                cursor = parent
            }

            if isRegularFile && isExecutable && !isGroupOrWorldWritable && isTrustedOwner && ancestorsSafe {
                return resolved
            }
        }
        return nil
    }

    /// Minimal environment preventing DYLD / LD / shell injection.
    static var sanitizedEnvironment: [String: String] {
        [
            "PATH": "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin",
            "HOME": NSHomeDirectory(),
            "USER": NSUserName(),
            "LANG": "en_US.UTF-8",
            "NO_COLOR": "1",
        ]
    }

    /// Executes a trusted binary directly (never via /bin/sh) with strict timeout and output cap.
    static func run(
        binary: URL,
        arguments: [String],
        stdinData: Data? = nil,
        timeoutSeconds: TimeInterval = 6.0,
        maxOutputBytes: Int = 262_144,
        environmentOverrides: [String: String] = [:],
        stopWhenLineMatches: (@Sendable (String) -> Bool)? = nil
    ) -> Data? {
        let proc = Process()
        proc.executableURL = binary
        proc.arguments = arguments
        var env = sanitizedEnvironment
        for (key, value) in environmentOverrides { env[key] = value }
        proc.environment = env
        proc.currentDirectoryURL = URL(fileURLWithPath: "/", isDirectory: true)

        let outPipe = Pipe()
        proc.standardOutput = outPipe
        // Discard stderr: an undrained Pipe buffer can block the child and cause spurious timeouts.
        proc.standardError = FileHandle.nullDevice

        var inPipe: Pipe?
        if stdinData != nil {
            let p = Pipe()
            proc.standardInput = p
            inPipe = p
        } else {
            proc.standardInput = FileHandle.nullDevice
        }

        do {
            try proc.run()
        } catch {
            return nil
        }

        if let stdinData, let inPipe {
            try? inPipe.fileHandleForWriting.write(contentsOf: stdinData)
            if stopWhenLineMatches == nil {
                try? inPipe.fileHandleForWriting.close()
            }
        }

        let lock = NSLock()
        var buffer = Data()
        var signaled = false
        var terminateRequested = false
        var outputOverflowed = false
        let doneSem = DispatchSemaphore(value: 0)

        outPipe.fileHandleForReading.readabilityHandler = { handle in
            let chunk = handle.availableData
            if chunk.isEmpty {
                handle.readabilityHandler = nil
                lock.lock()
                let shouldSignal = !signaled
                if shouldSignal { signaled = true }
                lock.unlock()
                if shouldSignal { doneSem.signal() }
                return
            }

            var shouldTerminate = false
            var shouldSignal = false
            lock.lock()
            if !signaled {
                let remaining = max(0, maxOutputBytes - buffer.count)
                if remaining > 0 {
                    buffer.append(chunk.prefix(remaining))
                }
                let overflowed = buffer.count >= maxOutputBytes
                if overflowed {
                    outputOverflowed = true
                    signaled = true
                    terminateRequested = true
                    shouldTerminate = true
                    shouldSignal = true
                } else if let matcher = stopWhenLineMatches {
                    let text = String(decoding: buffer, as: UTF8.self)
                    for line in text.split(separator: "\n") where matcher(String(line)) {
                        signaled = true
                        terminateRequested = true
                        shouldTerminate = true
                        shouldSignal = true
                        break
                    }
                }
            }
            lock.unlock()

            if shouldSignal {
                handle.readabilityHandler = nil
                if shouldTerminate && proc.isRunning {
                    proc.terminate()
                }
                doneSem.signal()
            }
        }

        let waitResult = doneSem.wait(timeout: .now() + timeoutSeconds)
        outPipe.fileHandleForReading.readabilityHandler = nil

        if let inPipe {
            try? inPipe.fileHandleForWriting.close()
        }

        lock.lock()
        let wasTerminated = terminateRequested
        lock.unlock()

        if waitResult == .timedOut || wasTerminated {
            if proc.isRunning {
                proc.terminate()
                let deadline = Date().addingTimeInterval(0.15)
                while proc.isRunning && Date() < deadline {
                    usleep(10_000)
                }
                if proc.isRunning {
                    kill(proc.processIdentifier, SIGKILL)
                }
            }
        }
        // Always reap the child to avoid zombie processes on timeout/termination paths.
        proc.waitUntilExit()

        try? outPipe.fileHandleForReading.close()

        lock.lock()
        let finalData = buffer
        let overflowed = outputOverflowed
        lock.unlock()
        guard !overflowed, !finalData.isEmpty else { return nil }
        return finalData
    }

    /// Runs a blocking subprocess off Swift's cooperative concurrency pool so a
    /// multi-second CLI wait can never starve other providers or the main actor.
    static func runAsync(
        binary: URL,
        arguments: [String],
        stdinData: Data? = nil,
        timeoutSeconds: TimeInterval = 6.0,
        maxOutputBytes: Int = 262_144,
        environmentOverrides: [String: String] = [:],
        stopWhenLineMatches: (@Sendable (String) -> Bool)? = nil
    ) async -> Data? {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let data = run(
                    binary: binary,
                    arguments: arguments,
                    stdinData: stdinData,
                    timeoutSeconds: timeoutSeconds,
                    maxOutputBytes: maxOutputBytes,
                    environmentOverrides: environmentOverrides,
                    stopWhenLineMatches: stopWhenLineMatches
                )
                continuation.resume(returning: data)
            }
        }
    }
}

// MARK: - Standalone Provider Fetchers

public enum StandaloneQuotaFetcher {
    private static let logger = Logger(subsystem: "com.christian.agentpace", category: "QuotaFetcher")

    /// Fetches enabled providers concurrently using official CLIs, OAuth APIs,
    /// in-app usage entries, and legacy drop-in files.
    /// Reuse a provider's last fetched quota when it is recent enough that re-running the
    /// (often multi-second) CLI/network fetch would return effectively the same numbers.
    private static let freshReuseWindow: TimeInterval = 60

    static func isSupersededByCodexCutoff(_ quota: ProviderQuota, cutoff: Date?) -> Bool {
        guard let cutoff else { return false }
        let observedAt = quota.updatedAt ?? .distantPast
        // A verified single-window Codex reading sets the cutoff at its own timestamp;
        // it supersedes older or same-timestamp dual-window readings, never itself.
        return quota.isSingleWindow ? observedAt < cutoff : observedAt <= cutoff
    }

    private static func applyingCodexHistory(_ history: CodexQuotaHistoryCheck, to raw: ProviderFetchResult) -> ProviderFetchResult {
        guard raw.provider == .codex else { return raw }
        let failed = history.readFailed || raw.codexHistoryReadFailed
        let cutoff = [history.cutoff, raw.codexFullQuotaCutoff].compactMap { $0 }.max()
        var result = raw
        let partial = raw.codexPartialQuota.flatMap { reading -> CodexPartialQuota? in
            let server = reading.source == .codexAppServer
            guard !failed || (server && raw.verifiedCodexServerProfile == reading.profile),
                  cutoff.map({ reading.observedAt > $0 || (reading.observedAt == $0 && server) }) ?? true else { return nil }
            return reading
        }
        let expiredFull = raw.quota.map { quota in
            (failed && (raw.source != .codexAppServer || raw.verifiedCodexServerProfile == nil))
                || isSupersededByCodexCutoff(quota, cutoff: cutoff)
        } ?? false
        let expiredPartial = raw.codexPartialQuota != nil && partial == nil && raw.quota == nil
        if expiredFull || expiredPartial {
            result = ProviderFetchResult(provider: .codex, accountID: raw.accountID, accountLabel: raw.accountLabel,
                quota: nil, source: partial?.source ?? .unavailable, elapsedMs: raw.elapsedMs, note: nil)
        }
        result.codexPartialQuota = partial
        result.codexFullQuotaCutoff = cutoff
        result.codexHistoryReadFailed = failed
        result.verifiedCodexServerProfile = raw.verifiedCodexServerProfile
        return result
    }

    /// A fallback source (such as an old session log) must not replace a more recent reading.
    static func newerReading(_ fetched: ProviderQuota, _ previous: ProviderQuota?) -> ProviderQuota {
        guard let previous, let old = previous.updatedAt, let new = fetched.updatedAt, old > new else { return fetched }
        return previous
    }

    static func canEvaluateAlerts(_ quota: ProviderQuota, results: [ProviderFetchResult], at now: Date) -> Bool {
        guard quota.provider == .claude else { return true }
        guard let observedAt = quota.updatedAt, (0..<claudeUsageInterval).contains(now.timeIntervalSince(observedAt)),
              hasAlertWindows(quota, at: now),
              let result = results.first(where: { $0.accountID == quota.id && $0.provider == .claude }),
              result.source.isStandalone, result.quota?.updatedAt == observedAt else { return false }
        return true
    }

    private static func hasAlertWindows(_ quota: ProviderQuota, at now: Date) -> Bool {
        let sessionKnown = quota.isKnown(quota.session, at: now)
        let weeklyKnown = quota.isKnown(quota.weekly, at: now)
        if quota.provider == .antigravity || quota.session.isUnknown || quota.weekly.isUnknown {
            return sessionKnown || weeklyKnown
        }
        return sessionKnown && weeklyKnown
    }

    static func publishHelperSnapshot(
        _ snapshot: PaceSnapshot, results: [ProviderFetchResult], previous: PaceSnapshot?, accounts: [ProviderAccount],
        at now: Date, to destination: URL, forceWrite: Bool = false, currentAccounts: (() -> [ProviderAccount])? = nil,
        currentSettings: (() -> WidgetDisplaySettings)? = nil
    ) throws -> (changed: Bool, shouldReloadWidgets: Bool, alertSnapshot: PaceSnapshot) {
        let hasQuota = snapshot.isLiveData && !snapshot.providers.isEmpty
        let priorRows = previous?.providers ?? [:]
        let targets = Set(results.compactMap { result -> String? in
            guard result.provider == .codex, !hasQuota || snapshot.providers[result.accountID] == nil else { return nil }
            if result.codexHistoryReadFailed { return result.accountID }
            guard let cutoff = result.codexFullQuotaCutoff,
                  let prior = priorRows[result.accountID], isSupersededByCodexCutoff(prior, cutoff: cutoff) else { return nil }
            return result.accountID
        })
        guard hasQuota || (!targets.isEmpty && previous != nil) else { return (false, false, .unavailable) }

        let originalAccounts = Dictionary(accounts.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var admitted: [String: ProviderQuota] = [:]
        var publishedSettings = snapshot.settings
        let changed = try SnapshotStore.updateStudioSnapshot(at: destination, now: now, forceWrite: forceWrite,
                                                             preserveUnchanged: true) { existing in
            if previous != nil, existing == nil {
                // Clear can remove the file. Only a missing file lets per-account checks proceed.
                var info = stat()
                guard lstat(destination.path, &info) == -1, errno == ENOENT else { return nil }
            }
            let diskRows = existing?.providers ?? [:]
            let current = Dictionary((currentAccounts?() ?? accounts).map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            if let existing, existing.settings != previous?.settings {
                publishedSettings = existing.settings
            } else if let currentSettings {
                publishedSettings = currentSettings()
            }

            func mappingUnchanged(_ quota: ProviderQuota) -> Bool {
                let id = quota.id
                if quota.provider.isCustom, originalAccounts[id] == nil, current[id] == nil { return true }
                guard let original = originalAccounts[id], let account = current[id],
                      original.provider == quota.provider, account.provider == quota.provider else { return false }
                return original.expandedConfigDirectoryURL?.standardizedFileURL == account.expandedConfigDirectoryURL?.standardizedFileURL
                    && original.customDropInPath == account.customDropInPath
            }

            func matchesPrior(_ quota: ProviderQuota) -> Bool {
                priorRows[quota.id].map { SnapshotStore.sameStoredQuota($0, quota) } == true
            }

            let rejected = targets.filter { id in
                guard let quota = diskRows[id], quota.provider == .codex,
                      let original = originalAccounts[id], missingCodexConfig(for: original) == nil else { return false }
                return mappingUnchanged(quota) && matchesPrior(quota)
            }

            if hasQuota {
                for (id, quota) in snapshot.providers where mappingUnchanged(quota) {
                    if let onDisk = diskRows[id] {
                        guard matchesPrior(onDisk), onDisk.provider == quota.provider,
                              (onDisk.updatedAt ?? .distantPast).timeIntervalSince1970
                                <= (quota.updatedAt ?? .distantPast).timeIntervalSince1970 else { continue }
                    } else if priorRows[id] != nil {
                        continue
                    }
                    admitted[id] = current[id].map { quota.named($0) } ?? quota
                }
            }

            if admitted.isEmpty {
                guard !rejected.isEmpty, let existing else { return existing }
                let remaining = diskRows.filter { !rejected.contains($0.key) }
                guard !remaining.isEmpty else { return nil }
                return PaceSnapshot(generatedAt: existing.generatedAt, providers: remaining, isLiveData: existing.isLiveData,
                                    settings: existing.settings, customProviders: existing.customProviders)
            }

            // Keep edits made after collection, but never bring back an unchanged row that
            // the collector excluded. Name changes do not make a reading concurrent.
            let edits = diskRows.filter { id, quota in
                !rejected.contains(id) && admitted[id] == nil
                    && (!matchesPrior(quota) || targets.contains(id))
            }
            let rows = admitted.merging(edits) { incoming, _ in incoming }

            var definitions = snapshot.customProviders
            for definition in existing?.customProviders ?? [] where edits[definition.id] != nil {
                definitions.removeAll { $0.id == definition.id }
                definitions.append(definition)
            }
            return PaceSnapshot(generatedAt: max(snapshot.generatedAt ?? now, existing?.generatedAt ?? .distantPast),
                                providers: rows, isLiveData: true, settings: publishedSettings, customProviders: definitions)
        }

        let eligible = admitted.filter { id, quota in
            guard publishedSettings.isProviderEnabled(quota.provider),
                  let observed = quota.updatedAt, observed <= now,
                  canRetainReading(quota, snapshotDate: nil, at: now),
                  canEvaluateAlerts(quota, results: results, at: now),
                  hasAlertWindows(quota, at: now) else { return false }
            return results.contains { result in
                result.accountID == id && (result.source.isStandalone || result.source == .cached)
                    && result.quota.map { SnapshotStore.sameStoredQuota(quota, $0) } == true
            }
        }
        let alerts = PaceSnapshot(generatedAt: snapshot.generatedAt, providers: eligible,
                                  isLiveData: !eligible.isEmpty, settings: publishedSettings,
                                  customProviders: snapshot.customProviders)
        return (changed, changed || (forceWrite && !admitted.isEmpty), alerts)
    }

    static func canRetainReading(_ quota: ProviderQuota, snapshotDate: Date?, at now: Date) -> Bool {
        guard let lastUpdated = quota.updatedAt ?? snapshotDate else { return false }
        let isCurrentClaudeWeek = quota.provider == .claude && quota.weekly.resetsAt.map { $0 > now } == true
        return isCurrentClaudeWeek || now.timeIntervalSince(lastUpdated) <= 15 * 60
    }

    static func fetchOrReuse(
        account: ProviderAccount,
        previous: PaceSnapshot?,
        recentlyAttempted: Bool,
        preferences: FetchPreferences,
        now: Date,
        excludesCachedQuota: Bool = false,
        codexFullQuotaCutoff: Date? = nil,
        codexHistoryReadFailed: Bool = false,
        fetch: (ProviderAccount, FetchPreferences, Date) async -> ProviderFetchResult
    ) async -> ProviderFetchResult {
        if let unavailable = missingCodexConfig(for: account) { return unavailable }
        let cachedQuota = previous?.providers[account.id]
        let superseded = account.provider == .codex && cachedQuota.map {
            isSupersededByCodexCutoff($0, cutoff: codexFullQuotaCutoff)
        } ?? false
        if recentlyAttempted && !excludesCachedQuota && !superseded && !codexHistoryReadFailed {
            if let quota = cachedQuota {
                let stamp = quota.updatedAt ?? previous?.generatedAt
                if let stamp, now.timeIntervalSince(stamp) >= 0, now.timeIntervalSince(stamp) < 15 * 60 {
                    return ProviderFetchResult(
                        provider: account.provider,
                        accountID: account.id,
                        accountLabel: account.isDefault ? nil : account.displayName,
                        quota: quota,
                        source: .cached,
                        elapsedMs: 0,
                        note: "Reused recent snapshot"
                    )
                }
            }
            // Account was just attempted and came back unavailable; avoid paying its
            // multi-second CLI/network timeout again for every refresh in this window.
            return ProviderFetchResult(
                provider: account.provider,
                accountID: account.id,
                accountLabel: account.isDefault ? nil : account.displayName,
                quota: nil,
                source: .unavailable,
                elapsedMs: 0,
                note: "Recently unavailable"
            )
        }
        var result = await fetch(account, preferences, now)
        if let verified = result.verifiedCodexServerProfile, verified != ResetProfileKey(account: account) {
            result.verifiedCodexServerProfile = nil
        }
        return applyingCodexHistory(.init(cutoff: codexFullQuotaCutoff, readFailed: codexHistoryReadFailed), to: result)
    }

    enum DropInPolicy {
        case allowed
        case after(Date)
        case excluded

        func read(account: ProviderAccount, at now: Date) -> ProviderQuota? {
            if case .excluded = self { return nil }
            guard let quota = StandaloneQuotaFetcher.loadDropInQuota(for: account.provider, account: account, now: now)
            else { return nil }
            if case .after(let clearedAt) = self {
                guard let observedAt = quota.updatedAt, observedAt > clearedAt, observedAt <= now else { return nil }
            }
            return quota
        }
    }

    private static func fetchAccount(
        _ account: ProviderAccount,
        preferences: FetchPreferences,
        now: Date,
        forceRefresh: Bool,
        excludesCachedQuota: Bool,
        dropInPolicy: DropInPolicy,
        codexHistoryReadFailed: Bool
    ) async -> ProviderFetchResult {
        // Custom providers are fed exclusively by their drop-in JSON file.
        if account.provider.isCustom {
            let start = CFAbsoluteTimeGetCurrent()
            if let drop = dropInPolicy.read(account: account, at: now) {
                return ProviderFetchResult(
                    provider: account.provider,
                    accountID: account.id,
                    accountLabel: nil,
                    quota: drop,
                    source: .localDropIn,
                    elapsedMs: (CFAbsoluteTimeGetCurrent() - start) * 1000,
                    note: nil
                )
            }
            return ProviderFetchResult(
                provider: account.provider,
                accountID: account.id,
                accountLabel: nil,
                quota: nil,
                source: .unavailable,
                elapsedMs: (CFAbsoluteTimeGetCurrent() - start) * 1000,
                note: "No valid drop-in JSON at \(account.dropInPath)"
            )
        }
        // Extra accounts never silently reuse the primary account's CLI login unless a
        // dedicated config directory was configured.
        let supportsDedicatedConfig: Bool = {
            switch account.provider.rawValue {
            case "codex", "claude", "copilot": return account.isDefault || account.configDirectory != nil
            default: return false
            }
        }()

        if !supportsDedicatedConfig {
            // OpenRouter tokens and in-app usage are stored per account, so every
            // account can resolve its own native data (plus the silent legacy hook fallback).
            return await fetchNative(account: account, preferences: preferences, now: now,
                                     forceRefresh: forceRefresh, excludesCachedQuota: excludesCachedQuota,
                                     dropInPolicy: dropInPolicy, codexHistoryReadFailed: codexHistoryReadFailed)
        }

        let native = await fetchNative(account: account, preferences: preferences, now: now,
                                      forceRefresh: forceRefresh, excludesCachedQuota: excludesCachedQuota,
                                      dropInPolicy: dropInPolicy, codexHistoryReadFailed: codexHistoryReadFailed)
        if native.quota != nil || native.claudePartialQuota != nil || native.codexHistoryReadFailed { return native }
        if let drop = dropInPolicy.read(account: account, at: now) {
            if let cutoff = native.codexFullQuotaCutoff, (drop.updatedAt ?? .distantPast) <= cutoff { return native }
            var result = ProviderFetchResult(
                provider: account.provider,
                accountID: account.id,
                accountLabel: account.isDefault ? nil : account.displayName,
                quota: drop,
                source: .localDropIn,
                elapsedMs: native.elapsedMs,
                note: nil
            )
            result.codexPartialQuota = native.codexPartialQuota
            result.codexFullQuotaCutoff = native.codexFullQuotaCutoff
            result.verifiedCodexServerProfile = native.verifiedCodexServerProfile
            return result
        }
        return native
    }

    private static func fetchNative(
        account: ProviderAccount,
        preferences: FetchPreferences,
        now: Date,
        forceRefresh: Bool,
        excludesCachedQuota: Bool,
        dropInPolicy: DropInPolicy,
        codexHistoryReadFailed: Bool
    ) async -> ProviderFetchResult {
        let result: ProviderFetchResult
        switch account.provider.rawValue {
        case "codex":
            result = await fetchCodex(account: account, preferences: preferences, now: now,
                                      codexHistoryReadFailed: codexHistoryReadFailed)
        case "claude":
            result = await fetchClaude(account: account, preferences: preferences, now: now,
                                     forceRefresh: forceRefresh, excludesCachedQuota: excludesCachedQuota)
        case "antigravity":
            result = await fetchAntigravity(account: account, preferences: preferences, now: now)
        case "copilot":
            result = await fetchCopilot(account: account, preferences: preferences, now: now, dropInPolicy: dropInPolicy)
        case "openrouter":
            result = await fetchOpenRouter(account: account, preferences: preferences, now: now, dropInPolicy: dropInPolicy)
        case "gemini", "cursor", "windsurf":
            result = fetchInAppOrDropIn(account: account, now: now, dropInPolicy: dropInPolicy, readInAppUsage: fetchInAppUsage)
        default:
            result = ProviderFetchResult(
                provider: account.provider,
                accountID: account.id,
                accountLabel: account.isDefault ? nil : account.displayName,
                quota: nil,
                source: .unavailable,
                elapsedMs: 0,
                note: nil
            )
        }
        if result.accountID == account.id { return result }
        return ProviderFetchResult(
            provider: account.provider,
            accountID: account.id,
            accountLabel: account.isDefault ? nil : account.displayName,
            quota: result.quota,
            source: result.source,
            elapsedMs: result.elapsedMs,
            note: result.note
        )
    }

    static func fetchInAppOrDropIn(
        account: ProviderAccount, now: Date, dropInPolicy: DropInPolicy,
        readInAppUsage: (ProviderAccount, Date) -> ProviderFetchResult?
    ) -> ProviderFetchResult {
        let start = CFAbsoluteTimeGetCurrent()
        if let manual = readInAppUsage(account, now) { return manual }
        let drop = dropInPolicy.read(account: account, at: now)
        return ProviderFetchResult(
            provider: account.provider, accountID: account.id, accountLabel: account.isDefault ? nil : account.displayName,
            quota: drop, source: drop == nil ? .unavailable : .localDropIn,
            elapsedMs: (CFAbsoluteTimeGetCurrent() - start) * 1000, note: nil
        )
    }

    public static func fetchAll(
        preferences: FetchPreferences = .loadFromDefaults(),
        now: Date = Date(),
        forceRefresh: Bool = false,
        accounts: [ProviderAccount] = ProviderAccountStore.loadFromDefaults(),
        onPartial: (@Sendable (ProviderFetchResult) -> Void)? = nil
    ) async -> (snapshot: PaceSnapshot, results: [ProviderFetchResult]) {
        await fetchAll(preferences: preferences, now: now, forceRefresh: forceRefresh, accounts: accounts,
                       excludingCachedAccountIDs: [], onPartial: onPartial)
    }

    static func fetchAll(
        preferences: FetchPreferences = .loadFromDefaults(),
        now: Date = Date(),
        forceRefresh: Bool = false,
        accounts: [ProviderAccount] = ProviderAccountStore.loadFromDefaults(),
        excludingCachedAccountIDs: Set<String>,
        excludingUnboundInputsAccountIDs: Set<String>? = nil,
        dropInCutoffs: [String: Date] = [:],
        codexHistoryFailureIDs: Set<String> = [],
        onPartial: (@Sendable (ProviderFetchResult) -> Void)? = nil
    ) async -> (snapshot: PaceSnapshot, results: [ProviderFetchResult]) {
        if AppVariant.isDev { return (.unavailable, []) }
        let previous = SnapshotStore.loadSnapshot(now: now)
        let recentlyAttempted: Bool = {
            guard !forceRefresh, let previous, let generatedAt = previous.generatedAt else { return false }
            let age = now.timeIntervalSince(generatedAt)
            return age >= 0 && age < freshReuseWindow
        }()

        // Disabled providers should never pay for CLI startup or network round
        // trips. Previously every configured account was fetched regardless of
        // the user's provider visibility settings.
        let displaySettings = WidgetDisplaySettings.loadFromDefaults()
        let discoveredCustomProviders = discoverCustomProviders()
        let customAccounts: [ProviderAccount] = discoveredCustomProviders.compactMap { definition in
            guard let provider = TrackedProvider(definition: definition) else { return nil }
            return ProviderAccount.defaultAccount(for: provider)
        }
        let existingIDs = Set(accounts.map(\.id))
        let accountList = (accounts + customAccounts.filter { !existingIDs.contains($0.id) })
            .filter { displaySettings.isProviderEnabled($0.provider) }
        let excludesLegacyDropIn = excludingUnboundInputsAccountIDs ?? excludingCachedAccountIDs
        let (map, results) = await collectQuotaReadings(
            accounts: accountList, previous: previous, historyStore: .shared, preferences: preferences, now: now,
            recentlyAttempted: recentlyAttempted, excludingCachedAccountIDs: excludingCachedAccountIDs,
            codexHistoryFailureIDs: codexHistoryFailureIDs,
            fetchWithHistory: { account, prefs, date, codexHistoryReadFailed in
                let dropInPolicy: DropInPolicy
                if let cutoff = dropInCutoffs[account.id] {
                    dropInPolicy = .after(cutoff)
                } else {
                    dropInPolicy = excludesLegacyDropIn.contains(account.id) ? .excluded : .allowed
                }
                return await fetchAccount(account, preferences: prefs, now: date, forceRefresh: forceRefresh,
                                          excludesCachedQuota: excludingCachedAccountIDs.contains(account.id),
                                          dropInPolicy: dropInPolicy, codexHistoryReadFailed: codexHistoryReadFailed)
            },
            record: { result, account in
                try? await ResetHistoryStore.shared.recordAfterQuotaRefresh(
                    result, for: account, preferences: preferences, at: now, force: forceRefresh
                )
            }, onPartial: onPartial
        )
        let configuredIDs = Set(accountList.filter { missingCodexConfig(for: $0) == nil }.map(\.id))
        let reusedGeneration = recentlyAttempted && configuredIDs.isDisjoint(with: excludingCachedAccountIDs)
        let snapshot = PaceSnapshot(
            generatedAt: reusedGeneration ? (previous?.generatedAt ?? now) : now,
            providers: map,
            isLiveData: !map.isEmpty,
            settings: displaySettings,
            customProviders: discoveredCustomProviders
        ).naming(accounts)
        return (snapshot, results)
    }

    static func collectQuotaReadings(
        accounts: [ProviderAccount], previous: PaceSnapshot?, historyStore: ResetHistoryStore?,
        preferences: FetchPreferences, now: Date, recentlyAttempted: Bool,
        excludingCachedAccountIDs: Set<String> = [], codexHistoryFailureIDs: Set<String> = [],
        fetch: @escaping @Sendable (ProviderAccount, FetchPreferences, Date) async -> ProviderFetchResult,
        record: (@Sendable (ProviderFetchResult, ProviderAccount) async -> Void)? = nil,
        onPartial: (@Sendable (ProviderFetchResult) -> Void)? = nil
    ) async -> (quotas: [String: ProviderQuota], results: [ProviderFetchResult]) {
        await collectQuotaReadings(accounts: accounts, previous: previous, historyStore: historyStore, preferences: preferences,
            now: now, recentlyAttempted: recentlyAttempted, excludingCachedAccountIDs: excludingCachedAccountIDs,
            codexHistoryFailureIDs: codexHistoryFailureIDs,
            fetchWithHistory: { account, prefs, date, _ in await fetch(account, prefs, date) },
            record: record, onPartial: onPartial)
    }

    static func collectQuotaReadings(
        accounts: [ProviderAccount], previous: PaceSnapshot?, historyStore: ResetHistoryStore?,
        preferences: FetchPreferences, now: Date, recentlyAttempted: Bool,
        excludingCachedAccountIDs: Set<String> = [], codexHistoryFailureIDs: Set<String> = [],
        fetchWithHistory: @escaping @Sendable (ProviderAccount, FetchPreferences, Date, Bool) async -> ProviderFetchResult,
        record: (@Sendable (ProviderFetchResult, ProviderAccount) async -> Void)? = nil,
        onPartial: (@Sendable (ProviderFetchResult) -> Void)? = nil
    ) async -> (quotas: [String: ProviderQuota], results: [ProviderFetchResult]) {
        let profiles = Dictionary(accounts.compactMap { account -> (String, ResetProfileKey)? in
            guard account.provider == .codex, missingCodexConfig(for: account) == nil,
                  let profile = ResetProfileKey(account: account) else { return nil }
            return (account.id, profile)
        }, uniquingKeysWith: { first, _ in first })
        let initial = profiles.mapValues { CodexQuotaHistoryCheck.read(for: $0, store: historyStore) }
        let rawResults = await withTaskGroup(of: ProviderFetchResult.self) { group in
            for account in accounts {
                group.addTask {
                    let historyFailed = account.provider == .codex
                        && (initial[account.id]?.readFailed == true || codexHistoryFailureIDs.contains(account.id))
                    return await fetchOrReuse(
                        account: account, previous: previous, recentlyAttempted: recentlyAttempted,
                        preferences: preferences, now: now, excludesCachedQuota: excludingCachedAccountIDs.contains(account.id),
                        codexFullQuotaCutoff: initial[account.id]?.cutoff,
                        codexHistoryReadFailed: historyFailed
                    ) { account, prefs, date in
                        await fetchWithHistory(account, prefs, date, historyFailed)
                    }
                }
            }
            var collected: [ProviderFetchResult] = []
            for await result in group {
                collected.append(result)
                if result.provider != .codex { onPartial?(result) }
            }
            return collected
        }

        // Codex progress waits for the post-fetch evidence check and ledger reread.
        if let record {
            let accountsByID = Dictionary(accounts.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            await withTaskGroup(of: Void.self) { group in
                for result in rawResults {
                    guard let account = accountsByID[result.accountID],
                          account.provider == .codex || account.provider == .claude else { continue }
                    group.addTask { await record(result, account) }
                }
            }
        }

        var history = initial.merging(profiles.mapValues { CodexQuotaHistoryCheck.read(for: $0, store: historyStore) }) {
            var combined = $0
            combined.combine($1)
            return combined
        }
        for result in rawResults where result.provider == .codex {
            history[result.accountID, default: .init()].combine(
                .init(cutoff: result.codexFullQuotaCutoff, readFailed: result.codexHistoryReadFailed)
            )
        }
        for id in codexHistoryFailureIDs { history[id, default: .init()].readFailed = true }
        let results = rawResults.map { raw in
            let check = history[raw.accountID] ?? .init()
            let result = applyingCodexHistory(check, to: raw)
            guard let quota = result.quota, !quota.hasValidTiming(at: now) else { return result }
            let rejected = ProviderFetchResult(provider: result.provider, accountID: result.accountID,
                accountLabel: result.accountLabel, quota: nil, source: .unavailable, elapsedMs: result.elapsedMs,
                note: "Invalid quota timing")
            return applyingCodexHistory(check, to: rejected)
        }
        for result in results where result.provider == .codex { onPartial?(result) }

        let configuredIDs = Set(accounts.filter { missingCodexConfig(for: $0) == nil }.map(\.id))
        let quotas = mergedQuotaReadings(results, previous: previous, configuredIDs: configuredIDs,
            excludingCachedAccountIDs: excludingCachedAccountIDs, now: now, codexFullQuotaCutoffs: history.compactMapValues(\.cutoff),
            codexHistoryFailureIDs: Set(history.filter { $0.value.readFailed }.keys))
        return (quotas, results)
    }

    static func mergedQuotaReadings(
        _ results: [ProviderFetchResult], previous: PaceSnapshot?, configuredIDs: Set<String>,
        excludingCachedAccountIDs: Set<String>, now: Date, codexFullQuotaCutoffs: [String: Date] = [:],
        codexHistoryFailureIDs: Set<String> = []
    ) -> [String: ProviderQuota] {
        let historyFailures = codexHistoryFailureIDs.union(results.filter { $0.codexHistoryReadFailed }.map(\.accountID))
        let claudePartials = Dictionary(results.compactMap { result in
            result.claudePartialQuota.map { (result.accountID, $0.observedAt) }
        }, uniquingKeysWith: max)
        let eligiblePrevious = previous?.providers.filter { id, quota in
            !excludingCachedAccountIDs.contains(id) && !historyFailures.contains(id)
                && !isSupersededByCodexCutoff(quota, cutoff: codexFullQuotaCutoffs[id])
                && (claudePartials[id].map { (quota.updatedAt ?? .distantPast) > $0 } ?? true)
        } ?? [:]
        var map: [String: ProviderQuota] = [:]
        for result in results {
            if result.source == .cached && excludingCachedAccountIDs.contains(result.accountID) { continue }
            if let quota = result.quota,
               !historyFailures.contains(result.accountID)
                    || (result.source == .codexAppServer && result.verifiedCodexServerProfile != nil && quota.updatedAt == now),
               !isSupersededByCodexCutoff(quota, cutoff: codexFullQuotaCutoffs[result.accountID]) {
                map[result.accountID] = newerReading(quota, eligiblePrevious[result.accountID])
            }
        }

        // Keep the last reading across transient fetch failures only for unchanged profiles.
        for (accountID, quota) in eligiblePrevious where map[accountID] == nil && configuredIDs.contains(accountID) {
            if canRetainReading(quota, snapshotDate: previous?.generatedAt, at: now) {
                map[accountID] = quota
            }
        }
        return map
    }

    // MARK: 4. GitHub Copilot (Direct TLS 1.3 via official `gh auth token` if authenticated)

    private struct CopilotInternalUser: Decodable {
        let quota_reset_date_utc: String?
        let quota_snapshots: Snapshots?
        struct Snapshots: Decodable {
            let chat: QuotaSnap?
            let premium_interactions: QuotaSnap?

            private enum CodingKeys: String, CodingKey { case chat, premium_interactions }

            init(from decoder: Decoder) throws {
                let values = try decoder.container(keyedBy: CodingKeys.self)
                // A missing or malformed bucket must not discard the independent limit.
                chat = try? values.decode(QuotaSnap.self, forKey: .chat)
                premium_interactions = try? values.decode(QuotaSnap.self, forKey: .premium_interactions)
            }
        }
        struct QuotaSnap: Decodable {
            let percent_remaining: Double?
            let unlimited: Bool?

            private enum CodingKeys: String, CodingKey { case percent_remaining, unlimited }

            init(from decoder: Decoder) throws {
                let values = try decoder.container(keyedBy: CodingKeys.self)
                percent_remaining = try? values.decode(Double.self, forKey: .percent_remaining)
                unlimited = try? values.decode(Bool.self, forKey: .unlimited)
            }
        }
    }

    /// Short-lived in-memory cache so repeated refreshes don't respawn `gh auth token` every time.
    struct CopilotCacheKey: Equatable, Sendable {
        fileprivate static let lifetime: TimeInterval = 300
        fileprivate let accountID: String
        fileprivate let configurationDirectory: String?

        func matches(_ cachedKey: Self, fetchedAt: Date, at now: Date) -> Bool {
            self == cachedKey && now < fetchedAt.addingTimeInterval(Self.lifetime)
        }
    }

    static func copilotCacheKey(for account: ProviderAccount) -> CopilotCacheKey {
        CopilotCacheKey(accountID: account.id, configurationDirectory: account.expandedConfigDirectoryURL?.path)
    }

    private final class CopilotTokenCache: @unchecked Sendable {
        private struct Entry {
            let key: CopilotCacheKey
            let token: String
            let fetchedAt: Date
        }

        static let shared = CopilotTokenCache()
        private let lock = NSLock()
        // Keep one entry per account. A remap cannot accumulate tokens for old directories.
        private var entries: [String: Entry] = [:]

        func cached(key: CopilotCacheKey, now: Date) -> String? {
            lock.lock(); defer { lock.unlock() }
            guard let entry = entries[key.accountID], key.matches(entry.key, fetchedAt: entry.fetchedAt, at: now) else { return nil }
            return entry.token
        }

        func store(_ token: String, key: CopilotCacheKey, now: Date) {
            lock.lock(); defer { lock.unlock() }
            if let entry = entries[key.accountID],
               entry.fetchedAt > now || (entry.fetchedAt == now && entry.key != key) { return }
            entries = entries.filter { now < $0.value.fetchedAt.addingTimeInterval(CopilotCacheKey.lifetime) }
            entries[key.accountID] = Entry(key: key, token: token, fetchedAt: now)
        }
    }

    public static func fetchCopilot(preferences: FetchPreferences = .loadFromDefaults(), now: Date = Date()) async -> ProviderFetchResult {
        await fetchCopilot(account: ProviderAccount.defaultAccount(for: .copilot), preferences: preferences, now: now)
    }

    public static func fetchCopilot(account: ProviderAccount, preferences: FetchPreferences = .loadFromDefaults(), now: Date = Date()) async -> ProviderFetchResult {
        await fetchCopilot(account: account, preferences: preferences, now: now, dropInPolicy: .allowed)
    }

    private static func fetchCopilot(account: ProviderAccount, preferences: FetchPreferences, now: Date,
                                     dropInPolicy: DropInPolicy) async -> ProviderFetchResult {
        let start = CFAbsoluteTimeGetCurrent()
        let accountID = account.id
        let accountLabel = account.isDefault ? nil : account.displayName
        // Check drop-in first for the primary account (existing behavior).
        if account.isDefault, let drop = dropInPolicy.read(account: account, at: now) {
            return ProviderFetchResult(provider: .copilot, accountID: accountID, accountLabel: accountLabel, quota: drop, source: .localDropIn, elapsedMs: (CFAbsoluteTimeGetCurrent() - start) * 1000, note: nil)
        }
        guard preferences.credentialUseAllowed else {
            return ProviderFetchResult(provider: .copilot, accountID: accountID, accountLabel: accountLabel, quota: nil, source: .unavailable, elapsedMs: (CFAbsoluteTimeGetCurrent() - start) * 1000, note: "Credential-free mode is enabled")
        }

        let cacheKey = copilotCacheKey(for: account)
        let envOverrides = cacheKey.configurationDirectory.map { ["GH_CONFIG_DIR": $0] } ?? [:]
        let token: String
        if let cached = CopilotTokenCache.shared.cached(key: cacheKey, now: now) {
            token = cached
        } else {
            guard let gh = SecureSubprocess.resolveTrustedBinary("gh"),
                  let tokenData = await SecureSubprocess.runAsync(binary: gh, arguments: ["auth", "token"], timeoutSeconds: 3.0, environmentOverrides: envOverrides),
                  let resolved = String(data: tokenData, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !resolved.isEmpty else {
                return ProviderFetchResult(provider: .copilot, accountID: accountID, accountLabel: accountLabel, quota: nil, source: .unavailable, elapsedMs: (CFAbsoluteTimeGetCurrent() - start) * 1000, note: nil)
            }
            CopilotTokenCache.shared.store(resolved, key: cacheKey, now: now)
            token = resolved
        }

        guard let url = URL(string: "https://api.github.com/copilot_internal/user") else {
            return ProviderFetchResult(provider: .copilot, accountID: accountID, accountLabel: accountLabel, quota: nil, source: .unavailable, elapsedMs: (CFAbsoluteTimeGetCurrent() - start) * 1000, note: nil)
        }
        if let response = try? await SecureHTTP.get(
            url: url,
            headers: ["User-Agent": "AgentPace/1.0"],
            bearerToken: token,
            timeout: 2.5,
            maxBytes: 65_536
        ),
           response.statusCode == 200,
           let q = parseCopilotAPIUsage(response.data, account: account, now: now) {
            return ProviderFetchResult(provider: .copilot, accountID: accountID, accountLabel: accountLabel, quota: q, source: .copilotAPI, elapsedMs: (CFAbsoluteTimeGetCurrent() - start) * 1000, note: nil)
        }
        return ProviderFetchResult(provider: .copilot, accountID: accountID, accountLabel: accountLabel, quota: nil, source: .unavailable, elapsedMs: (CFAbsoluteTimeGetCurrent() - start) * 1000, note: nil)
    }

    static func parseCopilotAPIUsage(_ data: Data, account: ProviderAccount, now: Date) -> ProviderQuota? {
        guard let decoded = try? JSONDecoder().decode(CopilotInternalUser.self, from: data),
              let snaps = decoded.quota_snapshots else { return nil }
        let accountID = account.id
        let accountLabel = account.isDefault ? nil : account.displayName
        let resetsAt = decoded.quota_reset_date_utc.flatMap(parseISO8601Date)
        let monthMins = 43200
        let timeLeftPct: Double = {
            guard let resetsAt else { return 50 }
            return max(0, min(100, (max(0, resetsAt.timeIntervalSince(now)) / Double(monthMins * 60)) * 100.0))
        }()

        func window(_ label: String, _ bucket: CopilotInternalUser.QuotaSnap?) -> QuotaWindowMetrics {
            let percent = bucket?.unlimited == true ? 100 : bucket?.percent_remaining
            guard let percent, (0...100).contains(percent) else {
                return QuotaWindowMetrics.make(
                    label: label, shortWindow: "30d", windowMinutes: monthMins,
                    leftPercent: 100, resetsAt: nil, now: now
                ).markingUnknown()
            }
            return QuotaWindowMetrics(
                label: label, shortWindow: "30d", leftPercent: percent,
                timeLeftPercent: timeLeftPct, resetsAt: resetsAt, windowMinutes: monthMins
            )
        }

        return ProviderQuota(
            provider: .copilot,
            accountID: accountID,
            accountLabel: accountLabel,
            session: window("Chat", snaps.chat),
            weekly: window("Premium", snaps.premium_interactions),
            updatedAt: now
        )
    }

    // MARK: 4b. In-App Usage (Gemini, Cursor, Windsurf)

    private static func fetchInAppUsage(account: ProviderAccount, now: Date) -> ProviderFetchResult? {
        InAppUsageStore.entry(for: account.id).flatMap { makeInAppUsageResult($0, account: account, now: now) }
    }

    static func makeInAppUsageResult(_ entry: InAppUsageEntry, account: ProviderAccount, now: Date) -> ProviderFetchResult? {
        guard QuotaWindowMetrics.hasValidTiming(
            windowMinutes: 300, resetEpoch: entry.sessionResetsAt.timeIntervalSince1970, at: now
        ), QuotaWindowMetrics.hasValidTiming(
            windowMinutes: 10080, resetEpoch: entry.weeklyResetsAt.timeIntervalSince1970, at: now
        ) else { return nil }

        func window(label: String, short: String, mins: Int, left: Double, resetsAt: Date) -> QuotaWindowMetrics {
            guard (0...100).contains(left) else {
                return QuotaWindowMetrics.make(
                    label: label, shortWindow: short, windowMinutes: mins,
                    leftPercent: 100, resetsAt: nil, now: now
                ).markingUnknown()
            }
            return QuotaWindowMetrics.make(
                label: label,
                shortWindow: short,
                windowMinutes: mins,
                leftPercent: left,
                resetsAt: resetsAt,
                now: now
            )
        }

        let session = window(label: "Session", short: "5h", mins: 300, left: entry.sessionLeft, resetsAt: entry.sessionResetsAt)
        let weekly = window(label: "Weekly", short: "7d", mins: 10080, left: entry.weeklyLeft, resetsAt: entry.weeklyResetsAt)
        let quota = ProviderQuota(
            provider: account.provider,
            accountID: account.id,
            accountLabel: account.isDefault ? nil : account.displayName,
            session: session,
            weekly: weekly,
            updatedAt: entry.updatedAt
        )
        return ProviderFetchResult(
            provider: account.provider,
            accountID: account.id,
            accountLabel: account.isDefault ? nil : account.displayName,
            quota: quota,
            source: .manualEntry,
            elapsedMs: 0,
            note: nil
        )
    }

    // MARK: 4c. OpenRouter (Keychain API Key -> Live Key & Credits API)

    private struct OpenRouterKeyResponse: Decodable {
        let data: OpenRouterKeyData?
    }

    private struct OpenRouterKeyData: Decodable {
        let label: String?
        let limit: Double?
        let limitReset: String?
        let limitRemaining: Double?
        let usage: Double?
        let usageDaily: Double?
        let usageWeekly: Double?
        let usageMonthly: Double?
        let effectiveBudget: OpenRouterBudget?
        let budgets: [OpenRouterBudget]?
        let freeModelDailyRequests: OpenRouterFreeDaily?

        enum CodingKeys: String, CodingKey {
            case label, limit, usage, budgets
            case limitReset = "limit_reset"
            case limitRemaining = "limit_remaining"
            case usageDaily = "usage_daily"
            case usageWeekly = "usage_weekly"
            case usageMonthly = "usage_monthly"
            case effectiveBudget = "effective_budget"
            case freeModelDailyRequests = "free_model_daily_requests"
        }
    }

    private struct OpenRouterBudget: Decodable {
        let scope: String?
        let limitUSD: Double?
        let spendUSD: Double?
        let remainingUSD: Double?
        let resetInterval: String?
        let resetsAt: String?

        enum CodingKeys: String, CodingKey {
            case scope
            case limitUSD = "limit_usd"
            case spendUSD = "spend_usd"
            case remainingUSD = "remaining_usd"
            case resetInterval = "reset_interval"
            case resetsAt = "resets_at"
        }
    }

    private struct OpenRouterFreeDaily: Decodable {
        let leftPercent: Double?

        private enum CodingKeys: String, CodingKey { case used, limit, remaining }

        init(from decoder: Decoder) {
            // A malformed daily response does not invalidate the independent monetary fields.
            do {
                let values = try decoder.container(keyedBy: CodingKeys.self)
                let limit = try values.decode(Int.self, forKey: .limit)
                let remaining = try values.decode(Int.self, forKey: .remaining)
                let used = try values.decodeIfPresent(Int.self, forKey: .used)
                guard limit > 0, (0...limit).contains(remaining), used.map({ $0 == limit - remaining }) ?? true else {
                    leftPercent = nil
                    return
                }
                leftPercent = Double(remaining) / Double(limit) * 100
            } catch {
                leftPercent = nil
            }
        }
    }

    private struct OpenRouterCreditsResponse: Decodable {
        let data: OpenRouterCredits?
    }

    private struct OpenRouterCredits: Decodable {
        let totalCredits: Double?
        let totalUsage: Double?
        let grantCredits: Double?
        let grantUsage: Double?

        enum CodingKeys: String, CodingKey {
            case totalCredits = "total_credits"
            case totalUsage = "total_usage"
            case grantCredits = "grant_credits"
            case grantUsage = "grant_usage"
        }
    }

    private static func fetchOpenRouter(
        account: ProviderAccount,
        preferences: FetchPreferences,
        now: Date,
        dropInPolicy: DropInPolicy
    ) async -> ProviderFetchResult {
        let start = CFAbsoluteTimeGetCurrent()
        let accountLabel = account.isDefault ? nil : account.displayName
        func failure(_ note: String?, source: ProviderDataSource = .unavailable) -> ProviderFetchResult {
            ProviderFetchResult(
                provider: .openrouter,
                accountID: account.id,
                accountLabel: accountLabel,
                quota: nil,
                source: source,
                elapsedMs: (CFAbsoluteTimeGetCurrent() - start) * 1000,
                note: note
            )
        }

        guard preferences.credentialUseAllowed else {
            return failure("Credential-free mode is enabled")
        }
        guard let token = ProviderCredentialStore.token(for: account) else {
            // Existing drop-in hooks keep working silently; new users connect in-app.
            if let drop = dropInPolicy.read(account: account, at: now) {
                return ProviderFetchResult(
                    provider: .openrouter,
                    accountID: account.id,
                    accountLabel: accountLabel,
                    quota: drop,
                    source: .localDropIn,
                    elapsedMs: (CFAbsoluteTimeGetCurrent() - start) * 1000,
                    note: nil
                )
            }
            return failure(nil)
        }

        guard let keyURL = URL(string: "https://openrouter.ai/api/v1/key"),
              let creditsURL = URL(string: "https://openrouter.ai/api/v1/credits") else {
            return failure("OpenRouter endpoint unavailable")
        }

        async let keyRequest = try? SecureHTTP.get(
            url: keyURL,
            headers: ["User-Agent": "AgentPace/1.0"],
            bearerToken: token,
            timeout: 8,
            maxBytes: 131_072
        )
        async let creditsRequest = try? SecureHTTP.get(
            url: creditsURL,
            headers: ["User-Agent": "AgentPace/1.0"],
            bearerToken: token,
            timeout: 8,
            maxBytes: 65_536
        )
        let (keyResponse, creditsResponse) = await (keyRequest, creditsRequest)

        guard let keyResponse else {
            return failure("Could not reach OpenRouter. Check your connection and try again.")
        }
        guard keyResponse.statusCode == 200 else {
            if keyResponse.statusCode == 401 || keyResponse.statusCode == 403 {
                return failure("OpenRouter rejected this key. Reconnect OpenRouter to refresh it.")
            }
            return failure("OpenRouter returned HTTP \(keyResponse.statusCode). Try again shortly.")
        }
        let creditsBody = creditsResponse.flatMap { $0.statusCode == 200 ? $0.data : nil }
        guard let reading = parseOpenRouterUsage(keyResponse.data, creditsBody: creditsBody, account: account, now: now) else {
            return failure("OpenRouter returned an unexpected response.")
        }
        return ProviderFetchResult(
            provider: .openrouter,
            accountID: account.id,
            accountLabel: accountLabel,
            quota: reading.quota,
            source: .openRouterAPI,
            elapsedMs: (CFAbsoluteTimeGetCurrent() - start) * 1000,
            note: reading.note
        )
    }

    static func parseOpenRouterUsage(
        _ keyBody: Data, creditsBody: Data? = nil, account: ProviderAccount, now: Date
    ) -> (quota: ProviderQuota, note: String?)? {
        guard let keyData = (try? JSONDecoder().decode(OpenRouterKeyResponse.self, from: keyBody))?.data else { return nil }
        let creditsData = creditsBody.flatMap { (try? JSONDecoder().decode(OpenRouterCreditsResponse.self, from: $0))?.data }
        let accountLabel = account.isDefault ? nil : account.displayName

        func timeLeft(resetsAt: Date?, minutes: Int, left: Double) -> Double {
            guard let resetsAt else { return left }
            let total = Double(max(1, minutes)) * 60.0
            return max(0, min(100, (max(0, resetsAt.timeIntervalSince(now)) / total) * 100.0))
        }

        // Session window: free-model daily request allowance, resetting at UTC midnight.
        let session: QuotaWindowMetrics
        if let freeLeft = keyData.freeModelDailyRequests?.leftPercent {
            let midnight = nextOpenRouterReset(after: now, interval: "daily")
            session = .make(label: "Today", shortWindow: "24h", windowMinutes: 1440,
                            leftPercent: freeLeft, resetsAt: midnight, now: now)
        } else {
            session = QuotaWindowMetrics.make(label: "Today", shortWindow: "24h", windowMinutes: 1440,
                                              leftPercent: 100, resetsAt: nil, now: now).markingUnknown()
        }

        // Weekly-style window: enforced budget first, then account credits, then a key cap.
        let budget = keyData.effectiveBudget ?? keyData.budgets?.first
        let weekly: QuotaWindowMetrics
        if let budget, let limit = budget.limitUSD, limit > 0 {
            let remaining = max(0, min(limit, budget.remainingUSD ?? (limit - (budget.spendUSD ?? 0))))
            let left = (remaining / limit) * 100.0
            let interval = budget.resetInterval
            let minutes: Int
            let short: String
            switch interval {
            case "daily": minutes = 1440; short = "24h"
            case "weekly": minutes = 10080; short = "7d"
            case "monthly": minutes = 43200; short = "30d"
            default: minutes = 43200; short = "all"
            }
            let resetsAt = budget.resetsAt.flatMap(parseISO8601Date)
                ?? (interval != nil ? nextOpenRouterReset(after: now, interval: interval!) : nil)
            let label = budget.scope == "key_limit" ? "Key limit" : "Budget"
            weekly = QuotaWindowMetrics(
                label: label,
                shortWindow: short,
                leftPercent: left,
                timeLeftPercent: timeLeft(resetsAt: resetsAt, minutes: minutes, left: left),
                resetsAt: resetsAt,
                windowMinutes: minutes
            )
        } else if let credits = creditsData, let total = credits.totalCredits, total > 0 {
            let used = credits.totalUsage ?? 0
            let remaining = max(0, min(total, total - used))
            let left = (remaining / total) * 100.0
            weekly = QuotaWindowMetrics(
                label: "Credits",
                shortWindow: String(format: "$%.2f", remaining),
                leftPercent: left,
                timeLeftPercent: left,
                resetsAt: nil,
                windowMinutes: 43200
            )
        } else if let limit = keyData.limit, limit > 0, let remainingRaw = keyData.limitRemaining {
            let remaining = max(0, min(limit, remainingRaw))
            let left = (remaining / limit) * 100.0
            let interval = keyData.limitReset
            let minutes: Int
            let short: String
            switch interval {
            case "daily": minutes = 1440; short = "24h"
            case "weekly": minutes = 10080; short = "7d"
            case "monthly": minutes = 43200; short = "30d"
            default: minutes = 43200; short = "all"
            }
            let resetsAt = interval != nil ? nextOpenRouterReset(after: now, interval: interval!) : nil
            weekly = QuotaWindowMetrics(
                label: "Key limit",
                shortWindow: short,
                leftPercent: left,
                timeLeftPercent: timeLeft(resetsAt: resetsAt, minutes: minutes, left: left),
                resetsAt: resetsAt,
                windowMinutes: minutes
            )
        } else {
            // Connected key with no spend cap: still show live daily usage without inventing a limit.
            let spent = keyData.usageWeekly ?? keyData.usage ?? 0
            weekly = QuotaWindowMetrics(
                label: "No cap",
                shortWindow: String(format: "$%.2f", spent),
                leftPercent: 100,
                timeLeftPercent: 100,
                resetsAt: nil,
                windowMinutes: 43200
            )
        }

        let quota = ProviderQuota(
            provider: .openrouter,
            accountID: account.id,
            accountLabel: accountLabel,
            session: session,
            weekly: weekly,
            updatedAt: now
        )
        let note: String? = (budget == nil && creditsData == nil && keyData.limit == nil)
            ? "No spend cap on this key. Set a key limit in OpenRouter to track a percentage."
            : nil
        return (quota, note)
    }

    private static func nextOpenRouterReset(after now: Date, interval: String) -> Date? {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0) ?? .current
        switch interval {
        case "daily":
            let start = calendar.startOfDay(for: now)
            return calendar.date(byAdding: .day, value: 1, to: start)
        case "weekly":
            // OpenRouter weeks start Monday at 00:00 UTC.
            var components = calendar.dateComponents([.yearForWeekOfYear, .weekOfYear], from: now)
            components.weekday = 2
            components.hour = 0
            components.minute = 0
            components.second = 0
            if let monday = calendar.date(from: components), monday > now {
                return monday
            }
            guard let nextWeek = calendar.date(byAdding: .weekOfYear, value: 1, to: now) else { return nil }
            var nextComponents = calendar.dateComponents([.yearForWeekOfYear, .weekOfYear], from: nextWeek)
            nextComponents.weekday = 2
            nextComponents.hour = 0
            nextComponents.minute = 0
            nextComponents.second = 0
            return calendar.date(from: nextComponents)
        case "monthly":
            let start = calendar.date(from: calendar.dateComponents([.year, .month], from: now)) ?? now
            return calendar.date(byAdding: .month, value: 1, to: start)
        default:
            return nil
        }
    }

    // MARK: 5. Universal Local Drop-In JSON Hooks (`~/.config/agentpace/providers/<provider>.json`)

    private struct DropInProviderJSON: Decodable {
        let sessionLeft: Double?
        let sessionResetsAt: String?
        let sessionWindowMinutes: Int?
        let sessionLabel: String?
        let weeklyLeft: Double?
        let weeklyResetsAt: String?
        let weeklyWindowMinutes: Int?
        let weeklyLabel: String?
        let name: String?
        let accent: String?
        let accentHex: String?
        let color: String?
        let statusPageURL: String?
        let dashboardURL: String?
        let usageDashboardURL: String?
    }

    private static func dropInDirectoryURL() -> URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".config/agentpace/providers", isDirectory: true)
    }

    private static func isTrustedDropInDirectory(_ url: URL) -> Bool {
        var st = stat()
        guard lstat(url.path, &st) == 0,
              (st.st_mode & S_IFMT) == S_IFDIR,
              (st.st_mode & S_IWOTH) == 0,
              (st.st_uid == 0 || st.st_uid == getuid()) else {
            return false
        }
        return true
    }

    /// Discovers custom providers from `~/.config/agentpace/providers/<id>.json`.
    private static func discoverCustomProviders() -> [CustomProviderDefinition] {
        let dir = dropInDirectoryURL()
        guard isTrustedDropInDirectory(dir),
              let entries = try? FileManager.default.contentsOfDirectory(
                  at: dir,
                  includingPropertiesForKeys: nil,
                  options: [.skipsHiddenFiles]
              ) else {
            return []
        }
        var definitions: [CustomProviderDefinition] = []
        var seenIDs = Set<String>()
        for url in entries.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }).prefix(64) {
            let lowered = url.lastPathComponent.lowercased()
            guard lowered.hasSuffix(".json") else { continue }
            let id = String(lowered.dropLast(5))
            guard !TrackedProvider.builtInIDs.contains(id),
                  TrackedProvider.isValidCustomProviderID(id) else { continue }
            guard seenIDs.insert(id).inserted else { continue }
            if definitions.count >= CustomProviderDefinition.maxCount {
                logger.warning("Ignoring extra drop-in provider beyond the \(CustomProviderDefinition.maxCount)-provider limit.")
                break
            }
            guard let file = SecureFile.read(at: url, maxBytes: 65_536),
                  let d = try? JSONDecoder().decode(DropInProviderJSON.self, from: file.data),
                  d.sessionLeft != nil || d.weeklyLeft != nil else { continue }
            guard let definition = CustomProviderDefinition(
                id: id,
                name: d.name,
                accentHex: d.accentHex ?? d.accent ?? d.color,
                statusPageURL: d.statusPageURL,
                usageDashboardURL: d.dashboardURL ?? d.usageDashboardURL
            ) else {
                logger.warning("Skipping invalid custom provider definition for \(id, privacy: .public).")
                continue
            }
            definitions.append(definition)
        }
        return definitions
    }

    private static func sanitizedLabel(_ raw: String?, fallback: String) -> String {
        guard let raw else { return fallback }
        let scalars = raw.unicodeScalars.filter { scalar in
            scalar.value >= 0x20 && scalar.value != 0x7F && !(0x80...0x9F).contains(scalar.value)
        }
        let trimmed = String(String.UnicodeScalarView(scalars)).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return fallback }
        return String(trimmed.prefix(32))
    }

    private static func loadDropInQuota(
        for provider: TrackedProvider,
        account: ProviderAccount? = nil,
        now: Date
    ) -> ProviderQuota? {
        let resolvedAccount = account ?? ProviderAccount.defaultAccount(for: provider)
        let url = resolvedAccount.expandedDropInURL
        guard let file = SecureFile.read(at: url, maxBytes: 65_536),
              let d = try? JSONDecoder().decode(DropInProviderJSON.self, from: file.data),
              d.sessionLeft != nil || d.weeklyLeft != nil else {
            logger.warning("Skipping malformed local quota JSON for \(provider.rawValue, privacy: .public).")
            return nil
        }

        func build(label: String, defaultMins: Int, left: Double?, resetsStr: String?, mins: Int?) -> QuotaWindowMetrics? {
            let m = mins ?? defaultMins
            if let resetsStr, resetsStr.utf8.count > 64 { return nil }
            let r = resetsStr.flatMap(parseISO8601Date)
            guard resetsStr == nil || r != nil,
                  QuotaWindowMetrics.hasValidTiming(windowMinutes: m, resetEpoch: r?.timeIntervalSince1970, at: now) else {
                return nil
            }
            let short = m >= 40000 ? "30d" : m >= 1440 ? "\(m / 1440)d" : "\(max(1, m / 60))h"
            guard let left, (0...100).contains(left) else {
                return QuotaWindowMetrics.make(
                    label: label, shortWindow: short, windowMinutes: m,
                    leftPercent: 100, resetsAt: nil, now: now
                ).markingUnknown()
            }
            let tl: Double = {
                guard let r else { return left }
                return max(0, min(100, (max(0, r.timeIntervalSince(now)) / (Double(m) * 60.0)) * 100.0))
            }()
            return QuotaWindowMetrics(label: label, shortWindow: short, leftPercent: left, timeLeftPercent: tl, resetsAt: r, windowMinutes: m)
        }

        let updatedAtEpoch = file.modificationDate.timeIntervalSince1970
        guard QuotaWindowMetrics.isValidEpoch(updatedAtEpoch, at: now),
              let session = build(
                label: sanitizedLabel(d.sessionLabel, fallback: "Session"),
                defaultMins: 300, left: d.sessionLeft, resetsStr: d.sessionResetsAt, mins: d.sessionWindowMinutes
              ),
              let weekly = build(
                label: sanitizedLabel(d.weeklyLabel, fallback: "Weekly"),
                defaultMins: 10080, left: d.weeklyLeft, resetsStr: d.weeklyResetsAt, mins: d.weeklyWindowMinutes
              ) else {
            logger.warning("Skipping invalid local quota timing for \(provider.rawValue, privacy: .public).")
            return nil
        }
        return ProviderQuota(
            provider: provider,
            accountID: resolvedAccount.id,
            accountLabel: resolvedAccount.isDefault ? nil : resolvedAccount.displayName,
            session: session,
            weekly: weekly,
            updatedAt: file.modificationDate
        )
    }

    // MARK: 1. Codex (Official `codex app-server` JSON-RPC -> Local Rollout Log Fallback)

    public static func fetchCodex(preferences: FetchPreferences = .loadFromDefaults(), now: Date = Date()) async -> ProviderFetchResult {
        await fetchCodex(account: ProviderAccount.defaultAccount(for: .codex), preferences: preferences, now: now)
    }

    private static func missingCodexConfig(for account: ProviderAccount) -> ProviderFetchResult? {
        guard account.provider == .codex, !account.isDefault, account.expandedConfigDirectoryURL == nil else { return nil }
        return ProviderFetchResult(provider: .codex, accountID: account.id, accountLabel: account.displayName,
                                   quota: nil, source: .unavailable, elapsedMs: 0,
                                   note: "No Codex config directory for this account")
    }

    public static func fetchCodex(account: ProviderAccount, preferences: FetchPreferences = .loadFromDefaults(), now: Date = Date()) async -> ProviderFetchResult {
        await fetchCodex(account: account, preferences: preferences, now: now, codexHistoryReadFailed: false)
    }

    private static func fetchCodex(account: ProviderAccount, preferences: FetchPreferences, now: Date,
                                   codexHistoryReadFailed: Bool) async -> ProviderFetchResult {
        let defaultRoot = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".codex", isDirectory: true)
        return await fetchCodex(account: account, preferences: preferences, now: now, defaultCodexRoot: defaultRoot,
                                resetHistoryStore: .shared, codexHistoryReadFailed: codexHistoryReadFailed) { account, date in
            let reading = await ResetCodexReader.read(account: account, at: date)
            if let profile = ResetProfileKey(account: account) {
                try? ResetHistoryStore.shared.recordCodex(reading, for: profile, at: date)
            }
            return reading
        }
    }

    static func fetchCodex(
        account: ProviderAccount, preferences: FetchPreferences, now: Date, defaultCodexRoot: URL,
        resetHistoryStore: ResetHistoryStore? = nil,
        codexHistoryReadFailed: Bool = false,
        readAppServer: @escaping @Sendable (ProviderAccount, Date) async -> ResetCodexReader.Reading?
    ) async -> ProviderFetchResult {
        if let unavailable = missingCodexConfig(for: account) { return unavailable }
        return await Task.detached(priority: .userInitiated) {
            let start = CFAbsoluteTimeGetCurrent()
            var history = CodexQuotaHistoryCheck(readFailed: codexHistoryReadFailed)
            var verifiedServerProfile: ResetProfileKey?

            func result(quota: ProviderQuota?, source: ProviderDataSource, note: String? = nil,
                        partial: CodexPartialQuota? = nil) -> ProviderFetchResult {
                var response = ProviderFetchResult(provider: .codex, accountID: account.id,
                    accountLabel: account.isDefault ? nil : account.displayName, quota: quota, source: source,
                    elapsedMs: (CFAbsoluteTimeGetCurrent() - start) * 1000, note: note)
                response.codexPartialQuota = partial
                response.verifiedCodexServerProfile = verifiedServerProfile
                return applyingCodexHistory(history, to: response)
            }

            guard let profile = ResetProfileKey(account: account), profile.provider == .codex else {
                return result(quota: nil, source: .unavailable)
            }
            history.combine(.read(for: profile, store: resetHistoryStore))
            // Only a complete recent rollout can skip the app-server quota read.
            let recent = history.readFailed ? nil : parseLatestCodexSessionLog(
                now: now, account: account, defaultCodexRoot: defaultCodexRoot, recentDaysOnly: true, after: history.cutoff
            )
            if let recent, now.timeIntervalSince(recent.observedAt) <= 120,
               let quota = recent.completeQuota(for: account) {
                history.combine(.read(for: profile, store: resetHistoryStore))
                if !history.readFailed, history.cutoff.map({ recent.observedAt > $0 }) ?? true {
                    return result(quota: quota, source: .codexSessionLog, note: "From active local session")
                }
            }

            var partial: CodexPartialQuota?
            let serverReading = preferences.credentialUseAllowed ? await readAppServer(account, now) : nil
            // Hold any failure for this refresh, even if a later read succeeds.
            history.combine(.read(for: profile, store: resetHistoryStore))
            if let reading = serverReading,
               reading.scope.profile == profile, let limits = reading.limits,
               let quotaReading = makeCodexQuotaReading(limits, observedAt: reading.credits.checkedAt,
                                                        now: now) {
                if reading.scope.providerAccountKey != nil, quotaReading.observedAt == now {
                    verifiedServerProfile = profile
                }
                let expected = ResetAdvice.expectedWindows(for: reading.scope)
                let observedWindows = Set(reading.quotaReadings.map(\.window))
                let singleReportedWindow = observedWindows.count == 1
                    && ((limits.primary != nil) != (limits.secondary != nil))
                let verifiedSingleWindow = reading.scope.providerAccountKey != nil
                    && observedWindows.count == 1 && expected == observedWindows
                let publishSingleWindow = verifiedSingleWindow || (expected == nil && singleReportedWindow)
                if verifiedSingleWindow {
                    history.cutoff = max(history.cutoff ?? reading.credits.checkedAt, reading.credits.checkedAt)
                }
                let passesCutoff = verifiedSingleWindow
                    ? (history.cutoff.map { quotaReading.observedAt >= $0 } ?? true)
                    : (history.cutoff.map { quotaReading.observedAt > $0 } ?? true)
                if let quota = quotaReading.completeQuota(for: account, verifiedSingleWindow: publishSingleWindow) {
                    if passesCutoff {
                        return result(quota: quota, source: .codexAppServer)
                    }
                } else {
                    partial = quotaReading.partialQuota(profile: profile, source: .codexAppServer)
                }
            }

            if history.readFailed {
                return result(quota: nil, source: partial?.source ?? .unavailable,
                              note: "Codex reset history could not be read", partial: partial)
            }
            let eligibleRecent = recent.flatMap { reading in
                history.cutoff.map { reading.observedAt > $0 } == false ? nil : reading
            }
            let latestLog = eligibleRecent ?? parseLatestCodexSessionLog(now: now, account: account,
                                                                      defaultCodexRoot: defaultCodexRoot, after: history.cutoff)
            if let quota = latestLog?.completeQuota(for: account) {
                return result(quota: quota, source: .codexSessionLog, note: "From latest local session", partial: partial)
            }

            // Rollouts do not identify the provider login, so keep readings from one source.
            if let partial = partial ?? latestLog?.partialQuota(profile: profile, source: .codexSessionLog) {
                return result(quota: nil, source: partial.source, note: "One Codex quota window is unavailable", partial: partial)
            }

            let note = preferences.credentialUseAllowed ? "Install Codex CLI (`codex login`)" : "No local Codex quota log found"
            return result(quota: nil, source: .unavailable, note: note)
        }.value
    }

    private struct QuotaReading {
        let session: QuotaWindowMetrics?
        let weekly: QuotaWindowMetrics?
        let observedAt: Date

        func completeQuota(for account: ProviderAccount, verifiedSingleWindow: Bool = false) -> ProviderQuota? {
            if let session, session.windowMinutes == 300, let weekly {
                return ProviderQuota(provider: account.provider, accountID: account.id, accountLabel: account.isDefault ? nil : account.displayName,
                                     session: session, weekly: weekly, updatedAt: observedAt, planWindowLayout: .dual)
            }
            guard verifiedSingleWindow else { return nil }
            if let weekly, session == nil {
                let unusedSession = QuotaWindowMetrics.make(label: "Session", shortWindow: "5h", windowMinutes: 300,
                                                            leftPercent: 100, resetsAt: nil, now: observedAt).markingUnknown()
                return ProviderQuota(provider: account.provider, accountID: account.id, accountLabel: account.isDefault ? nil : account.displayName,
                                     session: unusedSession, weekly: weekly, updatedAt: observedAt, planWindowLayout: .weeklyOnly)
            }
            if let session, weekly == nil {
                let unusedWeekly = QuotaWindowMetrics.make(label: "Weekly", shortWindow: "7d", windowMinutes: 10_080,
                                                           leftPercent: 100, resetsAt: nil, now: observedAt).markingUnknown()
                return ProviderQuota(provider: account.provider, accountID: account.id, accountLabel: account.isDefault ? nil : account.displayName,
                                     session: session, weekly: unusedWeekly, updatedAt: observedAt, planWindowLayout: .sessionOnly)
            }
            return nil
        }

        func partialQuota(profile: ResetProfileKey, source: ProviderDataSource) -> ProviderPartialQuota {
            ProviderPartialQuota(profile: profile, session: session, weekly: weekly, observedAt: observedAt, source: source)
        }
    }

    private static func makeCodexQuotaReading(
        _ limits: ResetCodexReader.Limits, observedAt: Date, now: Date
    ) -> QuotaReading? {
        guard QuotaWindowMetrics.isValidEpoch(observedAt.timeIntervalSince1970, at: now) else { return nil }
        var session: QuotaWindowMetrics?
        var weekly: QuotaWindowMetrics?
        for (kind, window) in limits.windows {
            switch kind {
            case .session: session = makeCodexWindow(label: "Session", window: window, now: now)
            case .monthly: session = makeCodexWindow(label: "Monthly", window: window, now: now)
            case .weekly: weekly = makeCodexWindow(label: "Weekly", window: window, now: now)
            }
        }
        guard session != nil || weekly != nil else { return nil }
        return QuotaReading(session: session, weekly: weekly, observedAt: observedAt)
    }

    private static func makeCodexWindow(
        label: String,
        window: ResetCodexReader.Window?,
        now: Date
    ) -> QuotaWindowMetrics? {
        guard let window, let used = window.usedPercent, (0...100).contains(used),
              let windowMins = window.windowDurationMins else { return nil }
        let resetsEpoch = window.resetsAt
        guard QuotaWindowMetrics.hasValidTiming(windowMinutes: windowMins, resetEpoch: resetsEpoch, at: now) else {
            logger.warning("Skipping invalid Codex quota timing.")
            return nil
        }
        let shortWindow: String
        if windowMins.isMultiple(of: 1440) {
            shortWindow = "\(windowMins / 1440)d"
        } else if windowMins.isMultiple(of: 60) {
            shortWindow = "\(windowMins / 60)h"
        } else {
            shortWindow = "\(windowMins)m"
        }
        return QuotaWindowMetrics.make(
            label: label,
            shortWindow: shortWindow,
            windowMinutes: windowMins,
            leftPercent: 100 - used,
            resetsAt: resetsEpoch.map { Date(timeIntervalSince1970: $0) },
            now: now
        )
    }

    private struct RolloutEvent: Decodable {
        let timestamp: String?
        let payload: Payload?

        func observationTime(at now: Date) -> Date? {
            guard let timestamp, timestamp.utf8.count <= 64,
                  let match = timestamp.wholeMatch(of: #/([0-9]{4})-([0-9]{2})-([0-9]{2})T(?:[01][0-9]|2[0-3]):[0-5][0-9]:[0-5][0-9](\.[0-9]+)?(?:Z|[+-](?:[01][0-9]|2[0-3]):?[0-5][0-9])/#),
                  DateComponents(year: Int(match.1), month: Int(match.2), day: Int(match.3))
                    .isValidDate(in: Calendar(identifier: .gregorian)),
                  let date = try? Date.ISO8601FormatStyle(includingFractionalSeconds: match.4 != nil).parse(timestamp),
                  date <= now else { return nil }
            return date
        }

        struct Payload: Decodable {
            let rateLimits: ResetCodexReader.Limits?
        }
    }

    private static func parseLatestCodexSessionLog(
        now: Date,
        account: ProviderAccount,
        defaultCodexRoot: URL,
        recentDaysOnly: Bool = false,
        after cutoff: Date? = nil
    ) -> QuotaReading? {
        guard missingCodexConfig(for: account) == nil else { return nil }
        let codexRoot = account.expandedConfigDirectoryURL ?? defaultCodexRoot
        let sessionsRoot = codexRoot.appendingPathComponent("sessions", isDirectory: true)

        let roots: [URL]
        if recentDaysOnly {
            // Codex stores rollouts under sessions/YYYY/MM/DD. Checking just the
            // last two day folders avoids traversing a long-lived session history.
            var candidates: [URL] = []
            let calendar = Calendar.current
            for dayOffset in 0...1 {
                let day = calendar.date(byAdding: .day, value: -dayOffset, to: now) ?? now
                let components = calendar.dateComponents([.year, .month, .day], from: day)
                guard let year = components.year, let month = components.month, let dayOfMonth = components.day else { continue }
                candidates.append(
                    sessionsRoot
                        .appendingPathComponent(String(year), isDirectory: true)
                        .appendingPathComponent(String(format: "%02d", month), isDirectory: true)
                        .appendingPathComponent(String(format: "%02d", dayOfMonth), isDirectory: true)
                )
            }
            roots = candidates
        } else {
            roots = [sessionsRoot]
        }

        var newestURL: URL?
        var newestDate: Date = .distantPast
        let fm = FileManager.default
        for root in roots {
            guard let enumerator = fm.enumerator(
                at: root,
                includingPropertiesForKeys: [.contentModificationDateKey, .isRegularFileKey],
                options: [.skipsHiddenFiles]
            ) else { continue }
            for case let fileURL as URL in enumerator {
                guard fileURL.pathExtension == "jsonl" else { continue }
                var st = stat()
                guard lstat(fileURL.path, &st) == 0,
                      (st.st_mode & S_IFMT) == S_IFREG,
                      (st.st_uid == 0 || st.st_uid == getuid()),
                      (st.st_mode & (S_IWGRP | S_IWOTH)) == 0 else { continue }
                let mod = Date(
                    timeIntervalSince1970: Double(st.st_mtimespec.tv_sec)
                        + Double(st.st_mtimespec.tv_nsec) / 1_000_000_000
                )
                guard mod > newestDate else { continue }
                newestDate = mod
                newestURL = fileURL
            }
        }

        guard let newestURL,
              let file = SecureFile.read(at: newestURL, maxBytes: 262_144, tail: true),
              let text = String(data: file.data, encoding: .utf8) else {
            return nil
        }
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        for line in text.split(separator: "\n").reversed() {
            guard line.contains("\"rate_limits\""), let lineData = line.data(using: .utf8) else { continue }
            guard let event = try? decoder.decode(RolloutEvent.self, from: lineData) else {
                logger.warning("Skipping malformed Codex quota entry in local session log.")
                continue
            }
            // The file may have received unrelated events since the quota was observed.
            if let limits = event.payload?.rateLimits, let observedAt = event.observationTime(at: now),
               cutoff.map({ observedAt > $0 }) ?? true,
               let reading = makeCodexQuotaReading(limits, observedAt: observedAt, now: now) {
                return reading
            }
        }
        return nil
    }

    // MARK: 2. Antigravity (Official `agy usage --json` CLI)

    private struct AgyUsageResponse: Decodable {
        let status: String?
        let command: CommandData?

        struct CommandData: Decodable {
            let data: UsageData?
        }

        struct UsageData: Decodable {
            let groups: [Group]?
        }

        struct Group: Decodable {
            let name: String?
            let buckets: [Bucket]?
        }

        enum Window: String {
            case session = "5h"
            case weekly = "weekly"

            static func classify(window: String?, id: String?) -> Self? {
                var claims = Set<Self>()
                if let explicit = window?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
                   !explicit.isEmpty {
                    guard let identified = Self(rawValue: explicit) else { return nil }
                    claims.insert(identified)
                }
                let tokens = (id ?? "").lowercased().split { !$0.isLetter && !$0.isNumber }
                claims.formUnion(tokens.compactMap { Self(rawValue: String($0)) })
                return claims.count == 1 ? claims.first : nil
            }
        }

        struct Bucket: Decodable {
            let window: Window?
            let remainingFraction: Double?
            let resetTime: String?

            private enum CodingKeys: String, CodingKey {
                case id, window
                case remainingFraction = "remaining_fraction"
                case resetTime = "reset_time"
            }

            init(from decoder: Decoder) throws {
                let fields = try decoder.container(keyedBy: CodingKeys.self)
                window = try? Window.classify(
                    window: fields.decodeIfPresent(String.self, forKey: .window),
                    id: fields.decodeIfPresent(String.self, forKey: .id)
                )
                // A malformed metric still counts toward this window's row total.
                remainingFraction = try? fields.decode(Double.self, forKey: .remainingFraction)
                resetTime = try? fields.decode(String.self, forKey: .resetTime)
            }
        }
    }

    public static func fetchAntigravity(preferences: FetchPreferences = .loadFromDefaults(), now: Date = Date()) async -> ProviderFetchResult {
        await fetchAntigravity(account: ProviderAccount.defaultAccount(for: .antigravity), preferences: preferences, now: now)
    }

    public static func fetchAntigravity(account: ProviderAccount, preferences: FetchPreferences = .loadFromDefaults(), now: Date = Date()) async -> ProviderFetchResult {
        await Task.detached(priority: .userInitiated) {
            let start = CFAbsoluteTimeGetCurrent()
            let accountID = account.id
            let accountLabel = account.isDefault ? nil : account.displayName
            guard preferences.credentialUseAllowed else {
                return ProviderFetchResult(provider: .antigravity, accountID: accountID, accountLabel: accountLabel, quota: nil, source: .unavailable, elapsedMs: (CFAbsoluteTimeGetCurrent() - start) * 1000, note: "Credential-free mode is enabled")
            }
            guard let binary = SecureSubprocess.resolveTrustedBinary("agy") else {
                let ms = (CFAbsoluteTimeGetCurrent() - start) * 1000
                return ProviderFetchResult(
                    provider: .antigravity,
                    accountID: accountID,
                    accountLabel: accountLabel,
                    quota: nil,
                    source: .unavailable,
                    elapsedMs: ms,
                    note: "Install Antigravity CLI (`agy login`)"
                )
            }

            if let data = await SecureSubprocess.runAsync(
                binary: binary,
                arguments: ["usage", "--json"],
                timeoutSeconds: 8.0
            ),
               let quota = parseAntigravityCLIUsage(data, account: account, now: now) {
                let ms = (CFAbsoluteTimeGetCurrent() - start) * 1000
                return ProviderFetchResult(
                    provider: .antigravity,
                    accountID: accountID,
                    accountLabel: accountLabel,
                    quota: quota,
                    source: .antigravityCLI,
                    elapsedMs: ms,
                    note: nil
                )
            }

            let ms = (CFAbsoluteTimeGetCurrent() - start) * 1000
            return ProviderFetchResult(
                provider: .antigravity,
                accountID: accountID,
                accountLabel: accountLabel,
                quota: nil,
                source: .unavailable,
                elapsedMs: ms,
                note: "Run `agy login` to enable"
            )
        }.value
    }

    static func parseAntigravityCLIUsage(_ data: Data, account: ProviderAccount, now: Date) -> ProviderQuota? {
        guard let decoded = try? JSONDecoder().decode(AgyUsageResponse.self, from: data),
              let groups = decoded.command?.data?.groups else { return nil }

        // Prefer Gemini Models group (primary Antigravity quota).
        let group = groups.first(where: { ($0.name ?? "").lowercased().contains("gemini") }) ?? groups.first
        guard let buckets = group?.buckets else { return nil }
        var candidates: [AgyUsageResponse.Window: [AgyUsageResponse.Bucket]] = [:]
        for bucket in buckets {
            guard let window = bucket.window else { continue }
            candidates[window, default: []].append(bucket)
        }
        func uniqueBucket(_ window: AgyUsageResponse.Window) -> AgyUsageResponse.Bucket? {
            guard let matches = candidates[window], matches.count == 1 else { return nil }
            return matches.first
        }
        let session = makeAgyWindow(label: "Session", shortWindow: "5h", defaultMins: 300, bucket: uniqueBucket(.session), now: now)
        let weekly = makeAgyWindow(label: "Weekly", shortWindow: "7d", defaultMins: 10080, bucket: uniqueBucket(.weekly), now: now)
        return ProviderQuota(
            provider: .antigravity,
            accountID: account.id,
            accountLabel: account.isDefault ? nil : account.displayName,
            session: session,
            weekly: weekly,
            updatedAt: now
        )
    }

    private static func makeAgyWindow(
        label: String,
        shortWindow: String,
        defaultMins: Int,
        bucket: AgyUsageResponse.Bucket?,
        now: Date
    ) -> QuotaWindowMetrics {
        let fraction = bucket?.remainingFraction.flatMap { value in
            value.isFinite && (0...1).contains(value) ? value : nil
        }
        let reset = bucket?.resetTime.flatMap(parseISO8601Date).flatMap {
            QuotaWindowMetrics.isValidEpoch($0.timeIntervalSince1970, at: now) ? $0 : nil
        }
        return QuotaWindowMetrics.make(
            label: label,
            shortWindow: shortWindow,
            windowMinutes: defaultMins,
            leftPercent: fraction.map { $0 * 100 } ?? 100,
            resetsAt: fraction == nil ? nil : reset,
            now: now
        )
    }

    // MARK: 3. Claude (Fresh StatusLine Cache -> `claude -p /usage` -> Opt-in Keychain OAuth API -> Last Known)

    /// How often each Claude account is asked for its usage. Starting Claude Code takes seconds,
    /// so the three-minute background sync only does it on every third or fourth run.
    static let claudeUsageInterval: TimeInterval = 10 * 60
    private static let claudeUsageAttemptPrefix = "agentpace.claudeUsage.lastAttempt."

    struct ClaudeSources {
        let localCache: URL?
        let credentialFile: URL?
        let permitsPrimaryKeychain: Bool

        init(account: ProviderAccount, homeDirectory: URL) {
            if let config = account.expandedConfigDirectoryURL {
                localCache = config.appendingPathComponent("agentpace/claude-usage.json")
                credentialFile = config.appendingPathComponent(".credentials.json")
                permitsPrimaryKeychain = false
            } else if account.isDefault {
                localCache = homeDirectory.appendingPathComponent(".config/agentpace/claude-usage.json")
                credentialFile = homeDirectory.appendingPathComponent(".claude/.credentials.json")
                permitsPrimaryKeychain = true
            } else {
                localCache = nil
                credentialFile = nil
                permitsPrimaryKeychain = false
            }
        }
    }

    struct ClaudeUsageThrottle {
        private var scopedAttempts: [ResetProfileKey: Date] = [:]

        mutating func claim(
            profile: ResetProfileKey, persistedAttempt: Date, bypassIDThrottle: Bool, force: Bool, now: Date
        ) -> Bool {
            let recent = 0..<StandaloneQuotaFetcher.claudeUsageInterval
            scopedAttempts = scopedAttempts.filter { recent.contains(now.timeIntervalSince($0.value)) }
            let recentlyAttempted = scopedAttempts[profile] != nil
                || (!bypassIDThrottle && recent.contains(now.timeIntervalSince(persistedAttempt)))
            guard !recentlyAttempted || (force && !bypassIDThrottle) else { return false }
            scopedAttempts[profile] = now
            return true
        }
    }

    private static let claudeUsageLock = NSLock()
    private static var claudeUsageThrottle = ClaudeUsageThrottle()

    /// A remapped account can bypass the old ID's timestamp once per profile and interval.
    private static func claimClaudeUsageAttempt(
        account: ProviderAccount, bypassIDThrottle: Bool, force: Bool, now: Date
    ) -> Bool {
        guard let profile = ResetProfileKey(account: account) else { return false }
        let key = claudeUsageAttemptPrefix + account.id
        claudeUsageLock.lock()
        defer { claudeUsageLock.unlock() }
        let persisted = Date(timeIntervalSince1970: UserDefaults.standard.double(forKey: key))
        guard claudeUsageThrottle.claim(profile: profile, persistedAttempt: persisted,
                                        bypassIDThrottle: bypassIDThrottle, force: force, now: now) else { return false }
        UserDefaults.standard.set(now.timeIntervalSince1970, forKey: key)
        return true
    }

    /// Asks Claude Code for the account's usage. It is a local command: no model call and no quota
    /// spent, and Claude Code uses its own sign-in, so AgentPace never sees a token.
    private static func fetchClaudeCodeUsage(account: ProviderAccount, now: Date) async -> ProviderQuota? {
        guard let binary = SecureSubprocess.resolveTrustedBinary("claude") else { return nil }
        var environment = ["DISABLE_AUTOUPDATER": "1"]
        if let dir = account.expandedConfigDirectoryURL { environment["CLAUDE_CONFIG_DIR"] = dir.path }
        guard let data = await SecureSubprocess.runAsync(
            binary: binary,
            arguments: [
                "-p", "/usage", "--output-format", "json", "--no-session-persistence",
                // Skip the user's MCP servers, hooks and plugins; they are not needed to read a number.
                "--strict-mcp-config", "--mcp-config", #"{"mcpServers":{}}"#, "--setting-sources", "",
            ],
            timeoutSeconds: 30,
            environmentOverrides: environment
        ) else { return nil }
        guard let quota = parseClaudeCodeUsage(data, account: account, now: now) else {
            logger.warning("Claude Code usage output was not recognised.")
            return nil
        }
        return quota
    }

    private struct ClaudeCodeResult: Decodable {
        let is_error: Bool?
        let result: String?
    }

    /// Reads the "Current session" and "Current week (all models)" lines. Anything unexpected
    /// returns nil, so a wording change shows an ageing number instead of a wrong one.
    static func parseClaudeCodeUsage(_ data: Data, account: ProviderAccount, now: Date) -> ProviderQuota? {
        guard let decoded = try? JSONDecoder().decode(ClaudeCodeResult.self, from: data),
              decoded.is_error != true, let text = decoded.result else { return nil }
        let lines = text.split(whereSeparator: \.isNewline).map(String.init)

        func window(prefix: String, label: String, shortWindow: String, minutes: Int) -> QuotaWindowMetrics? {
            guard let line = lines.first(where: { $0.hasPrefix(prefix) }),
                  let match = line.dropFirst(prefix.count).firstMatch(of: #/^\s*(\d{1,3}(?:\.\d+)?)% used/#),
                  let used = Double(match.1), used <= 100 else { return nil }
            var reset: Date?
            if line.contains("resets ") {
                guard let date = parseClaudeResetDate(line, windowMinutes: minutes, now: now) else { return nil }
                reset = date
            }
            return QuotaWindowMetrics.make(
                label: label, shortWindow: shortWindow, windowMinutes: minutes,
                leftPercent: 100 - used, resetsAt: reset, now: now
            )
        }

        guard let session = window(prefix: "Current session:", label: "Session", shortWindow: "5h", minutes: 300),
              let weekly = window(prefix: "Current week (all models):", label: "Weekly", shortWindow: "7d", minutes: 10080) else {
            return nil
        }
        return ProviderQuota(
            provider: .claude,
            accountID: account.id,
            accountLabel: account.isDefault ? nil : account.displayName,
            session: session,
            weekly: weekly,
            updatedAt: now
        )
    }

    /// "resets Dec 28 at 9am (Europe/Copenhagen)" or "resets 5:50pm (Europe/Copenhagen)". The year is
    /// never printed, so take the first match from now on and reject one beyond the window's length.
    private static func parseClaudeResetDate(_ line: String, windowMinutes: Int, now: Date) -> Date? {
        guard let m = line.firstMatch(of: #/resets (?:([A-Z][a-z]{2}) (\d{1,2})(?: at|,) )?(\d{1,2})(?::(\d{2}))?(am|pm) \(([A-Za-z0-9_+\-\/]+)\)/#),
              let zone = TimeZone(identifier: String(m.6)),
              let hour12 = Int(m.3), (1...12).contains(hour12) else { return nil }
        var parts = DateComponents()
        parts.hour = hour12 % 12 + (m.5 == "pm" ? 12 : 0)
        parts.minute = m.4.flatMap { Int($0) } ?? 0
        parts.second = 0
        if let name = m.1, let day = m.2 {
            let months = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"]
            guard let index = months.firstIndex(of: String(name)), let number = Int(day) else { return nil }
            parts.month = index + 1
            parts.day = number
        }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        // Printed to the minute, so a reset due this very minute still counts.
        guard let date = calendar.nextDate(after: now.addingTimeInterval(-120), matching: parts, matchingPolicy: .nextTime),
              date.timeIntervalSince(now) <= Double(windowMinutes) * 60 + 3600 else { return nil }
        return date
    }

    private struct ClaudeOAuthUsageResponse: Decodable {
        let five_hour: Bucket?
        let seven_day: Bucket?

        struct Bucket: Decodable {
            let utilization: Double?
            let resets_at: String?
        }
    }

    private struct ClaudeKeychainEnvelope: Decodable {
        let claudeAiOauth: OAuthPayload?
        struct OAuthPayload: Decodable {
            let accessToken: String?
        }
    }

    public static func fetchClaude(preferences: FetchPreferences = .loadFromDefaults(), now: Date = Date()) async -> ProviderFetchResult {
        await fetchClaude(account: ProviderAccount.defaultAccount(for: .claude), preferences: preferences, now: now)
    }

    public static func fetchClaude(
        account: ProviderAccount,
        preferences: FetchPreferences = .loadFromDefaults(),
        now: Date = Date(),
        forceRefresh: Bool = false
    ) async -> ProviderFetchResult {
        await fetchClaude(account: account, preferences: preferences, now: now, forceRefresh: forceRefresh,
                          excludesCachedQuota: false)
    }

    private static func fetchClaude(
        account: ProviderAccount, preferences: FetchPreferences, now: Date, forceRefresh: Bool,
        excludesCachedQuota: Bool
    ) async -> ProviderFetchResult {
        let sources = ClaudeSources(account: account, homeDirectory: FileManager.default.homeDirectoryForCurrentUser)
        let start = CFAbsoluteTimeGetCurrent()
        let accountID = account.id
        let accountLabel = account.isDefault ? nil : account.displayName

        // 1. Zero-credential local statusline cache (`~/.config/agentpace/claude-usage.json`) if fresh (<10 min)
        if let cached = claudeStatusLineResult(account: account, sources: sources, now: now, lastKnown: false,
                                              startedAt: start) { return cached }

        // 2. Claude Code's own usage report, which works however the user runs Claude Code.
        if preferences.credentialUseAllowed, sources.credentialFile != nil,
           claimClaudeUsageAttempt(account: account, bypassIDThrottle: excludesCachedQuota, force: forceRefresh, now: now),
           let quota = await fetchClaudeCodeUsage(account: account, now: now) {
            let ms = (CFAbsoluteTimeGetCurrent() - start) * 1000
            return ProviderFetchResult(
                provider: .claude,
                accountID: accountID,
                accountLabel: accountLabel,
                quota: quota,
                source: .claudeCodeUsage,
                elapsedMs: ms,
                note: nil
            )
        }

        // 3. Direct Anthropic OAuth Usage API (strict TLS 1.3, ephemeral session, no redirects)
        // Reads from local ~/.claude/.credentials.json (or the account's config dir), or native macOS Keychain for the primary account.
        let keychainToken: () -> String? = {
            sources.permitsPrimaryKeychain ? readClaudeOAuthTokenFromKeychain(preferences: preferences) : nil
        }
        if preferences.effectiveClaudeOAuth,
           let token = readClaudeOAuthTokenFromLocalFile(at: sources.credentialFile) ?? keychainToken(),
           let reading = await fetchClaudeOAuthAPI(accessToken: token, now: now) {
            return claudeResult(reading, account: account, source: .claudeOAuthAPI, startedAt: start)
        }

        // 4. Nothing newer is available right now, so the account
        // keeps its last known values until the weekly window resets.
        if let cached = claudeStatusLineResult(account: account, sources: sources, now: now, lastKnown: true,
                                              startedAt: start) { return cached }

        let ms = (CFAbsoluteTimeGetCurrent() - start) * 1000
        return ProviderFetchResult(
            provider: .claude,
            accountID: accountID,
            accountLabel: accountLabel,
            quota: nil,
            source: .unavailable,
            elapsedMs: ms,
            note: preferences.effectiveClaudeOAuth && sources.permitsPrimaryKeychain
                ? "Click Authorize Claude Keychain in Settings" : "No fresh Claude usage cache found"
        )
    }

    static func claudeStatusLineResult(
        account: ProviderAccount, sources: ClaudeSources, now: Date, lastKnown: Bool, startedAt: CFAbsoluteTime? = nil
    ) -> ProviderFetchResult? {
        let start = startedAt ?? CFAbsoluteTimeGetCurrent()
        guard let reading = loadClaudeLocalCache(at: sources.localCache, now: now,
                                                maxAge: lastKnown ? 7 * 86_400 : claudeUsageInterval),
              !lastKnown || reading.weekly?.resetsAt.map({ $0 > now }) == true else { return nil }
        return claudeResult(reading, account: account, source: .claudeLocalCache, startedAt: start,
                            note: lastKnown ? "Last known Claude Code values" : nil)
    }

    private static func claudeResult(_ reading: QuotaReading, account: ProviderAccount, source: ProviderDataSource,
                                     startedAt: CFAbsoluteTime, note: String? = nil) -> ProviderFetchResult {
        var result = ProviderFetchResult(provider: .claude, accountID: account.id,
            accountLabel: account.isDefault ? nil : account.displayName, quota: reading.completeQuota(for: account),
            source: source, elapsedMs: (CFAbsoluteTimeGetCurrent() - startedAt) * 1000, note: note)
        if result.quota == nil, let profile = ResetProfileKey(account: account) {
            result.claudePartialQuota = reading.partialQuota(profile: profile, source: source)
        }
        return result
    }

    private static func readClaudeOAuthTokenFromLocalFile(at url: URL?) -> String? {
        guard let url, let file = SecureFile.read(at: url, maxBytes: 65_536, policy: .ownerOnlyFile),
              let env = try? JSONDecoder().decode(ClaudeKeychainEnvelope.self, from: file.data),
              let tok = env.claudeAiOauth?.accessToken, !tok.isEmpty else {
            return nil
        }
        return tok
    }

    private static func loadClaudeLocalCache(
        at url: URL?,
        now: Date,
        maxAge: TimeInterval = claudeUsageInterval
    ) -> QuotaReading? {
        guard let url, let file = SecureFile.read(at: url, maxBytes: 65_536) else { return nil }
        let age = now.timeIntervalSince(file.modificationDate)
        guard age >= 0, age < maxAge,
              let decoded = try? JSONDecoder().decode(ClaudeOAuthUsageResponse.self, from: file.data) else {
            return nil
        }
        return makeClaudeQuota(from: decoded, updatedAt: file.modificationDate, now: now)
    }

    public static func authorizeClaudeKeychain(preferences: FetchPreferences) {
        _ = readClaudeOAuthTokenFromKeychain(preferences: preferences, interactive: true)
    }

    /// Reads Claude Code's OAuth token via Apple's native Security.framework (never spawns `security` CLI).
    /// Disables legacy login-keychain modal interaction when `interactive == false` so background sync
    /// never blocks waiting for a Keychain ACL prompt.
    private static func readClaudeOAuthTokenFromKeychain(preferences: FetchPreferences, interactive: Bool = false) -> String? {
        guard !AppVariant.isDev, preferences.effectiveClaudeOAuth else { return nil }
        if !interactive {
            SecKeychainSetUserInteractionAllowed(false)
        }
        defer {
            if !interactive {
                SecKeychainSetUserInteractionAllowed(true)
            }
        }
        var query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "Claude Code-credentials",
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        if !interactive {
            let ctx = LAContext()
            ctx.interactionNotAllowed = true
            query[kSecUseAuthenticationContext as String] = ctx
        }
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        guard status == errSecSuccess, let data = item as? Data else {
            return nil
        }
        if let env = try? JSONDecoder().decode(ClaudeKeychainEnvelope.self, from: data),
           let tok = env.claudeAiOauth?.accessToken, !tok.isEmpty {
            return tok
        }
        return nil
    }

    private static func fetchClaudeOAuthAPI(accessToken: String, now: Date) async -> QuotaReading? {
        guard let url = URL(string: "https://api.anthropic.com/api/oauth/usage"),
              url.scheme == "https",
              url.host == "api.anthropic.com" else {
            return nil
        }
        guard let response = try? await SecureHTTP.get(
            url: url,
            headers: [
                "anthropic-beta": "oauth-2025-04-20",
                "User-Agent": "AgentPace/1.0",
            ],
            bearerToken: accessToken,
            timeout: 8,
            maxBytes: 65_536
        ),
              response.statusCode == 200,
              let decoded = try? JSONDecoder().decode(ClaudeOAuthUsageResponse.self, from: response.data) else {
            return nil
        }
        return makeClaudeQuota(from: decoded, updatedAt: now, now: now)
    }

    private static func makeClaudeQuota(
        from decoded: ClaudeOAuthUsageResponse,
        updatedAt: Date,
        now: Date
    ) -> QuotaReading? {
        guard QuotaWindowMetrics.isValidEpoch(updatedAt.timeIntervalSince1970, at: now) else { return nil }

        func build(label: String, shortWindow: String, mins: Int, bucket: ClaudeOAuthUsageResponse.Bucket?) -> QuotaWindowMetrics? {
            guard let bucket, let used = bucket.utilization, used.isFinite, (0...100).contains(used) else { return nil }
            let resetsAt = bucket.resets_at.flatMap(parseISO8601Date)
            guard QuotaWindowMetrics.hasValidTiming(windowMinutes: mins, resetEpoch: resetsAt?.timeIntervalSince1970,
                                                    at: now) else { return nil }
            return QuotaWindowMetrics.make(
                label: label,
                shortWindow: shortWindow,
                windowMinutes: mins,
                leftPercent: 100 - used,
                resetsAt: resetsAt,
                now: now
            )
        }

        let session = build(label: "Session", shortWindow: "5h", mins: 300, bucket: decoded.five_hour)
        let weekly = build(label: "Weekly", shortWindow: "7d", mins: 10080, bucket: decoded.seven_day)
        guard session != nil || weekly != nil else { return nil }
        return QuotaReading(session: session, weekly: weekly, observedAt: updatedAt)
    }

    private static func parseISO8601Date(_ str: String) -> Date? {
        parseAgentPaceISO8601Date(str)
    }
}
