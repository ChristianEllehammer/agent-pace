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

struct OverviewQuotaCard: View {
    @ObservedObject var model: StudioViewModel
    let quota: ProviderQuota
    @State private var hovering = false

    private var settings: WidgetDisplaySettings { model.displaySettings }
    private var hot: Bool {
        [quota.session, quota.weekly].contains { $0.status(at: model.clockNow, schedule: settings.paceSchedule) == .hot }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: 8) {
                if settings.showProviderIcons { ProviderIconView(provider: quota.provider, size: 22) }
                VStack(alignment: .leading, spacing: 2) {
                    Text(quota.provider.displayName).studioHeading(14)
                        .lineLimit(1).minimumScaleFactor(0.8)
                    Text(model.label(quota) + (model.isCached(quota) ? " · Cached" : ""))
                        .font(.system(size: 11.5)).foregroundStyle(StudioTheme.muted)
                        .lineLimit(1).minimumScaleFactor(0.8)
                }
                Spacer(minLength: 0)
            }
            window(quota.session).padding(.top, 12)
            StudioRule().padding(.top, 10)
            window(quota.weekly).padding(.top, 10)
        }
        .padding(.horizontal, 14).padding(.top, 14).padding(.bottom, 6)
        .studioPanel(radius: 10)
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(hovering ? (hot ? StudioTheme.hot.opacity(0.6) : StudioTheme.accent.opacity(0.4)) : .clear))
        .onHover { hovering = $0 }
    }

    private func window(_ metric: QuotaWindowMetrics) -> some View {
        let status = metric.status(at: model.clockNow, schedule: settings.paceSchedule)
        let forecast = PaceProjection(metric, now: model.clockNow, schedule: settings.paceSchedule)
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Text("\(metric.label) · \(metric.shortWindow)").studioHeading(13)
                    .lineLimit(1)
                Spacer(minLength: 0)
                HStack(spacing: 5) {
                    Circle().fill(status.tone).frame(width: 6, height: 6)
                    Text(status.label)
                }.font(.system(size: 11, weight: .medium)).foregroundStyle(status.ink)
                    .fixedSize(horizontal: true, vertical: false)
                    .help(metric.paceBadgeLong(at: model.clockNow, schedule: settings.paceSchedule))
            }
            HStack(alignment: .firstTextBaseline, spacing: 2) {
                RollingNumber(value: metric.displayedRoundedPercent(showUsed: settings.showUsedPercent),
                              font: .system(size: 28, weight: .semibold))
                Text("%").font(.system(size: 15, weight: .medium))
                Text(settings.showUsedPercent ? "used" : "left")
                    .font(.system(size: 11.5)).foregroundStyle(StudioTheme.sub).padding(.leading, 2)
                Spacer(minLength: 0)
            }.lineLimit(1).minimumScaleFactor(0.8).padding(.top, 8)
            StudioMeter(metric: metric, settings: settings, now: model.clockNow)
                .padding(.top, 4)
            if settings.showResetTime {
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
            StudioRule().padding(.top, 10)
            HStack(spacing: 5) {
                Image(systemName: status.symbol).foregroundStyle(status.ink)
                Text(forecast.headline).fontWeight(.medium).foregroundStyle(status == .hot ? status.ink : StudioTheme.ink)
                if !forecast.extra.isEmpty { Text("· \(forecast.extra)").foregroundStyle(StudioTheme.muted) }
            }.font(.system(size: 11.5)).lineLimit(1).minimumScaleFactor(0.77)
                .frame(height: 28)
                .help(metric.forecastSummary(from: model.clockNow, schedule: settings.paceSchedule))
        }
    }
}

struct QuotaCard: View {
    @ObservedObject var model: StudioViewModel
    let quota: ProviderQuota
    let weekly: Bool
    var detail = false
    var compact = false
    @State private var hovering = false

