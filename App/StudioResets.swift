import SwiftUI

/// Studio preserves missing windows without changing the snapshots used elsewhere in the app.
struct StudioAccountQuota: Identifiable {
    let id: String
    let provider: TrackedProvider
    let name: String
    let title: String
    private let full: ProviderQuota?
    let partial: ProviderPartialQuota?
    let isCached: Bool
    let expectedWindows: Set<ResetWindow>?
    private let savedOnly: Bool

    @MainActor init(_ quota: ProviderQuota, model: StudioViewModel) {
        id = quota.id
        provider = quota.provider
        name = model.label(quota)
        title = quota.displayTitle
        full = quota
        let partial = model.studioPartialQuota(for: quota.id)
        self.partial = partial
        isCached = partial.map { !$0.source.isStandalone } ?? model.isCached(quota)
        savedOnly = model.showsSavedQuotaOnly(quota)
        expectedWindows = model.studioResetEvidence(for: quota.id)?.activeScope.flatMap(ResetAdvice.expectedWindows)
    }

    @MainActor init?(account: ProviderAccount, model: StudioViewModel) {
        if let quota = model.studioSnapshot.quota(forAccountID: account.id) {
            self.init(quota, model: model)
        } else if let partial = model.studioPartialQuota(for: account.id) ?? model.studioClaudePartialQuota(for: account.id) {
            let expected = model.studioResetEvidence(for: account.id)?.activeScope.flatMap(ResetAdvice.expectedWindows)
                ?? model.studioReplacementWindows(for: account.id)
            self.init(account: account, partial: partial, expectedWindows: expected, at: model.clockNow)
        } else if let windows = model.studioReplacementWindows(for: account.id) {
            let expected = model.studioResetEvidence(for: account.id)?.activeScope.flatMap(ResetAdvice.expectedWindows) ?? windows
            self.init(account: account, partial: nil, expectedWindows: expected, at: model.clockNow)
        } else {
            return nil
        }
    }

    private init(account: ProviderAccount, partial: ProviderPartialQuota?, expectedWindows: Set<ResetWindow>?, at now: Date) {
        id = account.id
        provider = account.provider
        name = account.shortName
        title = account.accountDisplayTitle
        full = nil
        self.partial = partial
        savedOnly = false
        isCached = partial.map { reading in
            !reading.source.isStandalone || (reading.source == .claudeLocalCache
                && now.timeIntervalSince(reading.observedAt) >= StandaloneQuotaFetcher.claudeUsageInterval)
        } ?? false
        self.expectedWindows = expectedWindows
    }

    var observedAt: Date? { partial?.observedAt ?? full?.updatedAt }

    private var primary: QuotaWindowMetrics? {
        if let partial { return partial.session }
        guard let full, full.planWindowLayout != .weeklyOnly else { return nil }
        return full.session
    }
    private var primaryWindow: ResetWindow {
        guard provider == .codex, let primary, (28 * 1440...31 * 1440).contains(primary.windowMinutes) else {
            return .session
        }
        return .monthly
    }

    func metric(for window: ResetWindow) -> QuotaWindowMetrics? {
        if window == .weekly {
            if let partial { return partial.weekly }
            guard let full, full.planWindowLayout != .sessionOnly else { return nil }
            return full.weekly
        }
        return window == primaryWindow ? primary : nil
    }

    var windows: [ResetWindow] {
        let observed = Set(ResetWindow.allCases.filter { metric(for: $0) != nil })
        let supported: Set<ResetWindow>
        if let expectedWindows {
            supported = expectedWindows
        } else if let full, full.isSingleWindow {
            supported = full.planWindowLayout == .weeklyOnly ? [.weekly] : [primaryWindow]
        } else {
            supported = [primaryWindow, .weekly]
        }
        return [.session, .monthly, .weekly].filter { observed.contains($0) || supported.contains($0) }
    }

    var isSingleWindowPlan: Bool {
        (full?.isSingleWindow == true || expectedWindows?.count == 1) && windows.count == 1
    }

    func isStale(at now: Date) -> Bool {
        if savedOnly { return true }
        if provider == .claude, isCached, let observedAt {
            return now.timeIntervalSince(observedAt) >= StandaloneQuotaFetcher.claudeUsageInterval
        }
        if let partial { return !(0...45 * 60).contains(now.timeIntervalSince(partial.observedAt)) }
        return full?.staleAge(at: now) != nil
    }

