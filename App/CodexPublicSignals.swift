import AppKit
import Foundation
import SwiftUI

// MARK: - Public Community Reset Signals (Opt-In, codex-reset.com)

/// Public community Codex reset signals from codex-reset.com.
/// Kept strictly separate from personal quota snapshots, ResetHistory, and ResetAdvice.
struct CodexPublicResetSignals: Equatable, Sendable {
    enum ServiceHealth: String, Equatable, Sendable {
        case operational
        case degraded
        case outage
        case unknown

        var label: String {
            switch self {
            case .operational: "Codex operational"
            case .degraded: "Codex degraded"
            case .outage: "Codex outage"
            case .unknown: "Status unknown"
            }
        }
    }

    struct ServiceStatus: Equatable, Sendable {
        let health: ServiceHealth
        let description: String
        let checkedAt: Date?
    }

    struct SignalNotice: Equatable, Sendable {
        enum Kind: Equatable, Sendable {
            case quiet
            case announcement
            case bankedDrop
        }

        let kind: Kind
        let headline: String
        let detail: String?
        let timestamp: Date?
        let sourceURL: URL?
    }

    let fetchedAt: Date
    let updatedAt: Date?
    let outlook24hPercent: Int?
    let outlook48hPercent: Int?
    let isBaselineCapped: Bool
    let confidence: String?
    let lastResetAt: Date?
    let paceChip: String?
    let peakWindowUTC: String?
    let notice: SignalNotice
    let serviceStatus: ServiceStatus?
}

enum CodexPublicSignalState: Equatable, Sendable {
    case disabled
    case idle
    case loading(previous: CodexPublicResetSignals?)
    case loaded(CodexPublicResetSignals)
    case failed(message: String, previous: CodexPublicResetSignals?)

    var isLoading: Bool {
        if case .loading = self { return true }
        return false
    }

    var latestSignals: CodexPublicResetSignals? {
        switch self {
        case .loaded(let s): s
        case .loading(let prev), .failed(_, let prev): prev
        case .disabled, .idle: nil
        }
    }
}

enum CodexPublicSignalsError: LocalizedError, Equatable {
    case network(String)
    case httpStatus(Int)
    case invalidResponse

    var errorDescription: String? {
        switch self {
        case .network: "Couldn’t reach codex-reset.com."
        case .httpStatus(let code): "codex-reset.com returned HTTP \(code)."
        case .invalidResponse: "Unexpected response from codex-reset.com."
        }
    }
}

enum CodexPublicSignalsClient {
    static let siteURL = URL(string: "https://codex-reset.com/")!
    static let forecastURL = URL(string: "https://codex-reset.com/api/forecast")!
    static let statusHistoryURL = URL(string: "https://codex-reset.com/api/status-history")!
    static let maxResponseBytes = 262_144
    static let refreshInterval: TimeInterval = 15 * 60

    static var userAgent: String {
        "AgentPace/\(AppUpdateChecker.currentVersionString) (+https://github.com/\(AppUpdateChecker.repository))"
    }

    /// Allow only HTTPS links to codex-reset.com or Tibo's X status posts.
    static func isAllowedExternalURL(_ url: URL) -> Bool {
        guard url.scheme?.lowercased() == "https",
              url.user == nil,
              url.password == nil,
              url.port == nil || url.port == 443,
              let host = url.host?.lowercased() else {
            return false
        }
        if host == "codex-reset.com" {
            return true
        }
        if host == "x.com" {
            let prefix = "/thsottiaux/status/"
            let lowerPath = url.path.lowercased()
            guard lowerPath.hasPrefix(prefix) else { return false }
            let idPart = lowerPath.dropFirst(prefix.count)
            return !idPart.isEmpty && idPart.count <= 32 && idPart.allSatisfy(\.isNumber)
        }
        return false
    }

