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

    public var defaultAccentHex: String {
        switch self {
        case .codex: return "#4F5EF7"
        case .claude: return "#D97757"
        case .antigravity: return "#4185F4"
        case .gemini: return "#4285F4"
        case .copilot: return "#8B5CF6"
        case .cursor: return "#14B8A6"
        case .windsurf: return "#06B6D4"
        case .openrouter: return "#6366F1"
        }
    }

    public func resolvedAccentColor(settings: WidgetDisplaySettings) -> Color {
        if let hex = settings.customAccentHex[rawValue], let custom = Color(agentPaceHex: hex) {
            return custom
        }
        return accentColor
    }

    public var statusPageURL: URL? {
        switch self {
        case .codex: return URL(string: "https://status.openai.com")
        case .claude: return URL(string: "https://status.anthropic.com")
        case .antigravity, .gemini: return URL(string: "https://status.cloud.google.com")
        case .copilot: return URL(string: "https://www.githubstatus.com")
        case .cursor: return URL(string: "https://status.cursor.com")
        case .windsurf: return URL(string: "https://status.windsurf.com")
        case .openrouter: return URL(string: "https://status.openrouter.ai")
        }
    }

    public var usageDashboardURL: URL? {
        switch self {
        case .codex: return URL(string: "https://chatgpt.com/codex/settings/usage")
        case .claude: return URL(string: "https://claude.ai/settings/usage")
        case .antigravity: return URL(string: "https://aistudio.google.com")
        case .gemini: return URL(string: "https://aistudio.google.com")
        case .copilot: return URL(string: "https://github.com/settings/copilot")
        case .cursor: return URL(string: "https://www.cursor.com/settings")
        case .windsurf: return URL(string: "https://windsurf.com/subscription")
        case .openrouter: return URL(string: "https://openrouter.ai/credits")
        }
    }
}

public extension Color {
    init?(agentPaceHex hex: String) {
        let cleaned = hex.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "#", with: "")
        guard cleaned.count == 6, let val = UInt64(cleaned, radix: 16) else { return nil }
        let r = Double((val >> 16) & 0xFF) / 255.0
        let g = Double((val >> 8) & 0xFF) / 255.0
        let b = Double(val & 0xFF) / 255.0
        self.init(red: r, green: g, blue: b)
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
    case surgical = "Raycast"
    case monochrome = "OpenAI Mono"
    case brand = "Provider Brand"
    case semantic = "Classic"

    public var id: String { rawValue }

    public init(from decoder: Decoder) throws {
        let raw = try decoder.singleValueContainer().decode(String.self)
        switch raw {
        case "Raycast", "surgical":
            self = .surgical
        case "OpenAI Mono", "Monochrome", "monochrome":
            self = .monochrome
        case "Provider Brand", "brand":
            self = .brand
        case "Classic", "Traffic Light", "semantic":
            self = .semantic
        default:
            self = .surgical
        }
    }
}

public enum PaceScheduleMode: String, CaseIterable, Codable, Sendable, Identifiable {
    case calendar7 = "7 Calendar Days"
    case workdays5 = "5 Workdays (Mon–Fri)"

    public var id: String { rawValue }

    public var shortLabel: String {
        switch self {
        case .calendar7: return "7 days"
        case .workdays5: return "5 workdays"
        }
    }
}

public enum WindowLabelStyle: String, CaseIterable, Codable, Sendable, Identifiable {
    case iconAndDuration = "Icon + 5h/7d"
    case iconsOnly = "Pure Icons"
    case microDuration = "5H / 7D"
    case whisper = "Whisper (session)"
    case standard = "Standard (Session)"
    case hidden = "Hidden"

    public var id: String { rawValue }
}

public struct QuotaWarningThresholds: Codable, Sendable, Equatable {
    public var sessionWarning: Int
    public var sessionCritical: Int
    public var weeklyWarning: Int
    public var weeklyCritical: Int

