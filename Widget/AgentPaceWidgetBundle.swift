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

enum TimeFormatChoice: String, AppEnum {
    case appDefault
    case h24
    case h12

    static var typeDisplayRepresentation: TypeDisplayRepresentation {
        TypeDisplayRepresentation(name: "Time Format")
    }

    static var caseDisplayRepresentations: [TimeFormatChoice: DisplayRepresentation] {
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

struct WidgetAccountEntity: AppEntity, Identifiable {
    static var typeDisplayRepresentation: TypeDisplayRepresentation {
        TypeDisplayRepresentation(name: "Account")
    }
    static var defaultQuery = WidgetAccountQuery()

    let id: String
    let title: String

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: "\(title)")
    }
}

struct WidgetAccountQuery: EntityQuery {
    func entities(for identifiers: [String]) async throws -> [WidgetAccountEntity] {
        guard let snap = SnapshotStore.loadSnapshot() else { return [] }
        return identifiers.compactMap { id in
            guard let quota = snap.quota(forAccountID: id) else { return nil }
            return WidgetAccountEntity(id: quota.accountID, title: quota.displayTitle)
        }
    }

    func suggestedEntities() async throws -> [WidgetAccountEntity] {
        guard let snap = SnapshotStore.loadSnapshot() else { return [] }
        return snap.allAccounts.map { WidgetAccountEntity(id: $0.accountID, title: $0.displayTitle) }
    }

    func defaultResult() async -> WidgetAccountEntity? {
        guard let snap = SnapshotStore.loadSnapshot(),
              let quota = snap.quota(for: .codex) else { return nil }
        return WidgetAccountEntity(id: quota.accountID, title: quota.displayTitle)
    }
}

struct SelectProviderIntent: WidgetConfigurationIntent {
    static var title: LocalizedStringResource { "Widget Settings" }
    static var description: IntentDescription { "Choose provider and time format." }

    @Parameter(title: "Provider", default: .codex)
    var provider: ProviderChoice

    @Parameter(title: "Account")
    var account: WidgetAccountEntity?

    @Parameter(title: "Time Format", default: .appDefault)
    var timeFormat: TimeFormatChoice
}

struct AllProvidersConfigIntent: WidgetConfigurationIntent {
    static var title: LocalizedStringResource { "Widget Settings" }
    static var description: IntentDescription { "Choose 12-hour or 24-hour reset times." }

    @Parameter(title: "Time Format", default: .appDefault)
    var timeFormat: TimeFormatChoice
}

// MARK: - Timeline Entries & Single-Read Projected Providers

struct SingleProviderEntry: TimelineEntry {
    let date: Date
    let provider: TrackedProvider
    let quota: ProviderQuota?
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
            quota: nil,
            settings: WidgetDisplaySettings()
        )
    }

    private func resolveQuota(for configuration: SelectProviderIntent, in snap: PaceSnapshot) -> ProviderQuota? {
        if let account = configuration.account, let exact = snap.quota(forAccountID: account.id) {
            return exact
        }
        return snap.quota(for: configuration.provider.tracked)
    }

    func snapshot(for configuration: SelectProviderIntent, in context: Context) async -> SingleProviderEntry {
        let now = Date()
        let snap = SnapshotStore.loadSnapshot(now: now) ?? .unavailable
        let quota = resolveQuota(for: configuration, in: snap)
        let tracked = quota?.provider ?? configuration.provider.tracked
        let settings = configuration.timeFormat.apply(to: snap.settings)
        return SingleProviderEntry(date: now, provider: tracked, quota: quota, settings: settings)
    }

    func timeline(for configuration: SelectProviderIntent, in context: Context) async -> Timeline<SingleProviderEntry> {
        let now = Date()
        let baseSnap = SnapshotStore.loadSnapshot(now: now) ?? .unavailable
        let baseQuota = resolveQuota(for: configuration, in: baseSnap)
        let tracked = baseQuota?.provider ?? configuration.provider.tracked
        let settings = configuration.timeFormat.apply(to: baseSnap.settings)

        var entries: [SingleProviderEntry] = []
        entries.reserveCapacity(15)
        for step in 0..<15 {
            let entryDate = now.addingTimeInterval(Double(step) * 120)
            let projected = (step == 0) ? baseQuota : baseQuota?.projected(at: entryDate)
            entries.append(SingleProviderEntry(date: entryDate, provider: tracked, quota: projected, settings: settings))
        }

        return Timeline(entries: entries, policy: .after(now.addingTimeInterval(15 * 60)))
    }
}