    func isKnown(_ metric: QuotaWindowMetrics, at now: Date) -> Bool {
        if partial != nil {
            return metric.resetsAt.map { $0 > now } ?? !isStale(at: now)
        }
        return full?.isKnown(metric, at: now) ?? false
    }

    func currentMetric(for window: ResetWindow, at now: Date) -> QuotaWindowMetrics? {
        guard let metric = metric(for: window), isKnown(metric, at: now),
              !isStale(at: now) else { return nil }
        return metric
    }

    func matchesAdvice(_ scope: ResetScope, history: ResetHistory, at now: Date) -> Bool {
        guard let expectedWindows, let observedAt, let latest = history.samples.last?.observedAt,
              latest >= observedAt, scope == history.scope,
              Set(ResetWindow.allCases.filter { metric(for: $0) != nil }) == expectedWindows else { return false }
        let latestReadings = history.samples.filter { $0.observedAt == latest }
        guard Set(latestReadings.map(\.window)) == expectedWindows else { return false }
        return latestReadings.allSatisfy { reading in
            guard let metric = currentMetric(for: reading.window, at: now) else { return false }
            return metric.resetsAt == reading.resetsAt && metric.windowMinutes == reading.windowMinutes
                && abs(metric.leftPercent - reading.leftPercent) < 0.01
        }
    }

    func cachedDescription(at now: Date) -> String? {
        let threshold = provider == .claude && isCached ? StandaloneQuotaFetcher.claudeUsageInterval : 45 * 60
        if let age = full?.staleAge(at: now, threshold: threshold), partial == nil { return "Cached, \(age)" }
        return isCached || isStale(at: now) ? "Cached" : nil
    }
}

extension StudioViewModel {
    func studioResetEvidence(for accountID: String) -> ResetAccountEvidence? {
        studioResetEvidence(resetEvidence[accountID], for: accountID)
    }

    func studioResetEvidence(_ evidence: ResetAccountEvidence?, for accountID: String) -> ResetAccountEvidence? {
        guard let evidence, let account = accounts.first(where: { $0.id == accountID }) else { return nil }
        guard let scope = evidence.activeScope else {
            return ResetAccountEvidence(activeScope: nil, histories: [], providerCredits: evidence.providerCredits)
        }
        guard scope.profile == ResetProfileKey(account: account) else { return nil }
        if scope.provider == .codex,
           scope.providerAccountKey?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty != false {
            return ResetAccountEvidence(activeScope: nil, histories: [], providerCredits: evidence.providerCredits)
        }
        return evidence
    }

    var studioAccountQuotas: [StudioAccountQuota] {
        let snapshot = studioSnapshot
        let full = snapshot.orderedProviders
        let known = full.map { StudioAccountQuota($0, model: self) }
        let fullIDs = Set(full.map(\.id))
        let partialOnly = enabledAccounts.filter { !fullIDs.contains($0.id) }
            .compactMap { StudioAccountQuota(account: $0, model: self) }
        guard !partialOnly.isEmpty else { return known }
        let byProvider = Dictionary(grouping: known + partialOnly, by: \.provider)
        return snapshot.availableProviders.flatMap { provider in
            (byProvider[provider] ?? []).sorted { lhs, rhs in
                if lhs.id == provider.id { return rhs.id != provider.id }
                if rhs.id == provider.id { return false }
                let comparison = lhs.title.localizedCaseInsensitiveCompare(rhs.title)
                return comparison == .orderedSame ? lhs.id < rhs.id : comparison == .orderedAscending
            }
        }
    }
}

enum StudioResetText {
    static func date(_ date: Date) -> String {
        date.formatted(date: .abbreviated, time: .shortened)
    }

    static func duration(_ seconds: TimeInterval) -> String {
        if seconds < 60 { return "under 1 min" }
        let formatter = DateComponentsFormatter()
        formatter.unitsStyle = .abbreviated
        formatter.allowedUnits = seconds >= 86_400 ? [.day, .hour] : [.hour, .minute]
        formatter.maximumUnitCount = 2
        return formatter.string(from: seconds) ?? ""
    }

