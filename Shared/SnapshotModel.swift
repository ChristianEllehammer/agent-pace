import Foundation
import SwiftUI

public enum TrackedProvider: String, CaseIterable, Codable, Sendable, Identifiable {
    case codex
    case claude
    case antigravity
    case gemini
    case copilot
    case cursor
    case windsurf
    case openrouter

    public var id: String { rawValue }

    /// Core 3 providers featured by default in multi-provider widgets and demos.
    public static let primaryThree: [TrackedProvider] = [.codex, .claude, .antigravity]

    public var displayName: String {
        switch self {
        case .codex: return "Codex"
        case .claude: return "Claude"
        case .antigravity: return "Antigravity"
        case .gemini: return "Gemini"
        case .copilot: return "Copilot"
        case .cursor: return "Cursor"
        case .windsurf: return "Windsurf"
        case .openrouter: return "OpenRouter"
        }
    }

    public var accentColor: Color {
        switch self {
        case .codex: return Color(red: 0.310, green: 0.369, blue: 0.969)
        case .claude: return Color(red: 0.851, green: 0.467, blue: 0.341)
        case .antigravity: return Color(red: 0.255, green: 0.522, blue: 0.957)
        case .gemini: return Color(red: 0.259, green: 0.522, blue: 0.957)
        case .copilot: return Color(red: 0.545, green: 0.361, blue: 0.965)
        case .cursor: return Color(red: 0.078, green: 0.722, blue: 0.651)
        case .windsurf: return Color(red: 0.024, green: 0.714, blue: 0.831)
        case .openrouter: return Color(red: 0.388, green: 0.400, blue: 0.945)
        }
    }
}

public enum PaceStatus: String, Sendable {
    case good // under pace (more quota left than time left)
    case pace // on pace (within ±5%)
    case hot  // over pace (burning faster than time elapsing)
}

public enum ResetTimeStyle: String, CaseIterable, Codable, Sendable, Identifiable {
    case both = "Countdown + Clock"
    case countdownOnly = "Countdown Only"
    case clockOnly = "Clock Only"

    public var id: String { rawValue }
}

public enum PaceColorTheme: String, CaseIterable, Codable, Sendable, Identifiable {
    case semantic = "Traffic Light"
    case brand = "Provider Brand"
    case monochrome = "Monochrome"

    public var id: String { rawValue }
}

public struct WidgetDisplaySettings: Codable, Sendable, Equatable {
    // Text & Labels visibility
    public var showHeaderTitle: Bool
    public var showHeaderSubtitle: Bool
    public var showColumnHeaders: Bool
    public var showWindowDurations: Bool
    public var showProviderNames: Bool
    public var showPercentageText: Bool
    public var showResetTime: Bool
    public var showPaceLabels: Bool

    // Visual elements visibility
    public var showProviderIcons: Bool
    public var showPaceTick: Bool
    public var showDeficitHatch: Bool

    // Format & Palette
    public var showUsedPercent: Bool
    public var resetTimeStyle: ResetTimeStyle
    public var use24HourClock: Bool
    public var colorTheme: PaceColorTheme

