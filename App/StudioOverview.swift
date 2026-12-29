import SwiftUI

struct StudioMeter: View {
    let metric: QuotaWindowMetrics
    let settings: WidgetDisplaySettings
    let now: Date
    var height: CGFloat = 7

    var body: some View {
        let used = settings.showUsedPercent
        let actual = metric.displayedPercent(showUsed: used)
        let target = metric.displayedTargetPercent(showUsed: used, schedule: settings.paceSchedule, now: now)
        let status = metric.status(at: now, schedule: settings.paceSchedule)
        Canvas { context, size in
            let width = size.width, top = (size.height-height)/2
            let end = width*actual/100, tick = width*target/100
            let rail = CGRect(x: 0, y: top, width: width, height: height)
            let shape = Path(roundedRect: rail, cornerRadius: height/2)
            context.fill(shape, with: .color(StudioTheme.rail))
            if end > 0 {
                let fill = CGRect(x: 0, y: top, width: end, height: height)
                context.fill(Path(roundedRect: fill, cornerRadius: height/2), with: .color(status.tone))
            }
            if settings.showDeficitHatch && status == .hot {
                var stripes = context
                stripes.clip(to: shape)
                let gap = CGRect(x: min(tick,end), y: top, width: abs(tick-end), height: height)
                stripes.clip(to: Path(gap))
                drawHatch(&stripes, gap)
            }
            if settings.showWorkdayTicks {
                for f in metric.workdayTickFractions(schedule: settings.paceSchedule) {
                    let mark = CGRect(x: width*f-0.5, y: top, width: 1, height: height)
                    context.fill(Path(mark), with: .color(StudioTheme.cardFill.opacity(0.82)))
                }
            }
            if settings.showPaceTick {
                let mark = CGRect(x: min(max(0,tick-1),max(0,width-2)), y: 1, width: 2, height: size.height-2)
                let pin = Path(roundedRect: mark, cornerRadius: 1)
                context.stroke(pin, with: .color(StudioTheme.cardFill), lineWidth: 2.8)
                context.fill(pin, with: .color(StudioTheme.ink))
            }
        }
        .frame(height: height + (height == 7 ? 10 : 8))
        .accessibilityLabel("\(Int(actual.rounded()))% \(used ? "used" : "left"), even pace \(Int(target.rounded()))%, \(status.label)")
    }
}

private func drawHatch(_ context: inout GraphicsContext, _ bounds: CGRect) {
    var path = Path()
    for x in stride(from: bounds.minX-5, to: bounds.maxX, by: 4) {
        path.move(to: CGPoint(x: x, y: bounds.maxY))
        path.addLine(to: CGPoint(x: x+4, y: bounds.minY))
    }
    context.stroke(path, with: .color(StudioTheme.coral.opacity(0.85)), lineWidth: 1.6)
}

struct QuotaCard: View {
    @ObservedObject var model: StudioViewModel
    private let quota: ProviderQuota?
    private let metric: QuotaWindowMetrics
    private let detail: Bool
    private let windowTitle: String?
    private let compact: Bool
    @State private var hovering = false

    init(model: StudioViewModel, quota: ProviderQuota, weekly: Bool, detail: Bool = false, compact: Bool = false) {
        self.model = model
        self.quota = quota
        metric = weekly ? quota.weekly : quota.session
        self.detail = detail
        windowTitle = nil
        self.compact = compact
    }

    init(model: StudioViewModel, metric: QuotaWindowMetrics, windowTitle: String? = nil, compact: Bool = false) {
        self.model = model
        quota = nil
        self.metric = metric
        self.windowTitle = windowTitle
        detail = true
        self.compact = compact
    }

    private var settings: WidgetDisplaySettings { model.displaySettings }
    private var status: PaceStatus { metric.status(at: model.clockNow, schedule: settings.paceSchedule) }

