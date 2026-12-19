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

// MARK: - Multiple Accounts per Provider

public struct ProviderAccount: Codable, Sendable, Equatable, Identifiable, Hashable {
    public let id: String
    public let provider: TrackedProvider
    public var label: String
    public var configDirectory: String?
    public var customDropInPath: String?

    public init(
        id: String? = nil,
        provider: TrackedProvider,
        label: String = "",
        configDirectory: String? = nil,
        customDropInPath: String? = nil
    ) {
        let trimmedID = id?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        self.id = trimmedID.isEmpty ? Self.makeID(for: provider) : trimmedID
        self.provider = provider
        self.label = Self.sanitizedLabel(label, provider: provider, isDefault: self.id == provider.rawValue)
        self.configDirectory = Self.normalizedOptional(configDirectory)
        self.customDropInPath = Self.normalizedOptional(customDropInPath)
    }

    public static func makeID(for provider: TrackedProvider) -> String {
        "\(provider.rawValue)-\(UUID().uuidString.prefix(8).lowercased())"
    }

    public static func defaultAccount(for provider: TrackedProvider) -> ProviderAccount {
        ProviderAccount(id: provider.rawValue, provider: provider, label: provider.displayName)
    }

    public var isDefault: Bool { id == provider.rawValue }

    /// User-facing name for this account. The primary account keeps the provider name.
    public var displayName: String {
        isDefault ? provider.displayName : (label.isEmpty ? "\(provider.displayName) Account" : label)
    }

    /// Compact title used when several accounts share a provider (e.g. "Codex · Work").
    public var accountDisplayTitle: String {
        isDefault ? provider.displayName : "\(provider.displayName) · \(displayName)"
    }

    /// Zero-credential JSON hook path for this account.
    public var dropInPath: String {
        if let custom = customDropInPath, !custom.isEmpty { return custom }
        if isDefault { return "~/.config/agentpace/providers/\(provider.rawValue).json" }
        return "~/.config/agentpace/providers/\(provider.rawValue)/\(id).json"
    }

    public var expandedDropInURL: URL {
        Self.expandTilde(dropInPath)
    }

    public var expandedConfigDirectoryURL: URL? {
        guard let configDirectory, !configDirectory.isEmpty else { return nil }
        return Self.expandTilde(configDirectory)
    }

    public static func expandTilde(_ path: String) -> URL {
        let trimmed = path.trimmingCharacters(in: .whitespacesAndNewlines)
        let home = URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true)
        if trimmed == "~" {
            return home
        }
        if trimmed.hasPrefix("~/") {
            return home.appendingPathComponent(String(trimmed.dropFirst(2)), isDirectory: true)
        }
        return URL(fileURLWithPath: trimmed, isDirectory: true)
    }

    private static func sanitizedLabel(_ raw: String, provider: TrackedProvider, isDefault: Bool) -> String {
        let scalars = raw.unicodeScalars.filter { scalar in
            scalar.value >= 0x20 && scalar.value != 0x7F && !(0x80...0x9F).contains(scalar.value)
        }
        let trimmed = String(String.UnicodeScalarView(scalars))
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return isDefault ? provider.displayName : "" }
        return String(trimmed.prefix(32))
    }

    private static func normalizedOptional(_ raw: String?) -> String? {
        guard let raw else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        return String(trimmed.prefix(512))
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let id = try c.decode(String.self, forKey: .id)
        let providerRaw = try c.decode(String.self, forKey: .provider)
        guard let provider = TrackedProvider(rawValue: providerRaw) else {
            throw DecodingError.dataCorruptedError(forKey: .provider, in: c, debugDescription: "Unknown provider")
        }
        let label = try c.decodeIfPresent(String.self, forKey: .label) ?? ""
        let config = try c.decodeIfPresent(String.self, forKey: .configDirectory)
        let dropIn = try c.decodeIfPresent(String.self, forKey: .customDropInPath)
        self.init(id: id, provider: provider, label: label, configDirectory: config, customDropInPath: dropIn)
    }
}

public enum ProviderAccountStore {
    public static let defaultsKey = "agentpace.accounts.v1"
    public static let maxAccountsPerProvider = 8

