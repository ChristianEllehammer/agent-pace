import CoreFoundation
import CryptoKit
import Foundation
import Security

// MARK: - iPhone-Only Provider Sign-In & Quota Fetching

public struct MobileCodexTokens: Codable, Sendable, Equatable {
    public var accessToken: String
    public var refreshToken: String
    public var idToken: String?
    public var accountID: String
    public var email: String?
    public var plan: String?
    public var expiresAt: Date?
}

public struct MobileClaudeTokens: Codable, Sendable, Equatable {
    public var accessToken: String
    public var refreshToken: String
    public var expiresAt: Date?
}

public struct MobileAntigravityTokens: Codable, Sendable, Equatable {
    public var accessToken: String
    public var refreshToken: String
    public var email: String?
    public var expiresAt: Date?
}

public struct MobileAuthStore: Codable, Sendable, Equatable {
    public var codex: MobileCodexTokens?
    public var claude: MobileClaudeTokens?
    public var antigravity: MobileAntigravityTokens?

    public func isConnected(_ provider: TrackedProvider) -> Bool {
        switch provider.rawValue {
        case "codex": return codex != nil
        case "claude": return claude != nil
        case "antigravity": return antigravity != nil
        default: return false
        }
    }

    public func email(for provider: TrackedProvider) -> String? {
        switch provider.rawValue {
        case "codex": return codex?.email
        case "antigravity": return antigravity?.email
        default: return nil
        }
    }
}

public enum MobileAuthFileStore {
    private static let lock = NSLock()
    private static let maxAuthBytes = 131_072

    private static var directoryURL: URL {
        if let group = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: SnapshotPaths.iosAppGroupIdentifier) {
            return group
        }
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true).appendingPathComponent("Library/Application Support")
        return base.appendingPathComponent("AgentPace", isDirectory: true)
    }

    private static var fileURL: URL {
        directoryURL.appendingPathComponent("agentpace-mobile-auth.json")
    }

    private static var lockFileURL: URL {
        directoryURL.appendingPathComponent(".agentpace-mobile-auth.lock")
    }

    private static func readUnlocked() -> MobileAuthStore {
        guard let file = SecureFile.read(
            at: fileURL,
            maxBytes: maxAuthBytes,
            policy: .ownerOnlyFile
        ),
              let store = try? JSONDecoder().decode(MobileAuthStore.self, from: file.data) else {
            return MobileAuthStore()
        }
        return store
    }

    private static func writeUnlocked(_ store: MobileAuthStore) {
        let encoder = JSONEncoder()
        guard let data = try? encoder.encode(store), data.count <= maxAuthBytes else { return }
        do {
            try SecureFile.writeAtomic(
                data,
                to: fileURL,
                permissions: 0o600,
                replaceExisting: true,
                replaceSymlink: false,
                protectUntilFirstUserAuthentication: true,
                excludeFromBackup: true
            )
        } catch {
            return
        }
    }

    private static func withLock<T>(_ body: () -> T) -> T {
        lock.lock()
        defer { lock.unlock() }
        try? SecureFile.ensureSecureDirectory(directoryURL)
        let fd = open(lockFileURL.path, O_CREAT | O_RDWR | O_NOFOLLOW | O_CLOEXEC, mode_t(0o600))
        if fd >= 0 {
            _ = fchmod(fd, 0o600)
            _ = flock(fd, LOCK_EX)
            defer {
                _ = flock(fd, LOCK_UN)
                close(fd)
            }
            return body()
        }
        return body()
    }

    public static func load() -> MobileAuthStore {
        lock.lock(); defer { lock.unlock() }
        return readUnlocked()
    }

    public static func update(_ body: (inout MobileAuthStore) -> Void) {
        withLock {
            var store = readUnlocked()
            body(&store)
            writeUnlocked(store)
        }
    }

    public static func clear(_ provider: TrackedProvider) {
        update { store in
            switch provider.rawValue {
            case "codex": store.codex = nil
            case "claude": store.claude = nil
            case "antigravity": store.antigravity = nil
            default: break
            }
        }
    }

    public static func clearAll() {
        withLock {
            try? FileManager.default.removeItem(at: fileURL)
        }
    }
}

public struct MobileCodexDeviceAuth: Codable, Sendable, Equatable {
    public let deviceAuthID: String
    public let userCode: String
    public let verificationURL: URL
    public let intervalSeconds: Int
}

public struct MobilePendingOAuth: Sendable, Equatable {
    public let provider: TrackedProvider
    public let url: URL
    public let verifier: String
    public let state: String
    public let redirectURI: String
}

public struct MobileRefreshResult: Sendable {
    public let snapshot: PaceSnapshot
    public let messages: [TrackedProvider: String]
}

public enum MobileQuotaError: LocalizedError, Sendable {
    case notConnected(TrackedProvider)
    case unsupportedProvider(TrackedProvider)
    case invalidResponse
    case http(Int, String)
    case invalidPaste
    case stateMismatch
    case missingToken
    case tokenExpired(TrackedProvider)
    case notConfigured(TrackedProvider)

    public var errorDescription: String? {
        switch self {
        case .notConnected(let provider):
            return "\(provider.displayName) is not connected."
        case .unsupportedProvider(let provider):
            return "\(provider.displayName) is not supported on this device."
        case .invalidResponse:
            return "The provider returned an unexpected response."
        case .http(let status, let message):
            return message.isEmpty ? "Request failed (HTTP \(status))." : message
        case .invalidPaste:
            return "Paste the code shown on the sign-in page, or the full callback URL."
        case .stateMismatch:
            return "Sign-in state did not match. Start sign-in again."
        case .missingToken:
            return "The provider did not return a sign-in token."
        case .tokenExpired(let provider):
            return "\(provider.displayName) sign-in expired. Sign in again."
        case .notConfigured(let provider):
            return "\(provider.displayName) sign-in isn’t configured in this build."
        }
    }
}

