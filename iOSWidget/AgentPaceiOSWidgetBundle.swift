import AppIntents
import SwiftUI
import WidgetKit

// MARK: - iOS Widget Configuration Intent

enum IOSProviderChoice: String, AppEnum {
    case codex
    case claude
    case antigravity
    case gemini
    case copilot
    case cursor
    case windsurf
    case openrouter

    static var typeDisplayRepresentation: TypeDisplayRepresentation {
        TypeDisplayRepresentation(name: "Provider")
    }

    static var caseDisplayRepresentations: [IOSProviderChoice: DisplayRepresentation] {
        [
            .codex: DisplayRepresentation(title: "Codex"),
            .claude: DisplayRepresentation(title: "Claude"),
            .antigravity: DisplayRepresentation(title: "Antigravity"),
            .gemini: DisplayRepresentation(title: "Gemini"),
            .copilot: DisplayRepresentation(title: "GitHub Copilot"),
            .cursor: DisplayRepresentation(title: "Cursor"),
            .windsurf: DisplayRepresentation(title: "Windsurf"),
            .openrouter: DisplayRepresentation(title: "OpenRouter"),
        ]
    }

    var tracked: TrackedProvider {
        TrackedProvider(rawValue: rawValue) ?? .codex
    }
}

enum IOSTimeFormatChoice: String, AppEnum {
    case appDefault
    case h24
    case h12

    static var typeDisplayRepresentation: TypeDisplayRepresentation {
        TypeDisplayRepresentation(name: "Time Format")
    }

    static var caseDisplayRepresentations: [IOSTimeFormatChoice: DisplayRepresentation] {
        [
            .appDefault: DisplayRepresentation(title: "App Default"),
            .h24: DisplayRepresentation(title: "24-hour (15:02)"),
            .h12: DisplayRepresentation(title: "12-hour (3:02pm)"),
        ]
    }

    func apply(to settings: WidgetDisplaySettings) -> WidgetDisplaySettings {
        var copy = settings
        switch self {
        case .appDefault: break
        case .h24: copy.use24HourClock = true
        case .h12: copy.use24HourClock = false
        }
        return copy
    }
}

struct IOSWidgetAccountEntity: AppEntity, Identifiable {
    static var typeDisplayRepresentation: TypeDisplayRepresentation {
        TypeDisplayRepresentation(name: "Account")
    }
    static var defaultQuery = IOSWidgetAccountQuery()

    let id: String
    let title: String

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: "\(title)")
    }
}

struct IOSWidgetAccountQuery: EntityQuery {
    func entities(for identifiers: [String]) async throws -> [IOSWidgetAccountEntity] {
        guard let snap = SnapshotStore.loadSnapshot() else { return [] }
        return identifiers.compactMap { id in
            guard let quota = snap.quota(forAccountID: id) else { return nil }
            return IOSWidgetAccountEntity(id: quota.accountID, title: quota.displayTitle)
        }
    }

    func suggestedEntities() async throws -> [IOSWidgetAccountEntity] {
        guard let snap = SnapshotStore.loadSnapshot() else { return [] }
        return snap.allAccounts.map { IOSWidgetAccountEntity(id: $0.accountID, title: $0.displayTitle) }
    }

    func defaultResult() async -> IOSWidgetAccountEntity? {
        guard let snap = SnapshotStore.loadSnapshot(),
              let quota = snap.quota(for: .codex) else { return nil }
        return IOSWidgetAccountEntity(id: quota.accountID, title: quota.displayTitle)
    }
}

struct SelectIOSProviderIntent: WidgetConfigurationIntent {
    static var title: LocalizedStringResource { "Widget Settings" }
    static var description: IntentDescription { "Choose provider and time format." }

    @Parameter(title: "Provider", default: .codex)
    var provider: IOSProviderChoice

    @Parameter(title: "Account")
    var account: IOSWidgetAccountEntity?

    @Parameter(title: "Time Format", default: .appDefault)
    var timeFormat: IOSTimeFormatChoice
}

struct IOSAllProvidersConfigIntent: WidgetConfigurationIntent {
    static var title: LocalizedStringResource { "Widget Settings" }
    static var description: IntentDescription { "Choose 12-hour or 24-hour reset times." }

    @Parameter(title: "Time Format", default: .appDefault)
    var timeFormat: IOSTimeFormatChoice
}

