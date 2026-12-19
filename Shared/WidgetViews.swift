#if os(macOS)
import AppKit
private typealias PlatformImage = NSImage
#elseif os(iOS)
import UIKit
private typealias PlatformImage = UIImage
#endif
import SwiftUI

// MARK: - Zero-I/O In-Memory Provider Icon Cache (macOS + iOS)

public final class ProviderIconCache: @unchecked Sendable {
    public static let shared = ProviderIconCache()
    private let lock = NSLock()
    private var cache: [TrackedProvider: PlatformImage] = [:]

    #if os(macOS)
    public func nsImage(for provider: TrackedProvider) -> NSImage? {
        image(for: provider)
    }
    #endif

    fileprivate func image(for provider: TrackedProvider) -> PlatformImage? {
        lock.lock()
        if let hit = cache[provider] {
            lock.unlock()
            return hit
        }
        lock.unlock()

        guard let url = Bundle.main.url(forResource: "icon-\(provider.rawValue)", withExtension: "png") else {
            return nil
        }
        #if os(macOS)
        guard let loaded = NSImage(contentsOf: url) else { return nil }
        #elseif os(iOS)
        guard let data = try? Data(contentsOf: url), let loaded = UIImage(data: data) else { return nil }
        #endif

        lock.lock()
        cache[provider] = loaded
        lock.unlock()
        return loaded
    }
}

// MARK: - Semantic Palette (Light, Dark, Brand & Monochrome Themes)

public struct PacePalette {
    public let colorScheme: ColorScheme
    public let theme: PaceColorTheme
    public let settings: WidgetDisplaySettings?

    public init(colorScheme: ColorScheme, theme: PaceColorTheme = .semantic, settings: WidgetDisplaySettings? = nil) {
        self.colorScheme = colorScheme
        self.theme = theme
        self.settings = settings
    }

    public var isDark: Bool { colorScheme == .dark }

    public var ink: Color {
        isDark ? Color(red: 0.953, green: 0.961, blue: 0.973) : Color(red: 0.078, green: 0.090, blue: 0.110)
    }

    public var muted: Color {
        isDark ? Color(red: 0.631, green: 0.659, blue: 0.710) : Color(red: 0.392, green: 0.420, blue: 0.467)
    }

    public var faint: Color {
        isDark ? Color(red: 0.482, green: 0.510, blue: 0.565) : Color(red: 0.545, green: 0.576, blue: 0.627)
    }

    public var tileBackground: Color {
        isDark ? Color.white.opacity(0.065) : Color.black.opacity(0.042)
    }

    public var trackBackground: Color {
        isDark ? Color.white.opacity(0.13) : Color.black.opacity(0.09)
    }

    public var tickColor: Color {
        isDark ? Color.white.opacity(0.92) : Color(red: 0.118, green: 0.141, blue: 0.188).opacity(0.85)
    }

    public var tickHalo: Color {
        isDark ? Color(red: 0.13, green: 0.14, blue: 0.17) : Color.white
    }

    public func foreground(for status: PaceStatus, provider: TrackedProvider? = nil) -> Color {
        switch theme {
        case .monochrome:
            return ink.opacity(status == .hot ? 0.95 : 0.78)
        case .brand:
            if let provider {
                let brandCol = settings.map { provider.resolvedAccentColor(settings: $0) } ?? provider.accentColor
                return status == .hot ? hotColor : brandCol
            }
            return semanticColor(for: status)
        case .semantic:
            return semanticColor(for: status)
        }
    }

    public var hotColor: Color {
        isDark ? Color(red: 0.949, green: 0.424, blue: 0.365) : Color(red: 0.769, green: 0.231, blue: 0.169)
    }

    private func semanticColor(for status: PaceStatus) -> Color {
        switch status {
        case .good:
            return isDark ? Color(red: 0.263, green: 0.773, blue: 0.475) : Color(red: 0.122, green: 0.541, blue: 0.298)
        case .pace:
            return isDark ? Color(red: 0.416, green: 0.631, blue: 1.000) : Color(red: 0.184, green: 0.424, blue: 0.878)
        case .hot:
            return hotColor
        }
    }

    public func pillBackground(for status: PaceStatus, provider: TrackedProvider? = nil) -> Color {
        foreground(for: status, provider: provider).opacity(isDark ? 0.18 : 0.12)
    }
}

// MARK: - Reusable Primitives

public struct ProviderIconView: View {
    let provider: TrackedProvider
    var size: CGFloat = 15

    public init(provider: TrackedProvider, size: CGFloat = 15) {
        self.provider = provider
        self.size = size
    }

    public var body: some View {
        if let img = ProviderIconCache.shared.image(for: provider) {
            #if os(macOS)
            Image(nsImage: img)
                .resizable()
                .interpolation(.high)
                .aspectRatio(contentMode: .fit)
                .frame(width: size, height: size)
            #elseif os(iOS)
            Image(uiImage: img)
                .resizable()
                .interpolation(.high)
                .aspectRatio(contentMode: .fit)
                .frame(width: size, height: size)
            #endif
        } else {
            Circle()
                .fill(provider.accentColor)
                .frame(width: size * 0.6, height: size * 0.6)
        }
    }
}