    static func expiry(_ expiry: ResetExpiry, now: Date) -> String {
        switch expiry {
        case .unknown: return "Expiry unknown"
        case .none: return "No expiry"
        case .deadline(let deadline):
            if deadline <= now { return "Deadline passed · \(date(deadline))" }
            return "Expires \(date(deadline)) · \(duration(deadline.timeIntervalSince(now))) left"
        }
    }

    static func range(from: Date, through: Date) -> String {
        if from == through { return date(through) }
        let end = Calendar.current.isDate(from, inSameDayAs: through)
            ? through.formatted(date: .omitted, time: .shortened) : date(through)
        return "\(date(from)) – \(end)"
    }
}

extension ResetAccountEvidence {
    /// Count of currently known available reset credits (fresh provider balance or manual active grants).
    func availableResetCreditCount(at now: Date) -> Int {
        switch providerCredits {
        case .current(let check) where check.isFresh(at: now):
            return max(0, check.availableCount ?? 0)
        case .manualOnly:
            return manualCredits(at: now).count
        case .current, .stale, .unavailable, .unchecked, .credentialAccessDisabled:
            return 0
        }
    }
}

extension ResetWindow {
    var studioTitle: String {
        switch self {
        case .session: "Session"
        case .weekly: "Weekly"
        case .monthly: "Monthly"
        }
    }
}

extension ResetCoverage {
    var studioTitle: String {
        switch self {
        case .unknown: "Coverage unknown"
        case .session: "Session"
        case .weekly: "Weekly"
        case .monthly: "Monthly"
        case .sessionAndWeekly: "Session and Weekly"
        case .fableWeekly: "Fable Weekly"
        case .sessionAndFableWeekly: "Session and Fable Weekly"
        }
    }
}

extension ResetPlan {
    var studioTitle: String {
        switch self {
        case .unknown: "Plan unknown"
        case .go: "Go"
        case .pro100: "Pro 100"
        case .pro200: "Pro 200"
        case .pro500: "Pro 500"
        case .businessStandard: "Business Standard"
        case .businessPremium: "Business Premium"
        case .max5x: "Max 5×"
        case .max20x: "Max 20×"
        default: rawValue.capitalized
        }
    }
}

extension ResetHistoryEvent {
    var studioTitle: String {
        switch kind {
        case .scheduledRenewal: "Scheduled refill"
        case .observedRefill: "Refill observed"
        case .providerRefill: "Automatic refill confirmed"
        case .grant: "Credit granted"
        case .confirmedUse: "Credit use confirmed"
        case .expiration: "Credit deadline passed"
        }
    }

    var studioSource: String {
        switch source {
        case .codexAppServer: "Codex app server"
        case .claudeCode: "Claude Code"
        case .claudeOAuth: "Claude usage"
        case .claudeStatusLine: "Claude status line"
        case .scheduledWindow: "Provider refill schedule"
        case .manual: "Recorded locally"
        case .knownDeadline: "Known credit deadline"
        }
    }
}

struct ResetCreditPanel: View {
    @ObservedObject var model: StudioViewModel
    let account: ProviderAccount
    let quota: StudioAccountQuota?
    @State private var edit: ResetLocalEdit?
    @State private var showDetails = false

    private var now: Date { model.clockNow }
    private var evidence: ResetAccountEvidence? { model.studioResetEvidence(for: account.id) }
    private var manual: [ResetCredit] { evidence?.manualCredits(at: now) ?? [] }
    private var pastClaudeDeadlines: [ResetCredit] {
        guard account.provider == .claude, canEdit, let history = evidence?.activeHistory else { return [] }
        return history.credits.compactMap { row in
            let credit = row.credit
            guard credit.source == .manual, row.confirmedUsedAt == nil, row.firstSeenAt <= now,
                  credit.expiry.hasPassed(at: now) else { return nil }
            return credit
        }
    }
    private var canEdit: Bool {
        model.resetHistoryStore != nil && model.displaySettings.isProviderEnabled(account.provider)
            && evidence?.activeScope != nil
    }

