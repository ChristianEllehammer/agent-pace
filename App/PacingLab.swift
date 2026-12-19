import SwiftUI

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
    @State private var weekly = false
    @State private var usage = 100.0
    @State private var reserve = 0.0

    var body: some View {
        let quotas = model.studioSnapshot.orderedProviders
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                StudioHeader(model: model, title: "Pacing", onBack: onBack)
                if let quota = quotas.first(where: { $0.id == model.labAccountID }) ?? quotas.first {
                    HStack(spacing: 10) {
                        QuotaPicker(quotas: quotas, selectedID: $model.labAccountID)
                        if model.isCached(quota) {
                            Label("Cached", systemImage: "clock").font(.system(size: 11.5)).foregroundStyle(StudioTheme.sub)
                        }
                        Spacer()
                        Segments(second: $weekly).frame(width: 190)
                    }.padding(.bottom, 12)
                    let metric = weekly ? quota.weekly : quota.session
                    let forecast = PaceProjection(metric, now: model.clockNow, schedule: model.displaySettings.paceSchedule,
                                                  multiplier: usage / 100, reserve: reserve)
                    HStack(alignment: .top, spacing: 14) {
                        projection(forecast)
                        VStack(spacing: 14) {
                            experiment
                            SettingsCard("Window") {
                                LabeledContent(weekly ? "Pacing schedule" : "Length",
                                               value: weekly ? model.displaySettings.paceSchedule.shortLabel : "\(metric.label) · \(metric.shortWindow)")
                                StudioRule()
                                HStack(alignment: .center) {
                                    Text("Reset in").font(.system(size: 12.5)).foregroundStyle(StudioTheme.sub)
                                    Spacer(minLength: 8)
                                    ResetCountdown(resetsAt: metric.resetsAt, now: model.clockNow)
                                }
                            }
                        }.frame(width: 256)
                    }
                } else { StudioEmpty(model: model) }
            }.studioPage()
        }
    }

    private func projection(_ p: PaceProjection) -> some View {
        SettingsCard {
            HStack {
                Text("Quota remaining").font(.system(size: 13, weight: .medium)).foregroundStyle(StudioTheme.sub)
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
                    Label("Forecast ±20%", systemImage: "circle.fill").foregroundStyle(p.status.ink)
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
            PercentSlider(title: "Usage vs. average", value: $usage, range: 10...250, step: 5)
                .help("100% continues the current average burn rate")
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