public struct ProviderHeaderView: View {
    let title: String
    let provider: TrackedProvider?
    let showIcon: Bool
    let showTitle: Bool
    let subtitle: String
    let showSubtitle: Bool
    let palette: PacePalette

    public init(
        title: String,
        provider: TrackedProvider? = nil,
        showIcon: Bool = true,
        showTitle: Bool = true,
        subtitle: String = "",
        showSubtitle: Bool = false,
        palette: PacePalette
    ) {
        self.title = title
        self.provider = provider
        self.showIcon = showIcon
        self.showTitle = showTitle
        self.subtitle = subtitle
        self.showSubtitle = showSubtitle
        self.palette = palette
    }

    public var body: some View {
        let hasIcon = showIcon && provider != nil
        let hasSubtitle = showSubtitle && !subtitle.isEmpty
        if hasIcon || showTitle || hasSubtitle {
            HStack(spacing: 6) {
                if showIcon, let provider {
                    ProviderIconView(provider: provider, size: 15)
                }
                if showTitle {
                    Text(title)
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(palette.ink)
                        .lineLimit(1)
                }
                Spacer(minLength: 4)
                if hasSubtitle {
                    Text(subtitle)
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(palette.muted)
                        .lineLimit(1)
                }
            }
        }
    }
}

public struct PacePillView: View {
    let text: String
    let status: PaceStatus
    let provider: TrackedProvider?
    let palette: PacePalette

    public init(text: String, status: PaceStatus, provider: TrackedProvider? = nil, palette: PacePalette) {
        self.text = text
        self.status = status
        self.provider = provider
        self.palette = palette
    }

    public var body: some View {
        Text(text)
            .font(.system(size: 10, weight: .semibold))
            .foregroundStyle(palette.foreground(for: status, provider: provider))
            .padding(.horizontal, 6.5)
            .padding(.vertical, 2.5)
            .background(Capsule().fill(palette.pillBackground(for: status, provider: provider)))
            .lineLimit(1)
            .fixedSize(horizontal: true, vertical: true)
    }
}

private struct HatchedDeficitStrip: View {
    let color: Color
    let width: CGFloat
    let height: CGFloat

    var body: some View {
        Canvas { ctx, size in
            let step: CGFloat = 5.5
            var path = Path()
            var x: CGFloat = -size.height
            while x < size.width + size.height {
                path.move(to: CGPoint(x: x, y: size.height))
                path.addLine(to: CGPoint(x: x + size.height, y: 0))
                x += step
            }
            ctx.stroke(path, with: .color(color.opacity(0.42)), lineWidth: 1.8)
        }
        .frame(width: width, height: height)
        .background(color.opacity(0.11))
        .clipShape(Capsule())
    }
}

public struct PaceTickBarView: View {
    let metrics: QuotaWindowMetrics
    let provider: TrackedProvider
    let settings: WidgetDisplaySettings
    let palette: PacePalette
    var now: Date = Date()
    var height: CGFloat = 7

    public init(
        metrics: QuotaWindowMetrics,
        provider: TrackedProvider,
        settings: WidgetDisplaySettings,
        palette: PacePalette,
        now: Date = Date(),
        height: CGFloat = 7
    ) {
        self.metrics = metrics
        self.provider = provider
        self.settings = settings
        self.palette = palette
        self.now = now
        self.height = height
    }