    var body: some View {
        SettingsCard("Reset credits") {
            if ResetProfileKey(account: account) == nil {
                Text("Reset credit data is unavailable for \(account.provider.displayName).")
                    .studioResetNote()
            } else {
                VStack(alignment: .leading, spacing: 6) { summary }
                if let scope = evidence?.activeScope {
                    if account.provider == .claude {
                        HStack(spacing: 8) {
                            Text(scope.plan.studioTitle).studioResetNote()
                            if canEdit {
                                Button("Claude plan or login…") { edit = .claudePlan }
                                    .buttonStyle(.link)
                            }
                        }
                    }
                    if canEdit {
                        if let edit {
                            StudioRule()
                            ResetLocalEditor(model: model, account: account, scope: scope, edit: edit) {
                                self.edit = nil
                            }.id(edit.id)
                        } else {
                            Button(account.provider == .claude ? "Record a Claude reset…" : "Record a grant…") {
                                edit = .grant
                            }
                                .buttonStyle(StudioButton())
                        }
                    }
                }
            }
        }
        .onChange(of: evidence?.activeScope) { _, _ in edit = nil; showDetails = false }
        .onChange(of: canEdit) { _, allowed in if !allowed { edit = nil } }
    }

    @ViewBuilder private var summary: some View {
        let details = evidence?.providerCreditDetails(at: now) ?? []
        switch evidence?.providerCredits {
        case _ where account.provider == .claude:
            Label("Claude reset balance unknown", systemImage: "ticket").studioHeading(16)
            Text("For this account, check Limit resets in Claude → Settings → Usage.").studioResetNote()
        case .current(let check), .stale(let check):
            if case .current = evidence?.providerCredits, check.isFresh(at: now), let count = check.availableCount {
                let revisedDetails = check.detailCompleteness == .complete && details.count != count
                if count == 0 {
                    Label("0 credits available", systemImage: "ticket").studioHeading(16)
                } else if revisedDetails {
                    Label("\(count) reported at check", systemImage: "ticket").studioHeading(16)
                    Text("\(details.count) still listed locally after deadlines and recorded uses. Check the provider for the current balance.")
                        .studioResetNote()
                } else {
                    Label(count == 1 ? "1 credit available" : "\(count) credits available", systemImage: "ticket")
                        .studioHeading(16)
                }
                checkTime(check.checkedAt)
                if count > 0 {
                    if check.detailCompleteness != .complete {
                        Text(check.detailCompleteness == .partial
                             ? "Partial details · \(details.count) listed locally"
                             : "Credit details unavailable")
                            .studioResetNote()
                    }
                    if !details.isEmpty {
                        let coverage = Set(details.map(\.coverage))
                        Text(coverage.map(\.studioTitle).sorted().joined(separator: " · ")).studioResetNote()
                    }
                    if !revisedDetails || !details.isEmpty { expirySummary(details) }
                }
            } else {
                Label("Credit check is stale", systemImage: "clock").studioHeading(16)
                if let count = check.availableCount { Text("Last reported balance · \(count)").studioResetNote() }
                checkTime(check.checkedAt)
            }
        case .manualOnly:
            Label("Provider balance unavailable", systemImage: "ticket").studioHeading(16)
            Text("This account has no configured Codex CLI profile for a credit check.").studioResetNote()
        case .credentialAccessDisabled:
            Label("Credit checks are disabled", systemImage: "ticket").studioHeading(16)
        case .unavailable(let checkedAt):
            Label("Provider balance unavailable", systemImage: "ticket").studioHeading(16)
            checkTime(checkedAt)
        case .unchecked, nil:
            Label("Credit balance unknown", systemImage: "ticket").studioHeading(16)
            Text("No provider credit check is available yet.").studioResetNote()
        }

        if !manual.isEmpty {
            Label(manual.count == 1 ? "1 credit recorded manually" : "\(manual.count) credits recorded manually",
                  systemImage: "pencil.line").studioHeading(13)
            ForEach(manual) { credit in
                Text("\(credit.coverage.studioTitle) · \(StudioResetText.expiry(credit.expiry, now: now))")
                    .studioResetNote()
            }
        }

        let past = pastClaudeDeadlines
        if !details.isEmpty || (canEdit && !manual.isEmpty) || !past.isEmpty {
            DisclosureGroup("Credit details", isExpanded: $showDetails) {
                VStack(alignment: .leading, spacing: 9) {
                    ForEach(details + manual + past) { credit in creditRow(credit) }
                }.padding(.top, 8)
            }
        }
    }