    static func fetch(now: Date = Date()) async throws -> CodexPublicResetSignals {
        let headers = [
            "Accept": "application/json",
            "User-Agent": userAgent
        ]
        async let forecastReq: SecureHTTP.Response = SecureHTTP.get(
            url: forecastURL,
            headers: headers,
            timeout: 10,
            maxBytes: maxResponseBytes
        )
        async let statusReq: SecureHTTP.Response? = try? await SecureHTTP.get(
            url: statusHistoryURL,
            headers: headers,
            timeout: 8,
            maxBytes: maxResponseBytes
        )

        let forecastResponse: SecureHTTP.Response
        do {
            forecastResponse = try await forecastReq
        } catch {
            throw CodexPublicSignalsError.network(error.localizedDescription)
        }
        guard forecastResponse.statusCode == 200 else {
            throw CodexPublicSignalsError.httpStatus(forecastResponse.statusCode)
        }

        let statusResponse = await statusReq
        let statusData = (statusResponse?.statusCode == 200) ? statusResponse?.data : nil
        return try decode(forecastData: forecastResponse.data, statusData: statusData, fetchedAt: now)
    }

    static func decode(
        forecastData: Data,
        statusData: Data?,
        fetchedAt: Date
    ) throws -> CodexPublicResetSignals {
        let forecast: ForecastDTO
        do {
            forecast = try JSONDecoder().decode(ForecastDTO.self, from: forecastData)
        } catch {
            throw CodexPublicSignalsError.invalidResponse
        }

        let outlook = forecast.resetOutlook
        let probs = outlook?.probabilities ?? forecast.probabilities
        let p24 = sanitizedPercent(probs?.rounded24h)
        let p48 = sanitizedPercent(probs?.rounded48h)
        guard p24 != nil || p48 != nil || forecast.lastResetAt != nil || forecast.latestAlert != nil else {
            throw CodexPublicSignalsError.invalidResponse
        }

        let updatedAt = parseISO8601(outlook?.updatedAt ?? forecast.updatedAt)
        let lastResetAt = parseISO8601(outlook?.lastOpportunity?.at ?? forecast.lastResetAt)
        let lastTypes = (outlook?.lastOpportunity?.types ?? []).map { $0.lowercased() }
        let paceChip = sanitizedText(outlook?.pace?.copy?.en?.chip, limit: 64)
        let peakWindowUTC: String? = {
            guard let label = sanitizedText(forecast.timeWindow?.label, limit: 48) else { return nil }
            let tz = sanitizedText(forecast.timeWindow?.timezone, limit: 12) ?? "UTC"
            return label.uppercased().contains(tz.uppercased()) ? label : "\(label) \(tz)"
        }()

        let isBaselineCapped: Bool = {
            guard let cap24 = sanitizedPercent(probs?.baselineCap24h),
                  let cap48 = sanitizedPercent(probs?.baselineCap48h),
                  let p24, let p48 else { return false }
            let hasSignal = (sanitizedText(forecast.officialSignal, limit: 80) != nil)
                || (sanitizedText(forecast.teaseSignal, limit: 80) != nil)
                || (probs?.commitmentFloorPercent != nil)
            return !hasSignal && p24 == cap24 && p48 == cap48
        }()

        let confidence = sanitizedText(forecast.confidence, limit: 24)?.lowercased()
        let notice = buildNotice(forecast: forecast, lastTypes: lastTypes, fetchedAt: fetchedAt)
        let serviceStatus = statusData.flatMap(decodeStatus)

        return CodexPublicResetSignals(
            fetchedAt: fetchedAt,
            updatedAt: updatedAt,
            outlook24hPercent: p24,
            outlook48hPercent: p48,
            isBaselineCapped: isBaselineCapped,
            confidence: confidence,
            lastResetAt: lastResetAt,
            paceChip: paceChip,
            peakWindowUTC: peakWindowUTC,
            notice: notice,
            serviceStatus: serviceStatus
        )
    }

