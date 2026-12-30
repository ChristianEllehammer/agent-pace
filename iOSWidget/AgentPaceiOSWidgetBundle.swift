import AppIntents
import SwiftUI
import WidgetKit

// MARK: - iOS Widget Configuration Intent

enum IOSProviderChoice: String, AppEnum, WidgetProviderChoice {
    case codex, claude, antigravity, gemini, copilot, cursor, windsurf, openrouter, custom

    static var typeDisplayRepresentation: TypeDisplayRepresentation { TypeDisplayRepresentation(name: "Provider") }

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
            .custom: DisplayRepresentation(title: "Custom…"),
        ]
    }
}

struct IOSCustomProviderEntity: AppEntity, WidgetCustomProviderEntityProtocol {
    static var defaultQuery: IOSCustomProviderEntityQuery { IOSCustomProviderEntityQuery() }

    let id: String
    let name: String

    init(provider: TrackedProvider) {
        self.id = provider.rawValue
        self.name = provider.displayName
    }
}

struct IOSCustomProviderEntityQuery: EntityQuery {
    func entities(for identifiers: [IOSCustomProviderEntity.ID]) async throws -> [IOSCustomProviderEntity] {
        let snapshot = SnapshotStore.loadSnapshot()
        return identifiers.compactMap { id in
            if let provider = snapshot?.availableProviders.first(where: { $0.rawValue == id }) {
                return IOSCustomProviderEntity(provider: provider)
            }
            if let provider = TrackedProvider(rawValue: id), !provider.isBuiltIn {
                return IOSCustomProviderEntity(provider: provider)
            }
            return nil
        }
    }

    func suggestedEntities() async throws -> [IOSCustomProviderEntity] {
        let snapshot = SnapshotStore.loadSnapshot()
        return (snapshot?.customProviders.compactMap { TrackedProvider(definition: $0) } ?? [])
            .map(IOSCustomProviderEntity.init(provider:))
    }

    func defaultResult() async -> IOSCustomProviderEntity? { nil }
}

enum IOSTimeFormatChoice: String, AppEnum, WidgetTimeFormatChoice {
    case appDefault, h24, h12

    static var typeDisplayRepresentation: TypeDisplayRepresentation { TypeDisplayRepresentation(name: "Time Format") }

    static var caseDisplayRepresentations: [IOSTimeFormatChoice: DisplayRepresentation] {
        [
            .appDefault: DisplayRepresentation(title: "App Default"),
            .h24: DisplayRepresentation(title: "24-hour (15:02)"),
            .h12: DisplayRepresentation(title: "12-hour (3:02pm)"),
        ]
    }
}

struct IOSWidgetAccountEntity: AppEntity, WidgetAccountEntityProtocol {
    static var defaultQuery = IOSWidgetAccountQuery()

    let id: String
    let title: String
}

struct SelectIOSProviderIntent: WidgetConfigurationIntent, SingleProviderWidgetIntent {
    static var title: LocalizedStringResource { "Widget Settings" }
    static var description: IntentDescription { "Choose provider and time format." }

    @Parameter(title: "Provider", default: .codex)
    var provider: IOSProviderChoice

    @Parameter(title: "Account")
    var account: IOSWidgetAccountEntity?

    @Parameter(title: "Custom Provider")
    var customProvider: IOSCustomProviderEntity?

    @Parameter(title: "Time Format", default: .appDefault)
    var timeFormat: IOSTimeFormatChoice
}

struct IOSAllProvidersConfigIntent: WidgetConfigurationIntent, AllProvidersWidgetIntent {
    static var title: LocalizedStringResource { "Widget Settings" }
    static var description: IntentDescription { "Choose 12-hour or 24-hour reset times." }

    @Parameter(title: "Time Format", default: .appDefault)
    var timeFormat: IOSTimeFormatChoice
}

// MARK: - 6 Home Screen Widgets + 2 Lock Screen Widgets

struct IOSPaceTickBarsWidget: Widget {
    let kind = "AgentPace.iOS.PaceTickBars"
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: kind, intent: SelectIOSProviderIntent.self, provider: SingleProviderTimelineProvider<SelectIOSProviderIntent>()) { entry in
            quotaWidgetContent(entry.quota) { quota in
                PaceTickBarsWidgetView(quota: quota, now: entry.date, settings: entry.settings)
            }
            .containerBackground(.fill.tertiary, for: .widget)
        }
        .configurationDisplayName("01 · Pace-Tick Bars")
        .description("Remaining quota, reset times, and an even-use budget.")
        .supportedFamilies([.systemMedium])
        .contentMarginsDisabled()
    }
}