    private func checkTime(_ date: Date) -> some View {
        Text("Balance checked \(StudioResetText.date(date))").studioResetNote()
    }

    @ViewBuilder private func expirySummary(_ details: [ResetCredit]) -> some View {
        switch evidence?.providerExpiry(at: now) {
        case .nearestKnown(let deadline):
            Text("Nearest known deadline · \(StudioResetText.expiry(.deadline(deadline), now: now))")
                .studioResetNote()
            let windows = details.filter { $0.expiry.date == deadline }.reduce(into: Set<ResetWindow>()) {
                $0.formUnion($1.coverage.windows)
            }
            if !windows.isEmpty {
                let notes = ResetWindow.allCases.filter(windows.contains).compactMap { window -> String? in
                    guard let refill = scheduledRefill(for: window) else { return nil }
                    let schedule = "\(window.studioTitle) refill \(StudioResetText.date(refill))"
                    if deadline == refill { return "\(schedule) · Same time as expiry" }
                    let order = deadline < refill ? "before" : "after"
                    let interval = StudioResetText.duration(abs(refill.timeIntervalSince(deadline)))
                    return "\(schedule) · Expiry \(interval) \(order)"
                }
                ForEach(notes, id: \.self) { Text($0).studioResetNote() }
            }
        case .noExpiry: Text("No expiry on the listed credits").studioResetNote()
        case .unknown, .unavailable: Text("Expiry unknown").studioResetNote()
        case .noneAvailable, nil: EmptyView()
        }
    }

    private func scheduledRefill(for window: ResetWindow) -> Date? {
        guard account.provider != .codex || evidence?.activeScope != nil,
              let quota, !quota.isCached,
              let metric = quota.currentMetric(for: window, at: now),
              let refill = metric.resetsAt, refill > now else { return nil }
        return refill
    }

    private func creditRow(_ credit: ResetCredit) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(credit.coverage.studioTitle).font(.system(size: 12, weight: .medium))
            Text(StudioResetText.expiry(credit.expiry, now: now)).studioResetNote()
            if let grantedAt = credit.grantedAt {
                Text("Granted \(StudioResetText.date(grantedAt))").studioResetNote()
            }
            if credit.source == .manual { Text("Recorded locally").studioResetNote() }
            if canEdit {
                HStack(spacing: 12) {
                    if !credit.expiry.hasPassed(at: now) {
                        Button("Mark used…") { edit = .used(credit) }
                            .buttonStyle(.link)
                            .accessibilityLabel("Mark \(credit.coverage.studioTitle) credit used")
                    }
                    if account.provider == .claude, credit.source == .manual, credit.grantedAt != nil {
                        Button("Correct expiry…") { edit = .correctExpiry(credit) }
                            .buttonStyle(.link)
                            .accessibilityLabel("Correct expiry for \(credit.coverage.studioTitle) credit")
                    }
                }
            }
        }
    }
}

enum ResetLocalEdit {
    case grant
    case correctExpiry(ResetCredit)
    case used(ResetCredit)
    case observed(ResetHistoryEvent)
    case claudePlan

    var id: String {
        switch self {
        case .grant: "grant"
        case .correctExpiry(let credit): "expiry-\(credit.id)"
        case .used(let credit): "used-\(credit.id)"
        case .observed(let event): "observed-\(event.id)"
        case .claudePlan: "claude-plan"
        }
    }

    var title: String {
        switch self {
        case .grant: "Record a reset grant"
        case .correctExpiry: "Correct the recorded expiry"
        case .used: "Mark a credit used"
        case .observed: "Confirm what caused this refill"
        case .claudePlan: "Claude plan and login"
        }
    }
}

struct ResetLocalEditor: View {
    @ObservedObject var model: StudioViewModel
    let account: ProviderAccount
    let scope: ResetScope
    let edit: ResetLocalEdit
    let onClose: () -> Void
    @State private var coverage: ResetCoverage = .unknown
    @State private var plan: ResetPlan
    @State private var newLogin = false
    @State private var enteredAt: Date
    @State private var deadline: Date
    @State private var expiryChoice: ExpiryChoice = .unknown
    @State private var classification: ResetHistoryEvent.Kind?
    @State private var linkedCreditID: String?
    @State private var error: String?
    @State private var possibleDuplicate: ResetCredit?
    @State private var submission: Submission?
    @FocusState private var coverageFocused: Bool

