import Foundation

public enum SnapshotPaths {
    public static let widgetBundleIdentifier = "com.christian.agentpace.widget"
    public static let iosAppGroupIdentifier = "group.com.christian.agentpace"
    public static let launchAgentLabel = "com.christian.agentpace.sync"
    public static let maxSnapshotBytes = 262_144

    /// Minimal, zero-PII AgentPace snapshot inside the active platform's shared/widget storage.
    public static var widgetInternalSnapshotURL: URL {
        #if os(iOS)
        if let groupDir = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: iosAppGroupIdentifier) {
            return groupDir.appendingPathComponent("agentpace-snapshot.json")
        }
        #endif
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true).appendingPathComponent("Library/Application Support")
        return base
            .appendingPathComponent("AgentPace", isDirectory: true)
            .appendingPathComponent("agentpace-snapshot.json")
    }

    #if os(macOS)
    /// Host-side destination path for writing the sanitized snapshot into the widget sandbox container.
    public static var hostNormalizedSnapshotURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Containers/\(widgetBundleIdentifier)/Data/Library/Application Support/AgentPace/agentpace-snapshot.json")
    }

    /// Optional passive fallback: CodexBar's local snapshot (auto-discovered only if installed).
    public static var codexBarSnapshotURL: URL? {
        let groupRoot = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Group Containers", isDirectory: true)

        if let entries = try? FileManager.default.contentsOfDirectory(
            at: groupRoot,
            includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles]
        ) {
            for entry in entries where entry.lastPathComponent.hasSuffix(".com.steipete.codexbar") {
                let candidate = entry.appendingPathComponent("widget-snapshot.json")
                if FileManager.default.fileExists(atPath: candidate.path) {
                    return candidate
                }
            }
        }
        return nil
    }

    public static var claudeLocalCacheURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".config/agentpace/claude-usage.json")
    }

    public static var launchAgentURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/LaunchAgents/\(launchAgentLabel).plist")
    }
    #endif
}

// MARK: - Minimal Zero-PII Persisted Schema (Only Percentages, Window Minutes, Reset Timestamps)

public struct NormalizedSnapshotDTO: Codable, Sendable {
    public let schemaVersion: Int
    public let generatedAtEpoch: Double
    public let settings: WidgetDisplaySettings?
    public let providers: [ProviderDTO]

    public struct ProviderDTO: Codable, Sendable {
        public let provider: String
        public let session: WindowDTO
        public let weekly: WindowDTO
        public let updatedAtEpoch: Double?
    }

    public struct WindowDTO: Codable, Sendable {
        public let leftPercent: Double
        public let resetsAtEpoch: Double?
        public let windowMinutes: Int
    }
}

public enum SnapshotStore {
    public static func encodeNormalized(_ snapshot: PaceSnapshot) throws -> Data {
        let dto = NormalizedSnapshotDTO(
            schemaVersion: 1,
            generatedAtEpoch: (snapshot.generatedAt ?? Date()).timeIntervalSince1970,
            settings: snapshot.settings,
            providers: TrackedProvider.allCases.compactMap { prov in
                guard let q = snapshot.providers[prov] else { return nil }
                return NormalizedSnapshotDTO.ProviderDTO(
                    provider: prov.rawValue,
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
                    updatedAtEpoch: q.updatedAt?.timeIntervalSince1970
                )
            }
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return try encoder.encode(dto)
    }

    public static func decodeNormalized(data: Data, now: Date = Date()) -> PaceSnapshot? {
        guard let dto = try? JSONDecoder().decode(NormalizedSnapshotDTO.self, from: data),
              dto.schemaVersion == 1 else {
            return nil
        }
        let generatedAt = Date(timeIntervalSince1970: dto.generatedAtEpoch)
        var map: [TrackedProvider: ProviderQuota] = [:]
        map.reserveCapacity(dto.providers.count)

        for item in dto.providers {
            guard let prov = TrackedProvider(rawValue: item.provider) else { continue }
            let session = makeWindow(label: "Session", shortWindow: "5h", dto: item.session, now: now)
            let weekly = makeWindow(label: "Weekly", shortWindow: "7d", dto: item.weekly, now: now)
            let updatedAt = item.updatedAtEpoch.map { Date(timeIntervalSince1970: $0) } ?? generatedAt
            map[prov] = ProviderQuota(provider: prov, session: session, weekly: weekly, updatedAt: updatedAt)
        }
        guard !map.isEmpty else { return nil }
        return PaceSnapshot(
            generatedAt: generatedAt,
            providers: map,
            isLiveData: true,
            settings: dto.settings ?? WidgetDisplaySettings()
        )
    }

    /// Reads the sanitized zero-PII snapshot (bounded size, symlink-checked).
    /// Works 100% standalone on both macOS and iOS.
    public static func loadSnapshot(now: Date = Date()) -> PaceSnapshot? {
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
            if let data = readBoundedRegularFile(at: url),
               let parsed = decodeNormalized(data: data, now: now) {
                return parsed
            }
        }
        #if os(macOS)
        return loadCodexBarFallbackSnapshot(now: now)
        #else
        return nil
        #endif
    }