    public static func defaultAccounts() -> [ProviderAccount] {
        TrackedProvider.allCases.map { ProviderAccount.defaultAccount(for: $0) }
    }

    /// Loads configured accounts, always guaranteeing the primary account for every provider exists.
    public static func loadFromDefaults() -> [ProviderAccount] {
        var stored: [ProviderAccount] = []
        if let data = UserDefaults.standard.data(forKey: defaultsKey),
           let decoded = try? JSONDecoder().decode([ProviderAccount].self, from: data) {
            stored = decoded
        }
        var seenIDs = Set<String>()
        var result: [ProviderAccount] = []
        for account in stored {
            guard seenIDs.insert(account.id).inserted else { continue }
            if let existingDefaultIndex = result.firstIndex(where: { $0.provider == account.provider && $0.isDefault }) {
                // A non-default account collided with the canonical default ID; skip it.
                if account.isDefault { result[existingDefaultIndex] = account }
                continue
            }
            result.append(account)
        }
        for provider in TrackedProvider.allCases where !result.contains(where: { $0.provider == provider && $0.isDefault }) {
            result.insert(ProviderAccount.defaultAccount(for: provider), at: 0)
        }
        return sorted(result)
    }

    public static func saveToDefaults(_ accounts: [ProviderAccount]) {
        if let data = try? JSONEncoder().encode(sorted(accounts)) {
            UserDefaults.standard.set(data, forKey: defaultsKey)
        }
    }

    public static func accounts(for provider: TrackedProvider, in accounts: [ProviderAccount]) -> [ProviderAccount] {
        sorted(accounts.filter { $0.provider == provider })
    }

    public static func addAccount(
        for provider: TrackedProvider,
        label: String,
        configDirectory: String? = nil,
        customDropInPath: String? = nil,
        to existingAccounts: [ProviderAccount]
    ) -> (accounts: [ProviderAccount], account: ProviderAccount)? {
        guard accounts(for: provider, in: existingAccounts).count < maxAccountsPerProvider else { return nil }
        let account = ProviderAccount(
            id: ProviderAccount.makeID(for: provider),
            provider: provider,
            label: label,
            configDirectory: configDirectory,
            customDropInPath: customDropInPath
        )
        return (sorted(existingAccounts + [account]), account)
    }

    public static func removeAccount(id: String, from accounts: [ProviderAccount]) -> [ProviderAccount] {
        guard let target = accounts.first(where: { $0.id == id }), !target.isDefault else { return accounts }
        return accounts.filter { $0.id != id }
    }