    public var body: some View {
        GeometryReader { geo in
            let w = max(1, geo.size.width)
            let valFrac = metrics.displayedPercent(showUsed: settings.showUsedPercent) / 100.0
            let targetFrac = metrics.displayedTargetPercent(showUsed: settings.showUsedPercent, schedule: settings.paceSchedule, now: now) / 100.0
            let fillW = max(valFrac > 0 ? 3 : 0, w * valFrac)
            let tickX = min(max(2, w * targetFrac), w - 2)
            let isOverBurning = settings.showUsedPercent ? (valFrac > targetFrac) : (valFrac < targetFrac)
            let status = metrics.status(at: now, schedule: settings.paceSchedule)

            ZStack(alignment: .leading) {
                Capsule()
                    .fill(palette.trackBackground)
                    .frame(height: height)

                if settings.showDeficitHatch && isOverBurning && !settings.showUsedPercent {
                    let defW = max(0, tickX - fillW)
                    if defW > 2 {
                        HatchedDeficitStrip(
                            color: palette.hotColor,
                            width: defW,
                            height: max(3, height - 1.5)
                        )
                        .offset(x: fillW)
                    }
                }

                Capsule()
                    .fill(palette.foreground(for: status, provider: provider))
                    .frame(width: fillW, height: height)

                // Subtle day / workday boundary ticks on weekly bars (inspired by CodexBar)
                if settings.showWorkdayTicks && metrics.isWeeklyWindow {
                    ForEach(metrics.workdayTickFractions(schedule: settings.paceSchedule), id: \.self) { frac in
                        Rectangle()
                            .fill(palette.tickHalo.opacity(0.85))
                            .frame(width: 1.1, height: height)
                            .offset(x: max(1, min(w - 2, w * frac)))
                    }
                }

                // Optional quota warning / critical threshold markers
                if settings.showWarningMarkers, let thr = settings.effectiveThresholds(for: provider) {
                    let warnLeft = Double(metrics.isWeeklyWindow ? thr.weeklyWarning : thr.sessionWarning)
                    let critLeft = Double(metrics.isWeeklyWindow ? thr.weeklyCritical : thr.sessionCritical)
                    let warnFrac = (settings.showUsedPercent ? (100.0 - warnLeft) : warnLeft) / 100.0
                    let critFrac = (settings.showUsedPercent ? (100.0 - critLeft) : critLeft) / 100.0

                    RoundedRectangle(cornerRadius: 0.8)
                        .fill(Color.orange.opacity(0.85))
                        .frame(width: 1.5, height: height + 3)
                        .offset(x: max(1, min(w - 2, w * warnFrac)) - 0.75)

                    RoundedRectangle(cornerRadius: 0.8)
                        .fill(palette.hotColor.opacity(0.9))
                        .frame(width: 1.5, height: height + 3)
                        .offset(x: max(1, min(w - 2, w * critFrac)) - 0.75)
                }

                if settings.showPaceTick {
                    RoundedRectangle(cornerRadius: 1.5)
                        .fill(palette.tickColor)
                        .frame(width: 2.2, height: height + 6)
                        .overlay(
                            RoundedRectangle(cornerRadius: 1.5)
                                .stroke(palette.tickHalo, lineWidth: 0.8)
                        )
                        .offset(x: tickX - 1.1)
                }
            }
            .frame(height: height + 6, alignment: .center)
        }
        .frame(height: height + 6)
    }
}

public struct PaceRingView: View {
    let metrics: QuotaWindowMetrics
    let provider: TrackedProvider
    let settings: WidgetDisplaySettings
    let palette: PacePalette
    var now: Date = Date()
    var size: CGFloat = 64
    var lineWidth: CGFloat = 6.5

    public var body: some View {
        let fraction = max(0, min(1, metrics.displayedPercent(showUsed: settings.showUsedPercent) / 100.0))
        let targetFraction = max(0, min(1, metrics.displayedTargetPercent(showUsed: settings.showUsedPercent, schedule: settings.paceSchedule, now: now) / 100.0))
        let status = metrics.status(at: now, schedule: settings.paceSchedule)
        let radius = (size - lineWidth) / 2
        let angle = (-90.0 + targetFraction * 360.0) * .pi / 180.0
        let dotX = cos(angle) * radius
        let dotY = sin(angle) * radius

        ZStack {
            Circle()
                .stroke(palette.trackBackground, lineWidth: lineWidth)

            Circle()
                .trim(from: 0, to: max(fraction, 0.015))
                .stroke(
                    palette.foreground(for: status, provider: provider),
                    style: StrokeStyle(lineWidth: lineWidth, lineCap: .round)
                )
                .rotationEffect(.degrees(-90))

            if settings.showPaceTick {
                Circle()
                    .fill(palette.tickColor)
                    .frame(width: 7, height: 7)
                    .overlay(Circle().stroke(palette.tickHalo, lineWidth: 1.5))
                    .offset(x: dotX, y: dotY)
            }

            if settings.showPercentageText {
                VStack(spacing: 1) {
                    Text("\(metrics.displayedRoundedPercent(showUsed: settings.showUsedPercent))%")
                        .font(.system(size: 14.5, weight: .bold).monospacedDigit())
                        .foregroundStyle(palette.ink)
                    if settings.showColumnHeaders {
                        Text(settings.showUsedPercent ? "USED" : "LEFT")
                            .font(.system(size: 8, weight: .semibold))
                            .foregroundStyle(palette.muted)
                            .tracking(0.4)
                    }
                }
            }
        }
        .frame(width: size, height: size)
    }
}

private func windowHeading(_ w: QuotaWindowMetrics, settings: WidgetDisplaySettings, uppercase: Bool = false) -> String {
    let base = uppercase ? w.label.uppercased() : w.label
    guard settings.showWindowDurations else { return base }
    let dur = uppercase ? w.shortWindow.uppercased() : w.shortWindow
    return "\(base) (\(dur))"
}

// MARK: - Design 01: Pace-Tick Bars (Medium · Single Provider)

public struct PaceTickBarsWidgetView: View {
    let quota: ProviderQuota
    let now: Date
    let settings: WidgetDisplaySettings
    @Environment(\.colorScheme) private var colorScheme

    public init(quota: ProviderQuota, now: Date, settings: WidgetDisplaySettings = WidgetDisplaySettings()) {
        self.quota = quota
        self.now = now
        self.settings = settings
    }