    private enum ExpiryChoice: String, CaseIterable {
        case unknown = "Unknown"
        case none = "No expiry"
        case deadline = "Known deadline"
    }

    private enum Change: Sendable {
        case grant(ResetCoverage, ResetExpiry, Date, confirmedDuplicateID: String?)
        case correctExpiry(ResetCredit, ResetExpiry)
        case confirmation(ResetHistoryEvent.Kind, ResetCoverage, Date, Date, creditID: String?, observationID: ResetHistoryEvent.ID?)
        case plan(ResetPlan, newLogin: Bool)
    }

    private struct Submission: Sendable, Identifiable {
        let id = UUID()
        let store: ResetHistoryStore
        let account: ProviderAccount
        let scope: ResetScope
        let credentialUseAllowed: Bool
        let change: Change

        func write() throws {
            try Task.checkCancellation()
            let now = Date()
            let current = try store.evidence(for: account, credentialUseAllowed: credentialUseAllowed, at: now)
            guard current?.activeScope == scope else { throw ResetHistoryError.scopeChanged }
            try Task.checkCancellation()
            switch change {
            case .grant(let coverage, let expiry, let date, let confirmedDuplicateID):
                _ = try store.recordManualGrant(in: scope, id: id, coverage: coverage,
                                                expiry: expiry, grantedAt: date, now: now,
                                                confirmedDuplicateID: confirmedDuplicateID)
            case .correctExpiry(let credit, let expiry):
                try store.correctClaudeGrantExpiry(in: scope, credit: credit, to: expiry, now: now)
            case .confirmation(let kind, let coverage, let from, let through, let creditID, let observationID):
                try store.confirm(in: scope, kind: kind, id: id, coverage: coverage, from: from, through: through,
                                  creditID: creditID, observationID: observationID, now: now)
            case .plan(let plan, let newLogin):
                _ = try store.configureClaudeAccount(account, plan: plan, newLogin: newLogin, at: now, expectedScope: scope)
            }
        }
    }

    init(model: StudioViewModel, account: ProviderAccount, scope: ResetScope, edit: ResetLocalEdit, onClose: @escaping () -> Void) {
        self.model = model
        self.account = account
        self.scope = scope
        self.edit = edit
        self.onClose = onClose
        _plan = State(initialValue: scope.plan)
        _enteredAt = State(initialValue: model.clockNow)
        var initialDeadline = model.clockNow.addingTimeInterval(86_400)
        var initialChoice = ExpiryChoice.unknown
        if case .correctExpiry(let credit) = edit {
            switch credit.expiry {
            case .unknown: break
            case .none: initialChoice = .none
            case .deadline(let deadline):
                initialChoice = .deadline
                initialDeadline = deadline
            }
        }
        _deadline = State(initialValue: initialDeadline)
        _expiryChoice = State(initialValue: initialChoice)
    }

    private var enteredExpiry: ResetExpiry {
        switch expiryChoice {
        case .unknown: .unknown
        case .none: .none
        case .deadline: .deadline(deadline)
        }
    }

    private var saveButtonWidth: CGFloat {
        if case .grant = edit, scope.provider == .claude { return 122 }
        return 72
    }

    @ViewBuilder private var expiryFields: some View {
        Picker("Expiry", selection: $expiryChoice) {
            ForEach(ExpiryChoice.allCases, id: \.self) { Text($0.rawValue).tag($0) }
        }
        if expiryChoice == .deadline {
            DatePicker("Deadline", selection: $deadline, displayedComponents: [.date, .hourAndMinute])
        }
    }