    private var statusBadge: some View {
        HStack(spacing: 5) {
            Circle().fill(status.tone).frame(width: 6, height: 6)
            Text(status.label)
        }.font(.system(size: 11, weight: .medium)).foregroundStyle(status.ink)
            .fixedSize(horizontal: true, vertical: false)
            .help(metric.paceBadgeLong(at: model.clockNow, schedule: settings.paceSchedule))
    }

    var body: some View {
        let forecast = PaceProjection(metric, now: model.clockNow, schedule: settings.paceSchedule)
        VStack(alignment: .leading, spacing: 0) {
            if detail {
                HStack(spacing: 8) {
                    Text("\(windowTitle ?? metric.label) · \(metric.shortWindow)").studioHeading(13)
                    Spacer(minLength: 0)
                    statusBadge
                }
                .lineLimit(1)
            } else if let quota {
                HStack(alignment: .top, spacing: 8) {
                    if settings.showProviderIcons { ProviderIconView(provider: quota.provider, size: 22) }
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Text(quota.provider.displayName).studioHeading(14)
                                .lineLimit(1).minimumScaleFactor(0.8)
                            Spacer(minLength: 0)
                            statusBadge
                        }
                        Text(model.label(quota) + (model.isCached(quota) ? " · Cached" : ""))
                            .font(.system(size: 11.5)).foregroundStyle(StudioTheme.muted)
                            .lineLimit(1).minimumScaleFactor(0.8)
                    }
                }
                .lineLimit(1)
            }
            HStack(alignment: .firstTextBaseline, spacing: 2) {
                RollingNumber(value: metric.displayedRoundedPercent(showUsed: settings.showUsedPercent),
                              font: .system(size: compact ? 22 : 28, weight: .semibold))
                Text("%").font(.system(size: compact ? 12 : 15, weight: .medium))
                Text(settings.showUsedPercent ? "used" : "left")
                    .font(.system(size: 11.5)).foregroundStyle(StudioTheme.sub).padding(.leading, 2)
                Spacer(minLength: 0)
            }.lineLimit(1).minimumScaleFactor(0.8).padding(.top, compact ? 8 : 12)
            StudioMeter(metric: metric, settings: settings, now: model.clockNow)
                .padding(.top, compact ? 4 : 6)
            if settings.showResetTime {
                if detail && settings.resetTimeStyle != .clockOnly {
                    HStack(alignment: .center, spacing: 8) {
                        Image(systemName: "clock")
                        ResetCountdown(resetsAt: metric.resetsAt, now: model.clockNow)
                        Spacer(minLength: 0)
                        if settings.resetTimeStyle != .countdownOnly {
                            Text(metric.resetClockString(from: model.clockNow, use24Hour: settings.use24HourClock))
                        }
                    }.font(.system(size: 11.5)).foregroundStyle(StudioTheme.sub).lineLimit(1).minimumScaleFactor(0.8)
                        .padding(.top, 7)
                } else {
                    HStack(spacing: 5) {
                        Image(systemName: "clock")
                        if settings.resetTimeStyle != .clockOnly {
                            let time = metric.countdownString(from: model.clockNow)
                            Text(time == "Resetting" || time == "--" ? time : "Resets in \(time)")
                        }
                        Spacer(minLength: 0)
                        if settings.resetTimeStyle != .countdownOnly {
                            Text(metric.resetClockString(from: model.clockNow, use24Hour: settings.use24HourClock))
                        }
                    }.font(.system(size: 11.5)).foregroundStyle(StudioTheme.sub).lineLimit(1).minimumScaleFactor(0.8)
                        .padding(.top, 4)
                }
            }
            StudioRule().padding(.top, compact ? 6 : 10)
            HStack(spacing: 5) {
                Image(systemName: status.symbol).foregroundStyle(status.ink)
                Text(forecast.headline).fontWeight(.medium).foregroundStyle(status == .hot ? status.ink : StudioTheme.ink)
                if !forecast.extra.isEmpty { Text("· \(forecast.extra)").foregroundStyle(StudioTheme.muted) }
            }.font(.system(size: 11.5)).lineLimit(1).minimumScaleFactor(0.77)
                .frame(height: compact ? 28 : 32)
                .help(metric.forecastSummary(from: model.clockNow, schedule: settings.paceSchedule))
        }
        .padding(.horizontal, compact ? 12 : 14).padding(.top, compact ? 11 : 14)
        .studioPanel(radius: 10)
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(hovering && !detail ? status.tone.opacity(0.6) : .clear))
        .onHover { hovering = $0 }
    }
}