    public var body: some View {
        let p = PacePalette(colorScheme: colorScheme, theme: settings.colorTheme, settings: settings)
        let sub = settings.showUsedPercent ? "Used" : "Remaining"
        VStack(alignment: .leading, spacing: 0) {
            ProviderHeaderView(
                title: quota.provider.displayName,
                provider: quota.provider,
                showIcon: settings.showProviderIcons,
                showTitle: settings.showHeaderTitle && settings.showProviderNames,
                subtitle: settings.showPaceTick ? "\(sub) · Pace tick" : sub,
                showSubtitle: settings.showHeaderSubtitle,
                palette: p
            )

            Spacer(minLength: 4)

            VStack(spacing: 10) {
                row(quota.session, palette: p)
                row(quota.weekly, palette: p)
            }

            Spacer(minLength: 0)
        }
        .padding(14)
    }

    private func row(_ w: QuotaWindowMetrics, palette p: PacePalette) -> some View {
        let hasTopLine = settings.showColumnHeaders || settings.showPercentageText || settings.showPaceLabels
        let status = w.status(at: now, schedule: settings.paceSchedule)
        return VStack(alignment: .leading, spacing: 3) {
            if hasTopLine {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    if settings.showColumnHeaders {
                        Text(windowHeading(w, settings: settings))
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(p.muted)
                    }
                    if settings.showPercentageText {
                        Text("\(w.displayedRoundedPercent(showUsed: settings.showUsedPercent))%")
                            .font(.system(size: 15.5, weight: .bold).monospacedDigit())
                            .foregroundStyle(p.foreground(for: status, provider: quota.provider))
                    }
                    Spacer(minLength: 4)
                    if settings.showPaceLabels {
                        PacePillView(text: w.paceBadgeLong(at: now, schedule: settings.paceSchedule), status: status, provider: quota.provider, palette: p)
                    }
                }
            }

            PaceTickBarView(metrics: w, provider: quota.provider, settings: settings, palette: p, now: now, height: 7)

            if settings.showResetTime || settings.showForecastText {
                HStack(spacing: 4) {
                    if settings.showResetTime {
                        HStack(spacing: 3) {
                            Text(settings.resetTimeStyle == .clockOnly ? "Resets" : "Resets in")
                                .foregroundStyle(p.muted)
                            Text(w.formattedReset(from: now, settings: settings))
                                .fontWeight(.medium)
                                .foregroundStyle(p.ink.opacity(0.82))
                        }
                    }
                    if settings.showResetTime && settings.showForecastText {
                        Text("·").foregroundStyle(p.faint)
                    }
                    if settings.showForecastText {
                        Text(w.forecastSummary(from: now, schedule: settings.paceSchedule, compact: true))
                            .foregroundStyle(p.muted)
                    }
                }
                .font(.system(size: 9.8).monospacedDigit())
                .lineLimit(1)
            }
        }
    }
}

// MARK: - Design 02: Dual Split Tiles (Medium · Single Provider)

public struct DualSplitTilesWidgetView: View {
    let quota: ProviderQuota
    let now: Date
    let settings: WidgetDisplaySettings
    @Environment(\.colorScheme) private var colorScheme

    public init(quota: ProviderQuota, now: Date, settings: WidgetDisplaySettings = WidgetDisplaySettings()) {
        self.quota = quota
        self.now = now
        self.settings = settings
    }

    public var body: some View {
        let p = PacePalette(colorScheme: colorScheme, theme: settings.colorTheme, settings: settings)
        VStack(alignment: .leading, spacing: 8) {
            ProviderHeaderView(
                title: quota.provider.displayName,
                provider: quota.provider,
                showIcon: settings.showProviderIcons,
                showTitle: settings.showHeaderTitle && settings.showProviderNames,
                subtitle: settings.showUsedPercent ? "5h & 7d Used" : "5h & 7d Left",
                showSubtitle: settings.showHeaderSubtitle,
                palette: p
            )

            HStack(spacing: 10) {
                tile(quota.session, palette: p)
                tile(quota.weekly, palette: p)
            }
        }
        .padding(14)
    }

