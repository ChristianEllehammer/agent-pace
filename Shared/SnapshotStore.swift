import Foundation
import OSLog

/// Labelled local builds (for example "AgentPace Dev (feature-x)") run beside the installed
/// app. They show demo data, keep their own storage, and never read real provider accounts,
/// check for updates, or install anything that outlives them.
public enum AppVariant {
    private static let bundleIdentifier = Bundle.main.bundleIdentifier ?? ""
    private static let legacyDevSegment = bundleIdentifier.split(separator: ".").contains("dev")

    private static func info(_ key: String) -> String {
        (Bundle.main.object(forInfoDictionaryKey: key) as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    }

    public static let variantName = info("AgentPaceVariant")
    /// "DEV name  |  branch commit" and "#rrggbb", set by Scripts/dev-app.sh.
    public static let buildLabel = info("AgentPaceBuildLabel")
    public static let buildColorHex = info("AgentPaceBuildColor")
    public static let profile = info("AgentPaceProfile")
    public static let profileSlug = info("AgentPaceProfileSlug")
    private static let infoBundleSuffix = info("AgentPaceBundleSuffix")

    public static let isProfileBuild = variantName == "dev" || (variantName.isEmpty && legacyDevSegment)
    public static let isHeadless = variantName == "headless"
    /// True for every local non-installed build: demo data only and its own storage.
    public static let isDev = isProfileBuild || isHeadless

    static var idSuffix: String {
        if !infoBundleSuffix.isEmpty { return infoBundleSuffix }
        return legacyDevSegment ? ".dev" : ""
    }

    public static var displayName: String {
        if isProfileBuild {
            return profile.isEmpty ? "AgentPace DEV" : "AgentPace DEV \(profile)"
        }
        if isHeadless { return "AgentPace Headless" }
        return "AgentPace"
    }

    static var supportDirectoryName: String {
        if isProfileBuild {
            let identifier = profileSlug.isEmpty ? profile : profileSlug
            return identifier.isEmpty ? "AgentPace Dev" : "AgentPace Dev-\(identifier)"
        }
        if isHeadless { return "AgentPace Headless" }
        return "AgentPace"
    }

    static var configDirectoryName: String {
        if isProfileBuild {
            return profileSlug.isEmpty ? "agentpace-dev" : "agentpace-dev-\(profileSlug)"
        }
        if isHeadless { return "agentpace-headless" }
        return "agentpace"
    }
}

public enum SnapshotPaths {
    public static let widgetBundleIdentifier = "com.christian.agentpace\(AppVariant.idSuffix).widget"
    public static let iosAppGroupIdentifier = "group.com.christianellehammer.agentpace"
    public static let launchAgentLabel = "com.christian.agentpace\(AppVariant.idSuffix).sync"
    public static let maxSnapshotBytes = 262_144
    public static let maxSnapshotAccounts = 64
    private static let snapshotFilename = "agentpace-snapshot.json"

    #if os(iOS)
    private static let iosSharedContainerURL: URL? = {
        let url = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: iosAppGroupIdentifier)
        if url == nil {
            Logger(subsystem: "com.christian.agentpace", category: "SnapshotStore")
                .warning("App Group container unavailable. Using local snapshot storage.")
        }
        return url
    }()

    public static var hasSharedContainer: Bool { iosSharedContainerURL != nil }
    #endif

    /// Sanitized AgentPace snapshot in shared/widget storage.
    public static var widgetInternalSnapshotURL: URL {
        #if os(iOS)
        if let groupDir = iosSharedContainerURL {
            return groupDir.appendingPathComponent(snapshotFilename)
        }
        #endif
        return localSnapshotURL
    }

    fileprivate static var localSnapshotURL: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true).appendingPathComponent("Library/Application Support")
        return base
            .appendingPathComponent(AppVariant.supportDirectoryName, isDirectory: true)
            .appendingPathComponent(snapshotFilename)
    }

    #if os(macOS)
    /// Host-side destination path for writing the sanitized snapshot into the widget sandbox container.
    public static var hostNormalizedSnapshotURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Containers/\(widgetBundleIdentifier)/Data/Library/Application Support/\(AppVariant.supportDirectoryName)/agentpace-snapshot.json")
    }

    public static var localConfigDirectoryURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".config", isDirectory: true)
            .appendingPathComponent(AppVariant.configDirectoryName, isDirectory: true)
    }

    public static var claudeLocalCacheURL: URL {
        localConfigDirectoryURL.appendingPathComponent("claude-usage.json")
    }

    public static var launchAgentURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/LaunchAgents/\(launchAgentLabel).plist")
    }
    #endif
}

// MARK: - Hardened Local File I/O (O_NOFOLLOW + fstat, No TOCTOU Symlink Following)

enum SecureFilePolicy {
    case trustedUserFile
    case ownerOnlyFile
    case userSelected
}

struct SecureFileContents {
    let data: Data
    let modificationDate: Date
}

enum SecureFile {
    static func read(
        at url: URL,
        maxBytes: Int,
        policy: SecureFilePolicy = .trustedUserFile,
        tail: Bool = false
    ) -> SecureFileContents? {
        guard maxBytes > 0 else { return nil }
        let fd = open(url.path, O_RDONLY | O_NOFOLLOW | O_CLOEXEC)
        guard fd >= 0 else { return nil }
        defer { close(fd) }

        var st = stat()
        guard fstat(fd, &st) == 0,
              (st.st_mode & S_IFMT) == S_IFREG,
              st.st_size > 0,
              policyAllows(st, policy: policy) else {
            return nil
        }

        let maxLength = Int64(maxBytes)
        guard st.st_size <= maxLength || tail else { return nil }
        let readLength = Int(min(st.st_size, maxLength))
        if tail {
            guard lseek(fd, st.st_size - Int64(readLength), SEEK_SET) >= 0 else { return nil }
        }

        var data = Data()
        data.reserveCapacity(readLength)
        var remaining = readLength
        let chunkSize = max(1, min(16_384, readLength))
        var buffer = [UInt8](repeating: 0, count: chunkSize)
        while remaining > 0 {
            let toRead = min(buffer.count, remaining)
            let n = buffer.withUnsafeMutableBytes { raw -> Int in
                guard let base = raw.baseAddress else { return -1 }
                return Darwin.read(fd, base, toRead)
            }
            if n > 0 {
                data.append(contentsOf: buffer[0..<n])
                remaining -= n
            } else if n == 0 {
                break
            } else if errno == EINTR {
                continue
            } else {
                return nil
            }
        }
        guard !data.isEmpty else { return nil }
        let mod = Date(
            timeIntervalSince1970: Double(st.st_mtimespec.tv_sec)
                + Double(st.st_mtimespec.tv_nsec) / 1_000_000_000
        )
        return SecureFileContents(data: data, modificationDate: mod)
    }