    public init(
        showHeaderTitle: Bool = true,
        showHeaderSubtitle: Bool = false,
        showColumnHeaders: Bool = true,
        showWindowDurations: Bool = false,
        showProviderNames: Bool = true,
        showPercentageText: Bool = true,
        showResetTime: Bool = true,
        showPaceLabels: Bool = false,
        showProviderIcons: Bool = true,
        showPaceTick: Bool = true,
        showDeficitHatch: Bool = true,
        showUsedPercent: Bool = false,
        resetTimeStyle: ResetTimeStyle = .both,
        use24HourClock: Bool = true,
        colorTheme: PaceColorTheme = .semantic
    ) {
        self.showHeaderTitle = showHeaderTitle
        self.showHeaderSubtitle = showHeaderSubtitle
        self.showColumnHeaders = showColumnHeaders
        self.showWindowDurations = showWindowDurations
        self.showProviderNames = showProviderNames
        self.showPercentageText = showPercentageText
        self.showResetTime = showResetTime
        self.showPaceLabels = showPaceLabels
        self.showProviderIcons = showProviderIcons
        self.showPaceTick = showPaceTick
        self.showDeficitHatch = showDeficitHatch
        self.showUsedPercent = showUsedPercent
        self.resetTimeStyle = resetTimeStyle
        self.use24HourClock = use24HourClock
        self.colorTheme = colorTheme
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        showHeaderTitle = try c.decodeIfPresent(Bool.self, forKey: .showHeaderTitle) ?? true
        showHeaderSubtitle = try c.decodeIfPresent(Bool.self, forKey: .showHeaderSubtitle) ?? false
        showColumnHeaders = try c.decodeIfPresent(Bool.self, forKey: .showColumnHeaders) ?? true
        showWindowDurations = try c.decodeIfPresent(Bool.self, forKey: .showWindowDurations) ?? false
        showProviderNames = try c.decodeIfPresent(Bool.self, forKey: .showProviderNames) ?? true
        showPercentageText = try c.decodeIfPresent(Bool.self, forKey: .showPercentageText) ?? true
        showResetTime = try c.decodeIfPresent(Bool.self, forKey: .showResetTime) ?? true
        showPaceLabels = try c.decodeIfPresent(Bool.self, forKey: .showPaceLabels) ?? false
        showProviderIcons = try c.decodeIfPresent(Bool.self, forKey: .showProviderIcons) ?? true
        showPaceTick = try c.decodeIfPresent(Bool.self, forKey: .showPaceTick) ?? true
        showDeficitHatch = try c.decodeIfPresent(Bool.self, forKey: .showDeficitHatch) ?? true
        showUsedPercent = try c.decodeIfPresent(Bool.self, forKey: .showUsedPercent) ?? false
        resetTimeStyle = try c.decodeIfPresent(ResetTimeStyle.self, forKey: .resetTimeStyle) ?? .both
        use24HourClock = try c.decodeIfPresent(Bool.self, forKey: .use24HourClock) ?? true
        colorTheme = try c.decodeIfPresent(PaceColorTheme.self, forKey: .colorTheme) ?? .semantic
    }

    // One-click curated presets
    public static var minimalPreset: WidgetDisplaySettings {
        WidgetDisplaySettings()
    }

    public static var ultraZenPreset: WidgetDisplaySettings {
        WidgetDisplaySettings(
            showHeaderTitle: false,
            showHeaderSubtitle: false,
            showColumnHeaders: false,
            showWindowDurations: false,
            showProviderNames: false,
            showPercentageText: true,
            showResetTime: true,
            showPaceLabels: false,
            showProviderIcons: true,
            showPaceTick: true,
            showDeficitHatch: true
        )
    }

    public static var detailedPreset: WidgetDisplaySettings {
        WidgetDisplaySettings(
            showHeaderTitle: true,
            showHeaderSubtitle: true,
            showColumnHeaders: true,
            showWindowDurations: true,
            showProviderNames: true,
            showPercentageText: true,
            showResetTime: true,
            showPaceLabels: true,
            showProviderIcons: true,
            showPaceTick: true,
            showDeficitHatch: true
        )
    }

    public static let defaultsKey = "agentpace.displaySettings.v1"

    public static func loadFromDefaults() -> WidgetDisplaySettings {
        guard let data = UserDefaults.standard.data(forKey: defaultsKey),
              let decoded = try? JSONDecoder().decode(WidgetDisplaySettings.self, from: data) else {
            return WidgetDisplaySettings()
        }
        return decoded
    }

    public func saveToDefaults() {
        if let data = try? JSONEncoder().encode(self) {
            UserDefaults.standard.set(data, forKey: Self.defaultsKey)
        }
    }
}

// MARK: - Cached Thread-Safe Date Formatters (Zero Per-Render Allocation)

private final class CachedFormatters: @unchecked Sendable {
    static let shared = CachedFormatters()

    private let lock = NSLock()
    private let isoFractional: ISO8601DateFormatter
    private let isoStandard: ISO8601DateFormatter
    private let timeOnly24: DateFormatter
    private let dayAndTime24: DateFormatter
    private let timeOnly12: DateFormatter
    private let dayAndTime12: DateFormatter
    private let dayOnly: DateFormatter
    private let clockWithSeconds: DateFormatter