    private func tile(_ w: QuotaWindowMetrics, palette p: PacePalette) -> some View {
        let status = w.status(at: now, schedule: settings.paceSchedule)
        let col = p.foreground(for: status, provider: quota.provider)
        return VStack(alignment: .leading, spacing: 0) {
            if settings.showColumnHeaders || settings.showPaceLabels || settings.showWindowDurations {
                HStack(spacing: 4) {
                    if settings.showColumnHeaders {
                        Text(w.label)
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(p.muted)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 2)
                    if settings.showPaceLabels {
                        PacePillView(text: w.paceBadgeShort(at: now, schedule: settings.paceSchedule), status: status, provider: quota.provider, palette: p)
                    } else if settings.showWindowDurations {
                        Text(w.shortWindow)
                            .font(.system(size: 9.5, weight: .semibold))
                            .foregroundStyle(p.faint)
                    }
                }
            }

            Spacer(minLength: 2)

            if settings.showPercentageText {
                HStack(alignment: .firstTextBaseline, spacing: 1) {
                    Text("\(w.displayedRoundedPercent(showUsed: settings.showUsedPercent))")
                        .font(.system(size: 27, weight: .bold).monospacedDigit())
                        .foregroundStyle(col)
                    Text("%")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(col.opacity(0.65))
                }
            }

            Spacer(minLength: 3)

            PaceTickBarView(metrics: w, provider: quota.provider, settings: settings, palette: p, now: now, height: 6)

            if settings.showResetTime {
                HStack {
                    switch settings.resetTimeStyle {
                    case .both:
                        Text(w.countdownString(from: now))
                        Spacer(minLength: 2)
                        Text(w.resetClockString(from: now, use24Hour: settings.use24HourClock))
                    case .countdownOnly:
                        Text("Resets in \(w.countdownString(from: now))")
                    case .clockOnly:
                        Text("Resets \(w.resetClockString(from: now, use24Hour: settings.use24HourClock))")
                    }
                }
                .font(.system(size: 9.8, weight: .medium).monospacedDigit())
                .foregroundStyle(p.muted)
                .lineLimit(1)
                .padding(.top, 2)
            }
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 9)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(p.tileBackground))
    }
}

// MARK: - Design 03: Native Twin Rings (Medium · Single Provider)

public struct NativeTwinRingsWidgetView: View {
    let quota: ProviderQuota
    let now: Date
    let settings: WidgetDisplaySettings
    @Environment(\.colorScheme) private var colorScheme

    public init(quota: ProviderQuota, now: Date, settings: WidgetDisplaySettings = WidgetDisplaySettings()) {
        self.quota = quota
        self.now = now
        self.settings = settings
    }