struct IOSSingleEntry: TimelineEntry {
    let date: Date
    let quota: ProviderQuota?
    let settings: WidgetDisplaySettings
}

struct IOSAllEntry: TimelineEntry {
    let date: Date
    let snapshot: PaceSnapshot
}

struct IOSSingleTimelineProvider: AppIntentTimelineProvider {
    func placeholder(in context: Context) -> IOSSingleEntry {
        let now = Date()
        return IOSSingleEntry(date: now, quota: nil, settings: WidgetDisplaySettings())
    }

    private func resolveQuota(for configuration: SelectIOSProviderIntent, in snap: PaceSnapshot) -> ProviderQuota? {
        if let account = configuration.account, let exact = snap.quota(forAccountID: account.id) {
            return exact
        }
        return snap.quota(for: configuration.provider.tracked)
    }

    func snapshot(for configuration: SelectIOSProviderIntent, in context: Context) async -> IOSSingleEntry {
        let now = Date()
        let snap = SnapshotStore.loadSnapshot(now: now) ?? .unavailable
        let settings = configuration.timeFormat.apply(to: snap.settings)
        return IOSSingleEntry(date: now, quota: resolveQuota(for: configuration, in: snap), settings: settings)
    }

    func timeline(for configuration: SelectIOSProviderIntent, in context: Context) async -> Timeline<IOSSingleEntry> {
        let now = Date()
        let baseSnap = SnapshotStore.loadSnapshot(now: now) ?? .unavailable
        let baseQuota = resolveQuota(for: configuration, in: baseSnap)
        let settings = configuration.timeFormat.apply(to: baseSnap.settings)
        let entries = (0..<15).map { step -> IOSSingleEntry in
            let d = now.addingTimeInterval(Double(step) * 120)
            return IOSSingleEntry(date: d, quota: step == 0 ? baseQuota : baseQuota?.projected(at: d), settings: settings)
        }
        return Timeline(entries: entries, policy: .after(now.addingTimeInterval(15 * 60)))
    }
}

struct IOSAllTimelineProvider: AppIntentTimelineProvider {
    func placeholder(in context: Context) -> IOSAllEntry {
        let now = Date()
        return IOSAllEntry(date: now, snapshot: .unavailable)
    }

    func snapshot(for configuration: IOSAllProvidersConfigIntent, in context: Context) async -> IOSAllEntry {
        let now = Date()
        let snap = SnapshotStore.loadSnapshot(now: now) ?? .unavailable
        return IOSAllEntry(date: now, snapshot: snap.withSettings(configuration.timeFormat.apply(to: snap.settings)))
    }

    func timeline(for configuration: IOSAllProvidersConfigIntent, in context: Context) async -> Timeline<IOSAllEntry> {
        let now = Date()
        let rawSnap = SnapshotStore.loadSnapshot(now: now) ?? .unavailable
        let baseSnap = rawSnap.withSettings(configuration.timeFormat.apply(to: rawSnap.settings))
        let entries = (0..<15).map { step -> IOSAllEntry in
            let d = now.addingTimeInterval(Double(step) * 120)
            return IOSAllEntry(date: d, snapshot: step == 0 ? baseSnap : baseSnap.projected(at: d))
        }
        return Timeline(entries: entries, policy: .after(now.addingTimeInterval(15 * 60)))
    }
}

// MARK: - 6 Home Screen Widgets + 2 Lock Screen Widgets

struct IOSPaceTickBarsWidget: Widget {
    let kind = "AgentPace.iOS.PaceTickBars"
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: kind, intent: SelectIOSProviderIntent.self, provider: IOSSingleTimelineProvider()) { entry in
            quotaWidgetContent(entry.quota) { quota in
                PaceTickBarsWidgetView(quota: quota, now: entry.date, settings: entry.settings)
            }
            .containerBackground(.fill.tertiary, for: .widget)
        }
        .configurationDisplayName("01 · Pace-Tick Bars")
        .description("Remaining %, even-pace tick, and reset countdown.")
        .supportedFamilies([.systemMedium])
        .contentMarginsDisabled()
    }
}