    private init() {
        let f1 = ISO8601DateFormatter()
        f1.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        isoFractional = f1

        let f2 = ISO8601DateFormatter()
        f2.formatOptions = [.withInternetDateTime]
        isoStandard = f2

        let locale24 = Locale(identifier: "en_GB")
        let locale12 = Locale(identifier: "en_US_POSIX")

        let t24 = DateFormatter(); t24.locale = locale24; t24.timeZone = .current; t24.dateFormat = "HH:mm"
        timeOnly24 = t24

        let dt24 = DateFormatter(); dt24.locale = locale24; dt24.timeZone = .current; dt24.dateFormat = "EEE HH:mm"
        dayAndTime24 = dt24

        let t12 = DateFormatter(); t12.locale = locale12; t12.timeZone = .current; t12.dateFormat = "h:mma"
        timeOnly12 = t12

        let dt12 = DateFormatter(); dt12.locale = locale12; dt12.timeZone = .current; dt12.dateFormat = "EEE h:mma"
        dayAndTime12 = dt12

        let d = DateFormatter(); d.locale = locale24; d.timeZone = .current; d.dateFormat = "EEE"
        dayOnly = d

        let s = DateFormatter(); s.locale = locale24; s.timeZone = .current; s.dateFormat = "HH:mm:ss"
        clockWithSeconds = s
    }

    func parseISO(_ str: String) -> Date? {
        lock.lock(); defer { lock.unlock() }
        return isoFractional.date(from: str) ?? isoStandard.date(from: str)
    }

    func formatTimeOnly(_ date: Date, use24Hour: Bool) -> String {
        lock.lock(); defer { lock.unlock() }
        return use24Hour ? timeOnly24.string(from: date) : timeOnly12.string(from: date).lowercased()
    }

    func formatDayAndTime(_ date: Date, use24Hour: Bool) -> String {
        lock.lock(); defer { lock.unlock() }
        return use24Hour ? dayAndTime24.string(from: date) : dayAndTime12.string(from: date).lowercased()
    }

    func formatDayOnly(_ date: Date) -> String {
        lock.lock(); defer { lock.unlock() }
        return dayOnly.string(from: date)
    }

    func formatClockWithSeconds(_ date: Date) -> String {
        lock.lock(); defer { lock.unlock() }
        return clockWithSeconds.string(from: date)
    }
}

public func formatClockSeconds(_ date: Date) -> String {
    CachedFormatters.shared.formatClockWithSeconds(date)
}

// MARK: - Quota & Pace Models

public struct QuotaWindowMetrics: Sendable, Equatable {
    public let label: String
    public let shortWindow: String
    public let leftPercent: Double        // 0...100
    public let timeLeftPercent: Double    // 0...100
    public let resetsAt: Date?
    public let windowMinutes: Int

    public init(
        label: String,
        shortWindow: String,
        leftPercent: Double,
        timeLeftPercent: Double,
        resetsAt: Date?,
        windowMinutes: Int
    ) {
        self.label = label
        self.shortWindow = shortWindow
        self.leftPercent = max(0, min(100, leftPercent))
        self.timeLeftPercent = max(0, min(100, timeLeftPercent))
        self.resetsAt = resetsAt
        self.windowMinutes = windowMinutes
    }

    /// Re-projects `timeLeftPercent` for a future timeline entry date without re-reading disk.
    public func projected(at date: Date) -> QuotaWindowMetrics {
        guard let resetsAt else { return self }
        let totalSeconds = Double(max(1, windowMinutes)) * 60.0
        let remaining = max(0, resetsAt.timeIntervalSince(date))
        let projectedTimeLeft = max(0, min(100, (remaining / totalSeconds) * 100.0))
        return QuotaWindowMetrics(
            label: label,
            shortWindow: shortWindow,
            leftPercent: leftPercent,
            timeLeftPercent: projectedTimeLeft,
            resetsAt: resetsAt,
            windowMinutes: windowMinutes
        )
    }

    public var roundedLeft: Int {
        Int(leftPercent.rounded())
    }

    public func displayedPercent(showUsed: Bool) -> Double {
        showUsed ? max(0, min(100, 100.0 - leftPercent)) : leftPercent
    }