struct StudioEmpty: View {
    @ObservedObject var model: StudioViewModel
    var body: some View {
        VStack(spacing: 8) {
            Image(systemName: "square.stack.3d.up").font(.title2).foregroundStyle(StudioTheme.muted)
            Text("No snapshot yet").studioHeading(16)
            Text("Choose a provider to check its source or set up a local snapshot.")
                .font(.system(size: 12.5)).foregroundStyle(StudioTheme.sub)
            Button("Open Providers") { model.selection = .providers }.buttonStyle(StudioButton())
                .padding(.top, 4)
        }.padding(24).frame(maxWidth: .infinity).studioPanel(radius: 10)
    }
}

enum DetailOption: String, CaseIterable {
    case tick = "Pace tick", days = "Day dividers", hatch = "Deficit hatching"
    case reset = "Reset countdown and clock", pace = "Pace labels", icons = "Provider icons"

    var key: WritableKeyPath<WidgetDisplaySettings,Bool> {
        switch self {
        case .tick: \.showPaceTick
        case .days: \.showWorkdayTicks
        case .hatch: \.showDeficitHatch
        case .reset: \.showResetTime
        case .pace: \.showPaceLabels
        case .icons: \.showProviderIcons
        }
    }
}

struct OverviewPane: View {
    @ObservedObject var model: StudioViewModel
    var resetEvidence: [String: ResetAccountEvidence] = [:]
    @State private var filter = Filter.all

    private enum Filter: String, CaseIterable {
        case all = "All accounts", personal = "Personal", work = "Work", hot = "Over pace"
    }

    private var settings: WidgetDisplaySettings { model.displaySettings }

    private func matches(_ quota: StudioAccountQuota) -> Bool {
        let name = quota.name
        switch filter {
        case .all: return true
        case .personal: return name.localizedCaseInsensitiveContains("personal")
        case .work: return name.localizedCaseInsensitiveContains("work")
        case .hot:
            let now = model.clockNow
            return quota.windows.compactMap { quota.currentMetric(for: $0, at: now) }
                .contains { $0.status(at: now, schedule: settings.paceSchedule) == .hot }
        }
    }