struct IOSDualSplitTilesWidget: Widget {
    let kind = "AgentPace.iOS.DualSplitTiles"
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: kind, intent: SelectIOSProviderIntent.self, provider: IOSSingleTimelineProvider()) { entry in
            quotaWidgetContent(entry.quota) { quota in
                DualSplitTilesWidgetView(quota: quota, now: entry.date, settings: entry.settings)
            }
            .containerBackground(.fill.tertiary, for: .widget)
        }
        .configurationDisplayName("02 · Monochrome Split")
        .description("Editorial monochrome Session & Weekly hero numerals with calm reset schedule.")
        .supportedFamilies([.systemMedium])
        .contentMarginsDisabled()
    }
}

struct IOSNativeTwinRingsWidget: Widget {
    let kind = "AgentPace.iOS.NativeTwinRings"
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: kind, intent: SelectIOSProviderIntent.self, provider: IOSSingleTimelineProvider()) { entry in
            quotaWidgetContent(entry.quota) { quota in
                NativeTwinRingsWidgetView(quota: quota, now: entry.date, settings: entry.settings)
            }
            .containerBackground(.fill.tertiary, for: .widget)
        }
        .configurationDisplayName("03 · Native Twin Rings")
        .description("Circular gauges with an even-pace dot on each ring.")
        .supportedFamilies([.systemMedium])
        .contentMarginsDisabled()
    }
}

struct IOSCountdownTimelineWidget: Widget {
    let kind = "AgentPace.iOS.CountdownTimeline"
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: kind, intent: SelectIOSProviderIntent.self, provider: IOSSingleTimelineProvider()) { entry in
            quotaWidgetContent(entry.quota) { quota in
                CountdownTimelineWidgetView(quota: quota, now: entry.date, settings: entry.settings)
            }
            .containerBackground(.fill.tertiary, for: .widget)
        }
        .configurationDisplayName("08 · Countdown Timeline")
        .description("Reset schedule first, paired with quota & pace.")
        .supportedFamilies([.systemMedium])
        .contentMarginsDisabled()
    }
}

struct IOSCompactAllWidget: Widget {
    let kind = "AgentPace.iOS.CompactAll"
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: kind, intent: IOSAllProvidersConfigIntent.self, provider: IOSAllTimelineProvider()) { entry in
            CompactAllWidgetView(snapshot: entry.snapshot, now: entry.date)
                .containerBackground(.fill.tertiary, for: .widget)
        }
        .configurationDisplayName("09 · Raycast Matrix")
        .description("Command-palette dense rows for Codex, Claude, and Antigravity in one Medium widget.")
        .supportedFamilies([.systemMedium])
        .contentMarginsDisabled()
    }
}

struct IOSLargeAllWidget: Widget {
    let kind = "AgentPace.iOS.LargeAll"
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: kind, intent: IOSAllProvidersConfigIntent.self, provider: IOSAllTimelineProvider()) { entry in
            LargeAllWidgetView(snapshot: entry.snapshot, now: entry.date)
                .containerBackground(.fill.tertiary, for: .widget)
        }
        .configurationDisplayName("10 · Raycast Matrix Large")
        .description("Full Session & Weekly monochrome numerals, surgical pace bars, and resets for all 3 providers.")
        .supportedFamilies([.systemLarge])
        .contentMarginsDisabled()
    }
}

struct IOSLockScreenWidget: Widget {
    let kind = "AgentPace.iOS.LockScreen"
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: kind, intent: SelectIOSProviderIntent.self, provider: IOSSingleTimelineProvider()) { entry in
            LockScreenEntryView(entry: entry)
                .containerBackground(.clear, for: .widget)
        }
        .configurationDisplayName("Lock Screen Pace")
        .description("At-a-glance session & weekly pace right on your iPhone Lock Screen.")
        .supportedFamilies([.accessoryRectangular, .accessoryCircular])
    }
}

private struct LockScreenEntryView: View {
    let entry: IOSSingleEntry
    @Environment(\.widgetFamily) private var family

    var body: some View {
        quotaWidgetContent(entry.quota) { quota in
            switch family {
            case .accessoryCircular:
                LockScreenCircularWidgetView(quota: quota, settings: entry.settings)
            default:
                LockScreenRectangularWidgetView(quota: quota, now: entry.date, settings: entry.settings)
            }
        }
    }
}

@main
struct AgentPaceiOSWidgetBundle: WidgetBundle {
    var body: some Widget {
        IOSPaceTickBarsWidget()
        IOSDualSplitTilesWidget()
        IOSNativeTwinRingsWidget()
        IOSCountdownTimelineWidget()
        IOSCompactAllWidget()
        IOSLargeAllWidget()
        IOSLockScreenWidget()
    }
}