struct AllProvidersTimelineProvider: AppIntentTimelineProvider {
    func placeholder(in context: Context) -> AllProvidersEntry {
        let now = Date()
        return AllProvidersEntry(date: now, snapshot: .unavailable)
    }

    func snapshot(for configuration: AllProvidersConfigIntent, in context: Context) async -> AllProvidersEntry {
        let now = Date()
        let snap = SnapshotStore.loadSnapshot(now: now) ?? .unavailable
        return AllProvidersEntry(date: now, snapshot: snap.withSettings(configuration.timeFormat.apply(to: snap.settings)))
    }

    func timeline(for configuration: AllProvidersConfigIntent, in context: Context) async -> Timeline<AllProvidersEntry> {
        let now = Date()
        let rawSnap = SnapshotStore.loadSnapshot(now: now) ?? .unavailable
        let baseSnap = rawSnap.withSettings(configuration.timeFormat.apply(to: rawSnap.settings))

        var entries: [AllProvidersEntry] = []
        entries.reserveCapacity(15)
        for step in 0..<15 {
            let entryDate = now.addingTimeInterval(Double(step) * 120)
            let projected = (step == 0) ? baseSnap : baseSnap.projected(at: entryDate)
            entries.append(AllProvidersEntry(date: entryDate, snapshot: projected))
        }

        return Timeline(entries: entries, policy: .after(now.addingTimeInterval(15 * 60)))
    }
}

// MARK: - 6 Widgets (#1, #2, #3, #8, #9, #10)

struct PaceTickBarsWidget: Widget {
    let kind = "AgentPace.PaceTickBars"

    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: kind, intent: SelectProviderIntent.self, provider: SingleProviderTimelineProvider()) { entry in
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
        AppIntentConfiguration(kind: kind, intent: SelectProviderIntent.self, provider: SingleProviderTimelineProvider()) { entry in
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

struct NativeTwinRingsWidget: Widget {
    let kind = "AgentPace.NativeTwinRings"

    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: kind, intent: SelectProviderIntent.self, provider: SingleProviderTimelineProvider()) { entry in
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
        AppIntentConfiguration(kind: kind, intent: SelectProviderIntent.self, provider: SingleProviderTimelineProvider()) { entry in
            quotaWidgetContent(entry.quota) { quota in
                CountdownTimelineWidgetView(quota: quota, now: entry.date, settings: entry.settings)
            }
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
        AppIntentConfiguration(kind: kind, intent: AllProvidersConfigIntent.self, provider: AllProvidersTimelineProvider()) { entry in
            CompactAllWidgetView(snapshot: entry.snapshot, now: entry.date)
                .containerBackground(.fill.tertiary, for: .widget)
        }
        .configurationDisplayName("09 · Raycast Matrix")
        .description("Command-palette dense rows for Codex, Claude, and Antigravity with surgical pace bars.")
        .supportedFamilies([.systemMedium])
        .contentMarginsDisabled()
    }
}

struct LargeAllWidget: Widget {
    let kind = "AgentPace.LargeAll"

    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: kind, intent: AllProvidersConfigIntent.self, provider: AllProvidersTimelineProvider()) { entry in
            LargeAllWidgetView(snapshot: entry.snapshot, now: entry.date)
                .containerBackground(.fill.tertiary, for: .widget)
        }
        .configurationDisplayName("10 · Raycast Matrix Large")
        .description("Full Session & Weekly monochrome numerals, surgical pace bars, and resets for all 3 providers.")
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
