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
    case copilotAPI = "GitHub Copilot API"
    case localDropIn = "Local JSON hook"
    case cached = "Recent snapshot"
    case unavailable = "Unavailable"

    public var isStandalone: Bool {
        self != .unavailable && self != .cached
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
                      (dirSt.st_uid == 0 || dirSt.st_uid == myUID) else {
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
        lock.unlock()
        return finalData.isEmpty ? nil : finalData
    }
}

// MARK: - Standalone Provider Fetchers

public enum StandaloneQuotaFetcher {
    private static let logger = Logger(subsystem: "com.christian.agentpace", category: "QuotaFetcher")

    /// Fetches all supported providers concurrently using official first-party CLIs, local JSON drop-in hooks
    /// (`~/.config/agentpace/providers/<id>.json`), and direct TLS 1.3 OAuth — 100% standalone.
    /// Reuse a provider's last fetched quota when it is recent enough that re-running the
    /// (often multi-second) CLI/network fetch would return effectively the same numbers.
    private static let freshReuseWindow: TimeInterval = 60

    private static func fetchOrReuse(
        account: ProviderAccount,
        previous: PaceSnapshot?,
        recentlyAttempted: Bool,
        preferences: FetchPreferences,
        now: Date,
        fetch: (ProviderAccount, FetchPreferences, Date) async -> ProviderFetchResult
    ) async -> ProviderFetchResult {
        if recentlyAttempted {
            if let quota = previous?.providers[account.id] {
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
        return await fetch(account, preferences, now)
    }

    private static func fetchAccount(
        _ account: ProviderAccount,
        preferences: FetchPreferences,
        now: Date
    ) async -> ProviderFetchResult {
        // Extra accounts never silently reuse the primary account's CLI login unless a
        // dedicated config directory was configured.
        let supportsDedicatedConfig: Bool = {
            switch account.provider {
            case .codex, .claude, .copilot: return account.isDefault || account.configDirectory != nil
            case .antigravity, .gemini, .cursor, .windsurf, .openrouter: return false
            }
        }()

        if !supportsDedicatedConfig {
            let start = CFAbsoluteTimeGetCurrent()
            if let drop = loadDropInQuota(for: account.provider, account: account, now: now) {
                let ms = (CFAbsoluteTimeGetCurrent() - start) * 1000
                return ProviderFetchResult(
                    provider: account.provider,
                    accountID: account.id,
                    accountLabel: account.isDefault ? nil : account.displayName,
                    quota: drop,
                    source: .localDropIn,
                    elapsedMs: ms,
                    note: nil
                )
            }
            if account.isDefault {
                // Let the regular provider fetcher produce its normal setup guidance.
                return await fetchNative(account: account, preferences: preferences, now: now)
            }
            let ms = (CFAbsoluteTimeGetCurrent() - start) * 1000
            return ProviderFetchResult(
                provider: account.provider,
                accountID: account.id,
                accountLabel: account.displayName,
                quota: nil,
                source: .unavailable,
                elapsedMs: ms,
                note: "Add a JSON hook at \(account.dropInPath)"
            )
        }

        let native = await fetchNative(account: account, preferences: preferences, now: now)
        if native.quota != nil { return native }
        if let drop = loadDropInQuota(for: account.provider, account: account, now: now) {
            return ProviderFetchResult(
                provider: account.provider,
                accountID: account.id,
                accountLabel: account.isDefault ? nil : account.displayName,
                quota: drop,
                source: .localDropIn,
                elapsedMs: native.elapsedMs,
                note: nil
            )
        }
        return ProviderFetchResult(
            provider: account.provider,
            accountID: account.id,
            accountLabel: account.isDefault ? nil : account.displayName,
            quota: nil,
            source: native.source,
            elapsedMs: native.elapsedMs,
            note: native.note
        )
    }

    private static func fetchNative(
        account: ProviderAccount,
        preferences: FetchPreferences,
        now: Date
    ) async -> ProviderFetchResult {
        let result: ProviderFetchResult
        switch account.provider {
        case .codex:
            result = await fetchCodex(account: account, preferences: preferences, now: now)
        case .claude:
            result = await fetchClaude(account: account, preferences: preferences, now: now)
        case .antigravity:
            result = await fetchAntigravity(account: account, preferences: preferences, now: now)
        case .copilot:
            result = await fetchCopilot(account: account, preferences: preferences, now: now)
        case .gemini, .cursor, .windsurf, .openrouter:
            let start = CFAbsoluteTimeGetCurrent()
            if let drop = loadDropInQuota(for: account.provider, account: account, now: now) {
                result = ProviderFetchResult(
                    provider: account.provider,
                    accountID: account.id,
                    accountLabel: account.isDefault ? nil : account.displayName,
                    quota: drop,
                    source: .localDropIn,
                    elapsedMs: (CFAbsoluteTimeGetCurrent() - start) * 1000,
                    note: nil
                )
            } else {
                result = ProviderFetchResult(
                    provider: account.provider,
                    accountID: account.id,
                    accountLabel: account.isDefault ? nil : account.displayName,
                    quota: nil,
                    source: .unavailable,
                    elapsedMs: (CFAbsoluteTimeGetCurrent() - start) * 1000,
                    note: nil
                )
            }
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

    public static func fetchAll(
        preferences: FetchPreferences = .loadFromDefaults(),
        now: Date = Date(),
        forceRefresh: Bool = false,
        accounts: [ProviderAccount] = ProviderAccountStore.loadFromDefaults()
    ) async -> (snapshot: PaceSnapshot, results: [ProviderFetchResult]) {
        let previous = SnapshotStore.loadSnapshot(now: now)
        let recentlyAttempted: Bool = {
            guard !forceRefresh, let previous, let generatedAt = previous.generatedAt else { return false }
            let age = now.timeIntervalSince(generatedAt)
            return age >= 0 && age < freshReuseWindow
        }()

        let accountList = accounts

        let rawResults: [ProviderFetchResult] = await withTaskGroup(of: ProviderFetchResult.self) { group in
            for account in accountList {
                group.addTask {
                    await fetchOrReuse(
                        account: account,
                        previous: previous,
                        recentlyAttempted: recentlyAttempted,
                        preferences: preferences,
                        now: now
                    ) { account, prefs, date in
                        await fetchAccount(account, preferences: prefs, now: date)
                    }
                }
            }
            var collected: [ProviderFetchResult] = []
            collected.reserveCapacity(accountList.count)
            for await result in group {
                collected.append(result)
            }
            return collected
        }

        var results = rawResults.map { result in
            guard let quota = result.quota, !quota.hasValidTiming(at: now) else { return result }
            logger.warning("Skipping invalid quota timing for \(result.provider.rawValue, privacy: .public).")
            return ProviderFetchResult(
                provider: result.provider,
                accountID: result.accountID,
                accountLabel: result.accountLabel,
                quota: nil,
                source: .unavailable,
                elapsedMs: result.elapsedMs,
                note: "Invalid quota timing"
            )
        }

        var map: [String: ProviderQuota] = [:]
        for r in results {
            if let q = r.quota {
                map[r.accountID] = q
            }
        }

        // A transient fetch failure (e.g. a slow CLI timing out) should not make
        // an account disappear from the widget; keep its last known values briefly.
        let configuredIDs = Set(accountList.map(\.id))
        if let previous {
            for (accountID, quota) in previous.providers where map[accountID] == nil && configuredIDs.contains(accountID) {
                let lastUpdated = quota.updatedAt ?? previous.generatedAt
                if let lastUpdated, now.timeIntervalSince(lastUpdated) <= 15 * 60 {
                    map[accountID] = quota
                }
            }
        }

        let snapshot = PaceSnapshot(
            generatedAt: now,
            providers: map,
            isLiveData: !map.isEmpty,
            settings: WidgetDisplaySettings.loadFromDefaults()
        )
        return (snapshot, results)
    }

    // MARK: 4. GitHub Copilot (Direct TLS 1.3 via official `gh auth token` if authenticated)

    private struct CopilotInternalUser: Decodable {
        let quota_reset_date_utc: String?
        let quota_snapshots: Snapshots?
        struct Snapshots: Decodable {
            let chat: QuotaSnap?
            let premium_interactions: QuotaSnap?
        }
        struct QuotaSnap: Decodable {
            let percent_remaining: Double?
            let unlimited: Bool?
        }
    }

    /// Short-lived in-memory cache so repeated refreshes don't respawn `gh auth token` every time.
    private final class CopilotTokenCache: @unchecked Sendable {
        static let shared = CopilotTokenCache()
        private let lock = NSLock()
        private var entries: [String: (token: String, expiresAt: Date)] = [:]

        func cached(key: String, now: Date) -> String? {
            lock.lock(); defer { lock.unlock() }
            guard let entry = entries[key], now < entry.expiresAt else { return nil }
            return entry.token
        }

        func store(_ token: String, key: String, now: Date) {
            lock.lock(); defer { lock.unlock() }
            entries[key] = (token, now.addingTimeInterval(300))
        }
    }

    public static func fetchCopilot(preferences: FetchPreferences = .loadFromDefaults(), now: Date = Date()) async -> ProviderFetchResult {
        await fetchCopilot(account: ProviderAccount.defaultAccount(for: .copilot), preferences: preferences, now: now)
    }

    public static func fetchCopilot(account: ProviderAccount, preferences: FetchPreferences = .loadFromDefaults(), now: Date = Date()) async -> ProviderFetchResult {
        let start = CFAbsoluteTimeGetCurrent()
        let accountID = account.id
        let accountLabel = account.isDefault ? nil : account.displayName
        // Check drop-in first for the primary account (existing behavior).
        if account.isDefault, let drop = loadDropInQuota(for: .copilot, account: account, now: now) {
            return ProviderFetchResult(provider: .copilot, accountID: accountID, accountLabel: accountLabel, quota: drop, source: .localDropIn, elapsedMs: (CFAbsoluteTimeGetCurrent() - start) * 1000, note: nil)
        }
        guard preferences.credentialUseAllowed else {
            return ProviderFetchResult(provider: .copilot, accountID: accountID, accountLabel: accountLabel, quota: nil, source: .unavailable, elapsedMs: (CFAbsoluteTimeGetCurrent() - start) * 1000, note: "Credential-free mode is enabled")
        }

        let envOverrides: [String: String] = {
            guard let dir = account.expandedConfigDirectoryURL else { return [:] }
            return ["GH_CONFIG_DIR": dir.path]
        }()
        let cacheKey = accountID
        let token: String
        if let cached = CopilotTokenCache.shared.cached(key: cacheKey, now: now) {
            token = cached
        } else {
            guard let gh = SecureSubprocess.resolveTrustedBinary("gh"),
                  let tokenData = SecureSubprocess.run(binary: gh, arguments: ["auth", "token"], timeoutSeconds: 3.0, environmentOverrides: envOverrides),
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
           let decoded = try? JSONDecoder().decode(CopilotInternalUser.self, from: response.data),
           let snaps = decoded.quota_snapshots {
            let resetsAt = decoded.quota_reset_date_utc.flatMap(parseISO8601Date)
            let monthMins = 43200
            let timeLeftPct: Double = {
                guard let resetsAt else { return 50 }
                return max(0, min(100, (max(0, resetsAt.timeIntervalSince(now)) / Double(monthMins * 60)) * 100.0))
            }()
            let chatLeft = (snaps.chat?.unlimited == true) ? 100.0 : (snaps.chat?.percent_remaining ?? 100.0)
            let premLeft = (snaps.premium_interactions?.unlimited == true) ? 100.0 : (snaps.premium_interactions?.percent_remaining ?? 100.0)
            let q = ProviderQuota(
                provider: .copilot,
                accountID: accountID,
                accountLabel: accountLabel,
                session: QuotaWindowMetrics(label: "Chat", shortWindow: "30d", leftPercent: chatLeft, timeLeftPercent: timeLeftPct, resetsAt: resetsAt, windowMinutes: monthMins),
                weekly: QuotaWindowMetrics(label: "Premium", shortWindow: "30d", leftPercent: premLeft, timeLeftPercent: timeLeftPct, resetsAt: resetsAt, windowMinutes: monthMins),
                updatedAt: now
            )
            return ProviderFetchResult(provider: .copilot, accountID: accountID, accountLabel: accountLabel, quota: q, source: .copilotAPI, elapsedMs: (CFAbsoluteTimeGetCurrent() - start) * 1000, note: nil)
        }
        return ProviderFetchResult(provider: .copilot, accountID: accountID, accountLabel: accountLabel, quota: nil, source: .unavailable, elapsedMs: (CFAbsoluteTimeGetCurrent() - start) * 1000, note: nil)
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
    }

    private static func fetchDropInProviders(now: Date) async -> [ProviderFetchResult] {
        var out: [ProviderFetchResult] = []
        for prov in TrackedProvider.allCases {
            let t0 = CFAbsoluteTimeGetCurrent()
            let account = ProviderAccount.defaultAccount(for: prov)
            if let q = loadDropInQuota(for: prov, account: account, now: now) {
                out.append(ProviderFetchResult(
                    provider: prov,
                    quota: q,
                    source: .localDropIn,
                    elapsedMs: (CFAbsoluteTimeGetCurrent() - t0) * 1000,
                    note: nil
                ))
            }
        }
        return out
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
            let l = max(0, min(100, left ?? 100))
            let m = mins ?? defaultMins
            if let resetsStr, resetsStr.utf8.count > 64 { return nil }
            let r = resetsStr.flatMap(parseISO8601Date)
            guard resetsStr == nil || r != nil,
                  QuotaWindowMetrics.hasValidTiming(windowMinutes: m, resetEpoch: r?.timeIntervalSince1970, at: now) else {
                return nil
            }
            let tl: Double = {
                guard let r else { return l }
                return max(0, min(100, (max(0, r.timeIntervalSince(now)) / (Double(m) * 60.0)) * 100.0))
            }()
            let short = m >= 40000 ? "30d" : m >= 1440 ? "\(m / 1440)d" : "\(max(1, m / 60))h"
            return QuotaWindowMetrics(label: label, shortWindow: short, leftPercent: l, timeLeftPercent: tl, resetsAt: r, windowMinutes: m)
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

    private struct CodexAppServerRPCResponse: Decodable {
        let id: Int?
        let result: ResultPayload?

        struct ResultPayload: Decodable {
            let rateLimits: RateLimits?
        }

        struct RateLimits: Decodable {
            let primary: Window?
            let secondary: Window?
        }

        struct Window: Decodable {
            let usedPercent: Double?
            let windowDurationMins: Int?
            let resetsAt: Double?
        }
    }

    public static func fetchCodex(preferences: FetchPreferences = .loadFromDefaults(), now: Date = Date()) async -> ProviderFetchResult {
        await fetchCodex(account: ProviderAccount.defaultAccount(for: .codex), preferences: preferences, now: now)
    }

    public static func fetchCodex(account: ProviderAccount, preferences: FetchPreferences = .loadFromDefaults(), now: Date = Date()) async -> ProviderFetchResult {
        await Task.detached(priority: .userInitiated) {
            let start = CFAbsoluteTimeGetCurrent()
            let accountID = account.id
            let accountLabel = account.isDefault ? nil : account.displayName
            let codexHome = account.expandedConfigDirectoryURL
            let envOverrides: [String: String] = codexHome.map { ["CODEX_HOME": $0.path] } ?? [:]

            // Primary: Official `codex app-server` JSON-RPC over stdio with the CLI's signed-in session.
            if preferences.credentialUseAllowed, let binary = SecureSubprocess.resolveTrustedBinary("codex") {
                let rpcInput =
                    #"{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"clientInfo":{"name":"agentpace","version":"1.0"}}}"# + "\n" +
                    #"{"jsonrpc":"2.0","method":"initialized","params":{}}"# + "\n" +
                    #"{"jsonrpc":"2.0","id":2,"method":"account/rateLimits/read","params":{}}"# + "\n"

                if let data = SecureSubprocess.run(
                    binary: binary,
                    arguments: ["app-server"],
                    stdinData: Data(rpcInput.utf8),
                    timeoutSeconds: 6.0,
                    environmentOverrides: envOverrides,
                    stopWhenLineMatches: { line in
                        line.contains("\"id\":2") && line.contains("\"rateLimits\"")
                    }
                ),
                   let text = String(data: data, encoding: .utf8) {
                    for line in text.split(separator: "\n") {
                        guard line.contains("\"id\":2"),
                              let lineData = line.data(using: .utf8) else { continue }
                        guard let decoded = try? JSONDecoder().decode(CodexAppServerRPCResponse.self, from: lineData) else {
                            logger.warning("Skipping malformed Codex quota response.")
                            continue
                        }
                        guard let limits = decoded.result?.rateLimits else { continue }
                        guard let session = makeCodexWindow(
                            label: "Session", shortWindow: "5h", defaultMins: 300,
                            used: limits.primary?.usedPercent,
                            mins: limits.primary?.windowDurationMins,
                            resetsEpoch: limits.primary?.resetsAt,
                            now: now
                        ),
                        let weekly = makeCodexWindow(
                            label: "Weekly", shortWindow: "7d", defaultMins: 10080,
                            used: limits.secondary?.usedPercent,
                            mins: limits.secondary?.windowDurationMins,
                            resetsEpoch: limits.secondary?.resetsAt,
                            now: now
                        ) else { continue }
                        let ms = (CFAbsoluteTimeGetCurrent() - start) * 1000
                        return ProviderFetchResult(
                            provider: .codex,
                            accountID: accountID,
                            accountLabel: accountLabel,
                            quota: ProviderQuota(
                                provider: .codex,
                                accountID: accountID,
                                accountLabel: accountLabel,
                                session: session,
                                weekly: weekly,
                                updatedAt: now
                            ),
                            source: .codexAppServer,
                            elapsedMs: ms,
                            note: nil
                        )
                    }
                }
            }

            // Secondary standalone fallback: read-only tail scan of latest sessions rollout JSONL
            if let quota = parseLatestCodexSessionLog(now: now, account: account) {
                let ms = (CFAbsoluteTimeGetCurrent() - start) * 1000
                return ProviderFetchResult(
                    provider: .codex,
                    accountID: accountID,
                    accountLabel: accountLabel,
                    quota: quota,
                    source: .codexSessionLog,
                    elapsedMs: ms,
                    note: "From latest local session"
                )
            }

            let ms = (CFAbsoluteTimeGetCurrent() - start) * 1000
            return ProviderFetchResult(
                provider: .codex,
                accountID: accountID,
                accountLabel: accountLabel,
                quota: nil,
                source: .unavailable,
                elapsedMs: ms,
                note: preferences.credentialUseAllowed ? "Install Codex CLI (`codex login`)" : "No local Codex quota log found"
            )
        }.value
    }

    private static func makeCodexWindow(
        label: String,
        shortWindow: String,
        defaultMins: Int,
        used: Double?,
        mins: Int?,
        resetsEpoch: Double?,
        now: Date
    ) -> QuotaWindowMetrics? {
        let left = max(0, min(100, 100.0 - (used ?? 0)))
        let windowMins = mins ?? defaultMins
        guard QuotaWindowMetrics.hasValidTiming(windowMinutes: windowMins, resetEpoch: resetsEpoch, at: now) else {
            logger.warning("Skipping invalid Codex quota timing.")
            return nil
        }
        let resetsAt = resetsEpoch.map { Date(timeIntervalSince1970: $0) }
        let timeLeftPct: Double
        if let resetsAt {
            let total = Double(windowMins) * 60.0
            timeLeftPct = max(0, min(100, (max(0, resetsAt.timeIntervalSince(now)) / total) * 100.0))
        } else {
            timeLeftPct = left
        }
        return QuotaWindowMetrics(
            label: label,
            shortWindow: shortWindow,
            leftPercent: left,
            timeLeftPercent: timeLeftPct,
            resetsAt: resetsAt,
            windowMinutes: windowMins
        )
    }

    private struct RolloutEvent: Decodable {
        let payload: Payload?
        struct Payload: Decodable {
            let rate_limits: Limits?
        }
        struct Limits: Decodable {
            let primary: Win?
            let secondary: Win?
        }
        struct Win: Decodable {
            let used_percent: Double?
            let window_minutes: Int?
            let resets_at: Double?
        }
    }

    private static func parseLatestCodexSessionLog(now: Date, account: ProviderAccount) -> ProviderQuota? {
        let codexRoot = account.expandedConfigDirectoryURL
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".codex", isDirectory: true)
        let sessionsRoot = codexRoot.appendingPathComponent("sessions", isDirectory: true)
        guard let enumerator = FileManager.default.enumerator(
            at: sessionsRoot,
            includingPropertiesForKeys: [.contentModificationDateKey, .isRegularFileKey],
            options: [.skipsHiddenFiles]
        ) else {
            return nil
        }

        var newestURL: URL?
        var newestDate: Date = .distantPast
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

        guard let newestURL,
              let file = SecureFile.read(at: newestURL, maxBytes: 262_144, tail: true),
              let text = String(data: file.data, encoding: .utf8) else {
            return nil
        }

        for line in text.split(separator: "\n").reversed() {
            guard line.contains("\"rate_limits\""),
                  let lineData = line.data(using: .utf8) else { continue }
            guard let ev = try? JSONDecoder().decode(RolloutEvent.self, from: lineData) else {
                logger.warning("Skipping malformed Codex quota entry in local session log.")
                continue
            }
            guard let limits = ev.payload?.rate_limits else { continue }
            guard let session = makeCodexWindow(
                label: "Session", shortWindow: "5h", defaultMins: 300,
                used: limits.primary?.used_percent,
                mins: limits.primary?.window_minutes,
                resetsEpoch: limits.primary?.resets_at,
                now: now
            ),
            let weekly = makeCodexWindow(
                label: "Weekly", shortWindow: "7d", defaultMins: 10080,
                used: limits.secondary?.used_percent,
                mins: limits.secondary?.window_minutes,
                resetsEpoch: limits.secondary?.resets_at,
                now: now
            ) else { continue }
            return ProviderQuota(
                provider: .codex,
                accountID: account.id,
                accountLabel: account.isDefault ? nil : account.displayName,
                session: session,
                weekly: weekly,
                updatedAt: newestDate
            )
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

        struct Bucket: Decodable {
            let id: String?
            let name: String?
            let window: String?
            let remaining_fraction: Double?
            let reset_time: String?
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

            if let data = SecureSubprocess.run(
                binary: binary,
                arguments: ["usage", "--json"],
                timeoutSeconds: 8.0
            ),
               let decoded = try? JSONDecoder().decode(AgyUsageResponse.self, from: data),
               let groups = decoded.command?.data?.groups {
                // Prefer Gemini Models group (primary Antigravity quota), fallback to first group with buckets
                let group = groups.first(where: { ($0.name ?? "").lowercased().contains("gemini") }) ?? groups.first
                if let buckets = group?.buckets {
                    let b5h = buckets.first(where: { $0.window == "5h" || ($0.id ?? "").contains("5h") })
                    let bWk = buckets.first(where: { $0.window == "weekly" || ($0.id ?? "").contains("weekly") })

                    let session = makeAgyWindow(label: "Session", shortWindow: "5h", defaultMins: 300, bucket: b5h, now: now)
                    let weekly = makeAgyWindow(label: "Weekly", shortWindow: "7d", defaultMins: 10080, bucket: bWk, now: now)
                    let ms = (CFAbsoluteTimeGetCurrent() - start) * 1000
                    return ProviderFetchResult(
                        provider: .antigravity,
                        accountID: accountID,
                        accountLabel: accountLabel,
                        quota: ProviderQuota(
                            provider: .antigravity,
                            accountID: accountID,
                            accountLabel: accountLabel,
                            session: session,
                            weekly: weekly,
                            updatedAt: now
                        ),
                        source: .antigravityCLI,
                        elapsedMs: ms,
                        note: nil
                    )
                }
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

    private static func makeAgyWindow(
        label: String,
        shortWindow: String,
        defaultMins: Int,
        bucket: AgyUsageResponse.Bucket?,
        now: Date
    ) -> QuotaWindowMetrics {
        let left = max(0, min(100, (bucket?.remaining_fraction ?? 1.0) * 100.0))
        let resetsAt = bucket?.reset_time.flatMap(parseISO8601Date)
        let timeLeftPct: Double
        if let resetsAt {
            let total = Double(defaultMins) * 60.0
            timeLeftPct = max(0, min(100, (max(0, resetsAt.timeIntervalSince(now)) / total) * 100.0))
        } else {
            timeLeftPct = left
        }
        return QuotaWindowMetrics(
            label: label,
            shortWindow: shortWindow,
            leftPercent: left,
            timeLeftPercent: timeLeftPct,
            resetsAt: resetsAt,
            windowMinutes: defaultMins
        )
    }

    // MARK: 3. Claude (Local StatusLine Cache -> Opt-in Native Keychain OAuth TLS 1.3 API)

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

    public static func fetchClaude(account: ProviderAccount, preferences: FetchPreferences = .loadFromDefaults(), now: Date = Date()) async -> ProviderFetchResult {
        let start = CFAbsoluteTimeGetCurrent()
        let accountID = account.id
        let accountLabel = account.isDefault ? nil : account.displayName

        // 1. Zero-credential local statusline cache (`~/.config/agentpace/claude-usage.json`) if fresh (<30 min)
        if let cached = loadClaudeLocalCache(account: account, now: now) {
            if cached.hasValidTiming(at: now) {
                let ms = (CFAbsoluteTimeGetCurrent() - start) * 1000
                return ProviderFetchResult(
                    provider: .claude,
                    accountID: accountID,
                    accountLabel: accountLabel,
                    quota: cached,
                    source: .claudeLocalCache,
                    elapsedMs: ms,
                    note: nil
                )
            }
            logger.warning("Skipping invalid Claude usage cache timing.")
        }

        // 2. Direct Anthropic OAuth Usage API (strict TLS 1.3, ephemeral session, no redirects)
        // Reads from local ~/.claude/.credentials.json (or the account's config dir), or native macOS Keychain for the primary account.
        let keychainToken: () -> String? = {
            account.isDefault ? readClaudeOAuthTokenFromKeychain(preferences: preferences) : nil
        }
        if preferences.effectiveClaudeOAuth,
           let token = readClaudeOAuthTokenFromLocalFile(account: account) ?? keychainToken(),
           let quota = await fetchClaudeOAuthAPI(accessToken: token, account: account, now: now) {
            let ms = (CFAbsoluteTimeGetCurrent() - start) * 1000
            return ProviderFetchResult(
                provider: .claude,
                accountID: accountID,
                accountLabel: accountLabel,
                quota: quota,
                source: .claudeOAuthAPI,
                elapsedMs: ms,
                note: nil
            )
        }

        let ms = (CFAbsoluteTimeGetCurrent() - start) * 1000
        return ProviderFetchResult(
            provider: .claude,
            accountID: accountID,
            accountLabel: accountLabel,
            quota: nil,
            source: .unavailable,
            elapsedMs: ms,
            note: preferences.effectiveClaudeOAuth ? "Click Authorize Claude Keychain in Studio" : "No fresh Claude usage cache found"
        )
    }

    private static func readClaudeOAuthTokenFromLocalFile(account: ProviderAccount) -> String? {
        let claudeRoot = account.expandedConfigDirectoryURL
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".claude", isDirectory: true)
        let url = claudeRoot.appendingPathComponent(".credentials.json")
        guard let file = SecureFile.read(at: url, maxBytes: 65_536, policy: .ownerOnlyFile),
              let env = try? JSONDecoder().decode(ClaudeKeychainEnvelope.self, from: file.data),
              let tok = env.claudeAiOauth?.accessToken, !tok.isEmpty else {
            return nil
        }
        return tok
    }

    private static func loadClaudeLocalCache(account: ProviderAccount, now: Date) -> ProviderQuota? {
        let url: URL
        if account.isDefault {
            url = FileManager.default.homeDirectoryForCurrentUser
                .appendingPathComponent(".config/agentpace/claude-usage.json")
        } else if let dir = account.expandedConfigDirectoryURL {
            url = dir.appendingPathComponent("agentpace/claude-usage.json")
        } else {
            return nil
        }
        guard let file = SecureFile.read(at: url, maxBytes: 65_536) else { return nil }
        let age = now.timeIntervalSince(file.modificationDate)
        guard age >= 0, age < 30 * 60,
              let decoded = try? JSONDecoder().decode(ClaudeOAuthUsageResponse.self, from: file.data) else {
            return nil
        }
        return makeClaudeQuota(from: decoded, account: account, updatedAt: file.modificationDate, now: now)
    }

    public static func authorizeClaudeKeychain(preferences: FetchPreferences) {
        _ = readClaudeOAuthTokenFromKeychain(preferences: preferences, interactive: true)
    }

    /// Reads Claude Code's OAuth token via Apple's native Security.framework (never spawns `security` CLI).
    /// Disables legacy login-keychain modal interaction when `interactive == false` so background sync
    /// never blocks waiting for a Keychain ACL prompt.
    private static func readClaudeOAuthTokenFromKeychain(preferences: FetchPreferences, interactive: Bool = false) -> String? {
        guard preferences.effectiveClaudeOAuth else { return nil }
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

    private static func fetchClaudeOAuthAPI(accessToken: String, account: ProviderAccount, now: Date) async -> ProviderQuota? {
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
        return makeClaudeQuota(from: decoded, account: account, updatedAt: now, now: now)
    }

    private static func makeClaudeQuota(
        from decoded: ClaudeOAuthUsageResponse,
        account: ProviderAccount,
        updatedAt: Date,
        now: Date
    ) -> ProviderQuota? {
        guard decoded.five_hour != nil || decoded.seven_day != nil else { return nil }

        func build(label: String, shortWindow: String, mins: Int, bucket: ClaudeOAuthUsageResponse.Bucket?) -> QuotaWindowMetrics {
            let used = bucket?.utilization ?? 0
            let left = max(0, min(100, 100.0 - used))
            let resetsAt = bucket?.resets_at.flatMap(parseISO8601Date)
            let timeLeftPct: Double
            if let resetsAt {
                let total = Double(mins) * 60.0
                timeLeftPct = max(0, min(100, (max(0, resetsAt.timeIntervalSince(now)) / total) * 100.0))
            } else {
                timeLeftPct = left
            }
            return QuotaWindowMetrics(
                label: label,
                shortWindow: shortWindow,
                leftPercent: left,
                timeLeftPercent: timeLeftPct,
                resetsAt: resetsAt,
                windowMinutes: mins
            )
        }

        return ProviderQuota(
            provider: .claude,
            accountID: account.id,
            accountLabel: account.isDefault ? nil : account.displayName,
            session: build(label: "Session", shortWindow: "5h", mins: 300, bucket: decoded.five_hour),
            weekly: build(label: "Weekly", shortWindow: "7d", mins: 10080, bucket: decoded.seven_day),
            updatedAt: updatedAt
        )
    }

    private static func parseISO8601Date(_ str: String) -> Date? {
        parseAgentPaceISO8601Date(str)
    }
}