    public func displayedTargetPercent(showUsed: Bool) -> Double {
        showUsed ? max(0, min(100, 100.0 - timeLeftPercent)) : timeLeftPercent
    }

    public func displayedRoundedPercent(showUsed: Bool) -> Int {
        Int(displayedPercent(showUsed: showUsed).rounded())
    }

    public var paceDelta: Int {
        Int((leftPercent - timeLeftPercent).rounded())
    }

    public var status: PaceStatus {
        let d = paceDelta
        if d < -5 { return .hot }
        if d > 5 { return .good }
        return .pace
    }

    public var paceBadgeLong: String {
        let d = paceDelta
        if d < -5 { return "\(abs(d))% over pace" }
        if d > 5 { return "\(d)% under pace" }
        return "On pace"
    }

    public var paceBadgeShort: String {
        let d = paceDelta
        if d < -5 { return "−\(abs(d))% hot" }
        if d > 5 { return "Under pace" }
        return "On pace"
    }

    public func countdownString(from now: Date) -> String {
        guard let resetsAt else { return "—" }
        let seconds = resetsAt.timeIntervalSince(now)
        if seconds <= 30 { return "Resetting" }
        let totalMinutes = Int(seconds / 60)
        let days = totalMinutes / 1440
        let hours = (totalMinutes % 1440) / 60
        let mins = totalMinutes % 60
        if days > 0 {
            return "\(days)d \(hours)h"
        } else if hours > 0 {
            return "\(hours)h \(mins)m"
        } else {
            return "\(max(1, mins))m"
        }
    }

    public func resetClockString(from now: Date, use24Hour: Bool = true) -> String {
        guard let resetsAt else { return "—" }
        if Calendar.current.isDate(resetsAt, inSameDayAs: now) || resetsAt.timeIntervalSince(now) < 20 * 3600 {
            return CachedFormatters.shared.formatTimeOnly(resetsAt, use24Hour: use24Hour)
        } else {
            return CachedFormatters.shared.formatDayAndTime(resetsAt, use24Hour: use24Hour)
        }
    }

    public func resetShortDayOrTime(from now: Date, use24Hour: Bool = true) -> String {
        guard let resetsAt else { return "—" }
        if Calendar.current.isDate(resetsAt, inSameDayAs: now) || resetsAt.timeIntervalSince(now) < 20 * 3600 {
            return CachedFormatters.shared.formatTimeOnly(resetsAt, use24Hour: use24Hour)
        } else {
            return CachedFormatters.shared.formatDayOnly(resetsAt)
        }
    }

    public func formattedReset(from now: Date, settings: WidgetDisplaySettings) -> String {
        switch settings.resetTimeStyle {
        case .both:
            return "\(countdownString(from: now)) · \(resetClockString(from: now, use24Hour: settings.use24HourClock))"
        case .countdownOnly:
            return countdownString(from: now)
        case .clockOnly:
            return resetClockString(from: now, use24Hour: settings.use24HourClock)
        }
    }
}

public struct ProviderQuota: Sendable, Equatable, Identifiable {
    public var id: String { provider.rawValue }
    public let provider: TrackedProvider
    public let session: QuotaWindowMetrics
    public let weekly: QuotaWindowMetrics
    public let updatedAt: Date?

    public init(provider: TrackedProvider, session: QuotaWindowMetrics, weekly: QuotaWindowMetrics, updatedAt: Date?) {
        self.provider = provider
        self.session = session
        self.weekly = weekly
        self.updatedAt = updatedAt
    }

    public func projected(at date: Date) -> ProviderQuota {
        ProviderQuota(
            provider: provider,
            session: session.projected(at: date),
            weekly: weekly.projected(at: date),
            updatedAt: updatedAt
        )
    }
}

public struct PaceSnapshot: Sendable, Equatable {
    public let generatedAt: Date?
    public let providers: [TrackedProvider: ProviderQuota]
    public let isLiveData: Bool
    public let settings: WidgetDisplaySettings

    public init(
        generatedAt: Date?,
        providers: [TrackedProvider: ProviderQuota],
        isLiveData: Bool = true,
        settings: WidgetDisplaySettings = WidgetDisplaySettings()
    ) {
        self.generatedAt = generatedAt
        self.providers = providers
        self.isLiveData = isLiveData
        self.settings = settings
    }