    private var linkableCredits: [ResetCredit] {
        guard case .observed(let event) = edit, classification == .confirmedUse,
              let history = model.studioResetEvidence(for: account.id)?.activeHistory, history.scope == scope else { return [] }
        return history.credits.compactMap { row in
            let credit = row.credit
            guard row.confirmedUsedAt == nil, (credit.grantedAt ?? row.firstSeenAt) <= event.through,
                  !credit.expiry.hasPassed(at: event.from),
                  event.coverage.windows.isSubset(of: credit.coverage.windows) else { return nil }
            return credit
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            Text(edit.title).studioHeading(13)
            Text(account.displayName).studioResetNote()
            Group {
                switch edit {
                case .grant:
                    if scope.provider == .claude {
                        Text("Match the reset type and deadline shown in Claude. Leave expiry unknown if you can’t verify it.")
                            .studioResetNote()
                    }
                    Picker("Coverage", selection: $coverage) {
                        ForEach(ResetCoverage.allCases.filter { scope.provider == .claude || ($0 != .fableWeekly && $0 != .sessionAndFableWeekly) }, id: \.self) {
                            Text(scope.provider == .claude && $0 == .session ? "Five-hour session" : $0.studioTitle).tag($0)
                        }
                    }.focused($coverageFocused)
                    DatePicker("Granted at", selection: $enteredAt, displayedComponents: [.date, .hourAndMinute])
                    expiryFields
                case .correctExpiry(let credit):
                    if let grantedAt = credit.grantedAt {
                        Text("\(credit.coverage.studioTitle) · Granted \(StudioResetText.date(grantedAt))").studioResetNote()
                    }
                    expiryFields
                case .used(let credit):
                    Text(scope.provider == .claude ? "After you use Reset for free in Claude, record the time here."
                         : "Record a credit you already used in the provider.").studioResetNote()
                    Text("\(credit.coverage.studioTitle) · \(StudioResetText.expiry(credit.expiry, now: model.clockNow))")
                        .studioResetNote()
                    DatePicker("Used at", selection: $enteredAt, displayedComponents: [.date, .hourAndMinute])
                case .observed(let event):
                    Text(StudioResetText.range(from: event.from, through: event.through)).studioResetNote()
                    Picker("Cause", selection: $classification) {
                        Text("Choose a confirmed cause").tag(nil as ResetHistoryEvent.Kind?)
                        Text("Provider refilled automatically").tag(Optional(ResetHistoryEvent.Kind.providerRefill))
                        Text("I used a reset credit").tag(Optional(ResetHistoryEvent.Kind.confirmedUse))
                    }.onChange(of: classification) { _, _ in linkedCreditID = nil }
                    if !linkableCredits.isEmpty {
                        Picker("Credit used", selection: $linkedCreditID) {
                            Text("Credit unidentified").tag(nil as String?)
                            ForEach(linkableCredits) { credit in
                                let detail = credit.grantedAt.map { "Granted \(StudioResetText.date($0))" }
                                    ?? StudioResetText.expiry(credit.expiry, now: model.clockNow)
                                Text("\(credit.coverage.studioTitle) · \(detail)").tag(Optional(credit.id))
                            }
                        }
                    }
                case .claudePlan:
                    Picker("Current plan", selection: $plan) {
                        ForEach([ResetPlan.unknown, .free, .pro, .max, .max5x, .max20x, .ultra, .team, .enterprise], id: \.self) {
                            Text($0.studioTitle).tag($0)
                        }
                    }
                    Toggle("This profile is signed into a different Claude account", isOn: $newLogin)
                    if newLogin { Text("Future readings will start a separate local history.").studioResetNote() }
                }
            }.disabled(submission != nil)

            if let error {
                Label(error, systemImage: "exclamationmark.circle").font(.system(size: 12)).foregroundStyle(StudioTheme.hot)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: 8) {
                Button(action: submit) {
                    Text(submission != nil ? "Saving…" : possibleDuplicate != nil ? "Save separate grant" : "Save record")
                        .frame(minWidth: saveButtonWidth)
                }.buttonStyle(.borderedProminent)
                    .disabled(isIncomplete || submission != nil)
                Button("Cancel", action: onClose).buttonStyle(StudioButton())
                    .keyboardShortcut(.cancelAction)
                    .disabled(submission != nil)
            }
            if let possibleDuplicate, let grantedAt = possibleDuplicate.grantedAt {
                Label("A matching grant is already recorded.", systemImage: "exclamationmark.circle").studioHeading(13)
                Text("Granted \(StudioResetText.date(grantedAt)) · \(StudioResetText.expiry(possibleDuplicate.expiry, now: model.clockNow))")
                    .studioResetNote()
            }
        }
        .onChange(of: coverage) { _, _ in possibleDuplicate = nil }
        .onChange(of: enteredAt) { _, _ in possibleDuplicate = nil }
        .onChange(of: enteredExpiry) { _, _ in possibleDuplicate = nil }
        .onAppear { if case .grant = edit { coverageFocused = true } }
        .task(id: submission?.id) {
            if let submission { await save(submission) }
        }
    }

