import AppIntents
import SwiftUI
import WidgetKit

// MARK: - Widget Configuration Intent (Provider Picker for #1, #2, #3, #8)

enum ProviderChoice: String, AppEnum {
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
        ]
    }

    var tracked: TrackedProvider {
        TrackedProvider(rawValue: rawValue) ?? .codex
    }
}

struct SelectProviderIntent: WidgetConfigurationIntent {
    static var title: LocalizedStringResource { "Select Provider" }
    static var description: IntentDescription { "Choose which AI provider quota to display." }

    @Parameter(title: "Provider", default: .codex)
    var provider: ProviderChoice
}

// MARK: - Timeline Entries & Single-Read Projected Providers

struct SingleProviderEntry: TimelineEntry {
    let date: Date
    let provider: TrackedProvider
    let quota: ProviderQuota
    let settings: WidgetDisplaySettings
}

struct AllProvidersEntry: TimelineEntry {
    let date: Date
    let snapshot: PaceSnapshot
}

struct SingleProviderTimelineProvider: AppIntentTimelineProvider {
    func placeholder(in context: Context) -> SingleProviderEntry {
        let now = Date()
        return SingleProviderEntry(
            date: now,
            provider: .codex,
            quota: PaceSnapshot.placeholderQuota(for: .codex, now: now),
            settings: WidgetDisplaySettings()
        )
    }

    func snapshot(for configuration: SelectProviderIntent, in context: Context) async -> SingleProviderEntry {
        let now = Date()
        let tracked = configuration.provider.tracked
        let snap = SnapshotStore.loadSnapshot(now: now) ?? PaceSnapshot.placeholder(now: now)
        return SingleProviderEntry(date: now, provider: tracked, quota: snap.quota(for: tracked), settings: snap.settings)
    }

    func timeline(for configuration: SelectProviderIntent, in context: Context) async -> Timeline<SingleProviderEntry> {
        let now = Date()
        let tracked = configuration.provider.tracked
        let baseSnap = SnapshotStore.loadSnapshot(now: now) ?? PaceSnapshot.placeholder(now: now)
        let baseQuota = baseSnap.quota(for: tracked)

        var entries: [SingleProviderEntry] = []
        entries.reserveCapacity(15)
        for step in 0..<15 {
            let entryDate = now.addingTimeInterval(Double(step) * 120)
            let projected = (step == 0) ? baseQuota : baseQuota.projected(at: entryDate)
            entries.append(SingleProviderEntry(date: entryDate, provider: tracked, quota: projected, settings: baseSnap.settings))
        }

        return Timeline(entries: entries, policy: .after(now.addingTimeInterval(15 * 60)))
    }
}

struct AllProvidersTimelineProvider: TimelineProvider {
    func placeholder(in context: Context) -> AllProvidersEntry {
        let now = Date()
        return AllProvidersEntry(date: now, snapshot: PaceSnapshot.placeholder(now: now))
    }

    func getSnapshot(in context: Context, completion: @escaping (AllProvidersEntry) -> Void) {
        let now = Date()
        let snap = SnapshotStore.loadSnapshot(now: now) ?? PaceSnapshot.placeholder(now: now)
        completion(AllProvidersEntry(date: now, snapshot: snap))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<AllProvidersEntry>) -> Void) {
        let now = Date()
        let baseSnap = SnapshotStore.loadSnapshot(now: now) ?? PaceSnapshot.placeholder(now: now)

        var entries: [AllProvidersEntry] = []
        entries.reserveCapacity(15)
        for step in 0..<15 {
            let entryDate = now.addingTimeInterval(Double(step) * 120)
            let projected = (step == 0) ? baseSnap : baseSnap.projected(at: entryDate)
            entries.append(AllProvidersEntry(date: entryDate, snapshot: projected))
        }

        completion(Timeline(entries: entries, policy: .after(now.addingTimeInterval(15 * 60))))
    }
}

// MARK: - 6 Widgets (#1, #2, #3, #8, #9, #10)

struct PaceTickBarsWidget: Widget {
    let kind = "AgentPace.PaceTickBars"

    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: kind, intent: SelectProviderIntent.self, provider: SingleProviderTimelineProvider()) { entry in
            PaceTickBarsWidgetView(quota: entry.quota, now: entry.date, settings: entry.settings)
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
        AppIntentConfiguration(kind: kind, intent: SelectProviderIntent.self, provider: SingleProviderTimelineProvider()) { entry in
            DualSplitTilesWidgetView(quota: entry.quota, now: entry.date, settings: entry.settings)
                .containerBackground(.fill.tertiary, for: .widget)
        }
        .configurationDisplayName("02 · Dual Split Tiles")
        .description("Session and Weekly side-by-side with large scannable percentages.")
        .supportedFamilies([.systemMedium])
        .contentMarginsDisabled()
    }
}

struct NativeTwinRingsWidget: Widget {
    let kind = "AgentPace.NativeTwinRings"

    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: kind, intent: SelectProviderIntent.self, provider: SingleProviderTimelineProvider()) { entry in
            NativeTwinRingsWidgetView(quota: entry.quota, now: entry.date, settings: entry.settings)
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
        AppIntentConfiguration(kind: kind, intent: SelectProviderIntent.self, provider: SingleProviderTimelineProvider()) { entry in
            CountdownTimelineWidgetView(quota: entry.quota, now: entry.date, settings: entry.settings)
                .containerBackground(.fill.tertiary, for: .widget)
        }
        .configurationDisplayName("08 · Countdown Timeline")
        .description("Leads with when each window resets, paired with remaining % and pace.")
        .supportedFamilies([.systemMedium])
        .contentMarginsDisabled()
    }
}

struct CompactAllWidget: Widget {
    let kind = "AgentPace.CompactAll"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: AllProvidersTimelineProvider()) { entry in
            CompactAllWidgetView(snapshot: entry.snapshot, now: entry.date)
                .containerBackground(.fill.tertiary, for: .widget)
        }
        .configurationDisplayName("09 · 3-in-1 Compact Stack")
        .description("Codex, Claude, and Antigravity together in one medium widget.")
        .supportedFamilies([.systemMedium])
        .contentMarginsDisabled()
    }
}

struct LargeAllWidget: Widget {
    let kind = "AgentPace.LargeAll"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: AllProvidersTimelineProvider()) { entry in
            LargeAllWidgetView(snapshot: entry.snapshot, now: entry.date)
                .containerBackground(.fill.tertiary, for: .widget)
        }
        .configurationDisplayName("10 · All-in-One Overview")
        .description("Full Session & Weekly remaining, pace, and resets for all 3 providers.")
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