    private var metric: QuotaWindowMetrics { weekly ? quota.weekly : quota.session }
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
                    Text("\(metric.label) · \(metric.shortWindow)").studioHeading(13)
                    Spacer(minLength: 0)
                    statusBadge
                }
                .lineLimit(1)
            } else {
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
    @State private var filter = Filter.all
    @State private var hover: String?
    private enum Filter: String, CaseIterable { case all = "All accounts", personal = "Personal", work = "Work", hot = "Over pace" }
    private var settings: WidgetDisplaySettings { model.displaySettings }

    private func matches(_ q: ProviderQuota) -> Bool {
        let name = model.label(q)
        switch filter {
        case .all: return true
        case .personal: return name.localizedCaseInsensitiveContains("personal")
        case .work: return name.localizedCaseInsensitiveContains("work")
        case .hot: return [q.session,q.weekly].contains { $0.status(at: model.clockNow,schedule: settings.paceSchedule) == .hot }
        }
    }

    var body: some View {
        let snapshot = model.studioSnapshot
        let quotas = snapshot.orderedProviders
        let rows = quotas.filter(matches)
        let primary = TrackedProvider.topUsedProviders.compactMap { p in
            settings.isProviderEnabled(p) ? snapshot.quotas(for: p).first : nil
        }
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                StudioHeader(model: model, title: "Overview")
                if quotas.isEmpty { StudioEmpty(model: model) }
                else {
                    HStack(spacing: 14) {
                        ForEach(primary.prefix(3)) { q in
                            Button { model.openAccount(q.id, provider: q.provider) } label: {
                                OverviewQuotaCard(model: model, quota: q)
                            }.buttonStyle(.plain).frame(maxWidth: .infinity)
                        }
                    }
                    toolbar(rows.count).padding(.top, 20).padding(.bottom, 8)
                    table(rows)
                    legend.padding(.top, 10)
                }
                unavailable(snapshot)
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
                ForEach(Filter.allCases,id: \.self) { Text($0.rawValue).tag($0) }
            }.labelsHidden().frame(width: 130).help("Personal and Work match account labels")
            Menu {
                ForEach(DetailOption.allCases, id: \.self) { option in
                    Toggle(option.rawValue, isOn: model.displayBinding(option.key))
                }
            } label: { Label("Display",systemImage: "slider.horizontal.3").studioControl() }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
        }
    }

    private func table(_ rows: [ProviderQuota]) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 14) {
                Text("Provider").frame(width: 153,alignment: .leading)
                Text(settings.showUsedPercent ? "Session 5h · used" : "Session 5h").frame(maxWidth: .infinity,alignment: .leading)
                Text(settings.showUsedPercent ? "Weekly 7d · used" : "Weekly 7d").frame(maxWidth: .infinity,alignment: .leading)
                if settings.showResetTime { Text("Next reset").frame(width: 111,alignment: .leading) }
                Color.clear.frame(width: 12)
            }.font(.system(size: 11,weight: .medium)).foregroundStyle(StudioTheme.sub)
                .padding(.horizontal, 14).frame(height: 30)
            StudioRule()
            ForEach(rows) { q in
                StudioRule()
                Button { model.openAccount(q.id,provider: q.provider) } label: { row(q) }
                    .buttonStyle(.plain).onHover { hover = $0 ? q.id : nil }
            }
            if rows.isEmpty {
                HStack { Text("No accounts match this filter."); Button("Clear filter") { filter = .all }.buttonStyle(.link) }
                    .padding(20)
            }
        }.clipShape(RoundedRectangle(cornerRadius: 10)).studioPanel(radius: 10)
    }

    private func row(_ q: ProviderQuota) -> some View {
        let reset = [q.session,q.weekly].min { ($0.resetsAt ?? .distantFuture) < ($1.resetsAt ?? .distantFuture) } ?? q.session
        return HStack(spacing: 14) {
            HStack(spacing: 7) {
                if settings.showProviderIcons { ProviderIconView(provider: q.provider,size: 20) }
                VStack(alignment: .leading,spacing: 1) {
                    Text(q.provider.displayName).font(.system(size: 12.5, weight: .semibold))
                    Text(model.label(q) + (model.isCached(q) ? " · Cached" : "")).font(.system(size: 11)).foregroundStyle(StudioTheme.muted)
                }
            }.frame(width: 153,alignment: .leading)
            mini(q.session)
            mini(q.weekly)
            if settings.showResetTime {
                HStack(spacing: 5) {
                    if settings.resetTimeStyle != .clockOnly { Text(reset.countdownString(from: model.clockNow)) }
                    if settings.resetTimeStyle != .countdownOnly {
                        Text(reset.resetClockString(from: model.clockNow,use24Hour: settings.use24HourClock))
                            .font(.system(size: 11)).foregroundStyle(StudioTheme.muted)
                    }
                }.frame(width: 111,alignment: .leading).minimumScaleFactor(0.8)
            }
            Image(systemName: "chevron.right").foregroundStyle(StudioTheme.muted).font(.system(size: 10, weight: .medium))
                .frame(width: 12)
        }
        .font(.system(size: 12.5)).lineLimit(1).padding(.horizontal,14).frame(height: 52)
        .background(hover == q.id ? StudioTheme.softFill : .clear).contentShape(Rectangle())
        .help(model.result(for: q.provider,accountID: q.id)?.source.rawValue ?? "Saved snapshot")
    }

    private func mini(_ metric: QuotaWindowMetrics) -> some View {
        let status = metric.status(at: model.clockNow, schedule: settings.paceSchedule)
        let delta = abs(metric.paceDelta(at: model.clockNow, schedule: settings.paceSchedule))
        return VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 5) {
                StudioMeter(metric: metric,settings: settings,now: model.clockNow,height: 5)
                RollingNumber(value: metric.displayedRoundedPercent(showUsed: settings.showUsedPercent), suffix: "%",
                              font: .system(size: 12.5, weight: .semibold)).frame(width: 42,alignment: .trailing)
            }
            HStack(spacing: 4) {
                Image(systemName: status.symbol)
                Text(status == .pace ? "On pace" : "\(delta)% \(status == .hot ? "over" : "under")")
                Spacer(minLength: 0)
            }.font(.system(size: 10.5, weight: .medium)).foregroundStyle(status.ink)
        }.frame(maxWidth: .infinity)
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

    @ViewBuilder private func unavailable(_ snapshot: PaceSnapshot) -> some View {
        let missing = model.enabledAccounts.filter { snapshot.quota(forAccountID: $0.id) == nil }
        if !missing.isEmpty {
            DisclosureGroup("No snapshot · \(missing.count) accounts") {
                ForEach(missing) { a in
                    Button { model.openAccount(a.id,provider: a.provider) } label: {
                        HStack {
                            ProviderIconView(provider: a.provider,size: 18)
                            Text(a.accountDisplayTitle)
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