    public var body: some View {
        let p = PacePalette(colorScheme: colorScheme, theme: settings.colorTheme, settings: settings)
        VStack(alignment: .leading, spacing: 0) {
            ProviderHeaderView(
                title: quota.provider.displayName,
                provider: quota.provider,
                showIcon: settings.showProviderIcons,
                showTitle: settings.showHeaderTitle && settings.showProviderNames,
                subtitle: settings.showPaceTick ? "Dot = even pace" : "5h & 7d Quotas",
                showSubtitle: settings.showHeaderSubtitle,
                palette: p
            )

            Spacer(minLength: 6)

            HStack(spacing: 10) {
                ringBlock(quota.session, palette: p)
                ringBlock(quota.weekly, palette: p)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .padding(14)
    }

    private func ringBlock(_ w: QuotaWindowMetrics, palette p: PacePalette) -> some View {
        let hasRightText = settings.showColumnHeaders || settings.showPaceLabels || settings.showResetTime
        let status = w.status(at: now, schedule: settings.paceSchedule)
        return HStack(spacing: 9) {
            PaceRingView(metrics: w, provider: quota.provider, settings: settings, palette: p, now: now, size: hasRightText ? 64 : 76, lineWidth: 6.5)

            if hasRightText {
                VStack(alignment: .leading, spacing: 3.5) {
                    if settings.showColumnHeaders {
                        Text(windowHeading(w, settings: settings))
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(p.ink)
                    }
                    if settings.showPaceLabels {
                        PacePillView(text: w.paceBadgeShort(at: now, schedule: settings.paceSchedule), status: status, provider: quota.provider, palette: p)
                    }
                    if settings.showResetTime {
                        VStack(alignment: .leading, spacing: 1) {
                            if settings.resetTimeStyle != .clockOnly {
                                Text(w.countdownString(from: now))
                            }
                            if settings.resetTimeStyle != .countdownOnly {
                                Text(w.resetClockString(from: now, use24Hour: settings.use24HourClock))
                            }
                        }
                        .font(.system(size: 10).monospacedDigit())
                        .foregroundStyle(p.muted)
                        .lineLimit(1)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .frame(maxWidth: .infinity)
    }
}

// MARK: - Design 08: Countdown-First Timeline (Medium · Single Provider)

public struct CountdownTimelineWidgetView: View {
    let quota: ProviderQuota
    let now: Date
    let settings: WidgetDisplaySettings
    @Environment(\.colorScheme) private var colorScheme

    public init(quota: ProviderQuota, now: Date, settings: WidgetDisplaySettings = WidgetDisplaySettings()) {
        self.quota = quota
        self.now = now
        self.settings = settings
    }

    public var body: some View {
        let p = PacePalette(colorScheme: colorScheme, theme: settings.colorTheme, settings: settings)
        VStack(alignment: .leading, spacing: 0) {
            ProviderHeaderView(
                title: quota.provider.displayName,
                provider: quota.provider,
                showIcon: settings.showProviderIcons,
                showTitle: settings.showHeaderTitle && settings.showProviderNames,
                subtitle: "Reset Schedule",
                showSubtitle: settings.showHeaderSubtitle,
                palette: p
            )

            Spacer(minLength: 8)

            VStack(spacing: 14) {
                timelineRow(quota.session, palette: p)
                timelineRow(quota.weekly, palette: p)
            }
            Spacer(minLength: 2)
        }
        .padding(14)
    }

    private func timelineRow(_ w: QuotaWindowMetrics, palette p: PacePalette) -> some View {
        let status = w.status(at: now, schedule: settings.paceSchedule)
        return VStack(alignment: .leading, spacing: 5) {
            if settings.showColumnHeaders || settings.showResetTime || settings.showPaceLabels {
                HStack(spacing: 5) {
                    if settings.showResetTime {
                        let prefix = settings.showColumnHeaders ? "\(windowHeading(w, settings: settings)): " : ""
                        if settings.resetTimeStyle == .clockOnly {
                            Text("\(prefix)\(w.resetClockString(from: now, use24Hour: settings.use24HourClock))")
                                .font(.system(size: 12, weight: .semibold).monospacedDigit())
                                .foregroundStyle(p.ink)
                        } else {
                            Text("\(prefix)\(w.countdownString(from: now))")
                                .font(.system(size: 12, weight: .semibold).monospacedDigit())
                                .foregroundStyle(p.ink)
                            if settings.resetTimeStyle == .both {
                                Text("→ \(w.resetClockString(from: now, use24Hour: settings.use24HourClock))")
                                    .font(.system(size: 10.5, weight: .medium).monospacedDigit())
                                    .foregroundStyle(p.muted)
                            }
                        }
                    } else if settings.showColumnHeaders {
                        Text(windowHeading(w, settings: settings))
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(p.ink)
                    }
                    Spacer(minLength: 4)
                    if settings.showPaceLabels {
                        PacePillView(text: w.paceBadgeShort(at: now, schedule: settings.paceSchedule), status: status, provider: quota.provider, palette: p)
                    }
                }
                .lineLimit(1)
            }

            HStack(spacing: 7) {
                if settings.showPercentageText {
                    Text("\(w.displayedRoundedPercent(showUsed: settings.showUsedPercent))%")
                        .font(.system(size: 12.5, weight: .bold).monospacedDigit())
                        .foregroundStyle(p.foreground(for: status, provider: quota.provider))
                        .frame(width: 34, alignment: .leading)
                }

                PaceTickBarView(metrics: w, provider: quota.provider, settings: settings, palette: p, now: now, height: 7)

                if settings.showColumnHeaders {
                    Text("Reset")
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(p.muted)
                }
            }
        }
    }
}

// MARK: - Design 09: 3-in-1 Compact Stack (Medium · All Providers)

public struct CompactAllWidgetView: View {
    let snapshot: PaceSnapshot
    let now: Date
    @Environment(\.colorScheme) private var colorScheme

    public init(snapshot: PaceSnapshot, now: Date) {
        self.snapshot = snapshot
        self.now = now
    }

    public var body: some View {
        let s = snapshot.settings
        let p = PacePalette(colorScheme: colorScheme, theme: s.colorTheme, settings: s)
        let list = Array(snapshot.orderedProviders.prefix(3))
        let isStale = snapshot.isStale(at: now)
        let subtitle = isStale ? "Stale · open app" : "\(list.count) providers · \(s.showUsedPercent ? "used" : "left")"
        let providerColWidth: CGFloat = s.showProviderNames ? 82 : (s.showProviderIcons ? 18 : 0)

        VStack(alignment: .leading, spacing: 0) {
            ProviderHeaderView(
                title: "AgentPace",
                provider: nil,
                showIcon: false,
                showTitle: s.showHeaderTitle,
                subtitle: subtitle,
                showSubtitle: isStale || s.showHeaderSubtitle,
                palette: p
            )

            Spacer(minLength: 4)

            if s.showColumnHeaders {
                HStack(spacing: 8) {
                    if providerColWidth > 0 {
                        Color.clear.frame(width: providerColWidth, height: 1)
                    }
                    Text(s.showWindowDurations ? "SESSION (5H)" : "SESSION")
                        .frame(width: s.showProviderNames ? 92 : nil, alignment: .leading)
                        .frame(maxWidth: s.showProviderNames ? nil : .infinity, alignment: .leading)
                    Text(s.showWindowDurations ? "WEEKLY (7D)" : "WEEKLY")
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .font(.system(size: 9, weight: .semibold))
                .foregroundStyle(p.faint)
                .tracking(0.4)
                .padding(.bottom, 5)
            }

            VStack(spacing: s.showHeaderTitle || s.showColumnHeaders ? 7 : 11) {
                ForEach(list) { item in
                    HStack(spacing: 8) {
                        if providerColWidth > 0 {
                            HStack(spacing: 5) {
                                if s.showProviderIcons {
                                    ProviderIconView(provider: item.provider, size: s.showProviderNames ? 13 : 16)
                                }
                                if s.showProviderNames {
                                    Text(item.provider.displayName)
                                        .font(.system(size: 11.2, weight: .semibold))
                                        .foregroundStyle(p.ink)
                                        .lineLimit(1)
                                        .minimumScaleFactor(0.9)
                                }
                            }
                            .frame(width: providerColWidth, alignment: .leading)
                        }

                        compactCell(item.session, provider: item.provider, settings: s, palette: p)
                            .frame(width: s.showProviderNames ? 92 : nil)
                            .frame(maxWidth: s.showProviderNames ? nil : .infinity)
                        compactCell(item.weekly, provider: item.provider, settings: s, palette: p)
                            .frame(maxWidth: .infinity)
                    }
                }
            }
            Spacer(minLength: 0)
        }
        .padding(14)
    }

    private func compactCell(_ w: QuotaWindowMetrics, provider: TrackedProvider, settings s: WidgetDisplaySettings, palette p: PacePalette) -> some View {
        let status = w.status(at: now, schedule: s.paceSchedule)
        return VStack(spacing: 1.5) {
            if s.showPercentageText || s.showResetTime {
                HStack(alignment: .firstTextBaseline, spacing: 3) {
                    if s.showPercentageText {
                        Text("\(w.displayedRoundedPercent(showUsed: s.showUsedPercent))%")
                            .font(.system(size: 11, weight: .bold).monospacedDigit())
                            .foregroundStyle(p.foreground(for: status, provider: provider))
                            .fixedSize()
                    }
                    Spacer(minLength: 2)
                    if s.showResetTime {
                        Text(s.resetTimeStyle == .countdownOnly ? w.countdownString(from: now) : w.resetClockString(from: now, use24Hour: s.use24HourClock))
                            .font(.system(size: 9.2, weight: .medium).monospacedDigit())
                            .foregroundStyle(p.muted)
                            .minimumScaleFactor(0.82)
                    }
                }
                .lineLimit(1)
            }

            PaceTickBarView(metrics: w, provider: provider, settings: s, palette: p, now: now, height: 5)
        }
    }
}

// MARK: - Design 10: All-in-One Large Overview (Large · All Providers)

public struct LargeAllWidgetView: View {
    let snapshot: PaceSnapshot
    let now: Date
    @Environment(\.colorScheme) private var colorScheme

    public init(snapshot: PaceSnapshot, now: Date) {
        self.snapshot = snapshot
        self.now = now
    }

    public var body: some View {
        let s = snapshot.settings
        let p = PacePalette(colorScheme: colorScheme, theme: s.colorTheme, settings: s)
        let list = Array(snapshot.orderedProviders.prefix(3))
        let isStale = snapshot.isStale(at: now)
        let subtitle = isStale ? "Stale · open app" : "Session · Weekly · \(s.showUsedPercent ? "Used" : "Left")"

        VStack(alignment: .leading, spacing: 9) {
            ProviderHeaderView(
                title: "AgentPace",
                provider: nil,
                showIcon: false,
                showTitle: s.showHeaderTitle,
                subtitle: subtitle,
                showSubtitle: isStale || s.showHeaderSubtitle,
                palette: p
            )

            VStack(spacing: 9) {
                ForEach(list) { item in
                    VStack(alignment: .leading, spacing: 6) {
                        if s.showProviderIcons || s.showProviderNames || s.showPaceLabels {
                            HStack {
                                HStack(spacing: 6) {
                                    if s.showProviderIcons {
                                        ProviderIconView(provider: item.provider, size: 14.5)
                                    }
                                    if s.showProviderNames {
                                        Text(item.provider.displayName)
                                            .font(.system(size: 12.5, weight: .semibold))
                                            .foregroundStyle(p.ink)
                                    }
                                }
                                Spacer()
                                if s.showPaceLabels {
                                    PacePillView(text: "Wk \(item.weekly.paceBadgeShort)", status: item.weekly.status, provider: item.provider, palette: p)
                                }
                            }
                        }

                        HStack(spacing: 12) {
                            largeCol(item.session, provider: item.provider, settings: s, palette: p)
                            largeCol(item.weekly, provider: item.provider, settings: s, palette: p)
                        }
                    }
                    .padding(.horizontal, 11)
                    .padding(.vertical, 9)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(RoundedRectangle(cornerRadius: 13, style: .continuous).fill(p.tileBackground))
                }
            }
        }
        .padding(14)
    }

    private func largeCol(_ w: QuotaWindowMetrics, provider: TrackedProvider, settings s: WidgetDisplaySettings, palette p: PacePalette) -> some View {
        let status = w.status(at: now, schedule: s.paceSchedule)
        return VStack(spacing: 2.5) {
            if s.showColumnHeaders || s.showPercentageText {
                HStack(alignment: .firstTextBaseline) {
                    if s.showColumnHeaders {
                        Text(windowHeading(w, settings: s))
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(p.muted)
                    }
                    Spacer(minLength: 2)
                    if s.showPercentageText {
                        Text("\(w.displayedRoundedPercent(showUsed: s.showUsedPercent))%")
                            .font(.system(size: 13.5, weight: .bold).monospacedDigit())
                            .foregroundStyle(p.foreground(for: status, provider: provider))
                    }
                }
            }

            PaceTickBarView(metrics: w, provider: provider, settings: s, palette: p, now: now, height: 5.5)

            if s.showResetTime {
                HStack {
                    switch s.resetTimeStyle {
                    case .both:
                        Text(w.countdownString(from: now))
                        Spacer(minLength: 2)
                        Text(w.resetClockString(from: now, use24Hour: s.use24HourClock))
                    case .countdownOnly:
                        Text(w.countdownString(from: now))
                    case .clockOnly:
                        Text(w.resetClockString(from: now, use24Hour: s.use24HourClock))
                    }
                }
                .font(.system(size: 9.5, weight: .medium).monospacedDigit())
                .foregroundStyle(p.muted)
                .lineLimit(1)
            }
        }
        .frame(maxWidth: .infinity)
    }
}

// MARK: - iPhone Lock Screen Widgets (Accessory Rectangular & Circular)

public struct LockScreenRectangularWidgetView: View {
    let quota: ProviderQuota
    let now: Date
    let settings: WidgetDisplaySettings

    public init(quota: ProviderQuota, now: Date, settings: WidgetDisplaySettings = WidgetDisplaySettings()) {
        self.quota = quota
        self.now = now
        self.settings = settings
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            if settings.showProviderNames || settings.showPaceLabels {
                HStack(spacing: 4) {
                    if settings.showProviderNames {
                        Text(quota.provider.displayName)
                            .font(.system(size: 11.5, weight: .bold))
                    }
                    Spacer(minLength: 2)
                    if settings.showPaceLabels {
                        Text(quota.weekly.paceBadgeShort)
                            .font(.system(size: 9.5, weight: .semibold))
                            .opacity(0.85)
                    }
                }
                .lineLimit(1)
            }

            lockRow(quota.session)
            lockRow(quota.weekly)
        }
    }

    private func lockRow(_ w: QuotaWindowMetrics) -> some View {
        let pct = w.displayedPercent(showUsed: settings.showUsedPercent)
        let tgt = w.displayedTargetPercent(showUsed: settings.showUsedPercent)
        return HStack(spacing: 5) {
            if settings.showColumnHeaders {
                Text(w.shortWindow.uppercased())
                    .font(.system(size: 9, weight: .semibold))
                    .opacity(0.75)
                    .frame(width: 18, alignment: .leading)
            }
            GeometryReader { geo in
                let width = max(1, geo.size.width)
                let fill = max(2, width * (pct / 100.0))
                let tick = min(max(1.5, width * (tgt / 100.0)), width - 1.5)
                ZStack(alignment: .leading) {
                    Capsule().fill(.primary.opacity(0.22)).frame(height: 4.5)
                    Capsule().fill(.primary).frame(width: fill, height: 4.5)
                    if settings.showPaceTick {
                        RoundedRectangle(cornerRadius: 1)
                            .fill(.primary)
                            .frame(width: 1.8, height: 8.5)
                            .offset(x: tick - 0.9)
                    }
                }
                .frame(height: 9, alignment: .center)
            }
            .frame(height: 9)
            if settings.showPercentageText {
                Text("\(w.displayedRoundedPercent(showUsed: settings.showUsedPercent))%")
                    .font(.system(size: 10, weight: .bold).monospacedDigit())
                    .frame(width: 28, alignment: .trailing)
            }
        }
    }
}

public struct LockScreenCircularWidgetView: View {
    let quota: ProviderQuota
    let settings: WidgetDisplaySettings

    public init(quota: ProviderQuota, settings: WidgetDisplaySettings = WidgetDisplaySettings()) {
        self.quota = quota
        self.settings = settings
    }

    public var body: some View {
        let w = quota.weekly
        let fraction = max(0, min(1, w.displayedPercent(showUsed: settings.showUsedPercent) / 100.0))
        let targetFraction = max(0, min(1, w.displayedTargetPercent(showUsed: settings.showUsedPercent) / 100.0))
        let radius: CGFloat = 22
        let angle = (-90.0 + targetFraction * 360.0) * .pi / 180.0

        ZStack {
            Circle()
                .stroke(.primary.opacity(0.22), lineWidth: 5)
            Circle()
                .trim(from: 0, to: max(fraction, 0.02))
                .stroke(.primary, style: StrokeStyle(lineWidth: 5, lineCap: .round))
                .rotationEffect(.degrees(-90))
            if settings.showPaceTick {
                Circle()
                    .fill(.primary)
                    .frame(width: 5.5, height: 5.5)
                    .offset(x: cos(angle) * radius, y: sin(angle) * radius)
            }
            if settings.showPercentageText || settings.showProviderNames {
                VStack(spacing: 0) {
                    if settings.showPercentageText {
                        Text("\(w.displayedRoundedPercent(showUsed: settings.showUsedPercent))%")
                            .font(.system(size: 13, weight: .bold).monospacedDigit())
                    }
                    if settings.showProviderNames {
                        Text(String(quota.provider.displayName.prefix(3)).uppercased())
                            .font(.system(size: 7.5, weight: .semibold))
                            .opacity(0.75)
                    }
                }
            }
        }
        .padding(3)
    }
}