    public func withSettings(_ newSettings: WidgetDisplaySettings) -> PaceSnapshot {
        PaceSnapshot(generatedAt: generatedAt, providers: providers, isLiveData: isLiveData, settings: newSettings)
    }

    public func projected(at date: Date) -> PaceSnapshot {
        var projectedProviders: [TrackedProvider: ProviderQuota] = [:]
        projectedProviders.reserveCapacity(providers.count)
        for (key, value) in providers {
            projectedProviders[key] = value.projected(at: date)
        }
        return PaceSnapshot(generatedAt: generatedAt, providers: projectedProviders, isLiveData: isLiveData, settings: settings)
    }

    public func quota(for provider: TrackedProvider) -> ProviderQuota {
        providers[provider] ?? PaceSnapshot.placeholderQuota(for: provider)
    }

    /// Shows actual enabled providers present in the snapshot, preserving canonical order.
    public var orderedProviders: [ProviderQuota] {
        let present = TrackedProvider.allCases.compactMap { providers[$0] }
        return present.isEmpty ? TrackedProvider.primaryThree.map { Self.placeholderQuota(for: $0) } : present
    }

    public func isStale(at now: Date, threshold: TimeInterval = 45 * 60) -> Bool {
        guard isLiveData, let generatedAt else { return false }
        return now.timeIntervalSince(generatedAt) > threshold
    }

    // MARK: - Demo Scenarios (for Showcase & Previews)

    public enum DemoScenario: String, CaseIterable, Identifiable, Sendable {
        case realistic = "Balanced"
        case burningHot = "Heavy Burn"
        case freshReset = "Fresh Reset"

        public var id: String { rawValue }
    }

    public static func demo(_ scenario: DemoScenario, now: Date = Date()) -> PaceSnapshot {
        switch scenario {
        case .realistic:
            return placeholder(now: now)
        case .burningHot:
            return PaceSnapshot(
                generatedAt: now,
                providers: [
                    .codex: ProviderQuota(
                        provider: .codex,
                        session: QuotaWindowMetrics(label: "Session", shortWindow: "5h", leftPercent: 22, timeLeftPercent: 58, resetsAt: now.addingTimeInterval(2 * 3600 + 54 * 60), windowMinutes: 300),
                        weekly: QuotaWindowMetrics(label: "Weekly", shortWindow: "7d", leftPercent: 8, timeLeftPercent: 51, resetsAt: now.addingTimeInterval(3 * 86400 + 14 * 3600), windowMinutes: 10080),
                        updatedAt: now
                    ),
                    .claude: ProviderQuota(
                        provider: .claude,
                        session: QuotaWindowMetrics(label: "Session", shortWindow: "5h", leftPercent: 14, timeLeftPercent: 46, resetsAt: now.addingTimeInterval(2 * 3600 + 18 * 60), windowMinutes: 300),
                        weekly: QuotaWindowMetrics(label: "Weekly", shortWindow: "7d", leftPercent: 3, timeLeftPercent: 38, resetsAt: now.addingTimeInterval(2 * 86400 + 15 * 3600), windowMinutes: 10080),
                        updatedAt: now
                    ),
                    .antigravity: ProviderQuota(
                        provider: .antigravity,
                        session: QuotaWindowMetrics(label: "Session", shortWindow: "5h", leftPercent: 44, timeLeftPercent: 48, resetsAt: now.addingTimeInterval(2 * 3600 + 24 * 60), windowMinutes: 300),
                        weekly: QuotaWindowMetrics(label: "Weekly", shortWindow: "7d", leftPercent: 61, timeLeftPercent: 64, resetsAt: now.addingTimeInterval(4 * 86400 + 11 * 3600), windowMinutes: 10080),
                        updatedAt: now
                    ),
                ],
                isLiveData: false
            )
        case .freshReset:
            return PaceSnapshot(
                generatedAt: now,
                providers: [
                    .codex: ProviderQuota(
                        provider: .codex,
                        session: QuotaWindowMetrics(label: "Session", shortWindow: "5h", leftPercent: 100, timeLeftPercent: 98, resetsAt: now.addingTimeInterval(4 * 3600 + 54 * 60), windowMinutes: 300),
                        weekly: QuotaWindowMetrics(label: "Weekly", shortWindow: "7d", leftPercent: 94, timeLeftPercent: 86, resetsAt: now.addingTimeInterval(6 * 86400 + 1 * 3600), windowMinutes: 10080),
                        updatedAt: now
                    ),
                    .claude: ProviderQuota(
                        provider: .claude,
                        session: QuotaWindowMetrics(label: "Session", shortWindow: "5h", leftPercent: 97, timeLeftPercent: 88, resetsAt: now.addingTimeInterval(4 * 3600 + 24 * 60), windowMinutes: 300),
                        weekly: QuotaWindowMetrics(label: "Weekly", shortWindow: "7d", leftPercent: 88, timeLeftPercent: 82, resetsAt: now.addingTimeInterval(5 * 86400 + 18 * 3600), windowMinutes: 10080),
                        updatedAt: now
                    ),
                    .antigravity: ProviderQuota(
                        provider: .antigravity,
                        session: QuotaWindowMetrics(label: "Session", shortWindow: "5h", leftPercent: 96, timeLeftPercent: 94, resetsAt: now.addingTimeInterval(4 * 3600 + 42 * 60), windowMinutes: 300),
                        weekly: QuotaWindowMetrics(label: "Weekly", shortWindow: "7d", leftPercent: 91, timeLeftPercent: 90, resetsAt: now.addingTimeInterval(6 * 86400 + 7 * 3600), windowMinutes: 10080),
                        updatedAt: now
                    ),
                ],
                isLiveData: false
            )
        }
    }