    public init(
        sessionWarning: Int = 50,
        sessionCritical: Int = 20,
        weeklyWarning: Int = 25,
        weeklyCritical: Int = 10
    ) {
        self.sessionWarning = max(1, min(99, sessionWarning))
        self.sessionCritical = max(1, min(99, sessionCritical))
        self.weeklyWarning = max(1, min(99, weeklyWarning))
        self.weeklyCritical = max(1, min(99, weeklyCritical))
    }
}

public enum ProviderWarningOverrideMode: String, CaseIterable, Codable, Sendable, Identifiable {
    case global = "Global"
    case custom = "Custom"
    case off = "Off"

    public var id: String { rawValue }
}

public struct ProviderWarningOverride: Codable, Sendable, Equatable {
    public var mode: ProviderWarningOverrideMode
    public var thresholds: QuotaWarningThresholds

    public init(mode: ProviderWarningOverrideMode = .global, thresholds: QuotaWarningThresholds = QuotaWarningThresholds()) {
        self.mode = mode
        self.thresholds = thresholds
    }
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
    public var showForecastText: Bool

    // Visual elements visibility
    public var showProviderIcons: Bool
    public var showPaceTick: Bool
    public var showDeficitHatch: Bool
    public var showWorkdayTicks: Bool
    public var showWarningMarkers: Bool
    public var useSculptedIconNotch: Bool

    // Format, Schedule & Palette
    public var showUsedPercent: Bool
    public var resetTimeStyle: ResetTimeStyle
    public var use24HourClock: Bool
    public var colorTheme: PaceColorTheme
    public var paceSchedule: PaceScheduleMode
    public var windowLabelStyle: WindowLabelStyle

    // Provider Visibility, Accent Colors & Thresholds
    public var disabledProviders: [String]
    public var customAccentHex: [String: String]
    public var warningThresholds: QuotaWarningThresholds
    public var providerWarningOverrides: [String: ProviderWarningOverride]