    private static func buildNotice(
        forecast: ForecastDTO,
        lastTypes: [String],
        fetchedAt: Date
    ) -> CodexPublicResetSignals.SignalNotice {
        let contextState = sanitizedText(forecast.context?.state, limit: 32)?.uppercased()
        let officialSignal = sanitizedText(forecast.officialSignal, limit: 180)
        let teaseNote = sanitizedText(forecast.teaseCardNote ?? forecast.teaseSignal, limit: 180)
        let alert = forecast.latestAlert
        let alertKind = sanitizedText(alert?.kind, limit: 32)?.lowercased()
        let alertAt = parseISO8601(alert?.confirmedAt ?? alert?.sourceAt)
        let alertSummary = sanitizedText(alert?.summary, limit: 220)
        let alertURL = validatedURL(alert?.confirmationURL ?? alert?.url)
        let primaryPost = forecast.context?.primaryPost
        let primaryQuote = sanitizedText(primaryPost?.quote, limit: 220)
        let primaryAt = parseISO8601(primaryPost?.at)
        let primaryURL = validatedURL(primaryPost?.url)

        let alertIsBanked = alertKind == "banked" || lastTypes.contains("banked")
        let alertIsRecent = alertAt.map { fetchedAt.timeIntervalSince($0) >= -3600 && fetchedAt.timeIntervalSince($0) <= 72 * 3600 } ?? false

        if let officialSignal {
            return .init(
                kind: alertIsBanked ? .bankedDrop : .announcement,
                headline: alertIsBanked ? "Public banked reset signal" : "Official reset signal",
                detail: officialSignal,
                timestamp: alertAt ?? primaryAt,
                sourceURL: alertURL ?? primaryURL
            )
        }
        if let teaseNote {
            return .init(
                kind: .announcement,
                headline: "Public reset hint",
                detail: teaseNote,
                timestamp: primaryAt ?? alertAt,
                sourceURL: primaryURL ?? alertURL
            )
        }
        if alertIsBanked && alertIsRecent {
            return .init(
                kind: .bankedDrop,
                headline: "Recent public banked reset drop",
                detail: alertSummary ?? "Check Codex → Settings → Usage. Public alerts don’t confirm your individual account.",
                timestamp: alertAt,
                sourceURL: alertURL
            )
        }
        if contextState != nil && contextState != "QUIET", let primaryQuote {
            return .init(
                kind: .announcement,
                headline: "Recent Tibo post",
                detail: primaryQuote,
                timestamp: primaryAt,
                sourceURL: primaryURL
            )
        }
        if alertIsRecent, let alertSummary {
            return .init(
                kind: .quiet,
                headline: "No active official reset signal",
                detail: "Latest verified event: \(alertSummary)",
                timestamp: alertAt,
                sourceURL: alertURL
            )
        }
        let quietCopy = sanitizedText(forecast.contextCopy?.en, limit: 200)
            ?? "Historical cadence only — no new official reset signal."
        return .init(
            kind: .quiet,
            headline: "No active official reset signal",
            detail: quietCopy,
            timestamp: primaryAt,
            sourceURL: primaryURL
        )
    }

    private static func decodeStatus(_ data: Data) -> CodexPublicResetSignals.ServiceStatus? {
        guard let dto = try? JSONDecoder().decode(StatusHistoryDTO.self, from: data),
              let current = dto.current else {
            return nil
        }
        let codex = sanitizedText(current.codex, limit: 32)?.lowercased() ?? ""
        let indicator = sanitizedText(current.indicator, limit: 32)?.lowercased() ?? ""
        let health: CodexPublicResetSignals.ServiceHealth
        if codex == "operational" && current.degraded != true && (indicator == "none" || indicator.isEmpty) {
            health = .operational
        } else if codex.contains("major") || codex.contains("outage") || indicator == "major" || indicator == "critical" {
            health = .outage
        } else if current.degraded == true || codex.contains("degraded") || codex.contains("partial") || indicator == "minor" {
            health = .degraded
        } else if !codex.isEmpty {
            health = .unknown
        } else {
            return nil
        }
        let desc = sanitizedText(current.activeIncident?.name ?? current.description, limit: 160)
            ?? health.label
        return CodexPublicResetSignals.ServiceStatus(
            health: health,
            description: desc,
            checkedAt: parseISO8601(current.checkedAt ?? dto.checkedAt)
        )
    }

    private static func sanitizedPercent(_ value: Double?) -> Int? {
        guard let value, value.isFinite, value >= 0, value <= 100 else { return nil }
        return Int(value.rounded())
    }

