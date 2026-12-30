import AppIntents
import SwiftUI
import WidgetKit

// MARK: - Shared AppIntent Configuration Protocols

protocol WidgetProviderChoice: RawRepresentable where RawValue == String {}

extension WidgetProviderChoice {
    var tracked: TrackedProvider {
        TrackedProvider(rawValue: rawValue) ?? .codex
    }
}

protocol WidgetTimeFormatChoice: RawRepresentable where RawValue == String {}

extension WidgetTimeFormatChoice {
    func apply(to settings: WidgetDisplaySettings) -> WidgetDisplaySettings {
        var copy = settings
        switch rawValue {
        case "h24": copy.use24HourClock = true
        case "h12": copy.use24HourClock = false
        default: break
        }
        return copy
    }
}

protocol WidgetCustomProviderEntityProtocol: AppEntity, Identifiable where ID == String {
    var name: String { get }
    init(provider: TrackedProvider)
    func tracked(in snapshot: PaceSnapshot?) -> TrackedProvider
}

extension WidgetCustomProviderEntityProtocol {
    static var typeDisplayRepresentation: TypeDisplayRepresentation {
        TypeDisplayRepresentation(name: "Custom Provider")
    }

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: "\(name)")
    }

    func tracked(in snapshot: PaceSnapshot?) -> TrackedProvider {
        if let snapshot, let match = snapshot.availableProviders.first(where: { $0.rawValue == id }) {
            return match
        }
        return TrackedProvider(rawValue: id) ?? .codex
    }
}

protocol WidgetAccountEntityProtocol: AppEntity, Identifiable where ID == String {
    var title: String { get }
    init(id: String, title: String)
}

extension WidgetAccountEntityProtocol {
    static var typeDisplayRepresentation: TypeDisplayRepresentation {
        TypeDisplayRepresentation(name: "Account")
    }

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: "\(title)")
    }
}

private enum WidgetAccountLookup {
    static func accounts(for identifiers: [String]) -> [(id: String, title: String)] {
        guard let snap = SnapshotStore.loadSnapshot() else { return [] }
        return identifiers.compactMap { id in
            guard let quota = snap.quota(forAccountID: id) else { return nil }
            return (quota.accountID, quota.displayTitle)
        }
    }

    static func suggested() -> [(id: String, title: String)] {
        guard let snap = SnapshotStore.loadSnapshot() else { return [] }
        return snap.allAccounts.map { ($0.accountID, $0.displayTitle) }
    }

    static func defaultResult() -> (id: String, title: String)? {
        guard let snap = SnapshotStore.loadSnapshot(),
              let quota = snap.quota(for: .codex) else { return nil }
        return (quota.accountID, quota.displayTitle)
    }
}

#if os(macOS)
struct WidgetAccountQuery: EntityQuery {
    func entities(for identifiers: [String]) async throws -> [WidgetAccountEntity] {
        WidgetAccountLookup.accounts(for: identifiers).map { WidgetAccountEntity(id: $0.id, title: $0.title) }
    }

    func suggestedEntities() async throws -> [WidgetAccountEntity] {
        WidgetAccountLookup.suggested().map { WidgetAccountEntity(id: $0.id, title: $0.title) }
    }

    func defaultResult() async -> WidgetAccountEntity? {
        WidgetAccountLookup.defaultResult().map { WidgetAccountEntity(id: $0.id, title: $0.title) }
    }
}
#elseif os(iOS)
struct IOSWidgetAccountQuery: EntityQuery {
    func entities(for identifiers: [String]) async throws -> [IOSWidgetAccountEntity] {
        WidgetAccountLookup.accounts(for: identifiers).map { IOSWidgetAccountEntity(id: $0.id, title: $0.title) }
    }

    func suggestedEntities() async throws -> [IOSWidgetAccountEntity] {
        WidgetAccountLookup.suggested().map { IOSWidgetAccountEntity(id: $0.id, title: $0.title) }
    }

    func defaultResult() async -> IOSWidgetAccountEntity? {
        WidgetAccountLookup.defaultResult().map { IOSWidgetAccountEntity(id: $0.id, title: $0.title) }
    }
}
#endif

protocol SingleProviderWidgetIntent: WidgetConfigurationIntent {
    associatedtype Provider: WidgetProviderChoice
    associatedtype TimeFormat: WidgetTimeFormatChoice
    associatedtype Account: WidgetAccountEntityProtocol
    associatedtype CustomProvider: WidgetCustomProviderEntityProtocol

    var provider: Provider { get }
    var account: Account? { get }
    var customProvider: CustomProvider? { get }
    var timeFormat: TimeFormat { get }
}

extension SingleProviderWidgetIntent {
    func resolvedProvider(in snapshot: PaceSnapshot) -> TrackedProvider {
        if provider.rawValue == "custom" {
            if let customProvider {
                return customProvider.tracked(in: snapshot)
            }
            return snapshot.availableProviders.first(where: { $0.isCustom }) ?? .codex
        }
        return provider.tracked
    }
}

