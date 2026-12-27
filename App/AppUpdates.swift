import AppKit
import Foundation
import SwiftUI

// MARK: - Update Channels (Stable / Beta)

enum UpdateChannel: String, CaseIterable, Codable, Sendable, Identifiable {
    case stable
    case beta

    var id: String { rawValue }

    var label: String {
        switch self {
        case .stable: return "Stable"
        case .beta: return "Beta"
        }
    }

    var blurb: String {
        switch self {
        case .stable:
            return "Standard releases for everyday use."
        case .beta:
            return "Preview builds with recent changes. You can switch back anytime."
        }
    }
}

enum AppUpdatePreferences {
    static let defaultsKey = "agentpace.updateChannel.v1"

    static func loadChannel(defaultChannel: UpdateChannel) -> UpdateChannel {
        guard let raw = UserDefaults.standard.string(forKey: defaultsKey),
              let channel = UpdateChannel(rawValue: raw) else {
            return defaultChannel
        }
        return channel
    }

    static func saveChannel(_ channel: UpdateChannel) {
        UserDefaults.standard.set(channel.rawValue, forKey: defaultsKey)
    }
}

// MARK: - Semantic Versioning (T3 Code-style stable + beta trains)

struct AppVersion: Comparable, Equatable, CustomStringConvertible, Sendable {
    let major: Int
    let minor: Int
    let patch: Int
    let prerelease: [String]

    init?(raw: String) {
        var value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if value.hasPrefix("v") || value.hasPrefix("V") {
            value.removeFirst()
        }
        if let plus = value.firstIndex(of: "+") {
            value = String(value[..<plus])
        }
        let parts = value.split(separator: "-", maxSplits: 1, omittingEmptySubsequences: false)
        let core = parts[0].split(separator: ".", omittingEmptySubsequences: false)
        guard core.count == 3,
              let major = Int(core[0]), major >= 0,
              let minor = Int(core[1]), minor >= 0,
              let patch = Int(core[2]), patch >= 0 else {
            return nil
        }
        self.major = major
        self.minor = minor
        self.patch = patch
        if parts.count == 2 {
            let rawPrerelease = String(parts[1])
            guard !rawPrerelease.isEmpty else { return nil }
            let identifiers = rawPrerelease
                .split(separator: ".", omittingEmptySubsequences: false)
                .map(String.init)
            guard identifiers.allSatisfy({ !$0.isEmpty }) else { return nil }
            self.prerelease = identifiers
        } else {
            self.prerelease = []
        }
    }

    var description: String {
        let core = "\(major).\(minor).\(patch)"
        return prerelease.isEmpty ? core : "\(core)-\(prerelease.joined(separator: "."))"
    }

    /// Matches T3 Code's prerelease pattern, using `beta` instead of `nightly`:
    /// `X.Y.Z-beta.<YYYYMMDD>.<run>`.
    var isBetaChannelVersion: Bool {
        guard prerelease.count == 3, prerelease[0] == "beta" else { return false }
        let date = prerelease[1]
        let run = prerelease[2]
        return date.count == 8 && Int(date) != nil && !run.isEmpty && Int(run) != nil
    }

    var isBetaBuild: Bool {
        prerelease.first == "beta"
    }

    var isDeveloperBuild: Bool {
        prerelease.first == "alpha"
    }

    var isStableBuild: Bool {
        prerelease.isEmpty
    }

    private static func compareIdentifier(_ lhs: String, _ rhs: String) -> Int {
        if lhs == rhs { return 0 }
        switch (Int(lhs), Int(rhs)) {
        case let (l?, r?):
            return l < r ? -1 : (l > r ? 1 : 0)
        case (_?, nil):
            return -1
        case (nil, _?):
            return 1
        default:
            return lhs < rhs ? -1 : 1
        }
    }

    static func < (lhs: AppVersion, rhs: AppVersion) -> Bool {
        if lhs.major != rhs.major { return lhs.major < rhs.major }
        if lhs.minor != rhs.minor { return lhs.minor < rhs.minor }
        if lhs.patch != rhs.patch { return lhs.patch < rhs.patch }
        if lhs.prerelease.isEmpty { return false }
        if rhs.prerelease.isEmpty { return true }
        for (l, r) in zip(lhs.prerelease, rhs.prerelease) {
            let order = compareIdentifier(l, r)
            if order != 0 { return order < 0 }
        }
        return lhs.prerelease.count < rhs.prerelease.count
    }
}

// MARK: - Release Model & Check State

struct UpdateAsset: Equatable, Sendable {
    let name: String
    let downloadURL: URL
    let size: Int?
}

struct UpdateRelease: Equatable, Sendable, Identifiable {
    let version: AppVersion
    let tagName: String
    let name: String
    let notes: String
    let htmlURL: URL
    let assets: [UpdateAsset]
    var publishedAt: Date? = nil

    var id: String { tagName }

