import AppIntents
import SwiftUI
import WidgetKit

// MARK: - Widget Configuration Intent (Provider Picker for #1, #2, #3, #8)

enum ProviderChoice: String, AppEnum, WidgetProviderChoice {
    case codex, claude, antigravity, gemini, copilot, cursor, windsurf, openrouter, custom

    static var typeDisplayRepresentation: TypeDisplayRepresentation { TypeDisplayRepresentation(name: "Provider") }

    static var caseDisplayRepresentations: [ProviderChoice: DisplayRepresentation] {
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

struct CustomProviderEntity: AppEntity, WidgetCustomProviderEntityProtocol {
    static var defaultQuery: CustomProviderEntityQuery { CustomProviderEntityQuery() }

    let id: String
    let name: String

    init(provider: TrackedProvider) {
        self.id = provider.rawValue
        self.name = provider.displayName
    }
}

struct CustomProviderEntityQuery: EntityQuery {
    func entities(for identifiers: [CustomProviderEntity.ID]) async throws -> [CustomProviderEntity] {
        let snapshot = SnapshotStore.loadSnapshot()
        return identifiers.compactMap { id in
            if let provider = snapshot?.availableProviders.first(where: { $0.rawValue == id }) {
                return CustomProviderEntity(provider: provider)
            }
            if let provider = TrackedProvider(rawValue: id), !provider.isBuiltIn {
                return CustomProviderEntity(provider: provider)
            }
            return nil
        }
    }

    func suggestedEntities() async throws -> [CustomProviderEntity] {
        let snapshot = SnapshotStore.loadSnapshot()
        return (snapshot?.customProviders.compactMap { TrackedProvider(definition: $0) } ?? [])
            .map(CustomProviderEntity.init(provider:))
    }

    func defaultResult() async -> CustomProviderEntity? { nil }
}

enum TimeFormatChoice: String, AppEnum, WidgetTimeFormatChoice {
    case appDefault, h24, h12

    static var typeDisplayRepresentation: TypeDisplayRepresentation { TypeDisplayRepresentation(name: "Time Format") }

    static var caseDisplayRepresentations: [TimeFormatChoice: DisplayRepresentation] {
        [
            .appDefault: DisplayRepresentation(title: "App Default"),
            .h24: DisplayRepresentation(title: "24-hour (15:02)"),
            .h12: DisplayRepresentation(title: "12-hour (3:02pm)"),
        ]
    }
}

struct WidgetAccountEntity: AppEntity, WidgetAccountEntityProtocol {
    static var defaultQuery = WidgetAccountQuery()

    let id: String
    let title: String
}

struct SelectProviderIntent: WidgetConfigurationIntent, SingleProviderWidgetIntent {
    static var title: LocalizedStringResource { "Widget Settings" }
    static var description: IntentDescription { "Choose provider and time format." }

    @Parameter(title: "Provider", default: .codex)
    var provider: ProviderChoice

    @Parameter(title: "Account")
    var account: WidgetAccountEntity?

    @Parameter(title: "Custom Provider")
    var customProvider: CustomProviderEntity?

    @Parameter(title: "Time Format", default: .appDefault)
    var timeFormat: TimeFormatChoice
}

struct AllProvidersConfigIntent: WidgetConfigurationIntent, AllProvidersWidgetIntent {
    static var title: LocalizedStringResource { "Widget Settings" }
    static var description: IntentDescription { "Choose 12-hour or 24-hour reset times." }

    @Parameter(title: "Time Format", default: .appDefault)
    var timeFormat: TimeFormatChoice
}

// MARK: - 6 Widgets (#1, #2, #3, #8, #9, #10)

struct PaceTickBarsWidget: Widget {
    let kind = "AgentPace.PaceTickBars"

    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: kind, intent: SelectProviderIntent.self, provider: SingleProviderTimelineProvider<SelectProviderIntent>()) { entry in
            quotaWidgetContent(entry.quota) { quota in
                PaceTickBarsWidgetView(quota: quota, now: entry.date, settings: entry.settings)
            }
            .containerBackground(.fill.tertiary, for: .widget)
        }
        .configurationDisplayName("01 · Pace-Tick Bars")
        .description("Remaining %, pace-target tick, and reset time for one provider.")
        .supportedFamilies([.systemMedium])
        .contentMarginsDisabled()
    }
}

struct DualSplitTilesWidget: Widget {
    let kind = "AgentPace.DualSplitTiles"

    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: kind, intent: SelectProviderIntent.self, provider: SingleProviderTimelineProvider<SelectProviderIntent>()) { entry in
            quotaWidgetContent(entry.quota) { quota in
                DualSplitTilesWidgetView(quota: quota, now: entry.date, settings: entry.settings)
            }
            .containerBackground(.fill.tertiary, for: .widget)
        }
        .configurationDisplayName("02 · Monochrome Split")
        .description("Two-column monochrome layout with session and weekly percentages and reset times.")
        .supportedFamilies([.systemMedium])
        .contentMarginsDisabled()
    }
}

struct NativeTwinRingsWidget: Widget {
    let kind = "AgentPace.NativeTwinRings"

    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: kind, intent: SelectProviderIntent.self, provider: SingleProviderTimelineProvider<SelectProviderIntent>()) { entry in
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

struct CountdownTimelineWidget: Widget {
    let kind = "AgentPace.CountdownTimeline"

    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: kind, intent: SelectProviderIntent.self, provider: SingleProviderTimelineProvider<SelectProviderIntent>()) { entry in
            quotaWidgetContent(entry.quota) { quota in
                CountdownTimelineWidgetView(quota: quota, now: entry.date, settings: entry.settings)
            }
            .containerBackground(.fill.tertiary, for: .widget)
        }
        .configurationDisplayName("08 · Countdown Timeline")
        .description("Shows reset countdowns first, along with remaining quota and pace.")
        .supportedFamilies([.systemMedium])
        .contentMarginsDisabled()
    }
}

struct CompactAllWidget: Widget {
    let kind = "AgentPace.CompactAll"

    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: kind, intent: AllProvidersConfigIntent.self, provider: AllProvidersTimelineProvider<AllProvidersConfigIntent>()) { entry in
            CompactAllWidgetView(snapshot: entry.snapshot, now: entry.date)
                .containerBackground(.fill.tertiary, for: .widget)
        }
        .configurationDisplayName("09 · Raycast Matrix")
        .description("Compact rows for Codex, Claude, and Antigravity with percentages, reset times, and pace bars.")
        .supportedFamilies([.systemMedium])
        .contentMarginsDisabled()
    }
}

struct LargeAllWidget: Widget {
    let kind = "AgentPace.LargeAll"

    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: kind, intent: AllProvidersConfigIntent.self, provider: AllProvidersTimelineProvider<AllProvidersConfigIntent>()) { entry in
            LargeAllWidgetView(snapshot: entry.snapshot, now: entry.date)
                .containerBackground(.fill.tertiary, for: .widget)
        }
        .configurationDisplayName("10 · Raycast Matrix Large")
        .description("Large layout with session and weekly percentages, pace bars, and reset times for all 3 providers.")
        .supportedFamilies([.systemLarge])
        .contentMarginsDisabled()
    }
}

@main
struct AgentPaceWidgetBundle: WidgetBundle {
    var body: some Widget {
        PaceTickBarsWidget()
        DualSplitTilesWidget()
        NativeTwinRingsWidget()
        CountdownTimelineWidget()
        CompactAllWidget()
        LargeAllWidget()
    }
}
