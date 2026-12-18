import Foundation
import SwiftUI

public enum TrackedProvider: String, CaseIterable, Codable, Sendable, Identifiable {
    case codex
    case claude
    case antigravity

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .codex: return "Codex"
        case .claude: return "Claude"
        case .antigravity: return "Antigravity"
        }
    }

    public var accentColor: Color {
        switch self {
        case .codex: return Color(red: 0.310, green: 0.369, blue: 0.969)       // Codex blue-violet
        case .claude: return Color(red: 0.851, green: 0.467, blue: 0.341)      // Claude terracotta #D97757
        case .antigravity: return Color(red: 0.255, green: 0.522, blue: 0.957) // Antigravity blue
        }
    }
}

public enum PaceStatus: String, Sendable {
    case good // under pace (more quota left than time left)
    case pace // on pace (within ±5%)
    case hot  // over pace (burning faster than time elapsing)
}

// MARK: - Cached Thread-Safe Date Formatters (Zero Per-Render Allocation)

private final class CachedFormatters: @unchecked Sendable {
    static let shared = CachedFormatters()

    private let lock = NSLock()
    private let isoFractional: ISO8601DateFormatter
    private let isoStandard: ISO8601DateFormatter
    private let timeOnly: DateFormatter
    private let dayAndTime: DateFormatter
    private let dayOnly: DateFormatter
    private let clockWithSeconds: DateFormatter

    private init() {
        let f1 = ISO8601DateFormatter()
        f1.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        isoFractional = f1

        let f2 = ISO8601DateFormatter()
        f2.formatOptions = [.withInternetDateTime]
        isoStandard = f2

        let locale = Locale(identifier: "en_GB")

        let t = DateFormatter()
        t.locale = locale
        t.timeZone = .current
        t.dateFormat = "HH:mm"
        timeOnly = t

        let dt = DateFormatter()
        dt.locale = locale
        dt.timeZone = .current
        dt.dateFormat = "EEE HH:mm"
        dayAndTime = dt

        let d = DateFormatter()
        d.locale = locale
        d.timeZone = .current
        d.dateFormat = "EEE"
        dayOnly = d

        let s = DateFormatter()
        s.locale = locale
        s.timeZone = .current
        s.dateFormat = "HH:mm:ss"
        clockWithSeconds = s
    }

    func parseISO(_ str: String) -> Date? {
        lock.lock()
        defer { lock.unlock() }
        return isoFractional.date(from: str) ?? isoStandard.date(from: str)
    }

    func formatTimeOnly(_ date: Date) -> String {
        lock.lock()
        defer { lock.unlock() }
        return timeOnly.string(from: date)
    }

    func formatDayAndTime(_ date: Date) -> String {
        lock.lock()
        defer { lock.unlock() }
        return dayAndTime.string(from: date)
    }

    func formatDayOnly(_ date: Date) -> String {
        lock.lock()
        defer { lock.unlock() }
        return dayOnly.string(from: date)
    }

    func formatClockWithSeconds(_ date: Date) -> String {
        lock.lock()
        defer { lock.unlock() }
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

    public func resetClockString(from now: Date) -> String {
        guard let resetsAt else { return "—" }
        if Calendar.current.isDate(resetsAt, inSameDayAs: now) || resetsAt.timeIntervalSince(now) < 20 * 3600 {
            return CachedFormatters.shared.formatTimeOnly(resetsAt)
        } else {
            return CachedFormatters.shared.formatDayAndTime(resetsAt)
        }
    }

    public func resetShortDayOrTime(from now: Date) -> String {
        guard let resetsAt else { return "—" }
        if Calendar.current.isDate(resetsAt, inSameDayAs: now) || resetsAt.timeIntervalSince(now) < 20 * 3600 {
            return CachedFormatters.shared.formatTimeOnly(resetsAt)
        } else {
            return CachedFormatters.shared.formatDayOnly(resetsAt)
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

    public init(generatedAt: Date?, providers: [TrackedProvider: ProviderQuota], isLiveData: Bool = true) {
        self.generatedAt = generatedAt
        self.providers = providers
        self.isLiveData = isLiveData
    }

    public func projected(at date: Date) -> PaceSnapshot {
        var projectedProviders: [TrackedProvider: ProviderQuota] = [:]
        projectedProviders.reserveCapacity(providers.count)
        for (key, value) in providers {
            projectedProviders[key] = value.projected(at: date)
        }
        return PaceSnapshot(generatedAt: generatedAt, providers: projectedProviders, isLiveData: isLiveData)
    }

    public func quota(for provider: TrackedProvider) -> ProviderQuota {
        providers[provider] ?? PaceSnapshot.placeholderQuota(for: provider)
    }

    /// Shows actual enabled providers present in CodexBar's snapshot, preserving canonical order.
    public var orderedProviders: [ProviderQuota] {
        let present = TrackedProvider.allCases.compactMap { providers[$0] }
        return present.isEmpty ? TrackedProvider.allCases.map { Self.placeholderQuota(for: $0) } : present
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