private enum MobileHTTP {
    private static let allowedHosts: Set<String> = [
        "auth.openai.com",
        "chatgpt.com",
        "platform.claude.com",
        "api.anthropic.com",
        "oauth2.googleapis.com",
        "daily-cloudcode-pa.googleapis.com",
    ]
    private static let maxResponseBytes = 1_048_576

    static func send(
        url: URL,
        method: String = "GET",
        headers: [String: String] = [:],
        body: Data? = nil,
        timeout: TimeInterval = 12
    ) async throws -> (Int, Data) {
        guard url.scheme?.lowercased() == "https",
              let host = url.host?.lowercased(),
              allowedHosts.contains(host),
              url.port == nil || url.port == 443,
              url.user == nil,
              url.password == nil else {
            throw MobileQuotaError.invalidResponse
        }
        let response = try await SecureHTTP.request(
            url: url,
            method: method,
            headers: headers,
            body: body,
            timeout: timeout,
            maxBytes: maxResponseBytes
        )
        return (response.statusCode, response.data)
    }

    static func jsonObject(_ data: Data) throws -> [String: Any] {
        guard let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw MobileQuotaError.invalidResponse
        }
        return obj
    }

    static func errorMessage(from data: Data, status: Int) -> String {
        if let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            if let err = obj["error"] as? [String: Any] {
                if let desc = err["message"] as? String, !desc.isEmpty { return desc }
                if let desc = err["error_description"] as? String, !desc.isEmpty { return desc }
            }
            if let desc = obj["error_description"] as? String, !desc.isEmpty { return desc }
            if let err = obj["error"] as? String, !err.isEmpty { return err }
        }
        if let text = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty {
            return String(text.prefix(180))
        }
        return "HTTP \(status)"
    }
}

public enum MobileQuotaService {
    public static let coreProviders: [TrackedProvider] = [.codex, .claude, .antigravity]

    private static let codexClientID = "app_EMoamEEZ73f0CkXaXp7hrann"
    private static let codexIssuer = "https://auth.openai.com"
    private static let codexUserAgent = "codex_cli_rs/0.177.4"
    private static let claudeUserAgent = "axios/1.13.6"
    private static let claudeClientID = "9d1c250a-e61b-44d9-88ed-5944d1962f5e"
    private static let claudeAuthorizeURL = "https://platform.claude.com/oauth/authorize"
    private static let claudeTokenURL = "https://platform.claude.com/v1/oauth/token"
    private static let claudeRedirectURI = "https://platform.claude.com/oauth/code/callback"
    private static let claudeScopes = "org:create_api_key user:profile user:inference user:sessions:claude_code user:mcp_servers user:file_upload"
    // OAuth client credentials are injected at build time from a gitignored
    // Config/Local.xcconfig (see Config/Local.xcconfig.example). Never commit secrets.
    private static let antigravityClientID = oauthConfigValue("AgentPaceAntigravityClientID")
    private static let antigravityClientSecret = oauthConfigValue("AgentPaceAntigravityClientSecret")
    private static let antigravityRedirectURI = "https://antigravity.google/oauth-callback"
    private static let antigravityScope = "https://www.googleapis.com/auth/flexible-api"
    private static let antigravityUserAgent = "antigravity/cli/1.5.30 (aidev_client; os_type=darwin; arch=arm64; cl=1042669935; auth_method=consumer)"

    // MARK: - Codex

    public static func startCodexDeviceLogin() async throws -> MobileCodexDeviceAuth {
        let url = URL(string: "\(codexIssuer)/api/accounts/deviceauth/usercode")!
        let body = try JSONSerialization.data(withJSONObject: ["client_id": codexClientID])
        let (status, data) = try await MobileHTTP.send(
            url: url,
            method: "POST",
            headers: ["Content-Type": "application/json", "Accept": "application/json", "User-Agent": codexUserAgent],
            body: body
        )
        guard (200...299).contains(status) else {
            throw MobileQuotaError.http(status, MobileHTTP.errorMessage(from: data, status: status))
        }
        let json = try MobileHTTP.jsonObject(data)
        guard let deviceAuthID = json["device_auth_id"] as? String,
              let userCode = (json["user_code"] as? String) ?? (json["usercode"] as? String),
              let verification = URL(string: "\(codexIssuer)/codex/device") else {
            throw MobileQuotaError.invalidResponse
        }
        let interval: Int
        if let n = json["interval"] as? Int {
            interval = n
        } else if let s = json["interval"] as? String, let n = Int(s) {
            interval = n
        } else {
            interval = 5
        }
        return MobileCodexDeviceAuth(
            deviceAuthID: deviceAuthID,
            userCode: userCode,
            verificationURL: verification,
            intervalSeconds: max(2, interval)
        )
    }

    /// Returns `nil` while the user has not finished approving the device code yet.
    public static func pollCodexDeviceLogin(_ device: MobileCodexDeviceAuth) async throws -> MobileCodexTokens? {
        let url = URL(string: "\(codexIssuer)/api/accounts/deviceauth/token")!
        let body = try JSONSerialization.data(withJSONObject: [
            "device_auth_id": device.deviceAuthID,
            "user_code": device.userCode,
        ])
        let (status, data) = try await MobileHTTP.send(
            url: url,
            method: "POST",
            headers: ["Content-Type": "application/json", "Accept": "application/json", "User-Agent": codexUserAgent],
            body: body
        )
        if status == 403 || status == 404 || status == 428 {
            return nil
        }
        guard (200...299).contains(status) else {
            throw MobileQuotaError.http(status, MobileHTTP.errorMessage(from: data, status: status))
        }
        let json = try MobileHTTP.jsonObject(data)
        guard let authorizationCode = json["authorization_code"] as? String,
              let codeVerifier = json["code_verifier"] as? String else {
            throw MobileQuotaError.invalidResponse
        }
        let form = formEncoded([
            "grant_type": "authorization_code",
            "client_id": codexClientID,
            "code": authorizationCode,
            "redirect_uri": "\(codexIssuer)/deviceauth/callback",
            "code_verifier": codeVerifier,
        ])
        let (tokenStatus, tokenData) = try await MobileHTTP.send(
            url: URL(string: "\(codexIssuer)/oauth/token")!,
            method: "POST",
            headers: ["Content-Type": "application/x-www-form-urlencoded", "Accept": "application/json", "User-Agent": codexUserAgent],
            body: Data(form.utf8)
        )
        guard (200...299).contains(tokenStatus) else {
            throw MobileQuotaError.http(tokenStatus, MobileHTTP.errorMessage(from: tokenData, status: tokenStatus))
        }
        let tokens = try parseCodexTokenResponse(tokenData)
        MobileAuthFileStore.update { $0.codex = tokens }
        return tokens
    }

