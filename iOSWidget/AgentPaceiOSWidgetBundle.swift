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

struct SelectIOSProviderIntent: WidgetConfigurationIntent {
    static var title: LocalizedStringResource { "Select Provider" }
    static var description: IntentDescription { "Choose which AI provider quota to display." }

    @Parameter(title: "Provider", default: .codex)
    var provider: IOSProviderChoice
}

struct IOSSingleEntry: TimelineEntry {
    let date: Date
    let quota: ProviderQuota
    let settings: WidgetDisplaySettings
}

struct IOSAllEntry: TimelineEntry {
    let date: Date
    let snapshot: PaceSnapshot
}

struct IOSSingleTimelineProvider: AppIntentTimelineProvider {
    func placeholder(in context: Context) -> IOSSingleEntry {
        let now = Date()
        return IOSSingleEntry(date: now, quota: PaceSnapshot.placeholderQuota(for: .codex, now: now), settings: WidgetDisplaySettings())
    }

    func snapshot(for configuration: SelectIOSProviderIntent, in context: Context) async -> IOSSingleEntry {
        let now = Date()
        let snap = SnapshotStore.loadSnapshot(now: now) ?? PaceSnapshot.placeholder(now: now)
        return IOSSingleEntry(date: now, quota: snap.quota(for: configuration.provider.tracked), settings: snap.settings)
    }

    func timeline(for configuration: SelectIOSProviderIntent, in context: Context) async -> Timeline<IOSSingleEntry> {
        let now = Date()
        let baseSnap = SnapshotStore.loadSnapshot(now: now) ?? PaceSnapshot.placeholder(now: now)
        let baseQuota = baseSnap.quota(for: configuration.provider.tracked)
        let entries = (0..<15).map { step -> IOSSingleEntry in
            let d = now.addingTimeInterval(Double(step) * 120)
            return IOSSingleEntry(date: d, quota: step == 0 ? baseQuota : baseQuota.projected(at: d), settings: baseSnap.settings)
        }
        return Timeline(entries: entries, policy: .after(now.addingTimeInterval(15 * 60)))
    }
}

struct IOSAllTimelineProvider: TimelineProvider {
    func placeholder(in context: Context) -> IOSAllEntry {
        let now = Date()
        return IOSAllEntry(date: now, snapshot: PaceSnapshot.placeholder(now: now))
    }

    func getSnapshot(in context: Context, completion: @escaping (IOSAllEntry) -> Void) {
        let now = Date()
        completion(IOSAllEntry(date: now, snapshot: SnapshotStore.loadSnapshot(now: now) ?? PaceSnapshot.placeholder(now: now)))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<IOSAllEntry>) -> Void) {
        let now = Date()
        let baseSnap = SnapshotStore.loadSnapshot(now: now) ?? PaceSnapshot.placeholder(now: now)
        let entries = (0..<15).map { step -> IOSAllEntry in
            let d = now.addingTimeInterval(Double(step) * 120)
            return IOSAllEntry(date: d, snapshot: step == 0 ? baseSnap : baseSnap.projected(at: d))
        }
        completion(Timeline(entries: entries, policy: .after(now.addingTimeInterval(15 * 60))))
    }
}

// MARK: - 6 Home Screen Widgets + 2 Lock Screen Widgets

struct IOSPaceTickBarsWidget: Widget {
    let kind = "AgentPace.iOS.PaceTickBars"
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: kind, intent: SelectIOSProviderIntent.self, provider: IOSSingleTimelineProvider()) { entry in
            PaceTickBarsWidgetView(quota: entry.quota, now: entry.date, settings: entry.settings)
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
            DualSplitTilesWidgetView(quota: entry.quota, now: entry.date, settings: entry.settings)
                .containerBackground(.fill.tertiary, for: .widget)
        }
        .configurationDisplayName("02 · Dual Split Tiles")
        .description("Side-by-side Session & Weekly hero numerals.")
        .supportedFamilies([.systemMedium])
        .contentMarginsDisabled()
    }
}

struct IOSNativeTwinRingsWidget: Widget {
    let kind = "AgentPace.iOS.NativeTwinRings"
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: kind, intent: SelectIOSProviderIntent.self, provider: IOSSingleTimelineProvider()) { entry in
            NativeTwinRingsWidgetView(quota: entry.quota, now: entry.date, settings: entry.settings)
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
            CountdownTimelineWidgetView(quota: entry.quota, now: entry.date, settings: entry.settings)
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
        StaticConfiguration(kind: kind, provider: IOSAllTimelineProvider()) { entry in
            CompactAllWidgetView(snapshot: entry.snapshot, now: entry.date)
                .containerBackground(.fill.tertiary, for: .widget)
        }
        .configurationDisplayName("09 · 3-in-1 Compact Stack")
        .description("Codex, Claude, and Antigravity in one Medium widget.")
        .supportedFamilies([.systemMedium])
        .contentMarginsDisabled()
    }
}

struct IOSLargeAllWidget: Widget {
    let kind = "AgentPace.iOS.LargeAll"
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: IOSAllTimelineProvider()) { entry in
            LargeAllWidgetView(snapshot: entry.snapshot, now: entry.date)
                .containerBackground(.fill.tertiary, for: .widget)
        }
        .configurationDisplayName("10 · All-in-One Overview")
        .description("Full Session & Weekly quotas and pace for all 3 providers.")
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
        switch family {
        case .accessoryCircular:
            LockScreenCircularWidgetView(quota: entry.quota, settings: entry.settings)
        default:
            LockScreenRectangularWidgetView(quota: entry.quota, now: entry.date, settings: entry.settings)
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
