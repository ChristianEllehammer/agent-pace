import SwiftUI

private struct StudioPacingStartsWeeklyKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    var studioPacingStartsWeekly: Bool {
        get { self[StudioPacingStartsWeeklyKey.self] }
        set { self[StudioPacingStartsWeeklyKey.self] = newValue }
    }
}

extension PaceStatus {
    var ink: Color { switch self { case .good: StudioTheme.good; case .pace: StudioTheme.pace; case .hot: StudioTheme.hot } }
    var tone: Color { switch self { case .good: StudioTheme.mint; case .pace: StudioTheme.blue; case .hot: StudioTheme.coral } }
    var symbol: String { switch self { case .good: "arrow.up.right"; case .pace: "waveform.path.ecg"; case .hot: "arrow.down.right" } }
    var label: String { switch self { case .good: "Under pace"; case .pace: "On pace"; case .hot: "Over pace" } }
}

// Units on both axes are percentage points. For a workweek the horizontal
// axis measures scheduled time, and the countdown still uses wall time.
struct PaceProjection {
    let metric: QuotaWindowMetrics
    let now: Date
    let schedule: PaceScheduleMode
    let reserve: Double
    let remaining: Double
    let rate: Double

    init(_ metric: QuotaWindowMetrics, now: Date, schedule: PaceScheduleMode, multiplier: Double = 1, reserve: Double = 0) {
        self.metric = metric
        self.now = now
        self.schedule = schedule
        self.reserve = reserve
        let target = metric.effectiveTimeLeftPercent(at: now, schedule: schedule)
        remaining = target
        rate = target < 100 ? (100 - metric.leftPercent) / (100 - target) * multiplier : 0
    }

    var elapsed: Double { 100 - remaining }
    var left: Double { metric.leftPercent }
    var end: Double { left - rate * remaining }
    var valid: Bool { (metric.resetsAt ?? now) > now && elapsed > 0 && remaining > 0 }
    var status: PaceStatus { end < reserve ? .hot : end < reserve + 5 ? .pace : .good }

    private func duration(_ seconds: TimeInterval) -> String {
        let mins = max(1, Int(seconds / 60))
        if mins >= 1440 { return "\(mins / 1440)d \(mins % 1440 / 60)h" }
        if mins >= 60 { return String(format: "%dh %02dm", mins / 60, mins % 60) }
        return "\(mins)m"
    }

    // Invert the model's schedule so a Friday forecast skips the weekend.
    private func seconds(to level: Double) -> Double {
        guard let reset = metric.resetsAt, rate > 0, left > level else { return 0 }
        let span = max(0, reset.timeIntervalSince(now))
        let usedTime = min(remaining, (left-level)/rate)
        guard schedule == .workdays5 && metric.isWeeklyWindow else { return span * usedTime / remaining }
        var lo = 0.0, hi = span
        for _ in 0..<18 {
            let mid = (lo+hi)/2
            let target = metric.effectiveTimeLeftPercent(at: now.addingTimeInterval(mid), schedule: schedule)
            if target > remaining-usedTime { lo = mid } else { hi = mid }
        }
        return hi
    }

    var headline: String {
        if metric.resetsAt == nil { return "Reset time unavailable" }
        if (metric.resetsAt ?? now) <= now { return "Awaiting reset" }
        if left <= reserve { return reserve > 0 ? "Reserve already reached" : "Quota depleted" }
        guard valid else { return "Waiting for usage data" }
        if end >= reserve { return "Lasts until reset" }
        return (reserve > 0 ? "Reaches reserve in " : "Runs out in ") + duration(seconds(to: reserve))
    }

    var extra: String {
        guard valid, let reset = metric.resetsAt, left > 0 else { return "" }
        if end < 0 { return duration(reset.timeIntervalSince(now)-seconds(to: 0)) + " early" }
        if rate > 0 && 1/rate >= 1.15 { return String(format: "%.1f× headroom", 1/rate) }
        return ""
    }
}