    private static func parseCodexTokenResponse(_ data: Data, previous: MobileCodexTokens? = nil) throws -> MobileCodexTokens {
        let json = try MobileHTTP.jsonObject(data)
        guard let accessToken = json["access_token"] as? String, !accessToken.isEmpty else {
            throw MobileQuotaError.missingToken
        }
        let refreshToken = (json["refresh_token"] as? String) ?? previous?.refreshToken ?? ""
        let idToken = (json["id_token"] as? String) ?? previous?.idToken
        let idClaims = jwtClaims(idToken)
        let accessClaims = jwtClaims(accessToken)
        let authClaims = (idClaims["https://api.openai.com/auth"] as? [String: Any])
            ?? (accessClaims["https://api.openai.com/auth"] as? [String: Any])
        let accountID = (authClaims?["chatgpt_account_id"] as? String) ?? previous?.accountID ?? ""
        let email = (idClaims["email"] as? String) ?? previous?.email
        let plan = (authClaims?["chatgpt_plan_type"] as? String) ?? previous?.plan
        let exp = number(accessClaims["exp"]) ?? number(idClaims["exp"])
        let expiresAt = exp.map { Date(timeIntervalSince1970: $0) }
        return MobileCodexTokens(
            accessToken: accessToken,
            refreshToken: refreshToken,
            idToken: idToken,
            accountID: accountID,
            email: email,
            plan: plan,
            expiresAt: expiresAt
        )
    }

    private static func refreshCodexTokensIfNeeded(_ tokens: MobileCodexTokens, now: Date) async throws -> MobileCodexTokens {
        if let expiresAt = tokens.expiresAt, expiresAt.timeIntervalSince(now) > 60 {
            return tokens
        }
        guard !tokens.refreshToken.isEmpty else { throw MobileQuotaError.tokenExpired(.codex) }
        let form = formEncoded([
            "grant_type": "refresh_token",
            "client_id": codexClientID,
            "refresh_token": tokens.refreshToken,
        ])
        let (status, data) = try await MobileHTTP.send(
            url: URL(string: "\(codexIssuer)/oauth/token")!,
            method: "POST",
            headers: ["Content-Type": "application/x-www-form-urlencoded", "Accept": "application/json", "User-Agent": codexUserAgent],
            body: Data(form.utf8)
        )
        guard (200...299).contains(status) else {
            throw MobileQuotaError.tokenExpired(.codex)
        }
        let updated = try parseCodexTokenResponse(data, previous: tokens)
        MobileAuthFileStore.update { $0.codex = updated }
        return updated
    }

    public static func fetchCodex(now: Date) async throws -> ProviderQuota {
        guard var tokens = MobileAuthFileStore.load().codex else {
            throw MobileQuotaError.notConnected(.codex)
        }
        tokens = try await refreshCodexTokensIfNeeded(tokens, now: now)
        guard let url = URL(string: "https://chatgpt.com/backend-api/wham/usage") else {
            throw MobileQuotaError.invalidResponse
        }
        var headers = [
            "Accept": "application/json",
            "User-Agent": "codex-cli",
            "Authorization": "Bearer \(tokens.accessToken)",
        ]
        if !tokens.accountID.isEmpty {
            headers["chatgpt-account-id"] = tokens.accountID
        }
        let (status, data) = try await MobileHTTP.send(url: url, headers: headers)
        guard (200...299).contains(status) else {
            if status == 401 {
                throw MobileQuotaError.tokenExpired(.codex)
            }
            throw MobileQuotaError.http(status, MobileHTTP.errorMessage(from: data, status: status))
        }
        let json = try MobileHTTP.jsonObject(data)
        guard let rateLimit = json["rate_limit"] as? [String: Any] else {
            throw MobileQuotaError.invalidResponse
        }
        guard let quota = parseCodexUsage(rateLimit, now: now) else {
            throw MobileQuotaError.invalidResponse
        }
        return quota
    }