    private static func sanitizedText(_ raw: String?, limit: Int) -> String? {
        guard let raw else { return nil }
        let scalars = raw.unicodeScalars.map { scalar -> UnicodeScalar in
            if CharacterSet.controlCharacters.contains(scalar) {
                return UnicodeScalar(32)
            }
            return scalar
        }
        let collapsed = String(String.UnicodeScalarView(scalars))
            .split(whereSeparator: \.isWhitespace)
            .joined(separator: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !collapsed.isEmpty else { return nil }
        return collapsed.count <= limit ? collapsed : String(collapsed.prefix(limit - 1)) + "…"
    }

    private static func validatedURL(_ raw: String?) -> URL? {
        guard let raw, let url = URL(string: raw), isAllowedExternalURL(url) else { return nil }
        return url
    }

    private static func parseISO8601(_ raw: String?) -> Date? {
        guard let raw, raw.count <= 64 else { return nil }
        let withFractional = ISO8601DateFormatter()
        withFractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = withFractional.date(from: raw) { return date }
        let plain = ISO8601DateFormatter()
        plain.formatOptions = [.withInternetDateTime]
        return plain.date(from: raw)
    }

    // MARK: - Synthetic Demo Fixtures (Zero Network)

    static func demoQuiet(now: Date) -> CodexPublicResetSignals {
        CodexPublicResetSignals(
            fetchedAt: now,
            updatedAt: now.addingTimeInterval(-3 * 60),
            outlook24hPercent: 46,
            outlook48hPercent: 71,
            isBaselineCapped: true,
            confidence: "medium",
            lastResetAt: now.addingTimeInterval(-22 * 3600),
            paceChip: "pace ≈ every 1.5d",
            peakWindowUTC: "11 PM – 2 AM UTC",
            notice: .init(
                kind: .quiet,
                headline: "No active official reset signal",
                detail: "Latest verified event: Codex limits reset observed and confirmed by Tibo. Outlook reflects historical cadence only.",
                timestamp: now.addingTimeInterval(-22 * 3600),
                sourceURL: URL(string: "https://x.com/thsottiaux/status/2138805081932001443")
            ),
            serviceStatus: .init(
                health: .operational,
                description: "All Systems Operational",
                checkedAt: now.addingTimeInterval(-7 * 60)
            )
        )
    }

    static func demoActiveSignal(now: Date) -> CodexPublicResetSignals {
        CodexPublicResetSignals(
            fetchedAt: now,
            updatedAt: now.addingTimeInterval(-2 * 60),
            outlook24hPercent: 93,
            outlook48hPercent: 95,
            isBaselineCapped: false,
            confidence: "high",
            lastResetAt: now.addingTimeInterval(-48 * 3600),
            paceChip: "pace ≈ every 1.5d",
            peakWindowUTC: "11 PM – 2 AM UTC",
            notice: .init(
                kind: .bankedDrop,
                headline: "Public banked reset signal",
                detail: "Official post announced a banked reset drop rolling out by 4 PM PST. Check Codex → Settings → Usage; public signals don’t confirm your individual account.",
                timestamp: now.addingTimeInterval(-35 * 60),
                sourceURL: URL(string: "https://x.com/thsottiaux/status/2138086935554113935")
            ),
            serviceStatus: .init(
                health: .operational,
                description: "All Systems Operational",
                checkedAt: now.addingTimeInterval(-5 * 60)
            )
        )
    }

    static func demoOutage(now: Date) -> CodexPublicResetSignals {
        CodexPublicResetSignals(
            fetchedAt: now,
            updatedAt: now.addingTimeInterval(-4 * 60),
            outlook24hPercent: 18,
            outlook48hPercent: 34,
            isBaselineCapped: false,
            confidence: "medium",
            lastResetAt: now.addingTimeInterval(-5 * 86_400),
            paceChip: "pace ≈ every 4.2d",
            peakWindowUTC: "10 PM – 1 AM UTC",
            notice: .init(
                kind: .quiet,
                headline: "No active official reset signal",
                detail: "Historical cadence only — no new official reset signal.",
                timestamp: now.addingTimeInterval(-5 * 86_400),
                sourceURL: nil
            ),
            serviceStatus: .init(
                health: .degraded,
                description: "Elevated error rates on Codex API and CLI",
                checkedAt: now.addingTimeInterval(-3 * 60)
            )
        )
    }

    // MARK: - Decodable Wire DTOs

    private struct ForecastDTO: Decodable {
        let updatedAt: String?
        let probabilities: ProbabilitiesDTO?
        let confidence: String?
        let lastResetAt: String?
        let officialSignal: String?
        let teaseSignal: String?
        let teaseCardNote: String?
        let timeWindow: TimeWindowDTO?
        let context: ContextDTO?
        let contextCopy: LocaleCopyDTO?
        let latestAlert: AlertDTO?
        let resetOutlook: ResetOutlookDTO?

        enum CodingKeys: String, CodingKey {
            case updatedAt = "updated_at"
            case probabilities
            case confidence
            case lastResetAt = "last_reset_at"
            case officialSignal = "official_signal"
            case teaseSignal = "tease_signal"
            case teaseCardNote = "tease_card_note"
            case timeWindow = "time_window"
            case context
            case contextCopy = "context_copy"
            case latestAlert = "latest_alert"
            case resetOutlook = "reset_outlook"
        }
    }

    private struct ResetOutlookDTO: Decodable {
        let updatedAt: String?
        let probabilities: ProbabilitiesDTO?
        let lastOpportunity: OpportunityDTO?
        let pace: PaceDTO?

        enum CodingKeys: String, CodingKey {
            case updatedAt = "updated_at"
            case probabilities
            case lastOpportunity = "last_opportunity"
            case pace
        }
    }

    private struct ProbabilitiesDTO: Decodable {
        let rounded24h: Double?
        let rounded48h: Double?
        let baselineCap24h: Double?
        let baselineCap48h: Double?
        let commitmentFloorPercent: Double?

        enum CodingKeys: String, CodingKey {
            case rounded24h = "rounded_24h"
            case rounded48h = "rounded_48h"
            case baselineCap24h = "baseline_cap_24h"
            case baselineCap48h = "baseline_cap_48h"
            case commitmentFloorPercent = "commitment_floor_percent"
        }
    }

    private struct OpportunityDTO: Decodable {
        let at: String?
        let types: [String]?
    }

    private struct PaceDTO: Decodable {
        let copy: PaceLocaleDTO?
    }

    private struct PaceLocaleDTO: Decodable {
        let en: PaceCopyDTO?
    }

    private struct PaceCopyDTO: Decodable {
        let chip: String?
    }

    private struct TimeWindowDTO: Decodable {
        let label: String?
        let timezone: String?
    }

    private struct ContextDTO: Decodable {
        let state: String?
        let primaryPost: PrimaryPostDTO?

        enum CodingKeys: String, CodingKey {
            case state
            case primaryPost = "primary_post"
        }
    }

    private struct PrimaryPostDTO: Decodable {
        let at: String?
        let url: String?
        let quote: String?
    }

    private struct LocaleCopyDTO: Decodable {
        let en: String?
    }

    private struct AlertDTO: Decodable {
        let kind: String?
        let state: String?
        let sourceAt: String?
        let confirmedAt: String?
        let summary: String?
        let url: String?
        let confirmationURL: String?

        enum CodingKeys: String, CodingKey {
            case kind
            case state
            case sourceAt = "source_at"
            case confirmedAt = "confirmed_at"
            case summary
            case url
            case confirmationURL = "confirmation_url"
        }
    }

    private struct StatusHistoryDTO: Decodable {
        let checkedAt: String?
        let current: CurrentStatusDTO?

        enum CodingKeys: String, CodingKey {
            case checkedAt = "checked_at"
            case current
        }
    }

    private struct CurrentStatusDTO: Decodable {
        let indicator: String?
        let description: String?
        let codex: String?
        let degraded: Bool?
        let activeIncident: IncidentDTO?
        let checkedAt: String?

        enum CodingKeys: String, CodingKey {
            case indicator
            case description
            case codex
            case degraded
            case activeIncident = "active_incident"
            case checkedAt = "checked_at"
        }
    }

    private struct IncidentDTO: Decodable {
        let name: String?
    }
}

// MARK: - StudioViewModel Integration

@MainActor
extension StudioViewModel {
    func setCodexPublicResetSignalsEnabled(_ enabled: Bool) {
        generalPrefs.codexPublicResetSignalsEnabled = enabled
        if usesLiveData {
            saveGeneralPrefs(reinstallAgentIfActive: false)
        }
        if !enabled {
            codexPublicSignalTask?.cancel()
            codexPublicSignalTask = nil
            lastCodexPublicSignalFetchAt = nil
            codexPublicSignalState = .disabled
            return
        }
        if AppVariant.isDev || SnapshotRendering.isActive || !usesLiveData {
            codexPublicSignalState = .loaded(CodexPublicSignalsClient.demoQuiet(now: clockNow))
            return
        }
        codexPublicSignalState = .idle
        refreshCodexPublicSignals(force: true)
    }