struct PacingLabPane: View {
    @ObservedObject var model: StudioViewModel
    var onBack: (() -> Void)? = nil
    @Environment(\.studioPacingStartsWeekly) private var startsWeekly
    @State private var weeklyOverride: Bool?
    @State private var usage = 100.0
    @State private var reserve = 0.0
    private var weekly: Bool { weeklyOverride ?? startsWeekly }

    private struct AccountChoice: Identifiable {
        let id: String
        let title: String
        let provider: TrackedProvider
        let quota: StudioAccountQuota?
    }

    private var choices: [AccountChoice] {
        let quotas = model.studioAccountQuotas
        let withQuota = quotas.map { AccountChoice(id: $0.id, title: $0.title, provider: $0.provider, quota: $0) }
        let quotaIDs = Set(quotas.map(\.id))
        let withoutQuota = model.enabledAccounts.filter { account in
            model.resetEvidence[account.id] != nil && !quotaIDs.contains(account.id)
        }.map { AccountChoice(id: $0.id, title: $0.accountDisplayTitle, provider: $0.provider, quota: nil) }
        return withQuota + withoutQuota
    }

    var body: some View {
        let choices = choices
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                StudioHeader(model: model, title: "Pacing", onBack: onBack)
                if let choice = choices.first(where: { $0.id == model.labAccountID }) ?? choices.first {
                    let evidence = model.resetEvidence[choice.id]
                    let primary: ResetWindow = evidence?.activeScope?.provider == .codex && evidence?.activeScope?.plan == .go
                        ? .monthly : .session
                    let window: ResetWindow = weekly ? .weekly : primary
                    let metric = choice.quota?.metric(weekly: weekly)
                    let partialUsage = choice.quota?.partial != nil
                    selectionBar(choices, selected: choice, primary: primary)
                        .padding(.bottom, 12)
                    VStack(alignment: .leading, spacing: 14) {
                        if choice.provider == .codex || choice.provider == .claude {
                            ResetAdvicePanel(model: model, evidence: evidence, window: window, accountTitle: choice.title,
                                             partialUsage: partialUsage)
                                .id(choice.id)
                        }
                        if let quota = choice.quota, let metric, quota.isKnown(metric, at: model.clockNow),
                           !quota.isStale(at: model.clockNow) {
                            simulation(metric)
                        } else {
                            SettingsCard("Quota remaining") {
                                if let quota = choice.quota, let metric, quota.isKnown(metric, at: model.clockNow),
                                   let checked = quota.observedAt {
                                    Text("\(metric.roundedLeft)% left at last check").studioHeading(18)
                                    Text("Saved \(window.studioTitle.lowercased()) reading · \(StudioResetText.date(checked))")
                                        .studioResetNote()
                                } else {
                                    Text("No current \(window.studioTitle.lowercased()) reading").studioHeading(18)
                                }
                                Text("Refresh this account to update its quota projection.").studioResetNote()
                            }
                        }
                        if choice.provider == .codex || choice.provider == .claude {
                            ResetHistoryPanel(model: model, accountID: choice.id, window: window, evidence: evidence,
                                              weeklyReadingMissing: partialUsage && choice.quota?.metric(weekly: true) == nil)
                                .id(choice.id)
                        }
                    }
                } else { StudioEmpty(model: model) }
            }.studioPage()
        }
    }

    private func selectionBar(_ choices: [AccountChoice], selected: AccountChoice, primary: ResetWindow) -> some View {
        let accountControl = Picker("Account", selection: Binding(
            get: { selected.id }, set: { model.labAccountID = $0 }
        )) {
            ForEach(choices) { choice in Text(choice.title).tag(choice.id) }
        }.labelsHidden().frame(maxWidth: 340).accessibilityValue(selected.title).help(selected.title)

        let windowControl = Segments(second: Binding(get: { weekly }, set: { weeklyOverride = $0 }),
                                     firstTitle: selected.quota?.metric(weekly: false).map { "\(primary.studioTitle) · \($0.shortWindow)" } ?? primary.studioTitle,
                                     secondTitle: selected.quota?.metric(weekly: true).map { "Weekly · \($0.shortWindow)" } ?? "Weekly")
            .frame(width: 190)
        let cached = selected.quota?.isCached ?? false
        return ViewThatFits(in: .horizontal) {
            HStack(spacing: 10) {
                accountControl
                if cached { Label("Cached", systemImage: "clock").studioResetNote() }
                Spacer(minLength: 10)
                windowControl
            }
            VStack(alignment: .leading, spacing: 8) {
                accountControl
                if cached { Label("Cached", systemImage: "clock").studioResetNote() }
                windowControl
            }
        }
    }

    private func simulation(_ metric: QuotaWindowMetrics) -> some View {
        let forecast = PaceProjection(metric, now: model.clockNow, schedule: model.displaySettings.paceSchedule,
                                      multiplier: usage / 100, reserve: reserve)
        return ViewThatFits(in: .horizontal) {
            HStack(alignment: .top, spacing: 14) {
                projection(forecast).frame(minWidth: 320)
                simulationControls(metric).frame(width: 256)
            }
            VStack(alignment: .leading, spacing: 14) {
                projection(forecast)
                simulationControls(metric)
            }
        }
    }

    private func simulationControls(_ metric: QuotaWindowMetrics) -> some View {
        VStack(spacing: 14) {
            experiment
            SettingsCard("Window") {
                LabeledContent(weekly ? "Pacing schedule" : "Length",
                               value: weekly ? model.displaySettings.paceSchedule.shortLabel : "\(metric.label) · \(metric.shortWindow)")
                StudioRule()
                HStack(alignment: .center) {
                    Text("Scheduled refill in").font(.system(size: 12.5)).foregroundStyle(StudioTheme.sub)
                    Spacer(minLength: 8)
                    ResetCountdown(resetsAt: metric.resetsAt, now: model.clockNow)
                }
            }
        }
    }

    private func projection(_ p: PaceProjection) -> some View {
        SettingsCard {
            HStack {
                Text("What-if quota projection").font(.system(size: 13, weight: .medium)).foregroundStyle(StudioTheme.sub)
                Spacer()
                HStack(alignment: .firstTextBaseline, spacing: 0) {
                    RollingNumber(value: p.metric.roundedLeft, font: .system(size: 12))
                    Text("% left now")
                }.font(.system(size: 12)).foregroundStyle(StudioTheme.sub)
            }
            Text(p.headline).studioHeading(24).foregroundStyle(p.valid ? p.status.ink : StudioTheme.sub)
            if p.valid {
                let clock = p.metric.resetClockString(from: p.now, use24Hour: model.displaySettings.use24HourClock)
                Text(p.end < 0 && !p.extra.isEmpty ? "Projected to run out \(p.extra)" : "\(Int(max(0, p.end).rounded()))% left at reset · \(clock)")
                    .font(.system(size: 12.5)).foregroundStyle(StudioTheme.sub)
                ProjectionChart(p: p).frame(height: 263)
                HStack(spacing: 14) {
                    Label("Even pace", systemImage: "line.diagonal").foregroundStyle(StudioTheme.muted)
                    Label("What-if pace ±20%", systemImage: "circle.fill").foregroundStyle(p.status.ink)
                }.font(.system(size: 11)).lineLimit(1).minimumScaleFactor(0.85)
            } else {
                Text("A forecast needs a timed window with some scheduled time elapsed and some remaining.")
                    .font(.system(size: 12.5)).foregroundStyle(StudioTheme.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var experiment: some View {
        SettingsCard {
            HStack {
                Text("Adjust forecast").font(.system(size: 13, weight: .semibold))
                Spacer()
                Button("Reset") { usage = 100; reserve = 0 }.buttonStyle(.link)
                    .font(.system(size: 12)).disabled(usage == 100 && reserve == 0)
            }
            PercentSlider(title: "Usage vs. this window’s average", value: $usage, range: 10...250, step: 5)
                .help("100% continues the average usage since this window began.")
            PercentSlider(title: "Reserve at reset", value: $reserve, range: 0...50)
        }
    }
}

struct PercentSlider: View {
    let title: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    var step: Double = 1
    var body: some View {
        VStack(spacing: 4) {
            HStack {
                Text(title).font(.system(size: 12.5))
                Spacer()
                Text("\(Int(value))%").font(.system(size: 12.5, weight: .semibold)).monospacedDigit()
            }
            Slider(value: $value, in: range, step: step) { Text(title) }
                .labelsHidden().controlSize(.small)
                .accessibilityValue("\(Int(value)) percent")
        }
    }
}

private struct ProjectionChart: View {
    let p: PaceProjection

    var body: some View {
        Canvas { context, size in
            let bottom = size.height - 34, right = size.width - 14
            func x(_ t: Double) -> CGFloat { 40 + (right-40)*t/100 }
            func y(_ v: Double) -> CGFloat { bottom - (bottom-16)*min(100,max(0,v))/100 }
            func point(_ t: Double, _ v: Double) -> CGPoint { CGPoint(x: x(t), y: y(v)) }
            func line(_ a: CGPoint, _ b: CGPoint, _ color: Color, _ width: CGFloat = 1, _ dash: [CGFloat] = []) {
                var path = Path()
                path.move(to: a)
                path.addLine(to: b)
                context.stroke(path, with: .color(color), style: StrokeStyle(lineWidth: width, dash: dash))
            }
            func label(_ text: String, _ at: CGPoint, _ anchor: UnitPoint) {
                context.draw(Text(text).font(.system(size: 11)).foregroundColor(StudioTheme.muted), at: at, anchor: anchor)
            }
            for n in stride(from: 0, through: 100, by: 25) {
                let v = Double(n)
                label("\(n)%", CGPoint(x: 32, y: y(v)), .trailing)
                line(point(0,v), point(100,v), StudioTheme.cardBorder)
            }
            let now = point(p.elapsed,p.left)
            let tone = p.status.tone
            line(point(0,100), point(100,0), StudioTheme.muted, 1, [4,5])
            line(point(p.elapsed,100), point(p.elapsed,0), StudioTheme.muted, 1, [3,4])
            func endpoint(_ factor: Double) -> CGPoint {
                let rate = p.rate*factor
                let t = rate > 0 ? min(100,p.elapsed+p.left/rate) : 100
                return point(t, p.left-rate*p.remaining)
            }
            var cone = Path()
            cone.move(to: now)
            cone.addLine(to: endpoint(1.2))
            cone.addLine(to: point(100,p.left-p.rate*1.2*p.remaining))
            cone.addLine(to: point(100,p.left-p.rate*0.8*p.remaining))
            cone.addLine(to: endpoint(0.8))
            cone.closeSubpath()
            context.fill(cone, with: .color(tone.opacity(0.16)))
            line(now, endpoint(1), tone, 2.5, [6,4])
            if p.reserve > 0 {
                line(point(0,p.reserve), point(100,p.reserve), StudioTheme.coral, 1.5, [2,3])
                label("Reserve \(Int(p.reserve))%", CGPoint(x: right, y: y(p.reserve) - 7), .trailing)
            }
            for at in [now, endpoint(1)] {
                let dot = Path(ellipseIn: CGRect(x: at.x-4.5, y: at.y-4.5, width: 9, height: 9))
                context.fill(dot, with: .color(tone))
                context.stroke(dot, with: .color(StudioTheme.cardFill), lineWidth: 2)
            }
            label("Start", CGPoint(x: 40,y: bottom+20), .leading)
            label("Reset", CGPoint(x: right,y: bottom+20), .trailing)
            let offset: CGFloat = now.x < 90 || now.x > right-50 ? -10 : bottom+20
            label("Now", CGPoint(x: now.x,y: max(7,offset)), .center)
        }
        .accessibilityLabel("Quota forecast. \(p.metric.roundedLeft)% remaining. \(p.headline).")
    }
}

private struct ResetAdvicePanel: View {
    @ObservedObject var model: StudioViewModel
    let evidence: ResetAccountEvidence?
    let window: ResetWindow
    let accountTitle: String
    let partialUsage: Bool
    @State private var workUntil: Date?
    @State private var verified: [String: Date] = [:]
    @State private var verifiedScope: ResetScope?
    @State private var checkingCredit: ResetCredit?

    private var now: Date { model.clockNow }

    var body: some View {
        SettingsCard("Reset advice") {
            if partialUsage {
                Text("Waiting for all quota windows").studioHeading(18)
                Text("Reset advice needs a complete account reading to compare which limit could block work first.")
                    .studioResetNote()
            } else if let evidence {
                let advice = ResetAdvice.recommend(from: evidence, at: now, workUntil: workUntil, calendar: .current,
                                                   manualCreditsVerifiedAt: evidence.activeScope == verifiedScope ? verified : [:])
                adviceContent(advice)
            } else {
                Text("Waiting for reset evidence").studioHeading(18)
                Text("Refresh this account to check for usage history and credits.").studioResetNote()
            }
        }
        .onChange(of: evidence?.activeScope) { _, _ in
            verified.removeAll()
            verifiedScope = nil
            checkingCredit = nil
        }
        .onChange(of: model.resetHistoryStore != nil) { _, allowed in
            if !allowed {
                verified.removeAll()
                verifiedScope = nil
                checkingCredit = nil
            }
        }
    }

    private func adviceContent(_ advice: ResetAdvice.Result) -> some View {
        let title = actionTitle(advice.action)
        let limiting = ResetWindow.allCases.filter { advice.limitingWindows.contains($0) }.map(\.studioTitle)
        let windowEstimate = advice.windows.first { $0.window == window }
        let reason = leadReason(advice)

        return Group {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text(title).studioHeading(20)
                    Spacer(minLength: 8)
                    workControl
                }
                VStack(alignment: .leading, spacing: 6) {
                    Text(title).studioHeading(20)
                    workControl
                }
            }
            VStack(alignment: .leading, spacing: 6) {
                if !limiting.isEmpty {
                    Text("First limit at risk · \(limiting.joined(separator: " and "))")
                        .font(.system(size: 12, weight: .semibold))
                }
                if let candidate = advice.selectedCredit {
                    let expiry = StudioResetText.expiry(candidate.credit.expiry, now: now)
                    Text("Credit to check · \(candidate.credit.coverage.studioTitle) · \(expiry)").studioResetNote()
                }
                if let reason { Text(reason.message).studioResetNote() }
                if let estimate = windowEstimate {
                    Text("\(window.studioTitle) time to empty without a refill · \(emptyRange(estimate))").studioResetNote()
                    if let recent = estimate.recent.pointsPerHour, let typical = estimate.comparable.pointsPerHour {
                        Text("Use per hour · \(rateLabel(recent)) recent · \(rateLabel(typical)) typical (percentage points)")
                            .studioResetNote()
                    }
                }
                if !advice.reasons.contains(.workEnded) {
                    let check = advice.nextCheckAt <= now ? "Check now" : "Check again \(StudioResetText.date(advice.nextCheckAt))"
                    Text("\(confidence(advice.confidence)) confidence · \(check)").studioResetNote()
                }
            }
            if !advice.windows.isEmpty || !advice.candidates.isEmpty {
                DisclosureGroup("Usage evidence and eligibility") {
                    VStack(alignment: .leading, spacing: 10) {
                        if let estimate = windowEstimate { estimateDetail(estimate) }
                        if let through = advice.compareThrough {
                            Text("Compared through \(StudioResetText.date(through))").studioResetNote()
                        }
                        ForEach(advice.candidates, id: \.credit.id) { candidate in
                            candidateRow(candidate)
                        }
                        ForEach(Array(distinctReasons(advice.reasons).filter { $0 != reason }.enumerated()), id: \.offset) { _, additional in
                            Text(additional.message).studioResetNote()
                        }
                    }.padding(.top, 8)
                }
            }
        }
    }

    private var workControl: some View {
        Menu {
            Button("Until scheduled refill") { workUntil = nil }
            ForEach([1, 2, 4, 8], id: \.self) { hours in
                Button(hours == 1 ? "For one more hour" : "For \(hours) more hours") {
                    workUntil = now.addingTimeInterval(Double(hours) * 3600)
                }
            }
        } label: {
            Text(workUntil.map { "Work until \(StudioResetText.date($0))" } ?? "Work until refill")
        }
        .fixedSize(horizontal: true, vertical: false)
        .accessibilityLabel("Planned work end")
        .accessibilityValue(workUntil.map(StudioResetText.date) ?? "Scheduled refill")
    }

    private func actionTitle(_ action: ResetAdvice.Action) -> String {
        switch action {
        case .wait: "Wait for now"
        case .checkAgain: "Check again before deciding"
        case .checkProvider: "Check the provider"
        case .considerUsing: "Consider a reset"
        }
    }

    private func leadReason(_ advice: ResetAdvice.Result) -> ResetAdvice.Reason? {
        advice.reasons.first(where: {
            switch $0 {
            case .sparseUsage, .ratesDisagree, .alreadyDepleted, .teamLimits, .scheduleMayChange: false
            default: true
            }
        }) ?? advice.reasons.first
    }

    private func distinctReasons(_ reasons: [ResetAdvice.Reason]) -> [ResetAdvice.Reason] {
        reasons.reduce(into: []) { if !$0.contains($1) { $0.append($1) } }
    }

    private func confidence(_ confidence: ResetAdvice.Confidence) -> String {
        switch confidence {
        case .low: "Low"
        case .moderate: "Moderate"
        case .high: "High"
        }
    }

    private func emptyRange(_ estimate: ResetAdvice.WindowEstimate) -> String {
        guard let earliest = estimate.earliestEmpty else {
            if estimate.recent.pointsPerHour == 0 && estimate.comparable.pointsPerHour == 0 {
                return "No use at either measured pace"
            }
            return "Not enough data"
        }
        if estimate.leftPercent == 0 { return "Already depleted" }
        if let latest = estimate.latestEmpty {
            return StudioResetText.range(from: earliest, through: latest)
        }
        return "As early as \(StudioResetText.date(earliest))"
    }

    private func estimateDetail(_ estimate: ResetAdvice.WindowEstimate) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text("\(estimate.window.studioTitle) · \(estimate.leftPercent.formatted(.number.precision(.fractionLength(0...1))))% left")
                .font(.system(size: 12, weight: .semibold)).monospacedDigit()
            Text("Usage checked \(StudioResetText.date(estimate.observedAt))").studioResetNote()
            Text("Scheduled refill \(StudioResetText.date(estimate.scheduledRefill))").studioResetNote()
            Text("Recent · \(velocity(estimate.recent))").studioResetNote()
            Text("Typical · \(velocity(estimate.comparable))").studioResetNote()
        }
    }

    private func velocity(_ value: ResetAdvice.Velocity) -> String {
        let rate = value.pointsPerHour.map { "\(rateLabel($0)) percentage points/hour" } ?? "Rate unknown"
        guard value.intervalCount > 0 else { return rate }
        return "\(rate) · \(StudioResetText.duration(value.observedDuration)) observed across \(value.dayCount) \(value.dayCount == 1 ? "day" : "days")"
    }

    private func rateLabel(_ value: Double) -> String {
        value.formatted(.number.precision(.fractionLength(0...1)))
    }

    private func candidateRow(_ candidate: ResetAdvice.Candidate) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            StudioRule()
            Text(candidate.credit.coverage.studioTitle).font(.system(size: 12, weight: .semibold))
            Text(StudioResetText.expiry(candidate.credit.expiry, now: now)).studioResetNote()
            Text(eligibility(candidate.eligibility)).studioResetNote()
            if !candidate.mayChangeSchedule.isEmpty {
                let windows = ResetWindow.allCases.filter(candidate.mayChangeSchedule.contains).map(\.studioTitle)
                Text("May move the next \(windows.joined(separator: " and ")) refill").studioResetNote()
            }
            ForEach(Array(distinctReasons(candidate.reasons).enumerated()), id: \.offset) { _, reason in
                Text(reason.message).studioResetNote()
            }
            if candidate.credit.source == .manual, model.resetHistoryStore != nil,
               candidate.eligibility == .needsProviderCheck, candidate.benefit != .none {
                if checkingCredit?.id == candidate.credit.id {
                    Text("Confirm that you can see this credit for \(accountTitle) in the provider’s usage settings.")
                        .studioResetNote()
                    HStack {
                        Button("I checked this credit") {
                            guard model.resetHistoryStore != nil, let scope = evidence?.activeScope else { return }
                            if scope != verifiedScope { verified.removeAll() }
                            verifiedScope = scope
                            verified[candidate.credit.id] = now
                            checkingCredit = nil
                        }.buttonStyle(StudioButton())
                        Button("Cancel") { checkingCredit = nil }.buttonStyle(.link)
                    }
                } else {
                    Button("Verify a manual credit…") { checkingCredit = candidate.credit }.buttonStyle(.link)
                }
            }
        }
    }

    private func eligibility(_ eligibility: ResetAdvice.Eligibility) -> String {
        switch eligibility {
        case .eligible: "Meets the estimated threshold · Recheck before using"
        case .belowRequiredUse: "Below the provider’s usage threshold"
        case .needsProviderCheck: "Eligibility needs a provider check"
        case .unknownCoverage: "Eligibility unknown for this coverage"
        }
    }
}