    private static func policyAllows(_ st: stat, policy: SecureFilePolicy) -> Bool {
        switch policy {
        case .userSelected:
            return true
        case .trustedUserFile:
            let uid = getuid()
            let trustedOwner = st.st_uid == 0 || st.st_uid == uid
            let notWritableByOthers = (st.st_mode & (S_IWGRP | S_IWOTH)) == 0
            return trustedOwner && notWritableByOthers
        case .ownerOnlyFile:
            return st.st_uid == getuid() && (st.st_mode & 0o077) == 0
        }
    }

    static func ensureSecureDirectory(_ dir: URL, permissions: Int = 0o700) throws {
        let files = FileManager.default
        var st = stat()
        if lstat(dir.path, &st) == 0 {
            guard (st.st_mode & S_IFMT) == S_IFDIR,
                  (st.st_mode & S_IWOTH) == 0,
                  (st.st_uid == 0 || st.st_uid == getuid()),
                  st.st_uid == getuid() || (st.st_mode & S_IWGRP) == 0 else {
                throw NSError(domain: "AgentPace.Security", code: 4, userInfo: [
                    NSLocalizedDescriptionKey: "Refusing to write into an untrusted directory."
                ])
            }
        } else {
            try files.createDirectory(
                at: dir,
                withIntermediateDirectories: true,
                attributes: [.posixPermissions: permissions]
            )
            guard lstat(dir.path, &st) == 0,
                  (st.st_mode & S_IFMT) == S_IFDIR,
                  (st.st_uid == 0 || st.st_uid == getuid()) else {
                throw NSError(domain: "AgentPace.Security", code: 4, userInfo: [
                    NSLocalizedDescriptionKey: "Refusing to use an untrusted directory."
                ])
            }
        }
        if (st.st_mode & 0o777) != permissions {
            try? files.setAttributes([.posixPermissions: permissions], ofItemAtPath: dir.path)
            guard lstat(dir.path, &st) == 0,
                  (st.st_mode & S_IFMT) == S_IFDIR,
                  (st.st_mode & (S_IWGRP | S_IWOTH)) == 0 else {
                throw NSError(domain: "AgentPace.Security", code: 4, userInfo: [
                    NSLocalizedDescriptionKey: "Could not enforce owner-only directory permissions."
                ])
            }
        }
    }

    /// Atomically writes data via an O_EXCL/O_NOFOLLOW temp file and rename(2), which
    /// never follows a symlink at the destination.
    static func writeAtomic(
        _ data: Data,
        to dst: URL,
        permissions: Int = 0o600,
        replaceExisting: Bool = true,
        replaceSymlink: Bool = false,
        protectUntilFirstUserAuthentication: Bool = false,
        excludeFromBackup: Bool = false
    ) throws {
        let dir = dst.deletingLastPathComponent()
        try ensureSecureDirectory(dir)

        var dstSt = stat()
        if lstat(dst.path, &dstSt) == 0 {
            let type = dstSt.st_mode & S_IFMT
            if type == S_IFLNK {
                guard replaceSymlink else {
                    throw NSError(domain: "AgentPace.Security", code: 1, userInfo: [
                        NSLocalizedDescriptionKey: "Refusing to write to symlink destination."
                    ])
                }
            } else {
                guard type == S_IFREG,
                      (dstSt.st_uid == 0 || dstSt.st_uid == getuid()),
                      (dstSt.st_mode & (S_IWGRP | S_IWOTH)) == 0 else {
                    throw NSError(domain: "AgentPace.Security", code: 5, userInfo: [
                        NSLocalizedDescriptionKey: "Refusing to overwrite an untrusted destination file."
                    ])
                }
            }
        }

        let tmp = dir.appendingPathComponent(".agentpace-\(UUID().uuidString).tmp")
        let fd = open(tmp.path, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, mode_t(permissions))
        guard fd >= 0 else {
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
        var closed = false
        func cleanup() {
            if !closed {
                close(fd)
                closed = true
            }
            unlink(tmp.path)
        }
        do {
            _ = fchmod(fd, mode_t(permissions))
            #if os(iOS)
            if protectUntilFirstUserAuthentication {
                try FileManager.default.setAttributes(
                    [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication],
                    ofItemAtPath: tmp.path
                )
            }
            #endif
            if excludeFromBackup {
                var tmpURL = tmp
                var values = URLResourceValues()
                values.isExcludedFromBackup = true
                try tmpURL.setResourceValues(values)
            }
            var offset = 0
            try data.withUnsafeBytes { raw in
                guard let base = raw.bindMemory(to: UInt8.self).baseAddress else { return }
                while offset < raw.count {
                    let n = write(fd, base.advanced(by: offset), raw.count - offset)
                    if n > 0 {
                        offset += n
                    } else if n < 0 && errno == EINTR {
                        continue
                    } else {
                        throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
                    }
                }
            }
            _ = fsync(fd)
            close(fd)
            closed = true
        } catch {
            cleanup()
            throw error
        }

        if replaceExisting {
            if rename(tmp.path, dst.path) != 0 {
                let code = errno
                unlink(tmp.path)
                throw POSIXError(POSIXErrorCode(rawValue: code) ?? .EIO)
            }
        } else if renamex_np(tmp.path, dst.path, UInt32(RENAME_EXCL)) != 0 {
            let code = errno
            unlink(tmp.path)
            if code == EEXIST { return }
            throw POSIXError(POSIXErrorCode(rawValue: code) ?? .EIO)
        }
    }
}

// MARK: - Hardened Streaming TLS 1.3 HTTP (Ephemeral, No Redirects/Proxies, Bounded Body)

public enum SecureHTTPError: Error, LocalizedError, Sendable {
    case invalidURL
    case invalidHost
    case embeddedCredentials
    case invalidRequest
    case redirectBlocked
    case unexpectedHost
    case responseTooLarge
    case missingResponse