    #if os(macOS)
    /// Optional passive fallback to CodexBar's local snapshot when present.
    public static func loadCodexBarFallbackSnapshot(now: Date = Date()) -> PaceSnapshot? {
        guard let url = SnapshotPaths.codexBarSnapshotURL,
              let data = readBoundedRegularFile(at: url) else {
            return nil
        }
        return CodexBarSnapshotParser.parse(data: data, now: now)
    }
    #endif

    /// Atomically writes ONLY sanitized numeric quota metrics (no tokens, emails, account IDs, or spend)
    /// with strict `0600` owner-only permissions and symlink protection.
    @discardableResult
    public static func saveNormalizedSnapshot(_ snapshot: PaceSnapshot, forceWrite: Bool = false) throws -> Bool {
        let data = try encodeNormalized(snapshot)
        #if os(macOS)
        let dst = SnapshotPaths.hostNormalizedSnapshotURL
        #else
        let dst = SnapshotPaths.widgetInternalSnapshotURL
        #endif

        let dir = dst.deletingLastPathComponent()
        try FileManager.default.createDirectory(
            at: dir,
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700]
        )

        if let attrs = try? FileManager.default.attributesOfItem(atPath: dst.path),
           (attrs[.type] as? FileAttributeType) == .typeSymbolicLink {
            throw NSError(domain: "AgentPace.Security", code: 1, userInfo: [
                NSLocalizedDescriptionKey: "Refusing to write to symlink destination."
            ])
        }

        if !forceWrite,
           let existing = readBoundedRegularFile(at: dst),
           existing == data {
            return false
        }