    public static func sorted(_ accounts: [ProviderAccount]) -> [ProviderAccount] {
        let providerOrder = Dictionary(uniqueKeysWithValues: TrackedProvider.allCases.enumerated().map { ($1, $0) })
        return accounts.sorted { lhs, rhs in
            let lp = providerOrder[lhs.provider] ?? 0
            let rp = providerOrder[rhs.provider] ?? 0
            if lp != rp { return lp < rp }
            if lhs.isDefault != rhs.isDefault { return lhs.isDefault }
            let ll = lhs.displayName.localizedCaseInsensitiveCompare(rhs.displayName)
            if ll != .orderedSame { return ll == .orderedAscending }
            return lhs.id < rhs.id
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
        let validProviders = Set(TrackedProvider.allCases.map(\.rawValue))
        let rawDisabled = try c.decodeIfPresent([String].self, forKey: .disabledProviders) ?? []
        disabledProviders = Array(Set(rawDisabled.filter { validProviders.contains($0) })).sorted()
        let rawAccents = try c.decodeIfPresent([String: String].self, forKey: .customAccentHex) ?? [:]
        customAccentHex = rawAccents.reduce(into: [:]) { result, entry in
            guard validProviders.contains(entry.key),
                  entry.value.count <= 16,
                  Color(agentPaceHex: entry.value) != nil else { return }
            result[entry.key] = entry.value
        }
        warningThresholds = try c.decodeIfPresent(QuotaWarningThresholds.self, forKey: .warningThresholds) ?? QuotaWarningThresholds()
        let rawOverrides = try c.decodeIfPresent([String: ProviderWarningOverride].self, forKey: .providerWarningOverrides) ?? [:]
        providerWarningOverrides = rawOverrides.filter { validProviders.contains($0.key) }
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
    private let monthDayAndTime24: DateFormatter
    private let monthDayAndTime12: DateFormatter
    private let monthDayOnly: DateFormatter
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

        let mdt24 = DateFormatter(); mdt24.locale = locale12; mdt24.timeZone = .current; mdt24.dateFormat = "MMM d HH:mm"
        monthDayAndTime24 = mdt24

        let mdt12 = DateFormatter(); mdt12.locale = locale12; mdt12.timeZone = .current; mdt12.dateFormat = "MMM d h:mma"
        monthDayAndTime12 = mdt12

        let md = DateFormatter(); md.locale = locale12; md.timeZone = .current; md.dateFormat = "MMM d"
        monthDayOnly = md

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

    func formatMonthDayAndTime(_ date: Date, use24Hour: Bool) -> String {
        lock.lock(); defer { lock.unlock() }
        return use24Hour ? monthDayAndTime24.string(from: date) : monthDayAndTime12.string(from: date).lowercased()
    }

    func formatMonthDayOnly(_ date: Date) -> String {
        lock.lock(); defer { lock.unlock() }
        return monthDayOnly.string(from: date)
    }

    func formatClockWithSeconds(_ date: Date) -> String {
        lock.lock(); defer { lock.unlock() }
        return clockWithSeconds.string(from: date)
    }
}

public func formatClockSeconds(_ date: Date) -> String {
    CachedFormatters.shared.formatClockWithSeconds(date)
}

/// Thread-safe cached ISO-8601 parsing (avoids allocating formatters per provider refresh).
public func parseAgentPaceISO8601Date(_ string: String) -> Date? {
    guard string.utf8.count > 0, string.utf8.count <= 64 else { return nil }
    return CachedFormatters.shared.parseISO(string)
}

// MARK: - Quota & Pace Models

public struct QuotaWindowMetrics: Sendable, Equatable {
    public let label: String
    public let shortWindow: String
    public let leftPercent: Double        // 0...100
    public let timeLeftPercent: Double    // 0...100
    public let resetsAt: Date?
    public let windowMinutes: Int

    static func isValidEpoch(_ epoch: Double, at now: Date) -> Bool {
        let latest = min(Double(Int32.max), now.timeIntervalSince1970 + 5 * 366 * 86_400)
        return epoch.isFinite && epoch > 0 && epoch <= latest
    }

    static func hasValidTiming(windowMinutes: Int, resetEpoch: Double?, at now: Date) -> Bool {
        let maximumWindowMinutes = 366 * 24 * 60
        guard (1...maximumWindowMinutes).contains(windowMinutes) else { return false }
        return resetEpoch.map { isValidEpoch($0, at: now) } ?? true
    }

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
        self.leftPercent = leftPercent.isFinite ? max(0, min(100, leftPercent)) : 0
        self.timeLeftPercent = timeLeftPercent.isFinite ? max(0, min(100, timeLeftPercent)) : 0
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
        guard let resetsAt,
              Self.hasValidTiming(windowMinutes: windowMinutes, resetEpoch: resetsAt.timeIntervalSince1970, at: now) else {
            return timeLeftPercent
        }
        let totalSeconds = Double(max(1, windowMinutes)) * 60.0
        if schedule == .workdays5 && isWeeklyWindow {
            let windowStart = resetsAt.addingTimeInterval(-totalSeconds)
            let totalWork = Self.workdaySeconds(from: windowStart, to: resetsAt)
            guard totalWork > 60 else { return timeLeftPercent }
            let remWork = Self.workdaySeconds(from: now, to: resetsAt)
            return max(0, min(100, (remWork / totalWork) * 100.0))
        }
        let remaining = max(0, resetsAt.timeIntervalSince(now))
        return max(0, min(100, (remaining / totalSeconds) * 100.0))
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
        guard seconds.isFinite,
              let totalMinutes = Int(exactly: (max(60, seconds) / 60).rounded(.down)) else { return "—" }
        let days = totalMinutes / 1440
        let hours = (totalMinutes % 1440) / 60
        let mins = totalMinutes % 60
        if days > 0 { return "\(days)d \(hours)h" }
        if hours > 0 { return "\(hours)h \(mins)m" }
        return "\(max(1, mins))m"
    }

    public func countdownString(from now: Date) -> String {
        guard let resetsAt, Self.isValidEpoch(resetsAt.timeIntervalSince1970, at: now) else { return "—" }
        let seconds = resetsAt.timeIntervalSince(now)
        guard seconds.isFinite else { return "—" }
        if seconds <= 30 { return "Resetting" }
        return Self.formatDuration(seconds)
    }

    public func resetClockString(from now: Date, use24Hour: Bool = true) -> String {
        guard let resetsAt, Self.isValidEpoch(resetsAt.timeIntervalSince1970, at: now) else { return "—" }
        let delta = resetsAt.timeIntervalSince(now)
        if Calendar.current.isDate(resetsAt, inSameDayAs: now) || delta < 20 * 3600 {
            return CachedFormatters.shared.formatTimeOnly(resetsAt, use24Hour: use24Hour)
        } else if delta < 6 * 86_400 {
            return CachedFormatters.shared.formatDayAndTime(resetsAt, use24Hour: use24Hour)
        } else {
            return CachedFormatters.shared.formatMonthDayAndTime(resetsAt, use24Hour: use24Hour)
        }
    }

    public func resetShortDayOrTime(from now: Date, use24Hour: Bool = true) -> String {
        guard let resetsAt, Self.isValidEpoch(resetsAt.timeIntervalSince1970, at: now) else { return "—" }
        let delta = resetsAt.timeIntervalSince(now)
        if Calendar.current.isDate(resetsAt, inSameDayAs: now) || delta < 20 * 3600 {
            return CachedFormatters.shared.formatTimeOnly(resetsAt, use24Hour: use24Hour)
        } else if delta < 6 * 86_400 {
            return CachedFormatters.shared.formatDayOnly(resetsAt)
        } else {
            return CachedFormatters.shared.formatMonthDayOnly(resetsAt)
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
    public var id: String { accountID }
    public let provider: TrackedProvider
    public let accountID: String
    public let accountLabel: String?
    public let session: QuotaWindowMetrics
    public let weekly: QuotaWindowMetrics
    public let updatedAt: Date?

    public init(
        provider: TrackedProvider,
        accountID: String? = nil,
        accountLabel: String? = nil,
        session: QuotaWindowMetrics,
        weekly: QuotaWindowMetrics,
        updatedAt: Date?
    ) {
        self.provider = provider
        self.accountID = accountID ?? provider.rawValue
        let trimmedLabel = accountLabel?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.accountLabel = (trimmedLabel?.isEmpty ?? true) ? nil : trimmedLabel
        self.session = session
        self.weekly = weekly
        self.updatedAt = updatedAt
    }

    public var isDefaultAccount: Bool { accountID == provider.rawValue }

    /// Display title for this account ("Codex" for the primary account, "Codex · Work" for extras).
    public var displayTitle: String {
        if isDefaultAccount { return provider.displayName }
        let label = accountLabel ?? "Account"
        return "\(provider.displayName) · \(label)"
    }

    /// Short account badge text, nil for the primary account.
    public var accountBadgeLabel: String? {
        isDefaultAccount ? nil : (accountLabel ?? "Account")
    }

    func hasValidTiming(at now: Date) -> Bool {
        [session, weekly].allSatisfy { window in
            QuotaWindowMetrics.hasValidTiming(
                windowMinutes: window.windowMinutes,
                resetEpoch: window.resetsAt?.timeIntervalSince1970,
                at: now
            )
        } && (updatedAt.map { QuotaWindowMetrics.isValidEpoch($0.timeIntervalSince1970, at: now) } ?? true)
    }

    public func projected(at date: Date) -> ProviderQuota {
        ProviderQuota(
            provider: provider,
            accountID: accountID,
            accountLabel: accountLabel,
            session: session.projected(at: date),
            weekly: weekly.projected(at: date),
            updatedAt: updatedAt
        )
    }
}

public struct PaceSnapshot: Sendable, Equatable {
    public let generatedAt: Date?
    /// Keyed by opaque account ID. The primary account for a provider uses the provider raw value
    /// (e.g. "codex"), so snapshots saved before multi-account support decode unchanged.
    public let providers: [String: ProviderQuota]
    public let isLiveData: Bool
    public let settings: WidgetDisplaySettings

    public init(
        generatedAt: Date?,
        providers: [String: ProviderQuota],
        isLiveData: Bool = true,
        settings: WidgetDisplaySettings = WidgetDisplaySettings()
    ) {
        self.generatedAt = generatedAt
        self.providers = providers
        self.isLiveData = isLiveData
        self.settings = settings
    }

    public init(
        generatedAt: Date?,
        providerQuotas: [ProviderQuota],
        isLiveData: Bool = true,
        settings: WidgetDisplaySettings = WidgetDisplaySettings()
    ) {
        var map: [String: ProviderQuota] = [:]
        map.reserveCapacity(providerQuotas.count)
        for quota in providerQuotas {
            map[quota.accountID] = quota
        }
        self.init(generatedAt: generatedAt, providers: map, isLiveData: isLiveData, settings: settings)
    }

    public func withSettings(_ newSettings: WidgetDisplaySettings) -> PaceSnapshot {
        PaceSnapshot(generatedAt: generatedAt, providers: providers, isLiveData: isLiveData, settings: newSettings)
    }

    public func projected(at date: Date) -> PaceSnapshot {
        var projectedProviders: [String: ProviderQuota] = [:]
        projectedProviders.reserveCapacity(providers.count)
        for (key, value) in providers {
            projectedProviders[key] = value.projected(at: date)
        }
        return PaceSnapshot(generatedAt: generatedAt, providers: projectedProviders, isLiveData: isLiveData, settings: settings)
    }

    public static let unavailable = PaceSnapshot(generatedAt: nil, providers: [:], isLiveData: false)

    /// Returns the primary account for a provider, or a specific account when `accountID` is supplied.
    public func quota(for provider: TrackedProvider, accountID: String? = nil) -> ProviderQuota? {
        if let accountID, let exact = providers[accountID] { return exact }
        if let primary = providers[provider.rawValue] { return primary }
        return providers.values
            .filter { $0.provider == provider }
            .sorted { lhs, rhs in
                if lhs.isDefaultAccount != rhs.isDefaultAccount { return lhs.isDefaultAccount }
                return lhs.accountID < rhs.accountID
            }
            .first
    }

    public func quota(forAccountID accountID: String) -> ProviderQuota? {
        providers[accountID]
    }

    /// All accounts for a provider in deterministic order (primary first).
    public func quotas(for provider: TrackedProvider) -> [ProviderQuota] {
        providers.values
            .filter { $0.provider == provider }
            .sorted { lhs, rhs in
                if lhs.isDefaultAccount != rhs.isDefaultAccount { return lhs.isDefaultAccount }
                let comparison = lhs.displayTitle.localizedCaseInsensitiveCompare(rhs.displayTitle)
                if comparison != .orderedSame { return comparison == .orderedAscending }
                return lhs.accountID < rhs.accountID
            }
    }

    /// Shows every enabled provider account present in the snapshot, preserving provider order
    /// and keeping the primary account first within each provider.
    public var orderedProviders: [ProviderQuota] {
        var result: [ProviderQuota] = []
        for provider in TrackedProvider.allCases where settings.isProviderEnabled(provider) {
            result.append(contentsOf: quotas(for: provider))
        }
        return result
    }

    /// All accounts present in the snapshot regardless of enablement.
    public var allAccounts: [ProviderQuota] {
        var result: [ProviderQuota] = []
        for provider in TrackedProvider.allCases {
            result.append(contentsOf: quotas(for: provider))
        }
        return result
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
            return PaceSnapshot(
                generatedAt: now,
                providers: [
                    "codex": ProviderQuota(
                        provider: .codex,
                        session: QuotaWindowMetrics(label: "Session", shortWindow: "5h", leftPercent: 99, timeLeftPercent: 93, resetsAt: now.addingTimeInterval(4 * 3600 + 39 * 60), windowMinutes: 300),
                        weekly: QuotaWindowMetrics(label: "Weekly", shortWindow: "7d", leftPercent: 15, timeLeftPercent: 61, resetsAt: now.addingTimeInterval(4 * 86400 + 7 * 3600), windowMinutes: 10080),
                        updatedAt: now
                    ),
                    "claude": ProviderQuota(
                        provider: .claude,
                        session: QuotaWindowMetrics(label: "Session", shortWindow: "5h", leftPercent: 99, timeLeftPercent: 89, resetsAt: now.addingTimeInterval(4 * 3600 + 26 * 60), windowMinutes: 300),
                        weekly: QuotaWindowMetrics(label: "Weekly", shortWindow: "7d", leftPercent: 1, timeLeftPercent: 40, resetsAt: now.addingTimeInterval(2 * 86400 + 19 * 3600), windowMinutes: 10080),
                        updatedAt: now
                    ),
                    "antigravity": ProviderQuota(
                        provider: .antigravity,
                        session: QuotaWindowMetrics(label: "Session", shortWindow: "5h", leftPercent: 92, timeLeftPercent: 90, resetsAt: now.addingTimeInterval(4 * 3600 + 29 * 60), windowMinutes: 300),
                        weekly: QuotaWindowMetrics(label: "Weekly", shortWindow: "7d", leftPercent: 86, timeLeftPercent: 83, resetsAt: now.addingTimeInterval(5 * 86400 + 20 * 3600), windowMinutes: 10080),
                        updatedAt: now
                    ),
                ],
                isLiveData: false
            )
        case .burningHot:
            return PaceSnapshot(
                generatedAt: now,
                providers: [
                    "codex": ProviderQuota(
                        provider: .codex,
                        session: QuotaWindowMetrics(label: "Session", shortWindow: "5h", leftPercent: 22, timeLeftPercent: 58, resetsAt: now.addingTimeInterval(2 * 3600 + 54 * 60), windowMinutes: 300),
                        weekly: QuotaWindowMetrics(label: "Weekly", shortWindow: "7d", leftPercent: 8, timeLeftPercent: 51, resetsAt: now.addingTimeInterval(3 * 86400 + 14 * 3600), windowMinutes: 10080),
                        updatedAt: now
                    ),
                    "claude": ProviderQuota(
                        provider: .claude,
                        session: QuotaWindowMetrics(label: "Session", shortWindow: "5h", leftPercent: 14, timeLeftPercent: 46, resetsAt: now.addingTimeInterval(2 * 3600 + 18 * 60), windowMinutes: 300),
                        weekly: QuotaWindowMetrics(label: "Weekly", shortWindow: "7d", leftPercent: 3, timeLeftPercent: 38, resetsAt: now.addingTimeInterval(2 * 86400 + 15 * 3600), windowMinutes: 10080),
                        updatedAt: now
                    ),
                    "antigravity": ProviderQuota(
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
                    "codex": ProviderQuota(
                        provider: .codex,
                        session: QuotaWindowMetrics(label: "Session", shortWindow: "5h", leftPercent: 100, timeLeftPercent: 98, resetsAt: now.addingTimeInterval(4 * 3600 + 54 * 60), windowMinutes: 300),
                        weekly: QuotaWindowMetrics(label: "Weekly", shortWindow: "7d", leftPercent: 94, timeLeftPercent: 86, resetsAt: now.addingTimeInterval(6 * 86400 + 1 * 3600), windowMinutes: 10080),
                        updatedAt: now
                    ),
                    "claude": ProviderQuota(
                        provider: .claude,
                        session: QuotaWindowMetrics(label: "Session", shortWindow: "5h", leftPercent: 97, timeLeftPercent: 88, resetsAt: now.addingTimeInterval(4 * 3600 + 24 * 60), windowMinutes: 300),
                        weekly: QuotaWindowMetrics(label: "Weekly", shortWindow: "7d", leftPercent: 88, timeLeftPercent: 82, resetsAt: now.addingTimeInterval(5 * 86400 + 18 * 3600), windowMinutes: 10080),
                        updatedAt: now
                    ),
                    "antigravity": ProviderQuota(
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
}