    public var errorDescription: String? {
        switch self {
        case .invalidURL: return "Only HTTPS URLs are allowed."
        case .invalidHost: return "Invalid HTTPS host."
        case .embeddedCredentials: return "URLs with embedded credentials are not allowed."
        case .invalidRequest: return "The HTTP request contains unsafe headers or parameters."
        case .redirectBlocked: return "HTTP redirects are not allowed."
        case .unexpectedHost: return "Response did not come from the requested HTTPS host."
        case .responseTooLarge: return "Response exceeds the safety limit."
        case .missingResponse: return "Missing HTTP response."
        }
    }
}

enum SecureHTTP {
    struct Response: Sendable {
        let data: Data
        let statusCode: Int
    }

    private final class BoundedDelegate: NSObject, URLSessionDataDelegate, @unchecked Sendable {
        private let maxBytes: Int
        private let expectedHost: String
        private let lock = NSLock()
        private var continuation: CheckedContinuation<Response, Error>?
        private var response: HTTPURLResponse?
        private var buffer = Data()
        private var failure: Error?
        private var completed = false

        init(maxBytes: Int, expectedHost: String) {
            self.maxBytes = maxBytes
            self.expectedHost = expectedHost
        }

        func attach(_ continuation: CheckedContinuation<Response, Error>) {
            lock.lock()
            self.continuation = continuation
            lock.unlock()
        }

        func urlSession(
            _ session: URLSession,
            task: URLSessionTask,
            willPerformHTTPRedirection response: HTTPURLResponse,
            newRequest request: URLRequest,
            completionHandler: @escaping (URLRequest?) -> Void
        ) {
            recordFailure(SecureHTTPError.redirectBlocked)
            completionHandler(nil)
        }

        func urlSession(
            _ session: URLSession,
            dataTask: URLSessionDataTask,
            didReceive response: URLResponse,
            completionHandler: @escaping (URLSession.ResponseDisposition) -> Void
        ) {
            guard let http = response as? HTTPURLResponse,
                  let url = http.url,
                  url.scheme?.lowercased() == "https",
                  url.host?.lowercased() == expectedHost else {
                recordFailure(SecureHTTPError.unexpectedHost)
                completionHandler(.cancel)
                return
            }
            if http.expectedContentLength > Int64(maxBytes) {
                recordFailure(SecureHTTPError.responseTooLarge)
                completionHandler(.cancel)
                return
            }
            lock.lock()
            self.response = http
            lock.unlock()
            completionHandler(.allow)
        }

        func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
            lock.lock()
            if failure != nil || completed {
                lock.unlock()
                return
            }
            if buffer.count + data.count > maxBytes {
                failure = SecureHTTPError.responseTooLarge
                lock.unlock()
                dataTask.cancel()
                return
            }
            buffer.append(data)
            lock.unlock()
        }

        func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
            lock.lock()
            if completed {
                lock.unlock()
                return
            }
            completed = true
            let cont = continuation
            continuation = nil
            let finalError = failure ?? error
            let http = response
            let body = buffer
            lock.unlock()

            guard let cont else { return }
            if let finalError {
                cont.resume(throwing: finalError)
            } else if let http {
                cont.resume(returning: Response(data: body, statusCode: http.statusCode))
            } else {
                cont.resume(throwing: SecureHTTPError.missingResponse)
            }
        }

        private func recordFailure(_ error: Error) {
            lock.lock()
            if failure == nil { failure = error }
            lock.unlock()
        }
    }

    static func get(
        url: URL,
        headers: [String: String] = [:],
        bearerToken: String? = nil,
        timeout: TimeInterval = 8,
        maxBytes: Int
    ) async throws -> Response {
        try await request(
            url: url,
            method: "GET",
            headers: headers,
            body: nil,
            bearerToken: bearerToken,
            timeout: timeout,
            maxBytes: maxBytes
        )
    }

    static func request(
        url: URL,
        method: String = "GET",
        headers: [String: String] = [:],
        body: Data? = nil,
        bearerToken: String? = nil,
        timeout: TimeInterval = 8,
        maxBytes: Int
    ) async throws -> Response {
        guard url.scheme?.lowercased() == "https" else { throw SecureHTTPError.invalidURL }
        guard let host = url.host?.lowercased(), !host.isEmpty else { throw SecureHTTPError.invalidHost }
        guard url.user == nil, url.password == nil else { throw SecureHTTPError.embeddedCredentials }
        guard maxBytes > 0, timeout > 0, timeout.isFinite else { throw SecureHTTPError.responseTooLarge }

        let upperMethod = method.uppercased()
        guard upperMethod == "GET" || upperMethod == "POST" else { throw SecureHTTPError.invalidRequest }
        guard body == nil || upperMethod == "POST" else { throw SecureHTTPError.invalidRequest }

        for (key, value) in headers {
            guard isValidHeaderName(key), isValidHeaderValue(value) else {
                throw SecureHTTPError.invalidRequest
            }
        }
        let trimmedBearer = bearerToken?.trimmingCharacters(in: .whitespacesAndNewlines)
        if let token = trimmedBearer, !token.isEmpty, !isValidHeaderValue(token) {
            throw SecureHTTPError.invalidRequest
        }

        let config = URLSessionConfiguration.ephemeral
        config.httpCookieStorage = nil
        config.httpShouldSetCookies = false
        config.httpCookieAcceptPolicy = .never
        config.urlCache = nil
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.timeoutIntervalForRequest = timeout
        config.timeoutIntervalForResource = timeout + 2
        config.tlsMinimumSupportedProtocolVersion = .TLSv13
        config.waitsForConnectivity = false
        config.connectionProxyDictionary = [:]

        let delegate = BoundedDelegate(maxBytes: maxBytes, expectedHost: host)
        let session = URLSession(configuration: config, delegate: delegate, delegateQueue: nil)
        defer { session.invalidateAndCancel() }

        var req = URLRequest(url: url)
        req.httpMethod = upperMethod
        req.httpBody = body
        req.cachePolicy = .reloadIgnoringLocalCacheData
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        for (key, value) in headers {
            req.setValue(value, forHTTPHeaderField: key)
        }
        if let token = trimmedBearer, !token.isEmpty {
            req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }

        let task = session.dataTask(with: req)
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Response, Error>) in
                delegate.attach(continuation)
                task.resume()
            }
        } onCancel: {
            task.cancel()
        }
    }

    private static func isValidHeaderName(_ name: String) -> Bool {
        guard !name.isEmpty, name.utf8.count <= 128 else { return false }
        return name.utf8.allSatisfy { byte in
            (byte >= 0x30 && byte <= 0x39)
                || (byte >= 0x41 && byte <= 0x5A)
                || (byte >= 0x61 && byte <= 0x7A)
                || byte == 0x21 || byte == 0x23 || byte == 0x24 || byte == 0x25
                || byte == 0x26 || byte == 0x27 || byte == 0x2A || byte == 0x2B
                || byte == 0x2D || byte == 0x2E || byte == 0x5E || byte == 0x5F
                || byte == 0x60 || byte == 0x7C || byte == 0x7E
        }
    }

    private static func isValidHeaderValue(_ value: String) -> Bool {
        guard value.utf8.count <= 8_192 else { return false }
        return value.unicodeScalars.allSatisfy { scalar in
            scalar.value == 0x09 || (scalar.value >= 0x20 && scalar.value <= 0x7E)
        }
    }
}