    var body: some View {
        let snapshot = model.studioSnapshot
        let quotas = model.studioAccountQuotas
        let rows = quotas.filter(matches)
        let groups = Dictionary(grouping: rows, by: \.provider)

        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                StudioHeader(model: model, title: "Overview")
                if quotas.isEmpty {
                    StudioEmpty(model: model)
                } else {
                    toolbar(rows.count).padding(.bottom, 8)
                    if rows.isEmpty {
                        HStack {
                            Text("No accounts match this filter.")
                            Button("Clear filter") { filter = .all }.buttonStyle(.link)
                        }
                        .padding(20)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .studioPanel()
                    } else {
                        VStack(alignment: .leading, spacing: 13) {
                            ForEach(snapshot.availableProviders, id: \.self) { provider in
                                if let accounts = groups[provider] {
                                    providerGroup(provider, accounts: accounts)
                                }
                            }
                        }
                    }
                    legend.padding(.top, 10)
                }
                unavailable(quotas)
            }
            .studioPage()
        }
    }

    private func toolbar(_ count: Int) -> some View {
        HStack(spacing: 8) {
            Text("Accounts").studioHeading(15)
            Text("\(count)").font(.system(size: 12)).foregroundStyle(StudioTheme.muted)
            Spacer()
            Picker("Filter accounts", selection: $filter) {
                ForEach(Filter.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }.labelsHidden().frame(width: 130).help("Personal and Work match account labels")
            Menu {
                ForEach(DetailOption.allCases, id: \.self) { option in
                    Toggle(option.rawValue, isOn: model.displayBinding(option.key))
                }
            } label: { Label("Display", systemImage: "slider.horizontal.3").studioControl() }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
        }
    }

    private func providerGroup(_ provider: TrackedProvider, accounts: [StudioAccountQuota]) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 7) {
                if settings.showProviderIcons {
                    ProviderIconView(provider: provider, size: 19).accessibilityHidden(true)
                }
                Text(provider.displayName).studioHeading(14).accessibilityAddTraits(.isHeader)
            }
            VStack(spacing: 0) {
                let windows: [ResetWindow] = [.session, .monthly, .weekly]
                let visible = windows.filter { window in accounts.contains { $0.windows.contains(window) } }
                ForEach(Array(visible.enumerated()), id: \.element) { index, window in
                    if index > 0 { StudioRule() }
                    windowRow(window, accounts: accounts.filter { $0.windows.contains(window) })
                }
                if ResetProvider(rawValue: provider.rawValue) != nil {
                    StudioRule()
                    creditRow(accounts)
                }
            }
            .studioPanel()
        }
    }

    private func windowRow(_ window: ResetWindow, accounts: [StudioAccountQuota]) -> some View {
        let now = model.clockNow
        let limiting = accounts.compactMap { account in
            account.currentMetric(for: window, at: now).map { (account: account, metric: $0) }
        }.min { lhs, rhs in
            if lhs.metric.leftPercent != rhs.metric.leftPercent { return lhs.metric.leftPercent < rhs.metric.leftPercent }
            return !lhs.account.isCached && rhs.account.isCached
        }
        let representative = limiting?.metric ?? accounts.lazy.compactMap { $0.metric(for: window) }.first
        let title = representative.map { "\(window == .monthly ? window.studioTitle : $0.label) · \($0.shortWindow)" } ?? window.studioTitle

        return HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .studioHeading(12)
                    .accessibilityAddTraits(.isHeader)
                if let limiting {
                    let tone = quotaUrgency(limiting.metric) == nil ? StudioTheme.ink : StudioTheme.hot
                    let name = limiting.account.name
                    let cached = limiting.account.isCached || limiting.account.isStale(at: now)
                    let account = cached ? "\(name) · Cached" : name
                    HStack(alignment: .firstTextBaseline, spacing: 4) {
                        RollingNumber(value: limiting.metric.roundedLeft, suffix: "%",
                                      font: .system(size: 23, weight: .semibold))
                            .foregroundStyle(tone)
                        Text("left").font(.system(size: 11)).foregroundStyle(StudioTheme.sub)
                    }
                    Text(accounts.count > 1 ? "Lowest · \(account)" : account)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(StudioTheme.sub)
                        .fixedSize(horizontal: false, vertical: true)
                    if settings.showResetTime {
                        Text(refillText(limiting.metric, settings: settings, now: now))
                            .font(.system(size: 11)).monospacedDigit()
                            .foregroundStyle(StudioTheme.sub)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                } else {
                    Text("No current reading").font(.system(size: 11)).foregroundStyle(StudioTheme.sub)
                }
            }
            .frame(width: 166, alignment: .leading)
            .accessibilityElement(children: .combine)

            OverviewAccountColumns {
                ForEach(accounts) { quota in
                    OverviewAccountWindow(
                        model: model,
                        quota: quota,
                        window: window,
                        representative: representative
                    )
                }
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 5)
    }

    private func creditRow(_ accounts: [StudioAccountQuota]) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Text("Reset credits")
                .font(.system(size: 11, weight: .medium))
                .frame(width: 166, alignment: .leading)
                .accessibilityAddTraits(.isHeader)
            OverviewAccountColumns {
                ForEach(accounts) { quota in
                    let summary = creditSummary(model.studioResetEvidence(resetEvidence[quota.id], for: quota.id), now: model.clockNow)
                    let name = Text(quota.name).fontWeight(.medium)
                    let detail = Text(summary).foregroundColor(StudioTheme.sub)
                    Text("\(name) · \(detail)")
                        .padding(.horizontal, 8)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel("\(quota.provider.displayName), \(quota.name), reset credits. \(summary)")
                }
            }
        }
        .font(.system(size: 11))
        .padding(.horizontal, 12).padding(.vertical, 7)
    }

    private var legend: some View {
        HStack(spacing: 7) {
            if settings.showPaceTick {
                Capsule().fill(StudioTheme.rail).frame(width: 21,height: 4)
                    .overlay(Capsule().fill(StudioTheme.ink).frame(width: 2,height: 12))
                Text("Even pace").padding(.trailing, 9)
            }
            if settings.showDeficitHatch {
                Canvas { context,size in drawHatch(&context, CGRect(origin: .zero,size: size)) }.frame(width: 17,height: 7).clipped()
                Text("Deficit")
            }
            Spacer()
            Button {
                model.pacingReturn = .overview
                model.selection = .pacing
            } label: {
                HStack(spacing: 3) { Text("Pacing"); Image(systemName: "chevron.right").font(.system(size: 9, weight: .semibold)) }
            }.buttonStyle(.plain).foregroundStyle(StudioTheme.accent)
        }.foregroundStyle(StudioTheme.muted).font(.system(size: 11))
    }

    @ViewBuilder private func unavailable(_ quotas: [StudioAccountQuota]) -> some View {
        let visibleIDs = Set(quotas.map(\.id))
        let missing = model.enabledAccounts.filter { !visibleIDs.contains($0.id) }
        if !missing.isEmpty {
            DisclosureGroup("No snapshot · \(missing.count) accounts") {
                ForEach(missing) { a in
                    Button { model.openAccount(a.id,provider: a.provider) } label: {
                        HStack {
                            if settings.showProviderIcons { ProviderIconView(provider: a.provider, size: 18) }
                            VStack(alignment: .leading, spacing: 2) {
                                Text(a.accountDisplayTitle)
                                if let evidence = model.studioResetEvidence(resetEvidence[a.id], for: a.id) {
                                    Text("Reset credits · \(creditSummary(evidence, now: model.clockNow))")
                                        .font(.system(size: 11))
                                }
                            }
                            Spacer()
                            Text("Set up").foregroundStyle(StudioTheme.accent)
                            Image(systemName: "chevron.right")
                        }.padding(.vertical, 6).contentShape(Rectangle())
                    }.buttonStyle(.plain)
                }
            }.foregroundStyle(StudioTheme.sub).padding(.top,22)
        }
    }
}