    static func parseCodexUsage(_ rateLimit: [String: Any], now: Date) -> ProviderQuota? {
        let rawWindows = [
            rateLimit["primary_window"] as? [String: Any],
            rateLimit["secondary_window"] as? [String: Any],
        ].compactMap { $0 }
        guard !rawWindows.isEmpty else { return nil }

        let maxMinutes = Double(366 * 24 * 60)
        func durationMinutes(_ window: [String: Any]) -> Int? {
            if let mins = usageNumber(window["window_duration_mins"], in: 1...maxMinutes) {
                return Int(mins.rounded())
            }
            if let secs = usageNumber(window["limit_window_seconds"], in: 1...(maxMinutes * 60)) {
                return max(1, Int((secs / 60).rounded()))
            }
            return nil
        }
        func shortWindow(_ minutes: Int) -> String {
            if minutes.isMultiple(of: 1440) { return "\(minutes / 1440)d" }
            if minutes.isMultiple(of: 60) { return "\(minutes / 60)h" }
            return "\(minutes)m"
        }
        func isWeekly(_ minutes: Int) -> Bool {
            (6 * 1440...8 * 1440).contains(minutes)
        }
        func isMonthly(_ minutes: Int) -> Bool {
            (28 * 1440...31 * 1440).contains(minutes)
        }

        if rawWindows.count == 1, let only = rawWindows.first {
            let mins = durationMinutes(only) ?? 300
            if isWeekly(mins) {
                let weekly = makeCodexWindow(label: "Weekly", shortWindow: shortWindow(mins), defaultMins: mins, window: only, now: now)
                let unusedSession = QuotaWindowMetrics.make(label: "Session", shortWindow: "5h", windowMinutes: 300, leftPercent: 100, resetsAt: nil, now: now).markingUnknown()
                return ProviderQuota(
                    provider: .codex,
                    accountID: TrackedProvider.codex.rawValue,
                    session: unusedSession,
                    weekly: weekly,
                    updatedAt: now,
                    planWindowLayout: .weeklyOnly
                )
            } else {
                let label = isMonthly(mins) ? "Monthly" : "Session"
                let session = makeCodexWindow(label: label, shortWindow: shortWindow(mins), defaultMins: mins, window: only, now: now)
                let unusedWeekly = QuotaWindowMetrics.make(label: "Weekly", shortWindow: "7d", windowMinutes: 10_080, leftPercent: 100, resetsAt: nil, now: now).markingUnknown()
                return ProviderQuota(
                    provider: .codex,
                    accountID: TrackedProvider.codex.rawValue,
                    session: session,
                    weekly: unusedWeekly,
                    updatedAt: now,
                    planWindowLayout: .sessionOnly
                )
            }
        }

        // Two windows returned: match by duration so weekly always lands in the weekly slot
        // even if the server swaps primary_window / secondary_window order.
        let first = rawWindows[0]
        let second = rawWindows[1]
        let firstMins = durationMinutes(first)
        let secondMins = durationMinutes(second)
        let (sessionRaw, weeklyRaw): ([String: Any], [String: Any]) =
            if let fm = firstMins, let sm = secondMins, isWeekly(fm) && !isWeekly(sm) {
                (second, first)
            } else {
                (first, second)
            }
        let sMins = durationMinutes(sessionRaw) ?? 300
        let wMins = durationMinutes(weeklyRaw) ?? 10_080
        let sLabel = isMonthly(sMins) ? "Monthly" : "Session"
        return ProviderQuota(
            provider: .codex,
            accountID: TrackedProvider.codex.rawValue,
            session: makeCodexWindow(label: sLabel, shortWindow: shortWindow(sMins), defaultMins: sMins, window: sessionRaw, now: now),
            weekly: makeCodexWindow(label: "Weekly", shortWindow: shortWindow(wMins), defaultMins: wMins, window: weeklyRaw, now: now),
            updatedAt: now,
            planWindowLayout: .dual
        )
    }

    private static func makeCodexWindow(
        label: String,
        shortWindow: String,
        defaultMins: Int,
        window: [String: Any]?,
        now: Date
    ) -> QuotaWindowMetrics {
        let maxMinutes = Double(366 * 24 * 60)
        let seconds = usageNumber(window?["limit_window_seconds"], in: 1...(maxMinutes * 60))
        let minutes = usageNumber(window?["window_duration_mins"], in: 1...maxMinutes)
            ?? seconds.map { max(1, $0 / 60) } ?? Double(defaultMins)
        let reset = usageNumber(window?["reset_at"], in: 1...Double(Int32.max))
        return usageWindow(
            label: label,
            shortWindow: shortWindow,
            minutes: Int(minutes),
            left: usageNumber(window?["used_percent"], in: 0...100).map { 100 - $0 },
            reset: reset.map { Date(timeIntervalSince1970: $0) },
            now: now
        )
    }

    // MARK: - Claude

    public static func startClaudeLogin() -> MobilePendingOAuth {
        let pkce = generatePKCE()
        let state = randomToken(byteCount: 16)
        var components = URLComponents(string: claudeAuthorizeURL)!
        components.queryItems = [
            URLQueryItem(name: "code", value: "true"),
            URLQueryItem(name: "client_id", value: claudeClientID),
            URLQueryItem(name: "response_type", value: "code"),
            URLQueryItem(name: "redirect_uri", value: claudeRedirectURI),
            URLQueryItem(name: "scope", value: claudeScopes),
            URLQueryItem(name: "code_challenge", value: pkce.challenge),
            URLQueryItem(name: "code_challenge_method", value: "S256"),
            URLQueryItem(name: "state", value: state),
        ]
        return MobilePendingOAuth(
            provider: .claude,
            url: components.url!,
            verifier: pkce.verifier,
            state: state,
            redirectURI: claudeRedirectURI
        )
    }

    public static func completeClaudeLogin(input: String, pending: MobilePendingOAuth) async throws -> MobileClaudeTokens {
        guard pending.provider == .claude else { throw MobileQuotaError.invalidPaste }
        guard let parsed = parseCallbackInput(input) else {
            throw MobileQuotaError.invalidPaste
        }
        guard let state = parsed.state, state == pending.state else {
            throw MobileQuotaError.stateMismatch
        }
        let body: [String: Any] = [
            "code": parsed.code,
            "state": state,
            "grant_type": "authorization_code",
            "client_id": claudeClientID,
            "redirect_uri": pending.redirectURI,
            "code_verifier": pending.verifier,
        ]
        let data = try JSONSerialization.data(withJSONObject: body)
        let (status, responseData) = try await MobileHTTP.send(
            url: URL(string: claudeTokenURL)!,
            method: "POST",
            headers: ["Content-Type": "application/json", "Accept": "application/json", "User-Agent": claudeUserAgent],
            body: data
        )
        guard (200...299).contains(status) else {
            throw MobileQuotaError.http(status, MobileHTTP.errorMessage(from: responseData, status: status))
        }
        let json = try MobileHTTP.jsonObject(responseData)
        guard let access = json["access_token"] as? String, !access.isEmpty else {
            throw MobileQuotaError.missingToken
        }
        let refresh = (json["refresh_token"] as? String) ?? ""
        let expiresIn = number(json["expires_in"]) ?? 3600
        let tokens = MobileClaudeTokens(
            accessToken: access,
            refreshToken: refresh,
            expiresAt: Date().addingTimeInterval(expiresIn)
        )
        MobileAuthFileStore.update { $0.claude = tokens }
        return tokens
    }