// MARK: - Persisted Snapshot Schema (Percentages, Window Minutes, Reset Timestamps)

public struct NormalizedSnapshotDTO: Codable, Sendable {
    public let schemaVersion: Int
    public let generatedAtEpoch: Double
    public let settings: WidgetDisplaySettings?
    public let providers: [ProviderDTO]
    public let customProviders: [CustomProviderDefinition]?

    public struct ProviderDTO: Codable, Sendable {
        public let provider: String
        public let accountId: String?
        public let accountLabel: String?
        public let session: WindowDTO
        public let weekly: WindowDTO
        public let updatedAtEpoch: Double?
        public let planWindowLayout: ProviderQuota.PlanWindowLayout?

        public init(
            provider: String,
            accountId: String?,
            accountLabel: String?,
            session: WindowDTO,
            weekly: WindowDTO,
            updatedAtEpoch: Double?,
            planWindowLayout: ProviderQuota.PlanWindowLayout? = nil
        ) {
            self.provider = provider
            self.accountId = accountId
            self.accountLabel = accountLabel
            self.session = session
            self.weekly = weekly
            self.updatedAtEpoch = updatedAtEpoch
            self.planWindowLayout = planWindowLayout
        }
    }

    public struct WindowDTO: Codable, Sendable {
        public let leftPercent: Double
        public let resetsAtEpoch: Double?
        public let windowMinutes: Int
    }
}

extension NormalizedSnapshotDTO {
    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        schemaVersion = try values.decode(Int.self, forKey: .schemaVersion)
        generatedAtEpoch = try values.decode(Double.self, forKey: .generatedAtEpoch)
        settings = try values.decodeIfPresent(WidgetDisplaySettings.self, forKey: .settings)

        var entries = try values.nestedUnkeyedContainer(forKey: .providers)
        var valid: [ProviderDTO] = []
        while !entries.isAtEnd {
            let entry = try entries.superDecoder()
            do {
                valid.append(try ProviderDTO(from: entry))
            } catch {
                SnapshotStore.logger.warning("Skipping malformed provider entry in snapshot JSON.")
            }
        }
        providers = valid

        var definitions: [CustomProviderDefinition] = []
        if var defContainer = try? values.nestedUnkeyedContainer(forKey: .customProviders) {
            while !defContainer.isAtEnd {
                let entry = try defContainer.superDecoder()
                if let def = try? CustomProviderDefinition(from: entry) {
                    definitions.append(def)
                } else {
                    SnapshotStore.logger.warning("Skipping malformed custom provider definition in snapshot JSON.")
                }
            }
        }
        customProviders = definitions
    }
}

public enum SnapshotStore {
    fileprivate static let logger = Logger(subsystem: "com.christian.agentpace", category: "SnapshotStore")

    private struct CachedSnapshot {
        let device: UInt64
        let inode: UInt64
        let size: Int64
        let mtimeSec: Int64
        let mtimeNsec: Int64
        let decoded: PaceSnapshot
    }

    private static let snapshotCacheLock = NSLock()
    private static var snapshotCache: [String: CachedSnapshot] = [:]

    private static func fileSignature(at url: URL) -> CachedSnapshot? {
        var st = stat()
        guard lstat(url.path, &st) == 0,
              (st.st_mode & S_IFMT) == S_IFREG,
              st.st_size > 0,
              st.st_size <= SnapshotPaths.maxSnapshotBytes else {
            return nil
        }
        let uid = getuid()
        let trustedOwner = st.st_uid == 0 || st.st_uid == uid
        let notWritableByOthers = (st.st_mode & (S_IWGRP | S_IWOTH)) == 0
        guard trustedOwner, notWritableByOthers else { return nil }
        return CachedSnapshot(
            device: UInt64(st.st_dev),
            inode: UInt64(st.st_ino),
            size: st.st_size,
            mtimeSec: Int64(st.st_mtimespec.tv_sec),
            mtimeNsec: Int64(st.st_mtimespec.tv_nsec),
            decoded: .unavailable
        )
    }

    private static func invalidateCachedSnapshot(at url: URL) {
        snapshotCacheLock.lock()
        snapshotCache.removeValue(forKey: url.path)
        snapshotCacheLock.unlock()
    }

    #if os(iOS)
    private static let legacyIOSMigration: Void = {
        guard SnapshotPaths.hasSharedContainer else { return }
        migrateLegacySnapshot(from: SnapshotPaths.localSnapshotURL, to: SnapshotPaths.widgetInternalSnapshotURL)
    }()
    #endif