protocol AllProvidersWidgetIntent: WidgetConfigurationIntent {
    associatedtype TimeFormat: WidgetTimeFormatChoice
    var timeFormat: TimeFormat { get }
}

// MARK: - Timeline Entries & Providers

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

private enum WidgetTimelineSupport {
    static func snapshot(for configuration: some SingleProviderWidgetIntent, at now: Date) -> SingleProviderEntry {
        let snap = SnapshotStore.loadSnapshot(now: now) ?? .unavailable
        let tracked = configuration.resolvedProvider(in: snap)
        let quota = resolveQuota(accountID: configuration.account?.id, provider: tracked, in: snap)
        let resolved = quota?.provider ?? tracked
        return SingleProviderEntry(date: now, provider: resolved, quota: quota, settings: configuration.timeFormat.apply(to: snap.settings))
    }

    static func resolveQuota(accountID: String?, provider: TrackedProvider, in snap: PaceSnapshot) -> ProviderQuota? {
        if let accountID { return snap.quota(forAccountID: accountID) }
        return snap.quota(for: provider)
    }

    static func entryDates(now: Date, quotas: [ProviderQuota]) -> [Date] {
        let intervals = (0..<15).map { now.addingTimeInterval(Double($0) * 120) }
        let end = now.addingTimeInterval(28 * 60)
        let changes = quotas.flatMap { quota in
            [
                quota.session.resetsAt,
                quota.weekly.resetsAt,
                quota.updatedAt?.addingTimeInterval(QuotaResetPlan.freshness + 1),
            ].compactMap { $0 }
        }
        return Set(intervals + changes.filter { $0 > now && $0 <= end }).sorted()
    }

    static func timelineSnapshot(now: Date) async -> PaceSnapshot {
        #if os(iOS)
        return await MobileQuotaService.snapshotForWidget(now: now)
        #else
        return SnapshotStore.loadSnapshot(now: now) ?? .unavailable
        #endif
    }
}

struct SingleProviderTimelineProvider<Intent: SingleProviderWidgetIntent>: AppIntentTimelineProvider {
    func placeholder(in context: Context) -> SingleProviderEntry {
        SingleProviderEntry(date: Date(), provider: .codex, quota: nil, settings: WidgetDisplaySettings())
    }

    func snapshot(for configuration: Intent, in context: Context) async -> SingleProviderEntry {
        let now = Date()
        return WidgetTimelineSupport.snapshot(for: configuration, at: now)
    }

    func timeline(for configuration: Intent, in context: Context) async -> Timeline<SingleProviderEntry> {
        let now = Date()
        let baseSnap = await WidgetTimelineSupport.timelineSnapshot(now: now)
        let selected = configuration.resolvedProvider(in: baseSnap)
        let baseQuota = WidgetTimelineSupport.resolveQuota(
            accountID: configuration.account?.id,
            provider: selected,
            in: baseSnap
        )
        let tracked = baseQuota?.provider ?? selected
        let settings = configuration.timeFormat.apply(to: baseSnap.settings)
        let dates = WidgetTimelineSupport.entryDates(now: now, quotas: [baseQuota].compactMap { $0 })
        let entries = dates.map { entryDate in
            let projected = entryDate == now ? baseQuota : baseQuota?.projected(at: entryDate)
            return SingleProviderEntry(date: entryDate, provider: tracked, quota: projected, settings: settings)
        }
        return Timeline(entries: entries, policy: .after(now.addingTimeInterval(15 * 60)))
    }
}

struct AllProvidersTimelineProvider<Intent: AllProvidersWidgetIntent>: AppIntentTimelineProvider {
    func placeholder(in context: Context) -> AllProvidersEntry {
        AllProvidersEntry(date: Date(), snapshot: .unavailable)
    }

    func snapshot(for configuration: Intent, in context: Context) async -> AllProvidersEntry {
        let now = Date()
        let snap = SnapshotStore.loadSnapshot(now: now) ?? .unavailable
        return AllProvidersEntry(date: now, snapshot: snap.withSettings(configuration.timeFormat.apply(to: snap.settings)))
    }

    func timeline(for configuration: Intent, in context: Context) async -> Timeline<AllProvidersEntry> {
        let now = Date()
        let rawSnap = await WidgetTimelineSupport.timelineSnapshot(now: now)
        let baseSnap = rawSnap.withSettings(configuration.timeFormat.apply(to: rawSnap.settings))
        let dates = WidgetTimelineSupport.entryDates(now: now, quotas: Array(baseSnap.orderedProviders.prefix(5)))
        let entries = dates.map { entryDate in
            let projected = entryDate == now ? baseSnap : baseSnap.projected(at: entryDate)
            return AllProvidersEntry(date: entryDate, snapshot: projected)
        }
        return Timeline(entries: entries, policy: .after(now.addingTimeInterval(15 * 60)))
    }
}