    private static func refreshClaudeTokensIfNeeded(_ tokens: MobileClaudeTokens, now: Date, force: Bool = false) async throws -> MobileClaudeTokens {
        if !force, let expiresAt = tokens.expiresAt, expiresAt.timeIntervalSince(now) > 60 {
            return tokens
        }
        guard !tokens.refreshToken.isEmpty else { throw MobileQuotaError.tokenExpired(.claude) }
        let body: [String: Any] = [
            "grant_type": "refresh_token",
            "refresh_token": tokens.refreshToken,
            "client_id": claudeClientID,
        ]
        let data = try JSONSerialization.data(withJSONObject: body)
        let (status, responseData) = try await MobileHTTP.send(
            url: URL(string: claudeTokenURL)!,
            method: "POST",
            headers: ["Content-Type": "application/json", "Accept": "application/json", "User-Agent": claudeUserAgent],
            body: data
        )
        guard (200...299).contains(status) else {
            throw MobileQuotaError.tokenExpired(.claude)
        }
        let json = try MobileHTTP.jsonObject(responseData)
        guard let access = json["access_token"] as? String, !access.isEmpty else {
            throw MobileQuotaError.tokenExpired(.claude)
        }
        let refresh = (json["refresh_token"] as? String) ?? tokens.refreshToken
        let expiresIn = number(json["expires_in"]) ?? 3600
        let updated = MobileClaudeTokens(
            accessToken: access,
            refreshToken: refresh,
            expiresAt: Date().addingTimeInterval(expiresIn)
        )
        MobileAuthFileStore.update { $0.claude = updated }
        return updated
    }

    public static func fetchClaude(now: Date) async throws -> ProviderQuota {
        guard var tokens = MobileAuthFileStore.load().claude else {
            throw MobileQuotaError.notConnected(.claude)
        }
        tokens = try await refreshClaudeTokensIfNeeded(tokens, now: now)
        var result = await requestClaudeUsage(tokens: tokens, now: now)
        if result == nil {
            // Token may have been revoked/expired early; try one refresh before giving up.
            if let refreshed = try? await refreshClaudeTokensIfNeeded(tokens, now: now, force: true) {
                result = await requestClaudeUsage(tokens: refreshed, now: now)
            }
        }
        guard let quota = result else {
            throw MobileQuotaError.tokenExpired(.claude)
        }
        return quota
    }

    private static func requestClaudeUsage(tokens: MobileClaudeTokens, now: Date) async -> ProviderQuota? {
        guard let url = URL(string: "https://api.anthropic.com/api/oauth/usage") else { return nil }
        guard let (status, data) = try? await MobileHTTP.send(
            url: url,
            headers: [
                "anthropic-beta": "oauth-2025-04-20",
                "User-Agent": "AgentPace/1.0",
                "Accept": "application/json",
                "Authorization": "Bearer \(tokens.accessToken)",
            ]
        ), status == 200 else { return nil }
        guard let json = try? MobileHTTP.jsonObject(data) else { return nil }
        let fiveHour = json["five_hour"] as? [String: Any]
        let sevenDay = json["seven_day"] as? [String: Any]
        guard fiveHour != nil || sevenDay != nil else { return nil }
        return parseClaudeUsage(fiveHour: fiveHour, sevenDay: sevenDay, now: now)
    }

    static func parseClaudeUsage(fiveHour: [String: Any]?, sevenDay: [String: Any]?, now: Date) -> ProviderQuota {
        func window(_ bucket: [String: Any]?, label: String, shortWindow: String, mins: Int) -> QuotaWindowMetrics {
            usageWindow(
                label: label,
                shortWindow: shortWindow,
                minutes: mins,
                left: usageNumber(bucket?["utilization"], in: 0...100).map { 100 - $0 },
                reset: (bucket?["resets_at"] as? String).flatMap(parseAgentPaceISO8601Date),
                now: now
            )
        }
        return ProviderQuota(
            provider: .claude,
            accountID: TrackedProvider.claude.rawValue,
            session: window(fiveHour, label: "Session", shortWindow: "5h", mins: 300),
            weekly: window(sevenDay, label: "Weekly", shortWindow: "7d", mins: 10_080),
            updatedAt: now
        )
    }

    // MARK: - Antigravity

    private static func oauthConfigValue(_ key: String) -> String? {
        guard let raw = Bundle.main.object(forInfoDictionaryKey: key) as? String else { return nil }
        let value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty, !value.contains("$(") else { return nil }
        return value
    }

    public static func startAntigravityLogin() throws -> MobilePendingOAuth {
        guard let clientID = antigravityClientID, antigravityClientSecret != nil else {
            throw MobileQuotaError.notConfigured(.antigravity)
        }
        let pkce = generatePKCE()
        let state = randomToken(byteCount: 16)
        var components = URLComponents(string: "https://accounts.google.com/o/oauth2/auth")!
        components.queryItems = [
            URLQueryItem(name: "access_type", value: "offline"),
            URLQueryItem(name: "client_id", value: clientID),
            URLQueryItem(name: "code_challenge", value: pkce.challenge),
            URLQueryItem(name: "code_challenge_method", value: "S256"),
            URLQueryItem(name: "prompt", value: "consent"),
            URLQueryItem(name: "redirect_uri", value: antigravityRedirectURI),
            URLQueryItem(name: "response_type", value: "code"),
            URLQueryItem(name: "scope", value: antigravityScope),
            URLQueryItem(name: "state", value: state),
        ]
        return MobilePendingOAuth(
            provider: .antigravity,
            url: components.url!,
            verifier: pkce.verifier,
            state: state,
            redirectURI: antigravityRedirectURI
        )
    }