    public init(
        showHeaderTitle: Bool = false,
        showHeaderSubtitle: Bool = false,
        showColumnHeaders: Bool = false,
        showWindowDurations: Bool = false,
        showProviderNames: Bool = false,
        showPercentageText: Bool = true,
        showResetTime: Bool = true,
        showPaceLabels: Bool = false,
        showForecastText: Bool = false,
        showProviderIcons: Bool = true,
        showPaceTick: Bool = true,
        showDeficitHatch: Bool = false,
        showWorkdayTicks: Bool = false,
        showWarningMarkers: Bool = false,
        useSculptedIconNotch: Bool = false,
        showUsedPercent: Bool = false,
        resetTimeStyle: ResetTimeStyle = .both,
        use24HourClock: Bool = true,
        colorTheme: PaceColorTheme = .surgical,
        paceSchedule: PaceScheduleMode = .calendar7,
        windowLabelStyle: WindowLabelStyle = .microDuration,
        disabledProviders: [String] = [],
        customAccentHex: [String: String] = [:],
        warningThresholds: QuotaWarningThresholds = QuotaWarningThresholds(),
        providerWarningOverrides: [String: ProviderWarningOverride] = [:]
    ) {
        self.showHeaderTitle = showHeaderTitle
        self.showHeaderSubtitle = showHeaderSubtitle
        self.showColumnHeaders = showColumnHeaders
        self.showWindowDurations = showWindowDurations
        self.showProviderNames = showProviderNames
        self.showPercentageText = showPercentageText
        self.showResetTime = showResetTime
        self.showPaceLabels = showPaceLabels
        self.showForecastText = showForecastText
        self.showProviderIcons = showProviderIcons
        self.showPaceTick = showPaceTick
        self.showDeficitHatch = showDeficitHatch
        self.showWorkdayTicks = showWorkdayTicks
        self.showWarningMarkers = showWarningMarkers
        self.useSculptedIconNotch = useSculptedIconNotch
        self.showUsedPercent = showUsedPercent
        self.resetTimeStyle = resetTimeStyle
        self.use24HourClock = use24HourClock
        self.colorTheme = colorTheme
        self.paceSchedule = paceSchedule
        self.windowLabelStyle = windowLabelStyle
        self.disabledProviders = disabledProviders
        self.customAccentHex = customAccentHex
        self.warningThresholds = warningThresholds
        self.providerWarningOverrides = providerWarningOverrides
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        showHeaderTitle = try c.decodeIfPresent(Bool.self, forKey: .showHeaderTitle) ?? false
        showHeaderSubtitle = try c.decodeIfPresent(Bool.self, forKey: .showHeaderSubtitle) ?? false
        showColumnHeaders = try c.decodeIfPresent(Bool.self, forKey: .showColumnHeaders) ?? false
        showWindowDurations = try c.decodeIfPresent(Bool.self, forKey: .showWindowDurations) ?? false
        showProviderNames = try c.decodeIfPresent(Bool.self, forKey: .showProviderNames) ?? false
        showPercentageText = try c.decodeIfPresent(Bool.self, forKey: .showPercentageText) ?? true
        showResetTime = try c.decodeIfPresent(Bool.self, forKey: .showResetTime) ?? true
        showPaceLabels = try c.decodeIfPresent(Bool.self, forKey: .showPaceLabels) ?? false
        showForecastText = try c.decodeIfPresent(Bool.self, forKey: .showForecastText) ?? false
        showProviderIcons = try c.decodeIfPresent(Bool.self, forKey: .showProviderIcons) ?? true
        showPaceTick = try c.decodeIfPresent(Bool.self, forKey: .showPaceTick) ?? true
        showDeficitHatch = try c.decodeIfPresent(Bool.self, forKey: .showDeficitHatch) ?? false
        showWorkdayTicks = try c.decodeIfPresent(Bool.self, forKey: .showWorkdayTicks) ?? false
        showWarningMarkers = try c.decodeIfPresent(Bool.self, forKey: .showWarningMarkers) ?? false
        useSculptedIconNotch = try c.decodeIfPresent(Bool.self, forKey: .useSculptedIconNotch) ?? false
        showUsedPercent = try c.decodeIfPresent(Bool.self, forKey: .showUsedPercent) ?? false
        resetTimeStyle = try c.decodeIfPresent(ResetTimeStyle.self, forKey: .resetTimeStyle) ?? .both
        use24HourClock = try c.decodeIfPresent(Bool.self, forKey: .use24HourClock) ?? true
        colorTheme = try c.decodeIfPresent(PaceColorTheme.self, forKey: .colorTheme) ?? .surgical
        paceSchedule = try c.decodeIfPresent(PaceScheduleMode.self, forKey: .paceSchedule) ?? .calendar7
        windowLabelStyle = try c.decodeIfPresent(WindowLabelStyle.self, forKey: .windowLabelStyle) ?? .microDuration
        disabledProviders = try c.decodeIfPresent([String].self, forKey: .disabledProviders) ?? []
        customAccentHex = try c.decodeIfPresent([String: String].self, forKey: .customAccentHex) ?? [:]
        warningThresholds = try c.decodeIfPresent(QuotaWarningThresholds.self, forKey: .warningThresholds) ?? QuotaWarningThresholds()
        providerWarningOverrides = try c.decodeIfPresent([String: ProviderWarningOverride].self, forKey: .providerWarningOverrides) ?? [:]
    }

    public func isProviderEnabled(_ provider: TrackedProvider) -> Bool {
        !disabledProviders.contains(provider.rawValue)
    }

    public mutating func setProvider(_ provider: TrackedProvider, enabled: Bool) {
        disabledProviders.removeAll { $0 == provider.rawValue }
        if !enabled {
            disabledProviders.append(provider.rawValue)
        }
    }

    public func effectiveThresholds(for provider: TrackedProvider) -> QuotaWarningThresholds? {
        if let ov = providerWarningOverrides[provider.rawValue] {
            switch ov.mode {
            case .global: return warningThresholds
            case .custom: return ov.thresholds
            case .off: return nil
            }
        }
        return warningThresholds
    }

    // One-click curated presets (preserve user's provider enablement & custom colors)