    func refreshCodexPublicSignalsIfNeeded() {
        guard generalPrefs.codexPublicResetSignalsEnabled else { return }
        guard !AppVariant.isDev, !SnapshotRendering.isActive, usesLiveData else { return }
        if let last = lastCodexPublicSignalFetchAt,
           Date().timeIntervalSince(last) < CodexPublicSignalsClient.refreshInterval {
            return
        }
        refreshCodexPublicSignals(force: false)
    }

    func refreshCodexPublicSignals(force: Bool) {
        guard generalPrefs.codexPublicResetSignalsEnabled else {
            codexPublicSignalState = .disabled
            return
        }
        if AppVariant.isDev || SnapshotRendering.isActive || !usesLiveData {
            if codexPublicSignalState.latestSignals == nil {
                codexPublicSignalState = .loaded(CodexPublicSignalsClient.demoQuiet(now: clockNow))
            }
            return
        }
        if !force, codexPublicSignalState.isLoading { return }
        if !force, let last = lastCodexPublicSignalFetchAt,
           Date().timeIntervalSince(last) < CodexPublicSignalsClient.refreshInterval {
            return
        }
        codexPublicSignalTask?.cancel()
        let previous = codexPublicSignalState.latestSignals
        codexPublicSignalState = .loading(previous: previous)
        let startedAt = Date()
        codexPublicSignalTask = Task { [weak self] in
            do {
                let signals = try await CodexPublicSignalsClient.fetch(now: startedAt)
                guard !Task.isCancelled else { return }
                self?.lastCodexPublicSignalFetchAt = startedAt
                self?.codexPublicSignalState = .loaded(signals)
            } catch {
                guard !Task.isCancelled else { return }
                self?.codexPublicSignalState = .failed(
                    message: error.localizedDescription,
                    previous: previous
                )
            }
        }
    }
}

// MARK: - Studio Card View

struct CodexPublicResetSignalsCard: View {
    @ObservedObject var model: StudioViewModel