        let tmp = dir.appendingPathComponent(".agentpace-snapshot-\(UUID().uuidString).tmp")
        FileManager.default.createFile(atPath: tmp.path, contents: data, attributes: [.posixPermissions: 0o600])
        _ = try FileManager.default.replaceItemAt(dst, withItemAt: tmp)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: dst.path)
        return true
    }

    /// Imports either a normalized AgentPace snapshot JSON or a CodexBar snapshot JSON (useful for iOS sync/import).
    public static func importJSON(data: Data, now: Date = Date()) throws -> PaceSnapshot {
        guard data.count <= SnapshotPaths.maxSnapshotBytes else {
            throw NSError(domain: "AgentPace.Security", code: 2, userInfo: [
                NSLocalizedDescriptionKey: "Snapshot exceeds 256 KB safety limit."
            ])
        }
        guard let parsed = decodeNormalized(data: data, now: now) ?? CodexBarSnapshotParser.parse(data: data, now: now) else {
            throw NSError(domain: "AgentPace.Format", code: 3, userInfo: [
                NSLocalizedDescriptionKey: "Unrecognized snapshot JSON."
            ])
        }
        try saveNormalizedSnapshot(parsed, forceWrite: true)
        return parsed
    }

    /// Optional TLS 1.3 HTTPS pull for iPhone syncing from a user-hosted private snapshot URL (e.g. Tailscale Serve or private HTTPS endpoint).
    public static func syncFromHTTPS(url: URL, bearerToken: String? = nil, now: Date = Date()) async throws -> PaceSnapshot {
        guard url.scheme?.lowercased() == "https" else {
            throw NSError(domain: "AgentPace.Security", code: 4, userInfo: [
                NSLocalizedDescriptionKey: "Only HTTPS snapshot URLs are allowed."
            ])
        }
        let config = URLSessionConfiguration.ephemeral
        config.httpCookieStorage = nil
        config.httpShouldSetCookies = false
        config.urlCache = nil
        config.timeoutIntervalForRequest = 8
        config.tlsMinimumSupportedProtocolVersion = .TLSv13

        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }
        var req = URLRequest(url: url)
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        if let token = bearerToken?.trimmingCharacters(in: .whitespacesAndNewlines), !token.isEmpty {
            req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        let (data, response) = try await session.data(for: req)
        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            throw NSError(domain: "AgentPace.Network", code: 5, userInfo: [
                NSLocalizedDescriptionKey: "Snapshot endpoint returned non-200 status."
            ])
        }
        return try importJSON(data: data, now: now)
    }

    private static func readBoundedRegularFile(at url: URL) -> Data? {
        var st = stat()
        guard lstat(url.path, &st) == 0,
              (st.st_mode & S_IFMT) == S_IFREG,
              st.st_size > 0,
              st.st_size <= SnapshotPaths.maxSnapshotBytes else {
            return nil
        }
        return try? Data(contentsOf: url, options: .mappedIfSafe)
    }

    private static func makeWindow(
        label: String,
        shortWindow: String,
        dto: NormalizedSnapshotDTO.WindowDTO,
        now: Date
    ) -> QuotaWindowMetrics {
        let resetsAt = dto.resetsAtEpoch.map { Date(timeIntervalSince1970: $0) }
        let timeLeftPct: Double
        if let resetsAt {
            let total = Double(max(1, dto.windowMinutes)) * 60.0
            timeLeftPct = max(0, min(100, (max(0, resetsAt.timeIntervalSince(now)) / total) * 100.0))
        } else {
            timeLeftPct = dto.leftPercent
        }
        return QuotaWindowMetrics(
            label: label,
            shortWindow: shortWindow,
            leftPercent: dto.leftPercent,
            timeLeftPercent: timeLeftPct,
            resetsAt: resetsAt,
            windowMinutes: dto.windowMinutes
        )
    }

    #if os(macOS)
    // MARK: - Standalone LaunchAgent Management (Works With or Without CodexBar)

    public static func installLaunchAgent(intervalSeconds: Int = 180) throws {
        let executablePath = Bundle.main.executablePath ?? "/Applications/AgentPace.app/Contents/MacOS/AgentPace"
        let clampedInterval = max(60, min(3600, intervalSeconds))

        var watchPaths: [String] = []
        if let codexBarURL = SnapshotPaths.codexBarSnapshotURL {
            watchPaths.append(codexBarURL.path)
        }
        let claudeCache = SnapshotPaths.claudeLocalCacheURL
        if FileManager.default.fileExists(atPath: claudeCache.path) {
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
        ]
        if !watchPaths.isEmpty {
            plist["WatchPaths"] = watchPaths
        }

        let data = try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
        let url = SnapshotPaths.launchAgentURL
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url, options: .atomic)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)

        let uid = getuid()
        runLaunchctl(["bootout", "gui/\(uid)/\(SnapshotPaths.launchAgentLabel)"])
        runLaunchctl(["bootstrap", "gui/\(uid)", url.path])
    }

    public static func uninstallLaunchAgent() throws {
        let uid = getuid()
        runLaunchctl(["bootout", "gui/\(uid)/\(SnapshotPaths.launchAgentLabel)"])
        let url = SnapshotPaths.launchAgentURL
        if FileManager.default.fileExists(atPath: url.path) {
            try FileManager.default.removeItem(at: url)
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
// MARK: - Zero-CPU Kernel Directory Watcher (macOS)

public final class SnapshotDirectoryWatcher {
    private var source: DispatchSourceFileSystemObject?
    private var fileDescriptor: Int32 = -1
    private let queue = DispatchQueue(label: "com.christian.agentpace.watcher", qos: .utility)
    private var debounceWork: DispatchWorkItem?

    public init() {}

    public func start(watching url: URL, onChange: @escaping @Sendable () -> Void) {
        stop()
        let dirURL = url.deletingLastPathComponent()
        let fd = open(dirURL.path, O_EVTONLY)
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
