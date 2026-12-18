import Foundation
import LocalAuthentication
import Security

// MARK: - Provider Data Source Attribution

public enum ProviderDataSource: String, Codable, Sendable {
    case codexAppServer = "codex app-server"
    case codexSessionLog = "codex session log"
    case antigravityCLI = "agy usage"
    case claudeOAuthAPI = "Claude OAuth API"
    case claudeLocalCache = "Claude local cache"
    case codexBarFallback = "CodexBar snapshot"
    case unavailable = "Unavailable"

    public var isStandalone: Bool {
        self != .codexBarFallback && self != .unavailable
    }
}

public struct ProviderFetchResult: Sendable {
    public let provider: TrackedProvider
    public let quota: ProviderQuota?
    public let source: ProviderDataSource
    public let elapsedMs: Double
    public let note: String?
}

public struct FetchPreferences: Sendable {
    public var allowClaudeKeychainOAuth: Bool
    public var allowCodexBarFallback: Bool

    public init(allowClaudeKeychainOAuth: Bool = true, allowCodexBarFallback: Bool = true) {
        self.allowClaudeKeychainOAuth = allowClaudeKeychainOAuth
        self.allowCodexBarFallback = allowCodexBarFallback
    }

    public static func loadFromDefaults() -> FetchPreferences {
        let d = UserDefaults.standard
        let claude = d.object(forKey: "allowClaudeKeychainOAuth") as? Bool ?? true
        let fallback = d.object(forKey: "allowCodexBarFallback") as? Bool ?? true
        return FetchPreferences(allowClaudeKeychainOAuth: claude, allowCodexBarFallback: fallback)
    }

    public func saveToDefaults() {
        let d = UserDefaults.standard
        d.set(allowClaudeKeychainOAuth, forKey: "allowClaudeKeychainOAuth")
        d.set(allowCodexBarFallback, forKey: "allowCodexBarFallback")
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
            let isWorldWritable = (st.st_mode & S_IWOTH) != 0
            let isTrustedOwner = (st.st_uid == 0 || st.st_uid == myUID)
            if isRegularFile && !isWorldWritable && isTrustedOwner {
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
        stopWhenLineMatches: (@Sendable (String) -> Bool)? = nil
    ) -> Data? {
        let proc = Process()
        proc.executableURL = binary
        proc.arguments = arguments
        proc.environment = sanitizedEnvironment

        let outPipe = Pipe()
        let errPipe = Pipe()
        proc.standardOutput = outPipe
        proc.standardError = errPipe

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
            inPipe.fileHandleForWriting.write(stdinData)
            if stopWhenLineMatches == nil {
                try? inPipe.fileHandleForWriting.close()
            }
        }

        let lock = NSLock()
        var buffer = Data()
        var matched = false
        let doneSem = DispatchSemaphore(value: 0)

        outPipe.fileHandleForReading.readabilityHandler = { handle in
            let chunk = handle.availableData
            if chunk.isEmpty {
                handle.readabilityHandler = nil
                doneSem.signal()
                return
            }
            lock.lock()
            let remaining = max(0, maxOutputBytes - buffer.count)
            if remaining > 0 {
                buffer.append(chunk.prefix(remaining))
            }
            let overflowed = buffer.count >= maxOutputBytes
            let snapshotText = (stopWhenLineMatches != nil) ? String(data: buffer, encoding: .utf8) : nil
            lock.unlock()

            if let matcher = stopWhenLineMatches, let text = snapshotText {
                for line in text.split(separator: "\n") {
                    if matcher(String(line)) {
                        lock.lock()
                        matched = true
                        lock.unlock()
                        handle.readabilityHandler = nil
                        proc.terminate()
                        doneSem.signal()
                        return
                    }
                }
            }

            if overflowed {
                handle.readabilityHandler = nil
                proc.terminate()
                doneSem.signal()
            }
        }

        let waitResult = doneSem.wait(timeout: .now() + timeoutSeconds)
        outPipe.fileHandleForReading.readabilityHandler = nil

        if let inPipe {
            try? inPipe.fileHandleForWriting.close()
        }

        if waitResult == .timedOut || matched {
            if proc.isRunning {
                proc.terminate()
                usleep(50_000)
                if proc.isRunning {
                    kill(proc.processIdentifier, SIGKILL)
                }
            }
        } else {
            proc.waitUntilExit()
        }

        try? outPipe.fileHandleForReading.close()
        try? errPipe.fileHandleForReading.close()

        lock.lock()
        let finalData = buffer
        lock.unlock()
        return finalData.isEmpty ? nil : finalData
    }
}