    public static func completeAntigravityLogin(input: String, pending: MobilePendingOAuth) async throws -> MobileAntigravityTokens {
        guard pending.provider == .antigravity else { throw MobileQuotaError.invalidPaste }
        guard let clientID = antigravityClientID, let clientSecret = antigravityClientSecret else {
            throw MobileQuotaError.notConfigured(.antigravity)
        }
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw MobileQuotaError.invalidPaste }
        let parsed = parseCallbackInput(trimmed)
        if let parsed {
            guard let state = parsed.state, state == pending.state else {
                throw MobileQuotaError.stateMismatch
            }
        }
        let code = parsed?.code ?? trimmed
        let form = formEncoded([
            "code": code,
            "client_id": clientID,
            "client_secret": clientSecret,
            "redirect_uri": pending.redirectURI,
            "grant_type": "authorization_code",
            "code_verifier": pending.verifier,
        ])
        let (status, data) = try await MobileHTTP.send(
            url: URL(string: "https://oauth2.googleapis.com/token")!,
            method: "POST",
            headers: ["Content-Type": "application/x-www-form-urlencoded", "Accept": "application/json", "User-Agent": antigravityUserAgent],
            body: Data(form.utf8)
        )
        guard (200...299).contains(status) else {
            throw MobileQuotaError.http(status, MobileHTTP.errorMessage(from: data, status: status))
        }
        let tokens = try parseAntigravityTokenResponse(data, previous: nil)
        MobileAuthFileStore.update { $0.antigravity = tokens }
        return tokens
    }

    private static func parseAntigravityTokenResponse(_ data: Data, previous: MobileAntigravityTokens?) throws -> MobileAntigravityTokens {
        let json = try MobileHTTP.jsonObject(data)
        guard let access = json["access_token"] as? String, !access.isEmpty else {
            throw MobileQuotaError.missingToken
        }
        let refresh = (json["refresh_token"] as? String) ?? previous?.refreshToken ?? ""
        let expiresIn = number(json["expires_in"]) ?? 3600
        let claims = jwtClaims(json["id_token"] as? String)
        let email = (claims["email"] as? String) ?? previous?.email
        let tokens = MobileAntigravityTokens(
            accessToken: access,
            refreshToken: refresh,
            email: email,
            expiresAt: Date().addingTimeInterval(expiresIn)
        )
        return tokens
    }

    private static func refreshAntigravityTokensIfNeeded(_ tokens: MobileAntigravityTokens, now: Date, force: Bool = false) async throws -> MobileAntigravityTokens {
        if !force, let expiresAt = tokens.expiresAt, expiresAt.timeIntervalSince(now) > 60 {
            return tokens
        }
        guard !tokens.refreshToken.isEmpty else { throw MobileQuotaError.tokenExpired(.antigravity) }
        guard let clientID = antigravityClientID, let clientSecret = antigravityClientSecret else {
            throw MobileQuotaError.notConfigured(.antigravity)
        }
        let form = formEncoded([
            "grant_type": "refresh_token",
            "refresh_token": tokens.refreshToken,
            "client_id": clientID,
            "client_secret": clientSecret,
        ])
        let (status, data) = try await MobileHTTP.send(
            url: URL(string: "https://oauth2.googleapis.com/token")!,
            method: "POST",
            headers: ["Content-Type": "application/x-www-form-urlencoded", "Accept": "application/json", "User-Agent": antigravityUserAgent],
            body: Data(form.utf8)
        )
        guard (200...299).contains(status) else {
            throw MobileQuotaError.tokenExpired(.antigravity)
        }
        let updated = try parseAntigravityTokenResponse(data, previous: tokens)
        MobileAuthFileStore.update { $0.antigravity = updated }
        return updated
    }

    public static func fetchAntigravity(now: Date) async throws -> ProviderQuota {
        guard var tokens = MobileAuthFileStore.load().antigravity else {
            throw MobileQuotaError.notConnected(.antigravity)
        }
        tokens = try await refreshAntigravityTokensIfNeeded(tokens, now: now)
        var result = await requestAntigravityUsage(tokens: tokens, now: now)
        if result == nil {
            if let refreshed = try? await refreshAntigravityTokensIfNeeded(tokens, now: now, force: true) {
                result = await requestAntigravityUsage(tokens: refreshed, now: now)
            }
        }
        guard let quota = result else {
            throw MobileQuotaError.tokenExpired(.antigravity)
        }
        return quota
    }

    private static func requestAntigravityUsage(tokens: MobileAntigravityTokens, now: Date) async -> ProviderQuota? {
        guard let url = URL(string: "https://daily-cloudcode-pa.googleapis.com/v1internal:retrieveUserQuotaSummary") else {
            return nil
        }
        let body = try? JSONSerialization.data(withJSONObject: ["project": "default-cli-project"])
        guard let (status, data) = try? await MobileHTTP.send(
            url: url,
            method: "POST",
            headers: [
                "Content-Type": "application/json",
                "Accept": "application/json",
                "User-Agent": antigravityUserAgent,
                "Authorization": "Bearer \(tokens.accessToken)",
            ],
            body: body
        ), status == 200 else { return nil }
        guard let json = try? MobileHTTP.jsonObject(data),
              let groups = json["groups"] as? [[String: Any]],
              !groups.isEmpty else { return nil }
        let group = groups.first(where: { (stringValue($0["displayName"]) ?? "").lowercased().contains("gemini") }) ?? groups[0]
        guard let buckets = group["buckets"] as? [[String: Any]] else { return nil }
        return parseAntigravityUsage(buckets, now: now)
    }

    private enum AntigravityWindow: String {
        case session = "5h"
        case weekly = "weekly"

        static func classify(_ bucket: [String: Any]) -> Self? {
            var claims = Set<Self>()
            if let rawWindow = bucket["window"] as? String {
                let window = rawWindow.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                if !window.isEmpty {
                    guard let explicit = Self(rawValue: window) else { return nil }
                    claims.insert(explicit)
                }
            }
            for key in ["bucketId", "bucket_id"] {
                guard let identifier = bucket[key] as? String else { continue }
                let tokens = identifier.lowercased().split { !$0.isLetter && !$0.isNumber }
                claims.formUnion(tokens.compactMap { Self(rawValue: String($0)) })
            }
            return claims.count == 1 ? claims.first : nil
        }
    }

    static func parseAntigravityUsage(_ buckets: [[String: Any]], now: Date) -> ProviderQuota {
        var candidates: [AntigravityWindow: [[String: Any]]] = [:]
        for bucket in buckets {
            guard let window = AntigravityWindow.classify(bucket) else { continue }
            candidates[window, default: []].append(bucket)
        }
        func uniqueBucket(_ window: AntigravityWindow) -> [String: Any]? {
            guard let matches = candidates[window], matches.count == 1 else { return nil }
            return matches.first
        }
        let session = makeAntigravityWindow(label: "Session", shortWindow: "5h", mins: 300, bucket: uniqueBucket(.session), now: now)
        let weekly = makeAntigravityWindow(label: "Weekly", shortWindow: "7d", mins: 10_080, bucket: uniqueBucket(.weekly), now: now)
        return ProviderQuota(
            provider: .antigravity,
            accountID: TrackedProvider.antigravity.rawValue,
            session: session,
            weekly: weekly,
            updatedAt: now
        )
    }

    private static func makeAntigravityWindow(
        label: String,
        shortWindow: String,
        mins: Int,
        bucket: [String: Any]?,
        now: Date
    ) -> QuotaWindowMetrics {
        func reset(_ key: String) -> Date? {
            guard let raw = stringValue(bucket?[key]),
                  let date = parseAgentPaceISO8601Date(raw),
                  QuotaWindowMetrics.isValidEpoch(date.timeIntervalSince1970, at: now) else { return nil }
            return date
        }

        let fraction = reconcileAliases(
            usageNumber(bucket?["remainingFraction"], in: 0...1),
            usageNumber(bucket?["remaining_fraction"], in: 0...1)
        )
        return usageWindow(
            label: label,
            shortWindow: shortWindow,
            minutes: mins,
            left: fraction.map { $0 * 100 },
            reset: reconcileAliases(reset("resetTime"), reset("reset_time")),
            now: now
        )
    }

    private static func reconcileAliases<Value: Equatable>(_ first: Value?, _ second: Value?) -> Value? {
        if let first, let second, first != second { return nil }
        return first ?? second
    }

    private static func usageNumber(_ raw: Any?, in range: ClosedRange<Double>) -> Double? {
        if let n = raw as? NSNumber, CFGetTypeID(n) == CFBooleanGetTypeID() { return nil }
        guard let value = number(raw), value.isFinite, range.contains(value) else { return nil }
        return value
    }

    private static func usageWindow(
        label: String, shortWindow: String, minutes: Int, left: Double?, reset: Date?, now: Date
    ) -> QuotaWindowMetrics {
        // The snapshot already represents an unknown bucket as 100% without a reset.
        // Preserve the date only when there was a valid usage reading.
        let validReset = reset.flatMap {
            QuotaWindowMetrics.isValidEpoch($0.timeIntervalSince1970, at: now) ? $0 : nil
        }
        return QuotaWindowMetrics.make(
            label: label, shortWindow: shortWindow, windowMinutes: minutes,
            leftPercent: left ?? 100, resetsAt: left == nil ? nil : validReset, now: now
        )
    }

    // MARK: - Combined Refresh

    public static func refreshAll(now: Date = Date(), settings: WidgetDisplaySettings) async -> MobileRefreshResult {
        let auth = MobileAuthFileStore.load()
        let existing = SnapshotStore.loadSnapshot(now: now)
        let connected = coreProviders.filter { auth.isConnected($0) }
        let order = Dictionary(uniqueKeysWithValues: coreProviders.enumerated().map { ($1, $0) })

        // Fetch every signed-in provider concurrently. These are independent
        // network requests; running them serially made refresh latency the sum
        // of each provider's round trip.
        let outcomes: [(provider: TrackedProvider, quota: ProviderQuota?, error: String?, expired: Bool)] =
            await withTaskGroup(of: (TrackedProvider, ProviderQuota?, String?, Bool).self) { group in
                for provider in connected {
                    group.addTask {
                        do {
                            let quota: ProviderQuota
                            switch provider.rawValue {
                            case "codex": quota = try await fetchCodex(now: now)
                            case "claude": quota = try await fetchClaude(now: now)
                            case "antigravity": quota = try await fetchAntigravity(now: now)
                            default: throw MobileQuotaError.unsupportedProvider(provider)
                            }
                            return (provider, quota, nil, false)
                        } catch {
                            let message = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
                            return (provider, nil, message, isExpired(error))
                        }
                    }
                }
                var collected: [(TrackedProvider, ProviderQuota?, String?, Bool)] = []
                collected.reserveCapacity(connected.count)
                for await outcome in group { collected.append(outcome) }
                return collected.sorted { (order[$0.0] ?? 0) < (order[$1.0] ?? 0) }
            }

        // Preserve custom drop-in providers synced from the Mac; the phone only refreshes
        // the core providers it can authenticate directly.
        var providers: [String: ProviderQuota] = [:]
        if let existing {
            for (accountID, quota) in existing.providers where quota.provider.isCustom {
                providers[accountID] = quota.projected(at: now)
            }
        }
        let customDefinitions = existing?.customProviders ?? []
        var messages: [TrackedProvider: String] = [:]
        var anySuccess = false

        for outcome in outcomes {
            let provider = outcome.provider
            if let quota = outcome.quota {
                providers[provider.rawValue] = quota
                anySuccess = true
            } else {
                if let message = outcome.error {
                    messages[provider] = message
                }
                if !outcome.expired, let previous = existing?.quota(for: provider) {
                    providers[provider.rawValue] = previous
                }
            }
        }

        let snapshot: PaceSnapshot
        if providers.isEmpty {
            if coreProviders.allSatisfy({ !auth.isConnected($0) }) || existing != nil {
                SnapshotStore.removeSnapshot()
            }
            snapshot = PaceSnapshot.unavailable.withSettings(settings)
        } else {
            snapshot = PaceSnapshot(
                generatedAt: anySuccess ? now : (existing?.generatedAt ?? now),
                providers: providers,
                isLiveData: true,
                settings: settings,
                customProviders: customDefinitions
            )
            if anySuccess {
                try? SnapshotStore.saveNormalizedSnapshot(snapshot, forceWrite: true)
            }
        }
        return MobileRefreshResult(snapshot: snapshot, messages: messages)
    }

    private static func isExpired(_ error: Error) -> Bool {
        if case MobileQuotaError.tokenExpired = error { return true }
        return false
    }

    public static func snapshotForWidget(now: Date = Date()) async -> PaceSnapshot {
        let existing = SnapshotStore.loadSnapshot(now: now)
        if let existing, let generatedAt = existing.generatedAt, now.timeIntervalSince(generatedAt) < 120 {
            return existing
        }
        let auth = MobileAuthFileStore.load()
        guard coreProviders.contains(where: { auth.isConnected($0) }) else {
            return existing ?? .unavailable
        }
        let settings = existing?.settings ?? WidgetDisplaySettings()
        let result = await refreshAll(now: now, settings: settings)
        if result.snapshot.isLiveData {
            return result.snapshot
        }
        return existing ?? result.snapshot
    }

    // MARK: - Helpers

    private static func formEncoded(_ params: [String: String]) -> String {
        var allowed = CharacterSet()
        allowed.insert(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
        return params
            .sorted { $0.key < $1.key }
            .map { key, value in
                let k = key.addingPercentEncoding(withAllowedCharacters: allowed) ?? key
                let v = value.addingPercentEncoding(withAllowedCharacters: allowed) ?? value
                return "\(k)=\(v)"
            }
            .joined(separator: "&")
    }

    private static func number(_ value: Any?) -> Double? {
        if let n = value as? NSNumber { return n.doubleValue }
        if let s = value as? String { return Double(s) }
        return nil
    }

    private static func stringValue(_ value: Any?) -> String? {
        value as? String
    }

    private static func randomToken(byteCount: Int) -> String {
        var bytes = [UInt8](repeating: 0, count: byteCount)
        let status = bytes.withUnsafeMutableBytes { buffer in
            SecRandomCopyBytes(kSecRandomDefault, byteCount, buffer.baseAddress!)
        }
        if status != errSecSuccess {
            for i in 0..<byteCount { bytes[i] = UInt8.random(in: 0...255) }
        }
        return Data(bytes).base64URLEncodedString()
    }

    private static func generatePKCE() -> (verifier: String, challenge: String) {
        let verifier = randomToken(byteCount: 32)
        let digest = SHA256.hash(data: Data(verifier.utf8))
        let challenge = Data(digest).base64URLEncodedString()
        return (verifier, challenge)
    }

    private static func jwtClaims(_ token: String?) -> [String: Any] {
        guard let token else { return [:] }
        let parts = token.split(separator: ".")
        guard parts.count >= 2, let data = base64URLDecode(String(parts[1])),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return [:]
        }
        return obj
    }

    private static func base64URLDecode(_ value: String) -> Data? {
        var s = value.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        while s.count % 4 != 0 { s += "=" }
        return Data(base64Encoded: s)
    }

    private static func parseCallbackInput(_ input: String) -> (code: String, state: String?)? {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if let url = URL(string: trimmed),
           let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
           let parsed = parseCallbackComponents(components) {
            return parsed
        }
        let hashParts = trimmed.split(separator: "#", maxSplits: 1, omittingEmptySubsequences: false)
        if hashParts.count == 2, !hashParts[0].isEmpty {
            let head = String(hashParts[0])
            let tail = String(hashParts[1])
            if head.contains("="), let components = URLComponents(string: "?\(head)"),
               let parsed = parseCallbackComponents(components) {
                return (code: parsed.code, state: parsed.state ?? (tail.isEmpty ? nil : tail))
            }
            return (head, String(tail))
        }
        if trimmed.contains("code="),
           let components = URLComponents(string: "?\(trimmed)"),
           let parsed = parseCallbackComponents(components) {
            return parsed
        }
        return nil
    }

    private static func parseCallbackComponents(_ components: URLComponents) -> (code: String, state: String?)? {
        var items = components.queryItems ?? []
        var rawFragmentState: String?
        if let fragment = components.fragment, !fragment.isEmpty {
            if let fragmentComponents = URLComponents(string: "?\(fragment)"),
               let fragmentItems = fragmentComponents.queryItems, !fragmentItems.isEmpty {
                items.append(contentsOf: fragmentItems)
            } else {
                rawFragmentState = fragment
            }
        }
        let code = items.first(where: { $0.name == "code" && !($0.value ?? "").isEmpty })?.value
        guard let code, !code.isEmpty else { return nil }
        let state = items.first(where: { $0.name == "state" && !($0.value ?? "").isEmpty })?.value ?? rawFragmentState
        return (code, state)
    }
}

private extension Data {
    func base64URLEncodedString() -> String {
        base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }
}