    public static func placeholder(now: Date = Date()) -> PaceSnapshot {
        PaceSnapshot(
            generatedAt: now,
            providers: [
                .codex: placeholderQuota(for: .codex, now: now),
                .claude: placeholderQuota(for: .claude, now: now),
                .antigravity: placeholderQuota(for: .antigravity, now: now),
            ],
            isLiveData: false
        )
    }

    public static func placeholderQuota(for provider: TrackedProvider, now: Date = Date()) -> ProviderQuota {
        switch provider {
        case .codex:
            return ProviderQuota(
                provider: .codex,
                session: QuotaWindowMetrics(label: "Session", shortWindow: "5h", leftPercent: 99, timeLeftPercent: 93, resetsAt: now.addingTimeInterval(4 * 3600 + 39 * 60), windowMinutes: 300),
                weekly: QuotaWindowMetrics(label: "Weekly", shortWindow: "7d", leftPercent: 15, timeLeftPercent: 61, resetsAt: now.addingTimeInterval(4 * 86400 + 7 * 3600), windowMinutes: 10080),
                updatedAt: now
            )
        case .claude:
            return ProviderQuota(
                provider: .claude,
                session: QuotaWindowMetrics(label: "Session", shortWindow: "5h", leftPercent: 99, timeLeftPercent: 89, resetsAt: now.addingTimeInterval(4 * 3600 + 26 * 60), windowMinutes: 300),
                weekly: QuotaWindowMetrics(label: "Weekly", shortWindow: "7d", leftPercent: 1, timeLeftPercent: 40, resetsAt: now.addingTimeInterval(2 * 86400 + 19 * 3600), windowMinutes: 10080),
                updatedAt: now
            )
        case .antigravity:
            return ProviderQuota(
                provider: .antigravity,
                session: QuotaWindowMetrics(label: "Session", shortWindow: "5h", leftPercent: 92, timeLeftPercent: 90, resetsAt: now.addingTimeInterval(4 * 3600 + 29 * 60), windowMinutes: 300),
                weekly: QuotaWindowMetrics(label: "Weekly", shortWindow: "7d", leftPercent: 86, timeLeftPercent: 83, resetsAt: now.addingTimeInterval(5 * 86400 + 20 * 3600), windowMinutes: 10080),
                updatedAt: now
            )
        case .gemini:
            return ProviderQuota(
                provider: .gemini,
                session: QuotaWindowMetrics(label: "Daily", shortWindow: "24h", leftPercent: 88, timeLeftPercent: 72, resetsAt: now.addingTimeInterval(17 * 3600 + 15 * 60), windowMinutes: 1440),
                weekly: QuotaWindowMetrics(label: "Weekly", shortWindow: "7d", leftPercent: 79, timeLeftPercent: 74, resetsAt: now.addingTimeInterval(5 * 86400 + 4 * 3600), windowMinutes: 10080),
                updatedAt: now
            )
        case .copilot:
            return ProviderQuota(
                provider: .copilot,
                session: QuotaWindowMetrics(label: "Chat", shortWindow: "30d", leftPercent: 84, timeLeftPercent: 60, resetsAt: now.addingTimeInterval(18 * 86400), windowMinutes: 43200),
                weekly: QuotaWindowMetrics(label: "Premium", shortWindow: "30d", leftPercent: 62, timeLeftPercent: 60, resetsAt: now.addingTimeInterval(18 * 86400), windowMinutes: 43200),
                updatedAt: now
            )
        case .cursor:
            return ProviderQuota(
                provider: .cursor,
                session: QuotaWindowMetrics(label: "Session", shortWindow: "5h", leftPercent: 91, timeLeftPercent: 82, resetsAt: now.addingTimeInterval(4 * 3600 + 6 * 60), windowMinutes: 300),
                weekly: QuotaWindowMetrics(label: "Monthly", shortWindow: "30d", leftPercent: 54, timeLeftPercent: 64, resetsAt: now.addingTimeInterval(19 * 86400), windowMinutes: 43200),
                updatedAt: now
            )
        case .windsurf:
            return ProviderQuota(
                provider: .windsurf,
                session: QuotaWindowMetrics(label: "Session", shortWindow: "5h", leftPercent: 95, timeLeftPercent: 88, resetsAt: now.addingTimeInterval(4 * 3600 + 24 * 60), windowMinutes: 300),
                weekly: QuotaWindowMetrics(label: "Monthly", shortWindow: "30d", leftPercent: 71, timeLeftPercent: 65, resetsAt: now.addingTimeInterval(19 * 86400), windowMinutes: 43200),
                updatedAt: now
            )
        case .openrouter:
            return ProviderQuota(
                provider: .openrouter,
                session: QuotaWindowMetrics(label: "Daily", shortWindow: "24h", leftPercent: 100, timeLeftPercent: 70, resetsAt: now.addingTimeInterval(16 * 3600 + 45 * 60), windowMinutes: 1440),
                weekly: QuotaWindowMetrics(label: "Credits", shortWindow: "30d", leftPercent: 68, timeLeftPercent: 60, resetsAt: now.addingTimeInterval(18 * 86400), windowMinutes: 43200),
                updatedAt: now
            )
        }
    }
}