struct IOSDualSplitTilesWidget: Widget {
    let kind = "AgentPace.iOS.DualSplitTiles"
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: kind, intent: SelectIOSProviderIntent.self, provider: SingleProviderTimelineProvider<SelectIOSProviderIntent>()) { entry in
            quotaWidgetContent(entry.quota) { quota in
                DualSplitTilesWidgetView(quota: quota, now: entry.date, settings: entry.settings)
            }
            .containerBackground(.fill.tertiary, for: .widget)
        }
        .configurationDisplayName("02 · Monochrome Split")
        .description("Two-column monochrome quota and reset plan.")
        .supportedFamilies([.systemMedium])
        .contentMarginsDisabled()
    }
}

struct IOSNativeTwinRingsWidget: Widget {
    let kind = "AgentPace.iOS.NativeTwinRings"
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: kind, intent: SelectIOSProviderIntent.self, provider: SingleProviderTimelineProvider<SelectIOSProviderIntent>()) { entry in
            quotaWidgetContent(entry.quota) { quota in
                NativeTwinRingsWidgetView(quota: quota, now: entry.date, settings: entry.settings)
            }
            .containerBackground(.fill.tertiary, for: .widget)
        }
        .configurationDisplayName("03 · Native Twin Rings")
        .description("Circular quota gauges and the tighter limit’s budget.")
        .supportedFamilies([.systemMedium])
        .contentMarginsDisabled()
    }
}

struct IOSCountdownTimelineWidget: Widget {
    let kind = "AgentPace.iOS.CountdownTimeline"
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: kind, intent: SelectIOSProviderIntent.self, provider: SingleProviderTimelineProvider<SelectIOSProviderIntent>()) { entry in
            quotaWidgetContent(entry.quota) { quota in
                CountdownTimelineWidgetView(quota: quota, now: entry.date, settings: entry.settings)
            }
            .containerBackground(.fill.tertiary, for: .widget)
        }
        .configurationDisplayName("08 · Countdown Timeline")
        .description("Scheduled resets, remaining quota, and how much to budget until reset.")
        .supportedFamilies([.systemMedium])
        .contentMarginsDisabled()
    }
}

struct IOSCompactAllWidget: Widget {
    let kind = "AgentPace.iOS.CompactAll"
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: kind, intent: IOSAllProvidersConfigIntent.self, provider: AllProvidersTimelineProvider<IOSAllProvidersConfigIntent>()) { entry in
            CompactAllWidgetView(snapshot: entry.snapshot, now: entry.date)
                .containerBackground(.fill.tertiary, for: .widget)
        }
        .configurationDisplayName("09 · Raycast Matrix")
        .description("See up to four accounts with their limits, resets, and budgets.")
        .supportedFamilies([.systemMedium])
        .contentMarginsDisabled()
    }
}

struct IOSLargeAllWidget: Widget {
    let kind = "AgentPace.iOS.LargeAll"
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: kind, intent: IOSAllProvidersConfigIntent.self, provider: AllProvidersTimelineProvider<IOSAllProvidersConfigIntent>()) { entry in
            LargeAllWidgetView(snapshot: entry.snapshot, now: entry.date)
                .containerBackground(.fill.tertiary, for: .widget)
        }
        .configurationDisplayName("10 · Raycast Matrix Large")
        .description("See up to five accounts with their limits, resets, and budgets.")
        .supportedFamilies([.systemLarge])
        .contentMarginsDisabled()
    }
}

struct IOSLockScreenWidget: Widget {
    let kind = "AgentPace.iOS.LockScreen"
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: kind, intent: SelectIOSProviderIntent.self, provider: SingleProviderTimelineProvider<SelectIOSProviderIntent>()) { entry in
            LockScreenEntryView(entry: entry)
                .containerBackground(.clear, for: .widget)
        }
        .configurationDisplayName("Lock Screen Pace")
        .description("Quota and what to do before the next reset on your Lock Screen.")
        .supportedFamilies([.accessoryRectangular, .accessoryCircular])
    }
}

private struct LockScreenEntryView: View {
    let entry: SingleProviderEntry
    @Environment(\.widgetFamily) private var family

    var body: some View {
        quotaWidgetContent(entry.quota, compact: family == .accessoryCircular) { quota in
            switch family {
            case .accessoryCircular:
                LockScreenCircularWidgetView(quota: quota, now: entry.date, settings: entry.settings)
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