    public static func encodeNormalized(_ snapshot: PaceSnapshot) throws -> Data {
        guard snapshot.isLiveData, !snapshot.providers.isEmpty else {
            throw NSError(domain: "AgentPace.Format", code: 6, userInfo: [
                NSLocalizedDescriptionKey: "No live quota data to export."
            ])
        }
        let now = Date()
        let generatedAtEpoch = (snapshot.generatedAt ?? now).timeIntervalSince1970
        guard QuotaWindowMetrics.isValidEpoch(generatedAtEpoch, at: now) else {
            throw NSError(domain: "AgentPace.Format", code: 7, userInfo: [
                NSLocalizedDescriptionKey: "Invalid snapshot timestamp."
            ])
        }
        let customDefinitions = Self.sanitizedCustomProviders(snapshot.customProviders)
        let dto = NormalizedSnapshotDTO(
            schemaVersion: 1,
            generatedAtEpoch: generatedAtEpoch,
            settings: snapshot.settings,
            providers: snapshot.allAccounts.compactMap { q in
                guard q.hasValidTiming(at: now) else {
                    logger.warning("Skipping invalid quota timing for \(q.provider.rawValue, privacy: .public).")
                    return nil
                }
                let prov = q.provider
                return NormalizedSnapshotDTO.ProviderDTO(
                    provider: prov.rawValue,
                    accountId: q.accountID,
                    accountLabel: q.accountBadgeLabel,
                    session: .init(
                        leftPercent: q.session.leftPercent,
                        resetsAtEpoch: q.session.resetsAt?.timeIntervalSince1970,
                        windowMinutes: q.session.windowMinutes
                    ),
                    weekly: .init(
                        leftPercent: q.weekly.leftPercent,
                        resetsAtEpoch: q.weekly.resetsAt?.timeIntervalSince1970,
                        windowMinutes: q.weekly.windowMinutes
                    ),
                    updatedAtEpoch: q.updatedAt?.timeIntervalSince1970,
                    planWindowLayout: q.planWindowLayout == .dual ? nil : q.planWindowLayout
                )
            },
            customProviders: customDefinitions.isEmpty ? nil : customDefinitions
        )
        guard !dto.providers.isEmpty else {
            throw NSError(domain: "AgentPace.Format", code: 6, userInfo: [
                NSLocalizedDescriptionKey: "No valid quota data to export."
            ])
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return try encoder.encode(dto)
    }

    public static func decodeNormalized(data: Data, now: Date = Date()) -> PaceSnapshot? {
        guard data.count <= SnapshotPaths.maxSnapshotBytes,
              let dto = try? JSONDecoder().decode(NormalizedSnapshotDTO.self, from: data),
              dto.schemaVersion == 1,
              dto.generatedAtEpoch.isFinite,
              dto.providers.count <= SnapshotPaths.maxSnapshotAccounts else {
            return nil
        }
        guard QuotaWindowMetrics.isValidEpoch(dto.generatedAtEpoch, at: now) else {
            logger.warning("Ignoring snapshot with an invalid generation timestamp.")
            return nil
        }
        let generatedAt = Date(timeIntervalSince1970: dto.generatedAtEpoch)
        guard !isLegacyDemoExport(dto, generatedAt: generatedAt) else { return nil }
        let customDefinitions = sanitizedCustomProviders(dto.customProviders ?? [])
        let customByID = Dictionary(uniqueKeysWithValues: customDefinitions.map { ($0.id, $0) })
        var map: [String: ProviderQuota] = [:]
        map.reserveCapacity(dto.providers.count)

        for item in dto.providers {
            let prov: TrackedProvider
            if let builtIn = TrackedProvider.builtInCases.first(where: { $0.rawValue == item.provider }) {
                prov = builtIn
            } else if let definition = customByID[item.provider],
                      let custom = TrackedProvider(definition: definition) {
                prov = custom
            } else {
                logger.warning("Skipping snapshot entry for undeclared custom provider.")
                continue
            }
            let rawAccountID = item.accountId?
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let accountID = rawAccountID.isEmpty
                ? prov.rawValue
                : String(rawAccountID.prefix(64))
            guard map[accountID] == nil else {
                logger.warning("Skipping duplicate account entry for \(prov.rawValue, privacy: .public).")
                continue
            }
            let updatedAtEpoch = item.updatedAtEpoch ?? dto.generatedAtEpoch
            let layout = item.planWindowLayout ?? .dual
            let sessionIsMonthly = layout == .sessionOnly && (28 * 1440...31 * 1440).contains(item.session.windowMinutes)
            let sessionLabel = sessionIsMonthly ? "Monthly" : "Session"
            let sessionShort = Self.formattedShortWindow(item.session.windowMinutes, fallback: "5h")
            let weeklyShort = Self.formattedShortWindow(item.weekly.windowMinutes, fallback: "7d")
            guard QuotaWindowMetrics.isValidEpoch(updatedAtEpoch, at: now),
                  let session = makeWindow(label: sessionLabel, shortWindow: sessionShort, dto: item.session, now: now),
                  let weekly = makeWindow(label: "Weekly", shortWindow: weeklyShort, dto: item.weekly, now: now) else {
                logger.warning("Skipping invalid quota timing for \(prov.rawValue, privacy: .public).")
                continue
            }
            let updatedAt = Date(timeIntervalSince1970: updatedAtEpoch)
            let accountLabel: String? = {
                guard let raw = item.accountLabel else { return nil }
                let scalars = raw.unicodeScalars.filter { scalar in
                    scalar.value >= 0x20 && scalar.value != 0x7F && !(0x80...0x9F).contains(scalar.value)
                }
                let trimmed = String(String.UnicodeScalarView(scalars))
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trimmed.isEmpty else { return nil }
                return String(trimmed.prefix(32))
            }()
            map[accountID] = ProviderQuota(
                provider: prov,
                accountID: accountID,
                accountLabel: accountLabel,
                session: session,
                weekly: weekly,
                updatedAt: updatedAt,
                planWindowLayout: layout
            )
        }
        guard !map.isEmpty else { return nil }
        return PaceSnapshot(
            generatedAt: generatedAt,
            providers: map,
            isLiveData: true,
            settings: dto.settings ?? WidgetDisplaySettings(),
            customProviders: customDefinitions
        )
    }

    private static func sanitizedCustomProviders(_ definitions: [CustomProviderDefinition]) -> [CustomProviderDefinition] {
        var seen = Set<String>()
        var result: [CustomProviderDefinition] = []
        for def in definitions {
            guard result.count < CustomProviderDefinition.maxCount,
                  TrackedProvider.isValidCustomProviderID(def.id),
                  seen.insert(def.id).inserted,
                  let validated = CustomProviderDefinition(
                    id: def.id,
                    name: def.name,
                    accentHex: def.accentHex,
                    statusPageURL: def.statusPageURL,
                    usageDashboardURL: def.usageDashboardURL
                  ) else { continue }
            result.append(validated)
        }
        return result
    }

    private static func isLegacyDemoExport(_ dto: NormalizedSnapshotDTO, generatedAt: Date) -> Bool {
        let demo = PaceSnapshot.demo(.realistic, now: generatedAt)
        guard Set(dto.providers.map(\.provider)) == Set(demo.providers.keys) else { return false }

        func matches(_ window: NormalizedSnapshotDTO.WindowDTO, _ fixture: QuotaWindowMetrics) -> Bool {
            guard let actualReset = window.resetsAtEpoch, let expectedReset = fixture.resetsAt else { return false }
            return window.leftPercent == fixture.leftPercent
                && window.windowMinutes == fixture.windowMinutes
                && abs(actualReset - expectedReset.timeIntervalSince1970) < 0.001
        }

        return dto.providers.allSatisfy { item in
            guard item.updatedAtEpoch == dto.generatedAtEpoch,
                  let provider = TrackedProvider(rawValue: item.provider),
                  let fixture = demo.quota(for: provider) else { return false }
            return matches(item.session, fixture.session) && matches(item.weekly, fixture.weekly)
        }
    }

    /// Reads the sanitized snapshot (bounded size, symlink-checked).
    public static func loadSnapshot(now: Date = Date()) -> PaceSnapshot? {
        #if os(iOS)
        _ = legacyIOSMigration
        #endif

        #if os(macOS)
        let normalizedCandidates = [
            SnapshotPaths.widgetInternalSnapshotURL,
            SnapshotPaths.hostNormalizedSnapshotURL,
        ]
        #else
        let normalizedCandidates = [
            SnapshotPaths.widgetInternalSnapshotURL,
        ]
        #endif

        for url in normalizedCandidates {
            if let sig = fileSignature(at: url) {
                snapshotCacheLock.lock()
                let cached = snapshotCache[url.path]
                snapshotCacheLock.unlock()
                if let cached,
                   cached.device == sig.device,
                   cached.inode == sig.inode,
                   cached.size == sig.size,
                   cached.mtimeSec == sig.mtimeSec,
                   cached.mtimeNsec == sig.mtimeNsec {
                    return cached.decoded.projected(at: now)
                }
            }
            if let data = readBoundedRegularFile(at: url),
               let parsed = decodeNormalized(data: data, now: now) {
                if let sig = fileSignature(at: url) {
                    let entry = CachedSnapshot(
                        device: sig.device,
                        inode: sig.inode,
                        size: sig.size,
                        mtimeSec: sig.mtimeSec,
                        mtimeNsec: sig.mtimeNsec,
                        decoded: parsed
                    )
                    snapshotCacheLock.lock()
                    if snapshotCache.count > 8 { snapshotCache.removeAll(keepingCapacity: true) }
                    snapshotCache[url.path] = entry
                    snapshotCacheLock.unlock()
                }
                return parsed
            }
        }
        return nil
    }

    /// Atomically writes ONLY sanitized numeric quota metrics (no tokens, emails, provider account IDs, or spend)
    /// with strict `0600` owner-only permissions and symlink protection.
    @discardableResult
    public static func saveNormalizedSnapshot(
        _ snapshot: PaceSnapshot,
        forceWrite: Bool = false,
        names: (() -> [ProviderAccount])? = nil
    ) throws -> Bool {
        #if os(macOS)
        let dst = SnapshotPaths.hostNormalizedSnapshotURL
        #else
        let dst = SnapshotPaths.widgetInternalSnapshotURL
        #endif
        return try writeSnapshot(snapshot, to: dst, forceWrite: forceWrite, names: names)
    }

    /// `names` is read while the publication lock is held, so a save that started before
    /// a rename cannot bring the old name back.
    static func writeSnapshot(
        _ snapshot: PaceSnapshot,
        to dst: URL,
        forceWrite: Bool,
        names: (() -> [ProviderAccount])?
    ) throws -> Bool {
        try withSnapshotLock(for: dst) {
            let named = names.map { snapshot.naming($0()) } ?? snapshot
            return try writeLocked(encodeNormalized(named), to: dst, forceWrite: forceWrite)
        }
    }

    #if os(macOS)
    static func loadNormalizedSnapshot(at url: URL, now: Date) -> PaceSnapshot? {
        readBoundedRegularFile(at: url).flatMap { decodeNormalized(data: $0, now: now) }
    }

    static func sameStoredQuota(_ lhs: ProviderQuota, _ rhs: ProviderQuota) -> Bool {
        // Normalization preserves observations, not display labels or projected time left.
        func sameWindow(_ first: QuotaWindowMetrics, _ second: QuotaWindowMetrics) -> Bool {
            first.leftPercent == second.leftPercent && first.windowMinutes == second.windowMinutes
                && first.resetsAt?.timeIntervalSince1970 == second.resetsAt?.timeIntervalSince1970
        }
        return lhs.accountID == rhs.accountID && lhs.provider == rhs.provider
            && lhs.updatedAt?.timeIntervalSince1970 == rhs.updatedAt?.timeIntervalSince1970
            && sameWindow(lhs.session, rhs.session) && sameWindow(lhs.weekly, rhs.weekly)
    }

    @discardableResult
    static func updateStudioSnapshot(
        at dst: URL, now: Date, forceWrite: Bool = false, preserveUnchanged: Bool = false,
        _ update: (PaceSnapshot?) -> PaceSnapshot?
    ) throws -> Bool {
        try withSnapshotLock(for: dst) {
            let existing = readBoundedRegularFile(at: dst).flatMap { decodeNormalized(data: $0, now: now) }
            let updated = update(existing)
            if preserveUnchanged, updated == existing { return false }
            guard let next = updated else {
                guard existing != nil else { return false }
                try FileManager.default.removeItem(at: dst)
                invalidateCachedSnapshot(at: dst)
                return true
            }
            return try writeLocked(encodeNormalized(next), to: dst, forceWrite: forceWrite)
        }
    }
    #endif

    public static func removeSnapshot() {
        #if os(macOS)
        let dst = SnapshotPaths.hostNormalizedSnapshotURL
        #else
        let dst = SnapshotPaths.widgetInternalSnapshotURL
        #endif
        _ = try? withSnapshotLock(for: dst) {
            try? FileManager.default.removeItem(at: dst)
            invalidateCachedSnapshot(at: dst)
        }
    }

    private struct FreshnessProbe: Decodable {
        let generatedAtEpoch: Double
    }

    private static func snapshotLockURL(for dst: URL) -> URL {
        dst.deletingLastPathComponent()
            .appendingPathComponent(".\(dst.lastPathComponent).lock")
    }

    /// Serializes snapshot generation checks and publication across processes
    /// (macOS app, LaunchAgent CLI, and iOS import) with an interprocess `flock`.
    private static func withSnapshotLock<T>(for dst: URL, _ body: () throws -> T) throws -> T {
        let lockURL = snapshotLockURL(for: dst)
        try SecureFile.ensureSecureDirectory(lockURL.deletingLastPathComponent())

        let fd = open(lockURL.path, O_CREAT | O_RDWR | O_NOFOLLOW | O_CLOEXEC, mode_t(0o600))
        guard fd >= 0 else {
            let code = errno
            if code == ELOOP {
                throw NSError(domain: "AgentPace.Security", code: 11, userInfo: [
                    NSLocalizedDescriptionKey: "Refusing to use a symlink snapshot lock file."
                ])
            }
            throw POSIXError(POSIXErrorCode(rawValue: code) ?? .EIO)
        }
        defer { close(fd) }

        var st = stat()
        guard fstat(fd, &st) == 0,
              (st.st_mode & S_IFMT) == S_IFREG,
              (st.st_uid == 0 || st.st_uid == getuid()),
              (st.st_mode & (S_IWGRP | S_IWOTH)) == 0 else {
            throw NSError(domain: "AgentPace.Security", code: 11, userInfo: [
                NSLocalizedDescriptionKey: "Refusing to use an untrusted snapshot lock file."
            ])
        }
        if (st.st_mode & 0o777) != 0o600 {
            _ = fchmod(fd, mode_t(0o600))
        }

        while flock(fd, LOCK_EX) != 0 {
            if errno == EINTR { continue }
            let code = errno
            throw POSIXError(POSIXErrorCode(rawValue: code) ?? .EIO)
        }
        defer { _ = flock(fd, LOCK_UN) }

        return try body()
    }

    /// Applies account names to the stored snapshot, keeping whatever readings are newest on disk.
    @discardableResult
    public static func renameStoredReadings(_ accounts: [ProviderAccount]) throws -> Bool {
        #if os(macOS)
        let dst = SnapshotPaths.hostNormalizedSnapshotURL
        #else
        let dst = SnapshotPaths.widgetInternalSnapshotURL
        #endif
        return try renameReadings(at: dst, accounts: accounts)
    }

    static func renameReadings(at dst: URL, accounts: [ProviderAccount]) throws -> Bool {
        try withSnapshotLock(for: dst) {
            guard let existing = readBoundedRegularFile(at: dst),
                  let snapshot = decodeNormalized(data: existing, now: Date()) else { return false }
            let data = try encodeNormalized(snapshot.naming(accounts))
            guard data != existing else { return false }
            return try publishSnapshotLocked(data, to: dst, replaceExisting: true)
        }
    }

    static func writeNormalizedSnapshot(_ data: Data, to dst: URL, forceWrite: Bool) throws -> Bool {
        try withSnapshotLock(for: dst) {
            try writeLocked(data, to: dst, forceWrite: forceWrite)
        }
    }

    private static func writeLocked(_ data: Data, to dst: URL, forceWrite: Bool) throws -> Bool {
        if !forceWrite, let existing = readBoundedRegularFile(at: dst) {
            if existing == data {
                return false
            }
            if let existingStamp = try? JSONDecoder().decode(FreshnessProbe.self, from: existing).generatedAtEpoch,
               let incomingStamp = try? JSONDecoder().decode(FreshnessProbe.self, from: data).generatedAtEpoch,
               incomingStamp < existingStamp,
               decodeNormalized(data: existing, now: Date()) != nil {
                return false
            }
        }

        return try publishSnapshotLocked(data, to: dst, replaceExisting: true)
    }

    static func migrateLegacySnapshot(from local: URL, to shared: URL, now: Date = Date()) {
        var existing = stat()
        guard lstat(shared.path, &existing) == -1, errno == ENOENT,
              let data = readBoundedRegularFile(at: local),
              let snapshot = decodeNormalized(data: data, now: now) else { return }

        do {
            _ = try withSnapshotLock(for: shared) {
                var lockedExisting = stat()
                guard lstat(shared.path, &lockedExisting) == -1, errno == ENOENT else { return false }
                return try publishSnapshotLocked(encodeNormalized(snapshot), to: shared, replaceExisting: false)
            }
        } catch {
            logger.error("Could not migrate local snapshot: \(error.localizedDescription)")
        }
    }

    private static func publishSnapshotLocked(_ data: Data, to dst: URL, replaceExisting: Bool) throws -> Bool {
        try SecureFile.writeAtomic(
            data,
            to: dst,
            permissions: 0o600,
            replaceExisting: replaceExisting,
            replaceSymlink: false
        )
        invalidateCachedSnapshot(at: dst)
        return true
    }

    /// Imports a normalized AgentPace snapshot JSON (used for iOS HTTPS sync or clipboard import).
    public static func importJSON(data: Data, now: Date = Date()) throws -> PaceSnapshot {
        guard data.count <= SnapshotPaths.maxSnapshotBytes else {
            throw NSError(domain: "AgentPace.Security", code: 2, userInfo: [
                NSLocalizedDescriptionKey: "Snapshot exceeds 256 KB safety limit."
            ])
        }
        guard let parsed = decodeNormalized(data: data, now: now) else {
            throw NSError(domain: "AgentPace.Format", code: 3, userInfo: [
                NSLocalizedDescriptionKey: "Unrecognized AgentPace snapshot JSON."
            ])
        }
        try saveNormalizedSnapshot(parsed, forceWrite: true)
        return parsed
    }

    /// Optional TLS 1.3 HTTPS pull for iPhone syncing from a user-hosted private snapshot URL (e.g. Tailscale Serve or private HTTPS endpoint).
    public static func syncFromHTTPS(url: URL, bearerToken: String? = nil, now: Date = Date()) async throws -> PaceSnapshot {
        let response: SecureHTTP.Response
        do {
            response = try await SecureHTTP.get(
                url: url,
                bearerToken: bearerToken,
                timeout: 8,
                maxBytes: SnapshotPaths.maxSnapshotBytes
            )
        } catch SecureHTTPError.invalidURL {
            throw NSError(domain: "AgentPace.Security", code: 4, userInfo: [
                NSLocalizedDescriptionKey: "Only HTTPS snapshot URLs without embedded credentials are allowed."
            ])
        }
        guard (200...299).contains(response.statusCode) else {
            throw NSError(domain: "AgentPace.Network", code: 5, userInfo: [
                NSLocalizedDescriptionKey: "Snapshot endpoint returned non-200 status."
            ])
        }
        guard response.data.count <= SnapshotPaths.maxSnapshotBytes else {
            throw NSError(domain: "AgentPace.Security", code: 2, userInfo: [
                NSLocalizedDescriptionKey: "Snapshot exceeds 256 KB safety limit."
            ])
        }
        return try importJSON(data: response.data, now: now)
    }

    private static func readBoundedRegularFile(at url: URL) -> Data? {
        SecureFile.read(at: url, maxBytes: SnapshotPaths.maxSnapshotBytes)?.data
    }

    private static func formattedShortWindow(_ minutes: Int, fallback: String) -> String {
        guard minutes > 0 else { return fallback }
        if minutes.isMultiple(of: 1440) { return "\(minutes / 1440)d" }
        if minutes.isMultiple(of: 60) { return "\(minutes / 60)h" }
        return "\(minutes)m"
    }

    private static func makeWindow(
        label: String,
        shortWindow: String,
        dto: NormalizedSnapshotDTO.WindowDTO,
        now: Date
    ) -> QuotaWindowMetrics? {
        guard dto.leftPercent.isFinite,
              QuotaWindowMetrics.hasValidTiming(windowMinutes: dto.windowMinutes, resetEpoch: dto.resetsAtEpoch, at: now) else {
            return nil
        }
        let windowMinutes = min(525_600, dto.windowMinutes)
        // Schema 1 cannot distinguish an undated full allowance from a reading
        // that an older decoder normalized after seeing an invalid percentage.
        let ambiguousFull = dto.leftPercent == 100 && dto.resetsAtEpoch == nil
        if ambiguousFull || !(0...100).contains(dto.leftPercent) {
            return QuotaWindowMetrics.make(
                label: label, shortWindow: shortWindow, windowMinutes: windowMinutes,
                leftPercent: 100, resetsAt: nil, now: now
            ).markingUnknown()
        }
        return QuotaWindowMetrics.make(
            label: label,
            shortWindow: shortWindow,
            windowMinutes: windowMinutes,
            leftPercent: dto.leftPercent,
            resetsAt: dto.resetsAtEpoch.map { Date(timeIntervalSince1970: $0) },
            now: now
        )
    }

    #if os(macOS)
    // MARK: - Standalone LaunchAgent Management

    public static func installLaunchAgent(intervalSeconds: Int = 180) throws {
        if AppVariant.isDev { throw CocoaError(.featureUnsupported) }
        let executablePath = Bundle.main.executablePath ?? "/Applications/AgentPace.app/Contents/MacOS/AgentPace"
        var exSt = stat()
        let uid = getuid()
        guard lstat(executablePath, &exSt) == 0,
              (exSt.st_mode & S_IFMT) == S_IFREG,
              (exSt.st_mode & S_IXUSR) != 0,
              (exSt.st_uid == 0 || exSt.st_uid == uid),
              (exSt.st_mode & (S_IWGRP | S_IWOTH)) == 0 else {
            throw NSError(domain: "AgentPace.Security", code: 9, userInfo: [
                NSLocalizedDescriptionKey: "Refusing to install a LaunchAgent for an untrusted executable."
            ])
        }
        let clampedInterval = max(60, min(3600, intervalSeconds))

        var watchPaths: [String] = []
        let claudeCache = SnapshotPaths.claudeLocalCacheURL
        if SecureFile.read(at: claudeCache, maxBytes: 65_536) != nil {
            watchPaths.append(claudeCache.path)
        }

        var plist: [String: Any] = [
            "Label": SnapshotPaths.launchAgentLabel,
            "ProgramArguments": [executablePath, "--sync-once"],
            "StartInterval": clampedInterval,
            "RunAtLoad": true,
            "ThrottleInterval": 10,
            "ProcessType": "Background",
            "LowPriorityIO": true,
            "Umask": 0o077,
        ]
        if !watchPaths.isEmpty {
            plist["WatchPaths"] = watchPaths
        }

        let data = try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
        let url = SnapshotPaths.launchAgentURL
        try SecureFile.writeAtomic(data, to: url, permissions: 0o600, replaceExisting: true, replaceSymlink: true)

        runLaunchctl(["bootout", "gui/\(uid)/\(SnapshotPaths.launchAgentLabel)"])
        runLaunchctl(["bootstrap", "gui/\(uid)", url.path])
    }

    public static func uninstallLaunchAgent() throws {
        let uid = getuid()
        runLaunchctl(["bootout", "gui/\(uid)/\(SnapshotPaths.launchAgentLabel)"])
        let url = SnapshotPaths.launchAgentURL
        var st = stat()
        if lstat(url.path, &st) == 0 {
            let type = st.st_mode & S_IFMT
            guard type == S_IFLNK || type == S_IFREG else {
                throw NSError(domain: "AgentPace.Security", code: 10, userInfo: [
                    NSLocalizedDescriptionKey: "Refusing to remove a non-file LaunchAgent path."
                ])
            }
            unlink(url.path)
        }
    }

    private static func runLaunchctl(_ args: [String]) {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/bin/launchctl")
        proc.arguments = args
        proc.standardOutput = FileHandle.nullDevice
        proc.standardError = FileHandle.nullDevice
        try? proc.run()
        proc.waitUntilExit()
    }
    #endif
}

#if os(macOS)
// MARK: - Directory Watcher (macOS)

public final class SnapshotDirectoryWatcher {
    private var source: DispatchSourceFileSystemObject?
    private var fileDescriptor: Int32 = -1
    private let queue = DispatchQueue(label: "com.christian.agentpace.watcher", qos: .utility)
    private var debounceWork: DispatchWorkItem?