// MARK: - CodexBar widget-snapshot.json Decoder

public enum CodexBarSnapshotParser {
    private struct RawRoot: Decodable {
        let generatedAt: String?
        let entries: [RawEntry]?
    }

    private struct RawEntry: Decodable {
        let provider: String
        let primary: RawWindow?
        let secondary: RawWindow?
        let usageRows: [RawUsageRow]?
        let updatedAt: String?
    }

    private struct RawUsageRow: Decodable {
        let id: String?
        let title: String?
        let percentLeft: Double?
        let window: RawWindow?
    }

    private struct RawWindow: Decodable {
        let resetDescription: String?
        let resetsAt: String?
        let usedPercent: Double?
        let windowMinutes: Int?
    }

    public static func parse(data: Data, now: Date = Date()) -> PaceSnapshot? {
        guard let root = try? JSONDecoder().decode(RawRoot.self, from: data) else {
            return nil
        }

        let generatedAt = root.generatedAt.flatMap(CachedFormatters.shared.parseISO)
        var result: [TrackedProvider: ProviderQuota] = [:]
        result.reserveCapacity(TrackedProvider.allCases.count)

        for entry in root.entries ?? [] {
            guard let provider = TrackedProvider(rawValue: entry.provider.lowercased()) else {
                continue
            }
            let session = extractWindow(from: entry, kind: .session, now: now)
            let weekly = extractWindow(from: entry, kind: .weekly, now: now)
            result[provider] = ProviderQuota(
                provider: provider,
                session: session,
                weekly: weekly,
                updatedAt: entry.updatedAt.flatMap(CachedFormatters.shared.parseISO) ?? generatedAt
            )
        }

        guard !result.isEmpty else { return nil }
        return PaceSnapshot(generatedAt: generatedAt, providers: result, isLiveData: true)
    }