/// Each stack keeps account order as the available width changes.
private struct OverviewAccountColumns: Layout {
    private let columnSpacing: CGFloat = 8
    private let rowSpacing: CGFloat = 5

    private func columns(width: CGFloat, count: Int) -> Int {
        width >= 536 && count > 1 ? 2 : 1
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        arrange(width: proposal.width ?? 536, subviews: subviews, at: nil)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        _ = arrange(width: bounds.width, subviews: subviews, at: bounds.origin)
    }

    private func arrange(width: CGFloat, subviews: Subviews, at origin: CGPoint?) -> CGSize {
        let columns = columns(width: width, count: subviews.count)
        let cellWidth = max(0, (width - columnSpacing * CGFloat(columns - 1)) / CGFloat(columns))
        let proposal = ProposedViewSize(width: cellWidth, height: nil)
        var y: CGFloat = 0

        for start in stride(from: 0, to: subviews.count, by: columns) {
            if start > 0 { y += rowSpacing }
            var rowHeight: CGFloat = 0
            for index in start..<min(start + columns, subviews.count) {
                let cell = subviews[index]
                rowHeight = max(rowHeight, cell.sizeThatFits(proposal).height)
                if let origin {
                    let x = origin.x + CGFloat(index - start) * (cellWidth + columnSpacing)
                    cell.place(at: CGPoint(x: x, y: origin.y + y), anchor: .topLeading, proposal: proposal)
                }
            }
            y += rowHeight
        }
        return CGSize(width: width, height: y)
    }
}