    public init() {}

    public func start(watching url: URL, onChange: @escaping @Sendable () -> Void) {
        stop()
        let dirURL = url.deletingLastPathComponent()
        var st = stat()
        guard lstat(dirURL.path, &st) == 0,
              (st.st_mode & S_IFMT) == S_IFDIR,
              (st.st_uid == 0 || st.st_uid == getuid()),
              (st.st_mode & (S_IWGRP | S_IWOTH)) == 0 else { return }
        let fd = open(dirURL.path, O_EVTONLY | O_NOFOLLOW | O_CLOEXEC)
        guard fd >= 0 else { return }
        fileDescriptor = fd

        let src = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: fd,
            eventMask: [.write, .rename, .attrib, .extend],
            queue: queue
        )
        src.setEventHandler { [weak self] in
            self?.debounceWork?.cancel()
            let work = DispatchWorkItem(block: onChange)
            self?.debounceWork = work
            self?.queue.asyncAfter(deadline: .now() + 0.15, execute: work)
        }
        src.setCancelHandler {
            close(fd)
        }
        source = src
        src.resume()
    }

    public func stop() {
        debounceWork?.cancel()
        debounceWork = nil
        source?.cancel()
        source = nil
        fileDescriptor = -1
    }

    deinit {
        stop()
    }
}
#endif