private struct ResetHistoryPanel: View {
    @ObservedObject var model: StudioViewModel
    let accountID: String
    let window: ResetWindow
    let evidence: ResetAccountEvidence?
    let weeklyReadingMissing: Bool
    @State private var olderScope: ResetScope?
    @State private var showAll = false
    @State private var edit: ResetLocalEdit?

    private var now: Date { model.clockNow }
    private var priorHistories: [ResetHistory] {
        (evidence?.histories ?? []).reversed().filter { $0.scope != evidence?.activeScope }
    }
    private var selectedHistory: ResetHistory? {
        priorHistories.first { $0.scope == olderScope } ?? evidence?.activeHistory
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            SettingsCard("\(window.studioTitle) reset history") {
                if !priorHistories.isEmpty {
                    Picker("Plan and login", selection: $olderScope) {
                        Text("Current · \(evidence?.activeScope?.plan.studioTitle ?? "Plan unknown")").tag(nil as ResetScope?)
                        ForEach(Array(priorHistories.enumerated()), id: \.element.scope) { index, history in
                            Text("Previous \(index + 1) · \(history.scope.plan.studioTitle)").tag(Optional(history.scope))
                        }
                    }.frame(maxWidth: 360)
                }
                if let history = selectedHistory {
                    historyContent(history)
                } else {
                    Text("No local events or observations for this account yet.").studioResetNote()
                }
            }
            if window == .weekly, !weeklyReadingMissing,
               let history = selectedHistory, history.scope == evidence?.activeScope {
                weeklyForecast(history)
            }
        }
        .onChange(of: olderScope) { _, _ in edit = nil; showAll = false }
        .onChange(of: window) { _, _ in edit = nil; showAll = false }
        .onChange(of: model.resetHistoryStore != nil) { _, allowed in if !allowed { edit = nil } }
        .onChange(of: evidence?.activeScope) { _, _ in olderScope = nil; edit = nil; showAll = false }
    }

    @ViewBuilder private func historyContent(_ history: ResetHistory) -> some View {
        let samples = history.samples.filter { $0.window == window && $0.observedAt <= now }
        let gaps = zip(samples, samples.dropFirst()).filter { $0.1.continuity == .gap }
        let allEvents = history.history(at: now)
        let events = allEvents.filter { $0.coverage.windows.contains(window) }
        let unassigned = allEvents.filter {
            $0.coverage == .unknown || (window == .weekly && ($0.coverage == .fableWeekly || $0.coverage == .sessionAndFableWeekly))
        }
        if let began = history.observationsBeganAt {
            Text("Local observations began \(StudioResetText.date(began))").studioResetNote()
        }
        if let began = history.creditObservationsBeganAt {
            Text("Local credit checks began \(StudioResetText.date(began))").studioResetNote()
        }
        if let first = samples.first, let last = samples.last {
            Text("\(samples.count) \(samples.count == 1 ? "reading" : "readings") · \(StudioResetText.range(from: first.observedAt, through: last.observedAt))")
                .studioResetNote()
        } else {
            Text("No quota observations for this window.").studioResetNote()
        }
        if let last = samples.last, now.timeIntervalSince(last.observedAt) > ResetHistory.maximumSampleGap,
           history.scope == evidence?.activeScope {
            Text("Current gap since \(StudioResetText.date(last.observedAt))").studioResetNote()
        }
        if !gaps.isEmpty {
            DisclosureGroup("Observed gaps · \(gaps.count)") {
                LazyVStack(alignment: .leading, spacing: 5) {
                    ForEach(Array(gaps.reversed()), id: \.1.observedAt) { previous, resumed in
                        Text(StudioResetText.range(from: previous.observedAt, through: resumed.observedAt))
                            .studioResetNote()
                    }
                }.padding(.top, 6)
            }
        }
        if events.isEmpty {
            Text("No recorded reset events for this window.").studioResetNote()
        } else {
            LazyVStack(alignment: .leading, spacing: 9) {
                ForEach(Array(events.prefix(showAll ? events.count : 4))) { event in
                    eventRow(event, history: history)
                }
            }
            if events.count > 4 {
                Button(showAll ? "Show fewer events" : "Show all \(events.count) events") { showAll.toggle() }
                    .buttonStyle(.link)
            }
        }
        if !unassigned.isEmpty {
            DisclosureGroup("Other coverage · \(unassigned.count)") {
                LazyVStack(alignment: .leading, spacing: 9) {
                    ForEach(unassigned) { event in eventRow(event, history: history) }
                }.padding(.top, 6)
            }
        }
    }

    private func eventRow(_ event: ResetHistoryEvent, history: ResetHistory) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            StudioRule()
            Text(event.studioTitle).font(.system(size: 12.5, weight: .semibold))
            Text("\(event.coverage.studioTitle) · \(StudioResetText.range(from: event.from, through: event.through))")
                .studioResetNote()
            Text(event.studioSource).studioResetNote()
            if event.kind == .observedRefill, history.scope == evidence?.activeScope, model.resetHistoryStore != nil,
               let account = model.enabledAccounts.first(where: { $0.id == accountID && ResetProfileKey(account: $0) == history.scope.profile }) {
                if edit?.id == ResetLocalEdit.observed(event).id, let edit {
                    ResetLocalEditor(model: model, account: account, scope: history.scope, edit: edit) { self.edit = nil }
                        .id(edit.id)
                } else {
                    Button("Confirm refill cause…") { edit = .observed(event) }.buttonStyle(.link)
                        .accessibilityLabel("Confirm refill cause for \(StudioResetText.date(event.through))")
                }
            }
        }
    }

    private func weeklyForecast(_ history: ResetHistory) -> some View {
        let prediction = history.weeklyBonusForecast(at: now)
        return SettingsCard("Experimental · automatic Weekly refills") {
            switch prediction.outcome {
            case .probability(let probability):
                Text("\(probability.formatted(.percent.precision(.fractionLength(0)))) chance during the next full UTC day")
                    .studioHeading(16)
            case .suppressed(let reason):
                Text("No reliable prediction").studioHeading(16)
                Text(suppression(reason)).studioResetNote()
            }
            Text("Reliable days · \(prediction.training.eligibleDays) of \(prediction.training.possibleDays) earlier days · \(prediction.validation.eligibleDays) of \(prediction.validation.possibleDays) validation days")
                .studioResetNote()
            Text("Reset advice excludes automatic bonuses.").studioResetNote()
        }
    }

    private func suppression(_ reason: ResetForecast.Suppression) -> String {
        switch reason {
        case .invalidForecastTime: "The forecast time is unavailable."
        case .unknownSchedule: "The scheduled Weekly refill is unknown for this period."
        case .scheduledRenewal: "A scheduled refill falls in the forecast period."
        case .insufficientCoverage: "Too few fully observed days."
        case .driftingHistory: "Observed refill frequency has changed."
        case .uninformative: "Past observations offer too little predictive signal."
        case .poorCalibration: "Previous predictions did not match observed outcomes closely enough."
        case .excessiveFalseAlarms: "Previous predictions flagged too many days without a bonus."
        }
    }
}