    private enum WindowKind {
        case session
        case weekly
    }

    private static func extractWindow(from entry: RawEntry, kind: WindowKind, now: Date) -> QuotaWindowMetrics {
        let defaultMinutes = (kind == .session) ? 300 : 10080
        let label = (kind == .session) ? "Session" : "Weekly"
        let shortWindow = (kind == .session) ? "5h" : "7d"

        let rows = entry.usageRows ?? []

        // 1. Prefer a usageRow that includes a full window object matching this timeframe
        if let row = rows.first(where: { rowMatches($0, kind: kind) && $0.window != nil }),
           let win = row.window {
            let left = row.percentLeft ?? win.usedPercent.map { 100.0 - $0 } ?? 100.0
            let mins = win.windowMinutes ?? defaultMinutes
            let resetsAt = win.resetsAt.flatMap(CachedFormatters.shared.parseISO)
            return makeMetrics(label: label, shortWindow: shortWindow, left: left, resetsAt: resetsAt, windowMinutes: mins, now: now)
        }

        // 2. Otherwise inspect primary / secondary based on windowMinutes
        let candidates = [entry.primary, entry.secondary].compactMap { $0 }
        let matchedWindow: RawWindow?
        if kind == .session {
            matchedWindow = candidates.first(where: { ($0.windowMinutes ?? 300) <= 600 && $0.resetsAt != nil })
                ?? candidates.first(where: { ($0.windowMinutes ?? 300) <= 600 })
                ?? entry.primary
        } else {
            matchedWindow = candidates.first(where: { ($0.windowMinutes ?? 10080) >= 1440 && $0.resetsAt != nil })
                ?? candidates.first(where: { ($0.windowMinutes ?? 10080) >= 1440 })
                ?? entry.secondary
        }

        let rowPercent = rows.first(where: { rowMatches($0, kind: kind) })?.percentLeft

        if let win = matchedWindow {
            let left = rowPercent ?? win.usedPercent.map { 100.0 - $0 } ?? 100.0
            let mins = win.windowMinutes ?? defaultMinutes
            let resetsAt = win.resetsAt.flatMap(CachedFormatters.shared.parseISO)
            return makeMetrics(label: label, shortWindow: shortWindow, left: left, resetsAt: resetsAt, windowMinutes: mins, now: now)
        }

        return QuotaWindowMetrics(
            label: label,
            shortWindow: shortWindow,
            leftPercent: rowPercent ?? 0,
            timeLeftPercent: 0,
            resetsAt: nil,
            windowMinutes: defaultMinutes
        )
    }

    private static func rowMatches(_ row: RawUsageRow, kind: WindowKind) -> Bool {
        if let mins = row.window?.windowMinutes {
            return kind == .session ? mins <= 600 : mins >= 1440
        }
        let haystack = "\(row.id ?? "") \(row.title ?? "")".lowercased()
        if kind == .session {
            return haystack.contains("session") || haystack.contains("5h") || haystack.contains("5-hour") || row.id == "primary"
        } else {
            return haystack.contains("weekly") || haystack.contains("7d") || haystack.contains("week") || row.id == "secondary"
        }
    }

    private static func makeMetrics(
        label: String,
        shortWindow: String,
        left: Double,
        resetsAt: Date?,
        windowMinutes: Int,
        now: Date
    ) -> QuotaWindowMetrics {
        let clampedLeft = max(0, min(100, left))
        let totalSeconds = Double(max(1, windowMinutes)) * 60.0
        let timeLeftPct: Double
        if let resetsAt {
            let remaining = max(0, resetsAt.timeIntervalSince(now))
            timeLeftPct = max(0, min(100, (remaining / totalSeconds) * 100.0))
        } else {
            timeLeftPct = clampedLeft
        }
        return QuotaWindowMetrics(
            label: label,
            shortWindow: shortWindow,
            leftPercent: clampedLeft,
            timeLeftPercent: timeLeftPct,
            resetsAt: resetsAt,
            windowMinutes: windowMinutes
        )
    }
}