    /// Default Raycast Matrix precision: pure ink numerals, surgical status bars, zero dead space.
    public static var raycastPreset: WidgetDisplaySettings {
        WidgetDisplaySettings()
    }

    /// OpenAI Brand radical monochrome restraint: pure ink numerals, pure ink pill tracks, calm editorial rhythm.
    public static var openAIMonoPreset: WidgetDisplaySettings {
        WidgetDisplaySettings(
            showHeaderTitle: false,
            showHeaderSubtitle: false,
            showColumnHeaders: true,
            showWindowDurations: false,
            showProviderNames: false,
            showPercentageText: true,
            showResetTime: true,
            showPaceLabels: false,
            showForecastText: false,
            showProviderIcons: true,
            showPaceTick: true,
            showDeficitHatch: false,
            showWorkdayTicks: false,
            showWarningMarkers: false,
            useSculptedIconNotch: false,
            colorTheme: .monochrome,
            windowLabelStyle: .microDuration
        )
    }

    /// Minimal preset with provider names & subtle 5h/7d headers.
    public static var minimalPreset: WidgetDisplaySettings {
        WidgetDisplaySettings(
            showHeaderTitle: true,
            showHeaderSubtitle: false,
            showColumnHeaders: true,
            showWindowDurations: false,
            showProviderNames: true,
            showPercentageText: true,
            showResetTime: true,
            showPaceLabels: false,
            showForecastText: false,
            showProviderIcons: true,
            showPaceTick: true,
            showDeficitHatch: false,
            showWorkdayTicks: false,
            showWarningMarkers: false,
            useSculptedIconNotch: false,
            colorTheme: .surgical,
            windowLabelStyle: .microDuration
        )
    }

    /// Sculpted top-left corner icon indent (zero wasted top strip) with subtle icon + 5h/7d window labels.
    public static var iconOnlyPreset: WidgetDisplaySettings {
        raycastPreset
    }