private struct OverviewAccountWindow: View {
    @ObservedObject var model: StudioViewModel
    let quota: StudioAccountQuota
    let window: ResetWindow
    let representative: QuotaWindowMetrics?
    @FocusState private var focused: Bool
    @State private var hovering = false

    private var settings: WidgetDisplaySettings { model.displaySettings }
    private var now: Date { model.clockNow }

    var body: some View {
        let name = quota.name
        let metric = quota.metric(for: window)
        let cached = quota.cachedDescription(at: now)
        let current = quota.currentMetric(for: window, at: now)
        let saved = metric.flatMap { value in
            quota.isStale(at: now) && quota.isKnown(value, at: now) ? value : nil
        }
        let savedAt = saved != nil ? quota.observedAt.map { "Saved reading · \(StudioResetText.date($0))" } : nil
        let unit = settings.showUsedPercent ? "used" : "left"
        let target = current.map {
            Int($0.displayedTargetPercent(showUsed: settings.showUsedPercent, schedule: settings.paceSchedule, now: now).rounded())
        }
        let status = current.map { $0.status(at: now, schedule: settings.paceSchedule) }
        let urgency = current.flatMap(quotaUrgency)
        let refill = current.map { refillText($0, settings: settings, now: now) }
        let missing = "Reading unavailable"
        let reading = (current ?? saved).map { "\($0.displayedRoundedPercent(showUsed: settings.showUsedPercent))% \(unit)" } ?? missing
        let paceHelp = settings.showPaceTick ? target.map { "The tick marks \($0)% \(unit) at even pace." } : nil
        let tooltip = [reading, savedAt, paceHelp, settings.showResetTime ? refill : nil].compactMap { $0 }.joined(separator: " ")
        let windowTitle = metric.map { "\(window == .monthly ? window.studioTitle : $0.label), \($0.shortWindow)" } ?? window.studioTitle

        Button {
            model.openAccount(quota.id, provider: quota.provider)
        } label: {
            VStack(alignment: .leading, spacing: 1) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(cached != nil ? "\(name) · Cached" : name)
                        .studioHeading(12)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                    if current != nil || saved != nil {
                        Text(reading)
                            .font(.system(size: 12, weight: .semibold)).monospacedDigit()
                            .foregroundStyle(urgency == nil ? StudioTheme.ink : StudioTheme.hot)
                            .fixedSize()
                    }
                    Image(systemName: "chevron.right")
                        .font(.system(size: 9, weight: .semibold)).foregroundStyle(StudioTheme.sub)
                }
                if let metric, metric.label != representative?.label || metric.shortWindow != representative?.shortWindow {
                    Text("\(metric.label) · \(metric.shortWindow)")
                        .font(.system(size: 11)).foregroundStyle(StudioTheme.sub)
                }
                if let current {
                    StudioMeter(metric: current, settings: settings, now: now, height: 5)
                        .accessibilityHidden(true)
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        if settings.showResetTime, let refill {
                            Text(refill).foregroundStyle(StudioTheme.sub).monospacedDigit()
                        }
                        Spacer(minLength: 0)
                        if let urgency {
                            Text(urgency).foregroundStyle(StudioTheme.hot).fontWeight(.semibold)
                        } else if settings.showPaceLabels, let status {
                            Text(status.label).foregroundStyle(status.ink)
                        }
                    }
                    .font(.system(size: 11))
                    if settings.showPaceTick, let target {
                        Text("\(target)% \(unit) at even pace")
                            .font(.system(size: 11)).foregroundStyle(StudioTheme.sub).monospacedDigit()
                            .opacity(focused || hovering ? 1 : 0)
                            .accessibilityHidden(true)
                    }
                } else if let savedAt {
                    Text(savedAt).font(.system(size: 11)).foregroundStyle(StudioTheme.sub)
                } else {
                    Text(missing).font(.system(size: 11)).foregroundStyle(StudioTheme.sub)
                }
            }
            .padding(.horizontal, 8).padding(.vertical, 4)
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .topLeading)
            .background(hovering || focused ? StudioTheme.softFill : .clear, in: RoundedRectangle(cornerRadius: 6))
            .overlay {
                if focused {
                    RoundedRectangle(cornerRadius: 6).strokeBorder(StudioTheme.accent, lineWidth: 1.5)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .focused($focused)
        .onHover { hovering = $0 }
        .help(tooltip)
        .accessibilityLabel("\(quota.provider.displayName), \(name), \(windowTitle)")
        .accessibilityValue([
            reading, savedAt ?? cached,
            settings.showResetTime ? refill : nil,
            urgency ?? (settings.showPaceLabels ? status?.label : nil),
            paceHelp
        ].compactMap { $0 }.joined(separator: ", "))
        .accessibilityHint("Opens account details")
    }
}