    private var state: CodexPublicSignalState {
        model.generalPrefs.codexPublicResetSignalsEnabled ? model.codexPublicSignalState : .disabled
    }

    var body: some View {
        SettingsCard("Public reset signals") {
            switch state {
            case .disabled:
                disabledView
            case .idle:
                loadingOrEmptyView(previous: nil, isLoading: true)
            case .loading(let previous):
                loadingOrEmptyView(previous: previous, isLoading: true)
            case .loaded(let signals):
                loadedView(signals, isRefreshing: false, errorMessage: nil)
            case .failed(let message, let previous):
                if let previous {
                    loadedView(previous, isRefreshing: false, errorMessage: message)
                } else {
                    errorOnlyView(message: message)
                }
            }
        }
        .onAppear {
            model.refreshCodexPublicSignalsIfNeeded()
        }
    }

    private var disabledView: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Label("Off by default", systemImage: "antenna.radiowaves.left.and.right.slash")
                    .studioHeading(14)
                Spacer(minLength: 0)
            }
            Text("Optional public Codex reset outlook, Tibo announcements, and outage status from codex-reset.com. Separate from your personal quota budgets; sends no account data.")
                .studioResetNote()
            HStack(spacing: 12) {
                Button("Enable public signals") {
                    model.setCodexPublicResetSignalsEnabled(true)
                }
                .buttonStyle(StudioButton())
                Link("codex-reset.com ↗", destination: CodexPublicSignalsClient.siteURL)
                    .font(.system(size: 12, weight: .medium))
            }
            .padding(.top, 2)
        }
    }

    @ViewBuilder
    private func loadingOrEmptyView(previous: CodexPublicResetSignals?, isLoading: Bool) -> some View {
        if let previous {
            loadedView(previous, isRefreshing: isLoading, errorMessage: nil)
        } else {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("Checking public Codex reset signals…").studioResetNote()
                }
                attributionFooter(updatedAt: nil)
            }
        }
    }

    private func errorOnlyView(message: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(message, systemImage: "exclamationmark.triangle")
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(StudioTheme.hot)
            Text("Your personal Codex quota and reset history are unaffected.")
                .studioResetNote()
            HStack(spacing: 12) {
                Button("Try again") {
                    model.refreshCodexPublicSignals(force: true)
                }
                .buttonStyle(StudioButton())
                Button("Turn off") {
                    model.setCodexPublicResetSignalsEnabled(false)
                }
                .buttonStyle(.link)
            }
            StudioRule().padding(.top, 2)
            attributionFooter(updatedAt: nil)
        }
    }

    private func loadedView(
        _ signals: CodexPublicResetSignals,
        isRefreshing: Bool,
        errorMessage: String?
    ) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center, spacing: 8) {
                if let service = signals.serviceStatus {
                    servicePill(service)
                }
                if let confidence = signals.confidence {
                    Text("\(confidence.capitalized) confidence")
                        .font(.system(size: 11))
                        .foregroundStyle(StudioTheme.muted)
                }
                Spacer(minLength: 0)
                if isRefreshing {
                    ProgressView().controlSize(.mini)
                } else {
                    Button {
                        model.refreshCodexPublicSignals(force: true)
                    } label: {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 11, weight: .medium))
                    }
                    .buttonStyle(StudioButton())
                    .help("Refresh public Codex reset signals")
                    .accessibilityLabel("Refresh public Codex reset signals")
                }
                Button("Turn off") {
                    model.setCodexPublicResetSignalsEnabled(false)
                }
                .buttonStyle(.link)
                .font(.system(size: 11.5))
            }

            if let service = signals.serviceStatus, service.health == .degraded || service.health == .outage {
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 12))
                        .foregroundStyle(StudioTheme.hot)
                        .padding(.top, 1)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(service.description)
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(StudioTheme.ink)
                        Text("Errors or slowdowns may be a Codex service issue rather than a quota limit.")
                            .studioResetNote()
                    }
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(StudioTheme.hot.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
            }

            ViewThatFits(in: .horizontal) {
                HStack(alignment: .top, spacing: 12) {
                    horizonTiles(signals)
                    cadenceSummary(signals)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                VStack(alignment: .leading, spacing: 10) {
                    horizonTiles(signals)
                    cadenceSummary(signals)
                }
            }

            signalNoticeBanner(signals.notice)

            if let errorMessage {
                Text("Last refresh failed (\(errorMessage)). Showing cached public signals.")
                    .font(.system(size: 11.5))
                    .foregroundStyle(StudioTheme.hot)
            }

            StudioRule()
            attributionFooter(updatedAt: signals.updatedAt ?? signals.fetchedAt)
        }
    }

    private func horizonTiles(_ signals: CodexPublicResetSignals) -> some View {
        HStack(spacing: 10) {
            horizonTile(
                title: "Next 24h",
                percent: signals.outlook24hPercent,
                highlight: signals.notice.kind != .quiet
            )
            horizonTile(
                title: "By 48h",
                percent: signals.outlook48hPercent,
                highlight: signals.notice.kind != .quiet || (signals.outlook48hPercent ?? 0) >= 70
            )
        }
    }

    private func horizonTile(title: String, percent: Int?, highlight: Bool) -> some View {
        let clamped = Double(max(0, min(100, percent ?? 0))) / 100.0
        let fillTone = highlight ? StudioTheme.pace : StudioTheme.mint
        return VStack(alignment: .leading, spacing: 5) {
            Text(title)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(StudioTheme.sub)
            Text(percent.map { "\($0)%" } ?? "—")
                .font(.system(size: 18, weight: .semibold).monospacedDigit())
                .foregroundStyle(StudioTheme.ink)
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(StudioTheme.rail)
                    if percent != nil && clamped > 0 {
                        Capsule()
                            .fill(fillTone)
                            .frame(width: max(4, geo.size.width * clamped))
                    }
                }
            }
            .frame(height: 5)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .frame(width: 118, alignment: .leading)
        .background(StudioTheme.softFill, in: RoundedRectangle(cornerRadius: 8))
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(title) public reset outlook: \(percent.map { "\($0) percent" } ?? "unavailable")")
    }

    private func cadenceSummary(_ signals: CodexPublicResetSignals) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            if let lastResetAt = signals.lastResetAt {
                Text("Last public reset · \(StudioResetText.date(lastResetAt))")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(StudioTheme.ink)
            }
            if let pace = signals.paceChip {
                Text(pace.prefix(1).uppercased() + pace.dropFirst())
                    .studioResetNote()
            }
            if let peak = signals.peakWindowUTC {
                Text("Historical peak · \(peak)")
                    .studioResetNote()
            }
            if signals.isBaselineCapped {
                Text("Capped no-signal baseline · not a schedule")
                    .font(.system(size: 11))
                    .foregroundStyle(StudioTheme.muted)
            }
        }
        .padding(.top, 2)
    }

    private func signalNoticeBanner(_ notice: CodexPublicResetSignals.SignalNotice) -> some View {
        let icon: String = switch notice.kind {
        case .quiet: "info.circle"
        case .announcement: "megaphone"
        case .bankedDrop: "ticket"
        }
        let tint: Color = switch notice.kind {
        case .quiet: StudioTheme.sub
        case .announcement, .bankedDrop: StudioTheme.pace
        }
        return VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Image(systemName: icon)
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(tint)
                Text(notice.headline)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(StudioTheme.ink)
                if let timestamp = notice.timestamp {
                    Text("· \(StudioResetText.date(timestamp))")
                        .font(.system(size: 11))
                        .foregroundStyle(StudioTheme.muted)
                }
                Spacer(minLength: 0)
                if let sourceURL = notice.sourceURL {
                    Link("Source ↗", destination: sourceURL)
                        .font(.system(size: 11.5, weight: .medium))
                }
            }
            if let detail = notice.detail {
                Text(detail)
                    .studioResetNote()
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            notice.kind == .quiet ? StudioTheme.softFill : StudioTheme.pace.opacity(0.08),
            in: RoundedRectangle(cornerRadius: 8)
        )
    }

    private func servicePill(_ status: CodexPublicResetSignals.ServiceStatus) -> some View {
        let color: Color = switch status.health {
        case .operational: StudioTheme.good
        case .degraded, .outage: StudioTheme.hot
        case .unknown: StudioTheme.muted
        }
        return HStack(spacing: 5) {
            Circle().fill(color).frame(width: 6, height: 6)
            Text(status.health.label)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(color)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .background(color.opacity(0.10), in: Capsule())
        .help(status.description)
    }

    private func attributionFooter(updatedAt: Date?) -> some View {
        HStack(spacing: 8) {
            Text(updatedAt.map {
                "Public community outlook · not your personal quota budget · Updated \(StudioResetText.date($0))"
            } ?? "Public community outlook · not your personal quota budget")
                .font(.system(size: 11))
                .foregroundStyle(StudioTheme.muted)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 8)
            Link("Data: codex-reset.com ↗", destination: CodexPublicSignalsClient.siteURL)
                .font(.system(size: 11.5, weight: .medium))
                .fixedSize(horizontal: true, vertical: false)
        }
    }
}