    var preferredAsset: UpdateAsset? {
        let candidates = assets.filter { asset in
            let lower = asset.name.lowercased()
            let isMac = lower.contains("macos") || lower.contains("darwin")
            let isBundle = lower.hasSuffix(".zip") || lower.hasSuffix(".dmg")
            let isMobile = lower.contains("ios") || lower.contains("iphone") || lower.contains("ipad")
            return isMac && isBundle && !isMobile
        }
        return candidates.first(where: { $0.name.lowercased().hasSuffix(".dmg") })
            ?? candidates.first
    }

    var downloadURL: URL {
        preferredAsset?.downloadURL ?? htmlURL
    }
}

/// The newest release plus every release published since the installed version, newest first.
struct AvailableUpdate: Equatable, Sendable {
    let latest: UpdateRelease
    var earlier: [UpdateRelease] = []
}

enum UpdateCheckState: Equatable, Sendable {
    case idle
    case checking
    case upToDate(latestVersion: String?)
    case available(AvailableUpdate)
    case failed(String)

    var isChecking: Bool {
        if case .checking = self { return true }
        return false
    }
}

// MARK: - GitHub Releases Update Checker

enum AppUpdateError: LocalizedError {
    case network(String)
    case httpStatus(Int)
    case invalidResponse

    var errorDescription: String? {
        switch self {
        case .network(let message):
            return "Could not reach GitHub: \(message)"
        case .httpStatus(let code):
            return "GitHub returned HTTP \(code)."
        case .invalidResponse:
            return "Could not read the GitHub release response."
        }
    }
}

enum AppUpdateChecker {
    static let repository = "ChristianEllehammer/agent-pace"
    static let releasesURL = URL(string: "https://api.github.com/repos/\(repository)/releases?per_page=50")!
    static let releasesPageURL = URL(string: "https://github.com/\(repository)/releases")!

    static var currentVersionString: String {
        (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String)
            ?? "1.1.0"
    }

    static var currentBuildString: String {
        (Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String) ?? ""
    }

    static var currentVersion: AppVersion {
        AppVersion(raw: currentVersionString) ?? AppVersion(raw: "0.0.0")!
    }

    static var currentVersionDisplay: String {
        "v\(currentVersionString)"
    }

    static var buildKindLabel: String {
        if currentVersion.isDeveloperBuild { return "Developer build" }
        if currentVersion.isBetaBuild { return "Beta build" }
        if currentVersion.isStableBuild { return "Stable build" }
        return "Pre-release build"
    }

    static var defaultChannel: UpdateChannel {
        currentVersion.isBetaChannelVersion ? .beta : .stable
    }

    static func loadSavedChannel() -> UpdateChannel {
        AppUpdatePreferences.loadChannel(defaultChannel: defaultChannel)
    }

    static func check(channel: UpdateChannel) async -> UpdateCheckState {
        do {
            return state(
                for: try await releases(for: channel),
                current: currentVersion,
                builtAt: developerBuildDate(currentBuildString)
            )
        } catch {
            return .failed(error.localizedDescription)
        }
    }

    static func state(for releases: [UpdateRelease], current: AppVersion, builtAt: Date?) -> UpdateCheckState {
        let sorted = releases.sorted { $0.version > $1.version }
        guard let latest = sorted.first else { return .upToDate(latestVersion: nil) }
        guard latest.version > current else {
            return .upToDate(latestVersion: latest.version.description)
        }
        let earlier = sorted.dropFirst().filter { release in
            guard release.version > current else { return false }
            // Developer versions (`-alpha.<sha>`) sort before every beta, so use the build date
            // to leave out releases that are older than the build itself.
            guard current.isDeveloperBuild else { return true }
            guard let builtAt, let publishedAt = release.publishedAt else { return false }
            return publishedAt > builtAt
        }
        return .available(AvailableUpdate(latest: latest, earlier: Array(earlier)))
    }

    /// Local builds stamp `CFBundleVersion` with the UTC build time as `yyyyMMddHHmm`.
    static func developerBuildDate(_ build: String) -> Date? {
        guard build.count == 12 else { return nil }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.dateFormat = "yyyyMMddHHmm"
        return formatter.date(from: build)
    }

    /// Release links from the GitHub API are opened in the user's browser, so
    /// allow only HTTPS pages belonging to this repository's Releases section.
    static func isAllowedReleaseURL(_ url: URL) -> Bool {
        guard url.scheme?.lowercased() == "https",
              url.user == nil,
              url.password == nil,
              let host = url.host?.lowercased(), host == "github.com",
              url.port == nil || url.port == 443 else {
            return false
        }
        let path = url.path.lowercased()
        return path.hasPrefix("/\(repository.lowercased())/releases/")
    }