    public static var ultraZenPreset: WidgetDisplaySettings {
        openAIMonoPreset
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
            showForecastText: true,
            showProviderIcons: true,
            showPaceTick: true,
            showDeficitHatch: true,
            showWorkdayTicks: true,
            showWarningMarkers: true,
            useSculptedIconNotch: false,
            colorTheme: .surgical,
            windowLabelStyle: .standard
        )
    }

    public func applyingPreset(_ preset: WidgetDisplaySettings) -> WidgetDisplaySettings {
        var copy = preset
        copy.disabledProviders = disabledProviders
        copy.customAccentHex = customAccentHex
        copy.warningThresholds = warningThresholds
        copy.providerWarningOverrides = providerWarningOverrides
        copy.use24HourClock = use24HourClock
        copy.paceSchedule = paceSchedule
        return copy
    }

    public static let defaultsKey = "agentpace.displaySettings.v2"
    private static let legacyDefaultsKey = "agentpace.displaySettings.v1"

    public static func loadFromDefaults() -> WidgetDisplaySettings {
        if let data = UserDefaults.standard.data(forKey: defaultsKey),
           let decoded = try? JSONDecoder().decode(WidgetDisplaySettings.self, from: data) {
            return decoded
        }
        // Migrate provider enablement, custom colors, clock & pace schedule from v1 while adopting the new Raycast default aesthetic.
        if let legacyData = UserDefaults.standard.data(forKey: legacyDefaultsKey),
           let legacy = try? JSONDecoder().decode(WidgetDisplaySettings.self, from: legacyData) {
            var migrated = WidgetDisplaySettings.raycastPreset
            migrated.disabledProviders = legacy.disabledProviders
            migrated.customAccentHex = legacy.customAccentHex
            migrated.warningThresholds = legacy.warningThresholds
            migrated.providerWarningOverrides = legacy.providerWarningOverrides
            migrated.use24HourClock = legacy.use24HourClock
            migrated.paceSchedule = legacy.paceSchedule
            migrated.saveToDefaults()
            return migrated
        }
        return WidgetDisplaySettings()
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

    public func displayedTargetPercent(showUsed: Bool, schedule: PaceScheduleMode = .calendar7, now: Date = Date()) -> Double {
        let targetLeft = effectiveTimeLeftPercent(at: now, schedule: schedule)
        return showUsed ? max(0, min(100, 100.0 - targetLeft)) : targetLeft
    }

    public func displayedRoundedPercent(showUsed: Bool) -> Int {
        Int(displayedPercent(showUsed: showUsed).rounded())
    }

    public var isWeeklyWindow: Bool {
        windowMinutes >= 7200 // >= 5 days
    }

    /// Computes remaining time % under either 7 calendar days or 5 workdays (Mon–Fri) for weekly windows.
    public func effectiveTimeLeftPercent(at now: Date = Date(), schedule: PaceScheduleMode = .calendar7) -> Double {
        guard schedule == .workdays5, isWeeklyWindow, let resetsAt else {
            return timeLeftPercent
        }
        let totalSeconds = Double(max(1, windowMinutes)) * 60.0
        let windowStart = resetsAt.addingTimeInterval(-totalSeconds)
        let totalWork = Self.workdaySeconds(from: windowStart, to: resetsAt)
        guard totalWork > 60 else { return timeLeftPercent }
        let remWork = Self.workdaySeconds(from: now, to: resetsAt)
        return max(0, min(100, (remWork / totalWork) * 100.0))
    }

    private static func workdaySeconds(from start: Date, to end: Date) -> TimeInterval {
        guard end > start else { return 0 }
        let cal = Calendar.current
        var cursor = start
        var total: TimeInterval = 0
        // Iterate day-by-day (at most ~32 iterations for monthly, ~8 for weekly)
        var safety = 0
        while cursor < end && safety < 40 {
            safety += 1
            let nextDay = cal.nextDate(after: cursor, matching: DateComponents(hour: 0, minute: 0, second: 0), matchingPolicy: .nextTime) ?? end
            let segEnd = min(nextDay, end)
            let weekday = cal.component(.weekday, from: cursor) // 1=Sun, 7=Sat
            if weekday != 1 && weekday != 7 {
                total += segEnd.timeIntervalSince(cursor)
            }
            cursor = segEnd
        }
        return total
    }

    /// Subtle day/workday boundary ticks (0...1 along the bar) for weekly windows.
    public func workdayTickFractions(schedule: PaceScheduleMode) -> [Double] {
        guard isWeeklyWindow else { return [] }
        let count = (schedule == .workdays5) ? 5 : 7
        return (1..<count).map { Double($0) / Double(count) }
    }

    public var paceDelta: Int {
        Int((leftPercent - timeLeftPercent).rounded())
    }

    public func paceDelta(at now: Date = Date(), schedule: PaceScheduleMode = .calendar7) -> Int {
        Int((leftPercent - effectiveTimeLeftPercent(at: now, schedule: schedule)).rounded())
    }

    public var status: PaceStatus {
        status(forDelta: paceDelta)
    }

    public func status(at now: Date = Date(), schedule: PaceScheduleMode = .calendar7) -> PaceStatus {
        status(forDelta: paceDelta(at: now, schedule: schedule))
    }

    private func status(forDelta d: Int) -> PaceStatus {
        if d < -5 { return .hot }
        if d > 5 { return .good }
        return .pace
    }

    public func paceBadgeLong(at now: Date = Date(), schedule: PaceScheduleMode = .calendar7) -> String {
        let d = paceDelta(at: now, schedule: schedule)
        if d < -5 { return "\(abs(d))% over pace" }
        if d > 5 { return "\(d)% under pace" }
        return "On pace"
    }

    public var paceBadgeLong: String {
        paceBadgeLong(at: Date(), schedule: .calendar7)
    }

    public func paceBadgeShort(at now: Date = Date(), schedule: PaceScheduleMode = .calendar7) -> String {
        let d = paceDelta(at: now, schedule: schedule)
        if d < -5 { return "−\(abs(d))% hot" }
        if d > 5 { return "Under pace" }
        return "On pace"
    }

    public var paceBadgeShort: String {
        paceBadgeShort(at: Date(), schedule: .calendar7)
    }

    /// Signed delta string for menu bar & inspector (e.g. "+31%" or "-24%").
    public func signedPaceDeltaString(reserveIsPositive: Bool = true, at now: Date = Date(), schedule: PaceScheduleMode = .calendar7) -> String {
        let d = paceDelta(at: now, schedule: schedule)
        let signed = reserveIsPositive ? d : -d
        if signed > 0 { return "+\(signed)%" }
        if signed < 0 { return "\(signed)%" }
        return "0%"
    }

    /// CodexBar-inspired depletion & headroom forecast computed purely from local burn rate.
    public func forecastSummary(from now: Date, schedule: PaceScheduleMode = .calendar7, compact: Bool = false) -> String {
        let targetLeft = effectiveTimeLeftPercent(at: now, schedule: schedule)
        let d = Int((leftPercent - targetLeft).rounded())
        let usedPct = max(0, 100.0 - leftPercent)
        let elapsedPct = max(0, 100.0 - targetLeft)

        if leftPercent <= 0.5 {
            return compact ? "Depleted" : "Quota depleted · Resets in \(countdownString(from: now))"
        }
        if usedPct < 0.5 {
            return compact ? "Full · Lasts until reset" : "\(max(0, d))% in reserve · Lasts until reset"
        }

        let totalSeconds = Double(max(1, windowMinutes)) * 60.0
        let remainingSeconds = resetsAt.map { max(0, $0.timeIntervalSince(now)) } ?? (totalSeconds * (timeLeftPercent / 100.0))

        // Estimate time until depletion at current burn rate
        let burnRatio = elapsedPct > 1.5 ? (usedPct / elapsedPct) : 1.0
        if d < -3 && burnRatio > 1.02 {
            let elapsedSeconds = max(60, totalSeconds - remainingSeconds)
            let pctPerSecond = usedPct / elapsedSeconds
            let secsUntilEmpty = pctPerSecond > 0 ? (leftPercent / pctPerSecond) : remainingSeconds
            let runsOutStr = Self.formatDuration(secsUntilEmpty)
            if compact {
                return "\(abs(d))% deficit · Runs out in \(runsOutStr)"
            }
            return "\(abs(d))% in deficit · Runs out in \(runsOutStr)"
        } else if d > 3 {
            let headroom = burnRatio > 0.05 ? min(9.9, 1.0 / burnRatio) : 9.9
            let headStr = headroom >= 1.15 && headroom < 9.5 ? String(format: " · %.1f× headroom", headroom) : ""
            if compact {
                return "\(d)% reserve · Lasts until reset"
            }
            return "\(d)% in reserve · Lasts until reset\(headStr)"
        } else {
            return compact ? "On pace · Lasts until reset" : "On pace · Lasts until reset"
        }
    }

    public func willRunOutBeforeReset(at now: Date = Date(), schedule: PaceScheduleMode = .calendar7) -> Bool {
        paceDelta(at: now, schedule: schedule) < -10 && leftPercent < 60
    }

    private static func formatDuration(_ seconds: TimeInterval) -> String {
        let clamped = max(60, seconds)
        let totalMinutes = Int(clamped / 60)
        let days = totalMinutes / 1440
        let hours = (totalMinutes % 1440) / 60
        let mins = totalMinutes % 60
        if days > 0 { return "\(days)d \(hours)h" }
        if hours > 0 { return "\(hours)h \(mins)m" }
        return "\(max(1, mins))m"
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
        let present = TrackedProvider.allCases.compactMap { prov -> ProviderQuota? in
            guard settings.isProviderEnabled(prov) else { return nil }
            return providers[prov]
        }
        if !present.isEmpty { return present }
        let anyPresent = TrackedProvider.allCases.compactMap { providers[$0] }
        return anyPresent.isEmpty ? TrackedProvider.primaryThree.map { Self.placeholderQuota(for: $0) } : anyPresent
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