// MARK: - Hardened TLS 1.3 Ephemeral Networking (Zero Cookies, No Redirect Token Leakage)

private final class NoRedirectSessionDelegate: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        // Strictly block redirects so Authorization headers can never leak to another host.
        completionHandler(nil)
    }
}

// MARK: - Standalone Provider Fetchers

public enum StandaloneQuotaFetcher {
    /// Fetches all 3 providers concurrently using official first-party CLIs and secure opt-in OAuth,
    /// with optional passive CodexBar snapshot fallback only for providers whose direct source is unavailable.
    public static func fetchAll(
        preferences: FetchPreferences = .loadFromDefaults(),
        now: Date = Date()
    ) async -> (snapshot: PaceSnapshot, results: [ProviderFetchResult]) {
        async let codexTask = fetchCodex(now: now)
        async let claudeTask = fetchClaude(allowKeychainOAuth: preferences.allowClaudeKeychainOAuth, now: now)
        async let agyTask = fetchAntigravity(now: now)

        var results = await [codexTask, claudeTask, agyTask]

        // Optional CodexBar passive fallback for any provider missing a direct source
        let needsFallback = results.contains(where: { $0.quota == nil })
        if needsFallback && preferences.allowCodexBarFallback,
           let fallbackSnap = SnapshotStore.loadCodexBarFallbackSnapshot(now: now) {
            for idx in results.indices where results[idx].quota == nil {
                let prov = results[idx].provider
                if let q = fallbackSnap.providers[prov] {
                    results[idx] = ProviderFetchResult(
                        provider: prov,
                        quota: q,
                        source: .codexBarFallback,
                        elapsedMs: results[idx].elapsedMs,
                        note: "Using CodexBar snapshot"
                    )
                }
            }
        }

        var map: [TrackedProvider: ProviderQuota] = [:]
        for r in results {
            if let q = r.quota {
                map[r.provider] = q
            }
        }

        let snapshot = PaceSnapshot(
            generatedAt: now,
            providers: map,
            isLiveData: !map.isEmpty
        )
        return (snapshot, results)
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

    public static func fetchCodex(now: Date = Date()) async -> ProviderFetchResult {
        await Task.detached(priority: .userInitiated) {
            let start = CFAbsoluteTimeGetCurrent()

            // Primary: Official `codex app-server` JSON-RPC over stdio (zero credential touching)
            if let binary = SecureSubprocess.resolveTrustedBinary("codex") {
                let rpcInput =
                    #"{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"clientInfo":{"name":"agentpace","version":"1.0"}}}"# + "\n" +
                    #"{"jsonrpc":"2.0","method":"initialized","params":{}}"# + "\n" +
                    #"{"jsonrpc":"2.0","id":2,"method":"account/rateLimits/read","params":{}}"# + "\n"

                if let data = SecureSubprocess.run(
                    binary: binary,
                    arguments: ["app-server"],
                    stdinData: Data(rpcInput.utf8),
                    timeoutSeconds: 6.0,
                    stopWhenLineMatches: { line in
                        line.contains("\"id\":2") && line.contains("\"rateLimits\"")
                    }
                ),
                   let text = String(data: data, encoding: .utf8) {
                    for line in text.split(separator: "\n") {
                        guard line.contains("\"id\":2"),
                              let lineData = line.data(using: .utf8),
                              let decoded = try? JSONDecoder().decode(CodexAppServerRPCResponse.self, from: lineData),
                              let limits = decoded.result?.rateLimits else {
                            continue
                        }
                        let session = makeCodexWindow(
                            label: "Session", shortWindow: "5h", defaultMins: 300,
                            used: limits.primary?.usedPercent,
                            mins: limits.primary?.windowDurationMins,
                            resetsEpoch: limits.primary?.resetsAt,
                            now: now
                        )
                        let weekly = makeCodexWindow(
                            label: "Weekly", shortWindow: "7d", defaultMins: 10080,
                            used: limits.secondary?.usedPercent,
                            mins: limits.secondary?.windowDurationMins,
                            resetsEpoch: limits.secondary?.resetsAt,
                            now: now
                        )
                        let ms = (CFAbsoluteTimeGetCurrent() - start) * 1000
                        return ProviderFetchResult(
                            provider: .codex,
                            quota: ProviderQuota(provider: .codex, session: session, weekly: weekly, updatedAt: now),
                            source: .codexAppServer,
                            elapsedMs: ms,
                            note: nil
                        )
                    }
                }
            }

            // Secondary standalone fallback: read-only tail scan of latest ~/.codex/sessions rollout JSONL
            if let quota = parseLatestCodexSessionLog(now: now) {
                let ms = (CFAbsoluteTimeGetCurrent() - start) * 1000
                return ProviderFetchResult(
                    provider: .codex,
                    quota: quota,
                    source: .codexSessionLog,
                    elapsedMs: ms,
                    note: "From latest local session"
                )
            }

            let ms = (CFAbsoluteTimeGetCurrent() - start) * 1000
            return ProviderFetchResult(
                provider: .codex,
                quota: nil,
                source: .unavailable,
                elapsedMs: ms,
                note: "Install Codex CLI (`codex login`)"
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
    ) -> QuotaWindowMetrics {
        let left = max(0, min(100, 100.0 - (used ?? 0)))
        let windowMins = mins ?? defaultMins
        let resetsAt = resetsEpoch.map { Date(timeIntervalSince1970: $0) }
        let timeLeftPct: Double
        if let resetsAt {
            let total = Double(max(1, windowMins)) * 60.0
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

    private static func parseLatestCodexSessionLog(now: Date) -> ProviderQuota? {
        let sessionsRoot = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".codex/sessions", isDirectory: true)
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
            guard fileURL.pathExtension == "jsonl",
                  let values = try? fileURL.resourceValues(forKeys: [.contentModificationDateKey, .isRegularFileKey]),
                  values.isRegularFile == true,
                  let mod = values.contentModificationDate,
                  mod > newestDate else { continue }
            newestDate = mod
            newestURL = fileURL
        }

        guard let newestURL,
              let handle = try? FileHandle(forReadingFrom: newestURL) else {
            return nil
        }
        defer { try? handle.close() }

        // Read only last 256 KB for speed
        let fileSize = (try? handle.seekToEnd()) ?? 0
        let readLen: UInt64 = min(fileSize, 262_144)
        try? handle.seek(toOffset: fileSize - readLen)
        guard let data = try? handle.readToEnd(),
              let text = String(data: data, encoding: .utf8) else {
            return nil
        }

        for line in text.split(separator: "\n").reversed() {
            guard line.contains("\"rate_limits\""),
                  let lineData = line.data(using: .utf8),
                  let ev = try? JSONDecoder().decode(RolloutEvent.self, from: lineData),
                  let limits = ev.payload?.rate_limits else {
                continue
            }
            let session = makeCodexWindow(
                label: "Session", shortWindow: "5h", defaultMins: 300,
                used: limits.primary?.used_percent,
                mins: limits.primary?.window_minutes,
                resetsEpoch: limits.primary?.resets_at,
                now: now
            )
            let weekly = makeCodexWindow(
                label: "Weekly", shortWindow: "7d", defaultMins: 10080,
                used: limits.secondary?.used_percent,
                mins: limits.secondary?.window_minutes,
                resetsEpoch: limits.secondary?.resets_at,
                now: now
            )
            return ProviderQuota(provider: .codex, session: session, weekly: weekly, updatedAt: newestDate)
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

    public static func fetchAntigravity(now: Date = Date()) async -> ProviderFetchResult {
        await Task.detached(priority: .userInitiated) {
            let start = CFAbsoluteTimeGetCurrent()
            guard let binary = SecureSubprocess.resolveTrustedBinary("agy") else {
                let ms = (CFAbsoluteTimeGetCurrent() - start) * 1000
                return ProviderFetchResult(
                    provider: .antigravity,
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
                        quota: ProviderQuota(provider: .antigravity, session: session, weekly: weekly, updatedAt: now),
                        source: .antigravityCLI,
                        elapsedMs: ms,
                        note: nil
                    )
                }
            }

            let ms = (CFAbsoluteTimeGetCurrent() - start) * 1000
            return ProviderFetchResult(
                provider: .antigravity,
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

    public static func fetchClaude(allowKeychainOAuth: Bool, now: Date = Date()) async -> ProviderFetchResult {
        let start = CFAbsoluteTimeGetCurrent()

        // 1. Zero-credential local statusline cache (`~/.config/agentpace/claude-usage.json`) if fresh (<30 min)
        if let cached = loadClaudeLocalCache(now: now) {
            let ms = (CFAbsoluteTimeGetCurrent() - start) * 1000
            return ProviderFetchResult(
                provider: .claude,
                quota: cached,
                source: .claudeLocalCache,
                elapsedMs: ms,
                note: nil
            )
        }

        // 2. Direct Anthropic OAuth Usage API (strict TLS 1.3, ephemeral session, no redirects, native Keychain)
        if allowKeychainOAuth, let token = readClaudeOAuthTokenFromKeychain() {
            if let quota = await fetchClaudeOAuthAPI(accessToken: token, now: now) {
                let ms = (CFAbsoluteTimeGetCurrent() - start) * 1000
                return ProviderFetchResult(
                    provider: .claude,
                    quota: quota,
                    source: .claudeOAuthAPI,
                    elapsedMs: ms,
                    note: nil
                )
            }
        }

        let ms = (CFAbsoluteTimeGetCurrent() - start) * 1000
        return ProviderFetchResult(
            provider: .claude,
            quota: nil,
            source: .unavailable,
            elapsedMs: ms,
            note: allowKeychainOAuth ? "Sign in via Claude Code (`claude`)" : "Enable Claude OAuth or local hook"
        )
    }

    private static func loadClaudeLocalCache(now: Date) -> ProviderQuota? {
        let url = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".config/agentpace/claude-usage.json")
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
              let mod = attrs[.modificationDate] as? Date,
              now.timeIntervalSince(mod) < 30 * 60,
              let size = attrs[.size] as? Int, size <= 65_536,
              let data = try? Data(contentsOf: url),
              let decoded = try? JSONDecoder().decode(ClaudeOAuthUsageResponse.self, from: data) else {
            return nil
        }
        return makeClaudeQuota(from: decoded, updatedAt: mod, now: now)
    }

    /// Reads Claude Code's OAuth token via Apple's native Security.framework (never spawns `security` CLI).
    /// Disables legacy login-keychain modal interaction when `interactive == false` so background sync
    /// never blocks waiting for a Keychain ACL prompt.
    public static func readClaudeOAuthTokenFromKeychain(interactive: Bool = false) -> String? {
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

    private static func fetchClaudeOAuthAPI(accessToken: String, now: Date) async -> ProviderQuota? {
        guard let url = URL(string: "https://api.anthropic.com/api/oauth/usage"),
              url.scheme == "https",
              url.host == "api.anthropic.com" else {
            return nil
        }

        let config = URLSessionConfiguration.ephemeral
        config.httpCookieStorage = nil
        config.httpShouldSetCookies = false
        config.urlCache = nil
        config.timeoutIntervalForRequest = 8
        config.timeoutIntervalForResource = 10
        config.tlsMinimumSupportedProtocolVersion = .TLSv13

        let delegate = NoRedirectSessionDelegate()
        let session = URLSession(configuration: config, delegate: delegate, delegateQueue: nil)
        defer { session.invalidateAndCancel() }

        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
        request.setValue("oauth-2025-04-20", forHTTPHeaderField: "anthropic-beta")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("AgentPace/1.0", forHTTPHeaderField: "User-Agent")

        do {
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse,
                  http.statusCode == 200,
                  data.count <= 65_536,
                  let decoded = try? JSONDecoder().decode(ClaudeOAuthUsageResponse.self, from: data) else {
                return nil
            }
            return makeClaudeQuota(from: decoded, updatedAt: now, now: now)
        } catch {
            return nil
        }
    }

    private static func makeClaudeQuota(
        from decoded: ClaudeOAuthUsageResponse,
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
            session: build(label: "Session", shortWindow: "5h", mins: 300, bucket: decoded.five_hour),
            weekly: build(label: "Weekly", shortWindow: "7d", mins: 10080, bucket: decoded.seven_day),
            updatedAt: updatedAt
        )
    }

    private static func parseISO8601Date(_ str: String) -> Date? {
        let f1 = ISO8601DateFormatter()
        f1.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = f1.date(from: str) { return d }
        let f2 = ISO8601DateFormatter()
        f2.formatOptions = [.withInternetDateTime]
        return f2.date(from: str)
    }
}