    static func releases(for channel: UpdateChannel) async throws -> [UpdateRelease] {
        let headers = [
            "Accept": "application/vnd.github+json",
            "X-GitHub-Api-Version": "2022-11-28",
            "User-Agent": "AgentPace/\(currentVersionString)"
        ]

        let response: SecureHTTP.Response
        do {
            response = try await SecureHTTP.get(
                url: releasesURL,
                headers: headers,
                timeout: 10,
                maxBytes: 1_048_576
            )
        } catch {
            throw AppUpdateError.network(error.localizedDescription)
        }

        guard response.statusCode == 200 else {
            throw AppUpdateError.httpStatus(response.statusCode)
        }

        let releases: [GitHubReleaseDTO]
        do {
            releases = try JSONDecoder().decode([GitHubReleaseDTO].self, from: response.data)
        } catch {
            throw AppUpdateError.invalidResponse
        }

        return releases.compactMap { dto -> UpdateRelease? in
            guard !dto.draft,
                  dto.tagName.count <= 128,
                  let version = AppVersion(raw: dto.tagName),
                  let htmlURL = URL(string: dto.htmlURL),
                  isAllowedReleaseURL(htmlURL) else {
                return nil
            }
            switch channel {
            case .stable:
                guard !dto.prerelease, version.prerelease.isEmpty else { return nil }
            case .beta:
                guard dto.prerelease, version.isBetaChannelVersion else { return nil }
            }
            let assets = (dto.assets ?? []).compactMap { asset -> UpdateAsset? in
                guard let url = URL(string: asset.browserDownloadURL),
                      isAllowedReleaseURL(url) else { return nil }
                return UpdateAsset(
                    name: String(asset.name.prefix(128)),
                    downloadURL: url,
                    size: asset.size
                )
            }
            return UpdateRelease(
                version: version,
                tagName: dto.tagName,
                name: String((dto.name ?? dto.tagName).prefix(128)),
                notes: String((dto.body ?? "").prefix(16_384)),
                htmlURL: htmlURL,
                assets: assets,
                publishedAt: dto.publishedAt.flatMap { ISO8601DateFormatter().date(from: $0) }
            )
        }
    }
}

private struct GitHubReleaseDTO: Decodable {
    let tagName: String
    let name: String?
    let body: String?
    let htmlURL: String
    let draft: Bool
    let prerelease: Bool
    let publishedAt: String?
    let assets: [Asset]?

    struct Asset: Decodable {
        let name: String
        let browserDownloadURL: String
        let size: Int?

        enum CodingKeys: String, CodingKey {
            case name
            case browserDownloadURL = "browser_download_url"
            case size
        }
    }

    enum CodingKeys: String, CodingKey {
        case tagName = "tag_name"
        case name
        case body
        case htmlURL = "html_url"
        case draft
        case prerelease
        case publishedAt = "published_at"
        case assets
    }
}

// MARK: - Studio ViewModel Integration

@MainActor
extension StudioViewModel {
    func checkForUpdates() async {
        if AppVariant.isDev { return }
        guard !updateState.isChecking else { return }
        updateState = .checking
        updateState = await AppUpdateChecker.check(channel: updateChannel)
    }

    func setUpdateChannel(_ channel: UpdateChannel) {
        guard channel != updateChannel else { return }
        updateChannel = channel
        AppUpdatePreferences.saveChannel(channel)
        updateState = .idle
        Task { await checkForUpdates() }
    }

    func openAboutAndCheckForUpdates() {
        openSettings(.about)
        Task { await checkForUpdates() }
    }

    /// Runs once per app launch when the user has opted into automatic update checks.
    func runAutomaticUpdateCheckIfNeeded() async {
        guard !AppVariant.isDev, !hasRunAutomaticUpdateCheck else { return }
        hasRunAutomaticUpdateCheck = true
        guard generalPrefs.autoCheckUpdates else { return }
        await runAutomaticUpdateCheck(ignoreThrottle: true)
    }

    /// Called from the minute clock tick while the app is open. Throttled to once every 24 hours.
    func runScheduledAutomaticUpdateCheckIfNeeded() {
        guard generalPrefs.autoCheckUpdates, !updateState.isChecking else { return }
        if let last = lastAutomaticUpdateCheck, Date().timeIntervalSince(last) < 24 * 60 * 60 { return }
        Task { await runAutomaticUpdateCheck() }
    }

    /// Performs an opt-in automatic check. Never opens a popover or toast; it only updates the
    /// sidebar update button state so a ready update is discoverable without interrupting work.
    func runAutomaticUpdateCheck(ignoreThrottle: Bool = false) async {
        guard generalPrefs.autoCheckUpdates || ignoreThrottle else { return }
        guard !updateState.isChecking else { return }
        if !ignoreThrottle, let last = lastAutomaticUpdateCheck, Date().timeIntervalSince(last) < 24 * 60 * 60 {
            return
        }
        lastAutomaticUpdateCheck = Date()
        await checkForUpdates()
    }

    func openUpdateDownload(_ release: UpdateRelease) {
        guard AppUpdateChecker.isAllowedReleaseURL(release.downloadURL) else {
            updateState = .failed("Blocked an untrusted update link.")
            return
        }
        NSWorkspace.shared.open(release.downloadURL)
    }

    func openReleasePage(_ release: UpdateRelease) {
        guard AppUpdateChecker.isAllowedReleaseURL(release.htmlURL) else {
            updateState = .failed("Blocked an untrusted release link.")
            return
        }
        NSWorkspace.shared.open(release.htmlURL)
    }

    func openReleaseNotes(for update: AvailableUpdate) {
        if update.earlier.isEmpty {
            openReleasePage(update.latest)
        } else {
            NSWorkspace.shared.open(AppUpdateChecker.releasesPageURL)
        }
    }
}