    private var isIncomplete: Bool {
        switch edit {
        case .correctExpiry(let credit): enteredExpiry == credit.expiry
        case .observed: classification == nil
        case .claudePlan: plan == scope.plan && !newLogin
        default: false
        }
    }

    private func submit() {
        guard submission == nil else { return }
        guard let store = model.resetHistoryStore,
              model.enabledAccounts.contains(where: { $0.id == account.id && ResetProfileKey(account: $0) == scope.profile }),
              model.studioResetEvidence(for: account.id)?.activeScope == scope else {
            error = "This account has changed or is read-only. Reopen its reset controls."
            return
        }
        let now = Date()
        let change: Change
        switch edit {
        case .grant:
            guard enteredAt <= now, expiryChoice != .deadline || deadline > enteredAt else {
                error = "Choose a grant time in the past and a deadline after the grant."
                return
            }
            change = .grant(coverage, enteredExpiry, enteredAt, confirmedDuplicateID: possibleDuplicate?.id)
        case .correctExpiry(let credit):
            guard let grantedAt = credit.grantedAt, enteredExpiry.date.map({ $0 > grantedAt }) ?? true else {
                error = "Choose a deadline after the grant."
                return
            }
            change = .correctExpiry(credit, enteredExpiry)
        case .used(let credit):
            guard enteredAt <= now, credit.grantedAt.map({ $0 <= enteredAt }) ?? true,
                  !credit.expiry.hasPassed(at: enteredAt) else {
                error = "Choose a use time after the grant, before expiry and no later than now."
                return
            }
            change = .confirmation(.confirmedUse, credit.coverage, enteredAt, enteredAt, creditID: credit.id, observationID: nil)
        case .observed(let event):
            guard let classification else { return }
            let linked = linkableCredits.first { $0.id == linkedCreditID }
            guard linkedCreditID == nil || linked != nil else {
                error = "The selected credit changed. Choose an available record before saving."
                return
            }
            change = .confirmation(classification, linked?.coverage ?? event.coverage, event.from, event.through,
                                   creditID: linked?.id, observationID: event.id)
        case .claudePlan:
            change = .plan(plan, newLogin: newLogin)
        }
        error = nil
        submission = Submission(store: store, account: account, scope: scope,
                                credentialUseAllowed: model.fetchPreferences.credentialUseAllowed, change: change)
    }

    private func save(_ request: Submission) async {
        guard !Task.isCancelled, model.resetHistoryStore != nil else { return }
        let work = Task.detached(priority: .userInitiated) { try request.write() }
        defer {
            if !Task.isCancelled && submission?.id == request.id { submission = nil }
        }
        do {
            try await withTaskCancellationHandler { try await work.value } onCancel: { work.cancel() }
            model.reloadResetEvidence()
            guard !Task.isCancelled, submission?.id == request.id else { return }
            onClose()
        } catch {
            guard !Task.isCancelled, submission?.id == request.id else { return }
            switch error {
            case ResetHistoryError.possibleDuplicateGrant(let credit):
                possibleDuplicate = credit
                model.reloadResetEvidence()
            case ResetHistoryError.scopeChanged:
                self.error = "The account or plan changed. Reopen its reset controls."
                model.reloadResetEvidence()
            case ResetHistoryError.invalidEvidence:
                self.error = "This record was rejected. Check the dates or reopen the latest history before trying again."
                model.reloadResetEvidence()
            default:
                self.error = "Couldn’t save to local reset history. Try again after refreshing the account."
            }
        }
    }

}

extension View {
    func studioResetNote() -> some View {
        font(.system(size: 12))
            .foregroundStyle(StudioTheme.sub)
            .fixedSize(horizontal: false, vertical: true)
    }
}