private func quotaUrgency(_ metric: QuotaWindowMetrics) -> String? {
    if metric.leftPercent == 0 { return "Depleted" }
    if metric.leftPercent <= 5 { return "Low quota" }
    return nil
}

private func refillText(_ metric: QuotaWindowMetrics, settings: WidgetDisplaySettings, now: Date) -> String {
    let countdown = metric.countdownString(from: now)
    if countdown == "--" { return "Refill time unknown" }
    if countdown == "Resetting" { return "Refill due" }
    let clock = metric.resetClockString(from: now, use24Hour: settings.use24HourClock)
    switch settings.resetTimeStyle {
    case .countdownOnly: return "Refills in \(countdown)"
    case .clockOnly: return "Refills \(clock)"
    case .both: return "Refills in \(countdown) · \(clock)"
    }
}

private func creditSummary(_ evidence: ResetAccountEvidence?, now: Date) -> String {
    guard let evidence else { return "Count unknown" }
    let provider: String
    switch evidence.providerCredits {
    case .unchecked, .unavailable:
        provider = "Count unknown"
    case .credentialAccessDisabled:
        provider = "Provider check disabled"
    case .manualOnly:
        provider = "Count not reported"
    case .stale:
        provider = "Credit check is stale"
    case .current(let check):
        if check.availableCount == nil {
            provider = "Count unknown"
        } else if !check.isFresh(at: now) {
            provider = "Credit check is stale"
        } else {
            let details = evidence.providerCreditDetails(at: now)
            let unlistedCount = max(0, (check.availableCount ?? 0) - check.details.count)
            let count = details.count + unlistedCount
            provider = count == 0 ? "No credits" : describedCredits(count, details: details, source: "")
        }
    }

    let manual = evidence.manualCredits(at: now)
    guard !manual.isEmpty else { return provider }
    return [provider, describedCredits(manual.count, details: manual, source: " recorded")]
        .joined(separator: " · ")
}

private func describedCredits(_ count: Int, details: [ResetCredit], source: String) -> String {
    let counts = Dictionary(grouping: details, by: \.coverage).mapValues(\.count)
    var coverage: [String] = ResetCoverage.allCases.compactMap { scope in
        guard scope != .unknown, let number = counts[scope] else { return nil }
        let label: String
        switch scope {
        case .session: label = "Session"
        case .weekly: label = "Weekly"
        case .monthly: label = "Monthly"
        case .sessionAndWeekly: label = "Session + Weekly"
        case .fableWeekly: label = "Fable Weekly"
        case .sessionAndFableWeekly: label = "Session + Fable Weekly"
        case .unknown: return nil
        }
        return number == count ? label : "\(number) \(label)"
    }
    let unknown = count - details.count + (counts[.unknown] ?? 0)
    if unknown > 0 {
        coverage.append(unknown == count ? "Coverage unknown" : "\(unknown) with unknown coverage")
    }
    let deadline = details.compactMap(\.expiry.date).min().map {
        let date = $0.formatted(.dateTime.month(.abbreviated).day().hour().minute())
        return count == 1 ? "Expires \(date)" : "Earliest known expiry \(date)"
    }
    let title = count == 1 ? "1\(source) credit" : "\(count)\(source) credits"
    return ([title] + coverage + [deadline].compactMap { $0 }).joined(separator: " · ")
}
