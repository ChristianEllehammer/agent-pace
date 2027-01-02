#if os(macOS)
import AppKit
private typealias PlatformImage = NSImage
#elseif os(iOS)
import UIKit
private typealias PlatformImage = UIImage
#endif
import SwiftUI

// MARK: - Provider Icon Cache (macOS + iOS)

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

    public init(colorScheme: ColorScheme, theme: PaceColorTheme = .surgical, settings: WidgetDisplaySettings? = nil) {
        self.colorScheme = colorScheme
        self.theme = theme
        self.settings = settings
    }

    public var isDark: Bool { colorScheme == .dark }

    public var ink: Color {
        isDark ? Color(red: 0.961, green: 0.961, blue: 0.969) : Color(red: 0.078, green: 0.082, blue: 0.094)
    }

    public var muted: Color {
        isDark ? Color(red: 0.557, green: 0.573, blue: 0.608) : Color(red: 0.400, green: 0.420, blue: 0.459)
    }

    public var faint: Color {
        isDark ? Color.white.opacity(0.40) : Color.black.opacity(0.38)
    }

    public var tileBackground: Color {
        // Neutral tile fill
        isDark ? Color.white.opacity(0.052) : Color.black.opacity(0.034)
    }

    public var tileBorder: Color {
        // Hairline tile border
        isDark ? Color.white.opacity(0.08) : Color.black.opacity(0.07)
    }

    public var trackBackground: Color {
        isDark ? Color.white.opacity(0.11) : Color.black.opacity(0.09)
    }

    public var tickColor: Color {
        isDark ? Color.white.opacity(0.88) : Color(red: 0.08, green: 0.09, blue: 0.11).opacity(0.82)
    }

    public var tickHalo: Color {
        isDark ? Color(red: 0.09, green: 0.10, blue: 0.12) : Color.white
    }

    /// Pure monochrome ink numerals in Raycast / OpenAI Mono / Provider Brand themes; colored only in Classic mode.
    public func numeralColor(for status: PaceStatus, provider: TrackedProvider? = nil) -> Color {
        switch theme {
        case .surgical, .monochrome, .brand:
            return ink
        case .semantic:
            return semanticColor(for: status)
        }
    }

    /// Bar, ring, and status dot fill color.
    public func foreground(for status: PaceStatus, provider: TrackedProvider? = nil) -> Color {
        switch theme {
        case .surgical:
            return surgicalColor(for: status)
        case .monochrome:
            return isDark ? Color.white : Color(red: 0.051, green: 0.051, blue: 0.051)
        case .brand:
            if let provider {
                let brandCol = settings.map { provider.resolvedAccentColor(settings: $0) } ?? provider.accentColor
                return status == .hot ? surgicalHotColor : brandCol
            }
            return surgicalColor(for: status)
        case .semantic:
            return semanticColor(for: status)
        }
    }

    /// Raycast status accents: emerald #34D399, sky #60A5FA, coral #F25F5C (dark) and light equivalents.
    public var hotColor: Color {
        theme == .semantic ? classicHotColor : surgicalHotColor
    }

    private var surgicalHotColor: Color {
        isDark ? Color(red: 0.949, green: 0.373, blue: 0.361) : Color(red: 0.863, green: 0.231, blue: 0.212)
    }

    private var classicHotColor: Color {
        isDark ? Color(red: 0.957, green: 0.478, blue: 0.400) : Color(red: 0.761, green: 0.255, blue: 0.188)
    }

    private func surgicalColor(for status: PaceStatus) -> Color {
        switch status {
        case .good:
            return isDark ? Color(red: 0.204, green: 0.827, blue: 0.600) : Color(red: 0.063, green: 0.620, blue: 0.420)
        case .pace:
            return isDark ? Color(red: 0.376, green: 0.647, blue: 0.980) : Color(red: 0.145, green: 0.388, blue: 0.922)
        case .hot:
            return surgicalHotColor
        }
    }

    private func semanticColor(for status: PaceStatus) -> Color {
        switch status {
        case .good:
            return isDark ? Color(red: 0.353, green: 0.788, blue: 0.529) : Color(red: 0.118, green: 0.545, blue: 0.310)
        case .pace:
            return isDark ? Color(red: 0.471, green: 0.678, blue: 0.996) : Color(red: 0.208, green: 0.451, blue: 0.859)
        case .hot:
            return classicHotColor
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
        } else if provider.isCustom {
            ZStack {
                Circle()
                    .fill(provider.accentColor)
                Text(String(provider.displayName.prefix(1)).uppercased())
                    .font(.system(size: size * 0.52, weight: .bold))
                    .foregroundStyle(.white)
                    .minimumScaleFactor(0.6)
                    .lineLimit(1)
            }
            .frame(width: size, height: size)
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
    /// Draws "on pace" like "under pace", for lists where only trouble should stand out.
    var mergesOnPace = false

    public init(
        metrics: QuotaWindowMetrics,
        provider: TrackedProvider,
        settings: WidgetDisplaySettings,
        palette: PacePalette,
        now: Date = Date(),
        height: CGFloat = 7,
        mergesOnPace: Bool = false
    ) {
        self.mergesOnPace = mergesOnPace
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
            let paceStatus = metrics.status(at: now, schedule: settings.paceSchedule)
            let status = mergesOnPace && paceStatus == .pace ? .good : paceStatus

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
                    let tickW: CGFloat = height <= 4 ? 1.5 : 1.7
                    let tickH: CGFloat = height + (height <= 4 ? 5 : 6)
                    RoundedRectangle(cornerRadius: 1)
                        .fill(palette.theme == .monochrome ? palette.muted : palette.tickColor)
                        .frame(width: tickW, height: tickH)
                        .offset(x: tickX - tickW / 2)
                }
            }
            .frame(height: height + (height <= 4 ? 5 : 6), alignment: .center)
        }
        .frame(height: height + (height <= 4 ? 5 : 6))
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

            if fraction > 0 {
                Circle()
                    .trim(from: 0, to: fraction)
                    .stroke(
                        palette.foreground(for: status, provider: provider),
                        style: StrokeStyle(lineWidth: lineWidth, lineCap: .round)
                    )
                    .rotationEffect(.degrees(-90))
            }

            if settings.showPaceTick {
                Circle()
                    .fill(palette.tickColor)
                    .frame(width: 7, height: 7)
                    .overlay(Circle().stroke(palette.tickHalo, lineWidth: 1.5))
                    .offset(x: dotX, y: dotY)
            }

            if settings.showPercentageText {
                VStack(spacing: 1) {
                    Text(QuotaResetPlan.displayPercent(metrics.displayedPercent(showUsed: settings.showUsedPercent)))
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

// MARK: - 4pt Spatial Grid & Concentric Corner Tokens (Apple HIG: R_inner = R_outer - padding)

public enum WidgetLayout {
    public static let outerPadding: CGFloat = 12   // 3×4pt
    public static let outerRadius: CGFloat = 24    // 6×4pt (macOS / iOS widget shell)
    public static let innerRadius: CGFloat = outerRadius - outerPadding
    public static let stageRadius: CGFloat = outerRadius + outerPadding
    public static let gutter: CGFloat = 8          // 2×4pt (< outerPadding for Gestalt proximity)
    public static let tilePaddingH: CGFloat = 12   // 3×4pt
    public static let tilePaddingV: CGFloat = 10   // balanced vertical inset inside medium tiles
    public static let microGap: CGFloat = 4        // 1×4pt
    public static let sectionGap: CGFloat = 12     // 3×4pt
}

private func windowHeading(_ w: QuotaWindowMetrics, settings: WidgetDisplaySettings, uppercase: Bool = false) -> String {
    let base = uppercase ? w.label.uppercased() : w.label
    guard settings.showWindowDurations, w.label != w.shortWindow else { return base }
    let dur = uppercase ? w.shortWindow.uppercased() : w.shortWindow
    return "\(base) (\(dur))"
}

private func usesInlineIconOnlyHeader(_ settings: WidgetDisplaySettings) -> Bool {
    settings.showProviderIcons && !settings.showHeaderTitle && !settings.showHeaderSubtitle
}

// MARK: - Top-Left Corner Notch Shape & Provider Badge

public struct TopLeftNotchShape: InsettableShape {
    public var cornerRadius: CGFloat = WidgetLayout.innerRadius
    public var notchSize: CGFloat = 36
    public var shoulderRadius: CGFloat = 10
    public var concaveRadius: CGFloat = 18
    public var insetAmount: CGFloat = 0

    public init(
        cornerRadius: CGFloat = WidgetLayout.innerRadius,
        notchSize: CGFloat = 36,
        shoulderRadius: CGFloat = 10,
        concaveRadius: CGFloat = 18
    ) {
        self.cornerRadius = cornerRadius
        self.notchSize = notchSize
        self.shoulderRadius = shoulderRadius
        self.concaveRadius = concaveRadius
    }

    public func inset(by amount: CGFloat) -> TopLeftNotchShape {
        var copy = self
        copy.insetAmount += amount
        return copy
    }

    public func path(in rect: CGRect) -> Path {
        let b = rect.insetBy(dx: insetAmount, dy: insetAmount)
        guard b.width > 16, b.height > 16 else {
            return Path(roundedRect: b, cornerRadius: cornerRadius)
        }
        let x0 = b.minX
        let y0 = b.minY
        let x1 = b.maxX
        let y1 = b.maxY

        let r = max(2, min(cornerRadius - insetAmount, b.width * 0.25, b.height * 0.25))
        let cut = max(24, min(notchSize, b.width * 0.42, b.height * 0.45))
        let s = max(4, min(shoulderRadius, (cut - 6) * 0.4))
        let c = max(8, min(concaveRadius, cut - s))

        var p = Path()
        p.move(to: CGPoint(x: x0 + cut + s, y: y0))
        p.addLine(to: CGPoint(x: x1 - r, y: y0))
        p.addArc(center: CGPoint(x: x1 - r, y: y0 + r), radius: r, startAngle: .degrees(-90), endAngle: .degrees(0), clockwise: false)
        p.addLine(to: CGPoint(x: x1, y: y1 - r))
        p.addArc(center: CGPoint(x: x1 - r, y: y1 - r), radius: r, startAngle: .degrees(0), endAngle: .degrees(90), clockwise: false)
        p.addLine(to: CGPoint(x: x0 + r, y: y1))
        p.addArc(center: CGPoint(x: x0 + r, y: y1 - r), radius: r, startAngle: .degrees(90), endAngle: .degrees(180), clockwise: false)
        p.addLine(to: CGPoint(x: x0, y: y0 + cut + s))
        p.addQuadCurve(to: CGPoint(x: x0 + s, y: y0 + cut), control: CGPoint(x: x0, y: y0 + cut))
        p.addLine(to: CGPoint(x: x0 + cut - c, y: y0 + cut))
        p.addArc(center: CGPoint(x: x0 + cut - c, y: y0 + cut - c), radius: c, startAngle: .degrees(90), endAngle: .degrees(0), clockwise: true)
        p.addLine(to: CGPoint(x: x0 + cut, y: y0 + s))
        p.addQuadCurve(to: CGPoint(x: x0 + cut + s, y: y0), control: CGPoint(x: x0 + cut, y: y0))
        p.closeSubpath()
        return p
    }
}

public struct CornerProviderBadge: View {
    let provider: TrackedProvider
    let palette: PacePalette

    public var body: some View {
        ZStack {
            Circle()
                .fill(palette.isDark ? Color(red: 0.22, green: 0.235, blue: 0.27) : Color.white)
                .shadow(color: Color.black.opacity(palette.isDark ? 0.22 : 0.08), radius: 3, y: 1)
            Circle()
                .strokeBorder(palette.isDark ? Color.white.opacity(0.14) : Color.black.opacity(0.08), lineWidth: 0.7)
            ProviderIconView(provider: provider, size: 17)
        }
        .frame(width: 29, height: 29)
    }
}

// MARK: - Window Label View (Icon + 5h/7d, Icons Only, 5H/7D, Lowercase, Standard, Hidden)

public struct WindowLabelView: View {
    let metrics: QuotaWindowMetrics
    let settings: WidgetDisplaySettings
    let palette: PacePalette
    var compact: Bool = false

    private var symbolName: String {
        metrics.isWeeklyWindow ? "calendar" : "clock"
    }

    public var body: some View {
        if settings.showColumnHeaders && settings.windowLabelStyle != .hidden {
            switch settings.windowLabelStyle {
            case .iconAndDuration:
                HStack(spacing: 3) {
                    Image(systemName: symbolName)
                        .font(.system(size: compact ? 9.2 : 10, weight: .medium))
                    Text(metrics.shortWindow)
                        .font(.system(size: compact ? 9.5 : 10, weight: .semibold).monospacedDigit())
                }
                .foregroundStyle(palette.faint)
                .lineLimit(1)
            case .iconsOnly:
                Image(systemName: symbolName)
                    .font(.system(size: compact ? 10.5 : 11.5, weight: .medium))
                    .foregroundStyle(palette.faint)
            case .microDuration:
                Text(metrics.shortWindow.uppercased())
                    .font(.system(size: compact ? 8.8 : 9.2, weight: .semibold).monospacedDigit())
                    .tracking(0.6)
                    .foregroundStyle(palette.faint)
                    .lineLimit(1)
            case .whisper:
                Text(metrics.label.lowercased())
                    .font(.system(size: compact ? 9.5 : 10, weight: .medium))
                    .foregroundStyle(palette.faint.opacity(0.9))
                    .lineLimit(1)
            case .standard:
                Text(windowHeading(metrics, settings: settings))
                    .font(.system(size: compact ? 10.5 : 11, weight: .semibold))
                    .foregroundStyle(palette.muted)
                    .lineLimit(1)
            case .hidden:
                EmptyView()
            }
        }
    }
}

// MARK: - Reset Planning

/// A point-in-time budget derived from the two quota windows already in the snapshot.
/// The percentages describe shares of each window's own limit, not measured usage rates.
struct QuotaResetPlan {
    struct Window {
        enum State: Equatable {
            case current, crossedReset, unknown, unscheduled, unverified, stale, unavailable
        }

        let metrics: QuotaWindowMetrics
        let state: State
        let now: Date
        let distinguishingName: String?
        private let observedAt: Date?

        init(_ metrics: QuotaWindowMetrics, observedAt: Date?, now: Date, distinguishingName: String? = nil) {
            self.metrics = metrics
            self.now = now
            self.distinguishingName = distinguishingName
            self.observedAt = observedAt
            guard let observedAt, observedAt <= now,
                  QuotaWindowMetrics.isValidEpoch(observedAt.timeIntervalSince1970, at: now) else {
                state = .unavailable
                return
            }
            let reset = metrics.resetsAt.flatMap {
                QuotaWindowMetrics.hasValidTiming(
                    windowMinutes: metrics.windowMinutes, resetEpoch: $0.timeIntervalSince1970, at: now
                ) ? $0 : nil
            }
            if let reset, reset <= now {
                state = .crossedReset
            } else if now > observedAt.addingTimeInterval(QuotaResetPlan.freshness) {
                state = .stale
            } else if metrics.leftPercent == 100 {
                // Older snapshots and some providers encode missing or unlimited quota as 100%.
                // A reset date alone cannot verify that this is a finite allowance.
                state = reset == nil ? .unknown : .unverified
            } else {
                state = reset == nil ? .unscheduled : .current
            }
        }

        var exhausted: Bool { state == .current && metrics.leftPercent == 0 }
        var hasPercentage: Bool { state == .current || state == .unscheduled }

        /// Pace styling describes the reading. Time to reset still counts down from now.
        fileprivate var paceReferenceDate: Date { observedAt ?? now }

        func percent(showUsed: Bool) -> String {
            guard hasPercentage else { return "—" }
            let value = metrics.displayedPercent(showUsed: showUsed)
            return QuotaResetPlan.displayPercent(value)
        }

        var status: String {
            exhausted ? "Used up" : status(showPercentage: true, showUsed: false)
        }

        func status(settings: WidgetDisplaySettings, includeExhaustion: Bool = false) -> String {
            let level = status(showPercentage: settings.showPercentageText, showUsed: settings.showUsedPercent)
            if includeExhaustion && exhausted && settings.showPercentageText {
                return "\(level) · Used up"
            }
            return level
        }

        func rectangularRowLabels(settings: WidgetDisplaySettings) -> (header: String?, status: String, accessibilityLabel: String) {
            let header = settings.showColumnHeaders && settings.windowLabelStyle != .hidden ? shortName : nil
            let status = self.status(settings: settings)
            return (header, status, "\(name), \(status)")
        }

        fileprivate func matrixResetText(settings: WidgetDisplaySettings) -> String {
            guard state == .current else { return timingStatus }
            return settings.resetTimeStyle == .countdownOnly
                ? metrics.countdownString(from: now)
                : metrics.resetClockString(from: now, use24Hour: settings.use24HourClock)
        }

        func matrixAccessibilityLabel(settings: WidgetDisplaySettings) -> String {
            let label = "\(name), \(status(settings: settings))"
            guard settings.showResetTime && state == .current else { return label }
            return "\(label), \(matrixResetText(settings: settings))"
        }

        private func status(showPercentage: Bool, showUsed: Bool) -> String {
            if state == .unverified {
                return showPercentage ? "100% reported · Check limit" : timingStatus
            }
            guard hasPercentage else { return timingStatus }
            let level = showPercentage ? "\(percent(showUsed: showUsed)) \(showUsed ? "used" : "left")" : nil
            if state == .unscheduled {
                return level.map { "\($0) · \(timingStatus)" } ?? timingStatus
            }
            return level ?? (exhausted ? "Used up" : "Current")
        }

        var timingStatus: String {
            switch state {
            case .current: return ""
            case .crossedReset: return "Reset passed"
            case .unknown: return "Usage unknown"
            case .unscheduled: return "Reset unknown"
            case .unverified: return "Limit unverified"
            case .stale: return "Stale reading"
            case .unavailable: return "Reading unavailable"
            }
        }

        fileprivate var secondsToReset: TimeInterval {
            metrics.resetsAt?.timeIntervalSince(now) ?? 0
        }

        var shortName: String {
            if let distinguishingName { return distinguishingName }
            let minutes = metrics.windowMinutes
            if minutes.isMultiple(of: 1440) { return "\(minutes / 1440)d" }
            if minutes.isMultiple(of: 60) { return "\(minutes / 60)h" }
            return "\(minutes)m"
        }

        var name: String {
            if let distinguishingName { return distinguishingName }
            if metrics.label == "Weekly" && metrics.windowMinutes != 10_080 { return "\(shortName) limit" }
            return metrics.label
        }

        fileprivate var displayMetrics: QuotaWindowMetrics {
            guard let distinguishingName else { return metrics }
            return QuotaWindowMetrics(
                label: distinguishingName, shortWindow: distinguishingName,
                leftPercent: metrics.leftPercent, timeLeftPercent: metrics.timeLeftPercent,
                resetsAt: metrics.resetsAt, windowMinutes: metrics.windowMinutes
            )
        }

        /// Relative headroom against the time left in this window. A lower value is tighter.
        fileprivate var evenPaceHeadroom: Double {
            let timeFraction = min(1, secondsToReset / (Double(metrics.windowMinutes) * 60))
            return metrics.leftPercent / timeFraction
        }

        fileprivate var budget: (amount: String, unit: String, shortUnit: String) {
            let day: TimeInterval = 86_400
            let hour: TimeInterval = 3_600
            let interval = secondsToReset >= 2 * day ? day : hour
            let raw = metrics.leftPercent * min(1, interval / secondsToReset)
            let amount = (floor(raw * 10) / 10).formatted(.number.precision(.fractionLength(0...1))) + "%"
            let display = raw < 0.1 ? "<\(0.1.formatted(.number))%" : amount
            if secondsToReset < hour { return (display, " until reset", "") }
            return interval == day ? (display, " per 24 hours", "/24h") : (display, " per hour", "/h")
        }

        var budgetDescription: String {
            if exhausted { return "Used up" }
            let budget = budget
            let unit = budget.shortUnit.isEmpty ? " to reset" : budget.shortUnit
            return "\(budget.amount)\(unit) even-use budget"
        }

        fileprivate func observedForecast(schedule: PaceScheduleMode) -> QuotaWindowMetrics.ObservedDepletionForecast? {
            guard state == .current, let observedAt else { return nil }
            return metrics.observedDepletionForecast(at: observedAt, schedule: schedule)
        }

        func depletionForecast(schedule: PaceScheduleMode) -> String? {
            if exhausted { return "Depleted" }
            return observedForecast(schedule: schedule)?.summary(at: now)
        }

        func paceTickBadge(settings: WidgetDisplaySettings) -> (text: String, status: PaceStatus) {
            let schedule = settings.paceSchedule
            let status = metrics.status(at: paceReferenceDate, schedule: schedule)
            if status == .pace, settings.showForecastText,
               let depletionAt = observedForecast(schedule: schedule)?.depletionAt, now < depletionAt {
                return ("At risk", .hot)
            }
            return (metrics.paceBadgeShort(at: paceReferenceDate, schedule: schedule), status)
        }

        func resetTime(settings: WidgetDisplaySettings, compact: Bool = false) -> String {
            if compact {
                if settings.resetTimeStyle == .countdownOnly {
                    return metrics.countdownString(from: now)
                }
                return metrics.resetShortDayOrTime(from: now, use24Hour: settings.use24HourClock)
            }
            return metrics.formattedReset(from: now, settings: settings)
        }
    }

    static let freshness: TimeInterval = 45 * 60

    static func timelineDates(now: Date, quotas: [ProviderQuota], settings: WidgetDisplaySettings) -> [Date] {
        var dates = Set((0..<15).map { now.addingTimeInterval(Double($0) * 120) })
        for quota in quotas {
            for metrics in quota.activeWindows {
                if let reset = metrics.resetsAt, reset > now,
                   QuotaWindowMetrics.hasValidTiming(windowMinutes: metrics.windowMinutes, resetEpoch: reset.timeIntervalSince1970, at: now) {
                    dates.insert(reset)
                }
            }
            guard let observedAt = quota.updatedAt, observedAt <= now,
                  QuotaWindowMetrics.isValidEpoch(observedAt.timeIntervalSince1970, at: now) else { continue }
            // Freshness includes the exact 45-minute boundary. Add an entry at
            // the next whole second even if WidgetKit has delayed the reload.
            let staleDate = observedAt.addingTimeInterval(freshness + 1)
            guard staleDate > now else { continue }
            dates.insert(staleDate)

            if settings.showForecastText {
                for window in Self(quota: quota, now: now).windows {
                    if let expiry = window.observedForecast(schedule: settings.paceSchedule)?.depletionAt,
                       now < expiry, expiry < staleDate {
                        dates.insert(expiry)
                    }
                }
            }
        }
        return dates.sorted()
    }

    static func displayPercent(_ value: Double) -> String {
        if value > 0 && value < 1 { return "<1%" }
        if value < 100 && value > 99 { return ">99%" }
        return "\(Int(value.rounded()))%"
    }

    let quota: ProviderQuota?
    let now: Date
    let windows: [Window]

    init(quota: ProviderQuota?, now: Date) {
        self.quota = quota
        self.now = now
        windows = quota.map { quota in
            switch quota.planWindowLayout {
            case .weeklyOnly:
                return [Window(quota.weekly, observedAt: quota.updatedAt, now: now, distinguishingName: nil)]
            case .sessionOnly:
                return [Window(quota.session, observedAt: quota.updatedAt, now: now, distinguishingName: nil)]
            case .dual:
                return [quota.session, quota.weekly].enumerated().map { index, metrics in
                    let name: String?
                    if quota.session.windowMinutes != quota.weekly.windowMinutes {
                        name = nil
                    } else if quota.provider == .copilot {
                        name = index == 0 ? "Chat" : "Premium"
                    } else if quota.session.label == quota.weekly.label {
                        name = index == 0 ? "Session" : "Weekly"
                    } else {
                        name = metrics.label
                    }
                    return Window(metrics, observedAt: quota.updatedAt, now: now, distinguishingName: name)
                }
            }
        } ?? []
    }

    var hasCurrentPair: Bool { quota != nil && !windows.isEmpty && windows.allSatisfy { $0.state == .current } }

    var limitingWindow: Window? {
        let current = windows.filter { $0.state == .current }
        // If both limits are exhausted, the later reset is the earliest time to check both.
        if let latest = current.filter(\.exhausted).max(by: { $0.secondsToReset < $1.secondsToReset }) {
            return latest
        }
        return current.min(by: { $0.evenPaceHeadroom < $1.evenPaceHeadroom })
    }

    var staleAge: String? {
        guard let quota, let observedAt = quota.updatedAt,
              QuotaWindowMetrics.isValidEpoch(observedAt.timeIntervalSince1970, at: now) else { return nil }
        return quota.staleAge(at: now, threshold: Self.freshness)
    }

    var headline: String {
        if let staleAge { return "Stale reading · \(staleAge)" }
        if let limit = limitingWindow {
            if limit.exhausted {
                return windows.filter(\.exhausted).count == 2 ? "Both limits used up" : "\(limit.name) used up"
            }
            if hasCurrentPair && windows.count == 2 && abs(windows[0].evenPaceHeadroom - windows[1].evenPaceHeadroom) < 0.000_001 {
                return "Both limits have equal headroom"
            }
            return hasCurrentPair && windows.count == 2 ? "\(limit.name) is the tighter limit" : "\(limit.name) plan"
        }
        if windows.contains(where: { $0.state == .crossedReset }) { return "Reset passed" }
        if windows.contains(where: { $0.state == .unscheduled }) { return "Reset timing unknown" }
        if windows.contains(where: { $0.state == .unverified }) { return "Confirm quota limit" }
        if windows.contains(where: { $0.state == .unknown }) { return "Quota reading incomplete" }
        return "Quota unavailable"
    }

    func guidance(settings: WidgetDisplaySettings) -> String {
        if staleAge != nil { return "Refresh before planning." }
        guard let limit = limitingWindow else {
            return windows.contains(where: { $0.state == .crossedReset })
                ? "Refresh to confirm what refilled." : "Check your provider for quota and reset times."
        }
        if limit.exhausted {
            let wait = settings.showResetTime ? "Wait for the scheduled reset (\(limit.resetTime(settings: settings)))." : "Wait for the scheduled reset."
            return "\(wait) Refresh to confirm the refill."
        }
        let budget = limit.budget
        let period = budget.shortUnit.isEmpty ? "" : " until reset"
        let advice = budget.amount.hasPrefix("<")
            ? "The even-use budget is below \(budget.amount.dropFirst())\(budget.unit)\(period)."
            : "At an even pace, budget up to \(budget.amount)\(budget.unit)\(period)."
        return hasCurrentPair ? advice : "\(advice) Check the other limit before relying on this plan."
    }

    func compactGuidance(settings: WidgetDisplaySettings, dense: Bool = false) -> String {
        if let staleAge { return "Stale · \(staleAge)" }
        guard let limit = limitingWindow else { return headline }
        let label = limit.shortName
        if limit.exhausted {
            let name = windows.filter(\.exhausted).count == 2 ? "Both" : label
            let reset = settings.showResetTime ? " · \(limit.resetTime(settings: settings, compact: true))" : ""
            return "\(name) used up\(reset)"
        }
        let budget = limit.budget
        let qualifier = hasCurrentPair ? "" : " only"
        let symbol = budget.amount.hasPrefix("<") ? "" : "≤"
        let unit = budget.shortUnit.isEmpty ? " to reset" : budget.shortUnit
        let scope = dense ? label : "\(label) budget"
        return "\(scope)\(qualifier) · \(symbol)\(budget.amount)\(unit)"
    }

    func circularAccessibilityLabel(settings: WidgetDisplaySettings) -> String {
        var summary = quota.map { "\($0.displayTitle). " } ?? ""
        summary += "\(headline). "
        if settings.showPercentageText, let limit = limitingWindow, !limit.exhausted {
            summary += "\(limit.name), \(limit.status(settings: settings)). "
        }
        return summary + guidance(settings: settings)
    }

    func weeklyPaceBadge(settings: WidgetDisplaySettings) -> (text: String, status: PaceStatus)? {
        guard settings.showPaceLabels, hasCurrentPair, !windows.contains(where: \.exhausted) else { return nil }
        let weekly = windows.count == 2 ? windows[1] : windows[0]
        let schedule = settings.paceSchedule
        let status = weekly.metrics.status(at: weekly.paceReferenceDate, schedule: schedule)
        let pace = status == .hot && !settings.showPercentageText
            ? "Over pace" : weekly.metrics.paceBadgeShort(at: weekly.paceReferenceDate, schedule: schedule)
        return ("\(weekly.name) · \(pace)", status)
    }
}

struct NoQuotaDataView: View {
    var compact = false

    var body: some View {
        Text(compact ? "No quota" : "Quota unavailable")
            .font(.caption.weight(.medium))
            .multilineTextAlignment(.center)
            .minimumScaleFactor(0.8)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .accessibilityLabel("Quota unavailable")
    }
}

@ViewBuilder
func quotaWidgetContent<Content: View>(
    _ quota: ProviderQuota?,
    compact: Bool = false,
    @ViewBuilder content: (ProviderQuota) -> Content
) -> some View {
    if let quota {
        content(quota)
    } else {
        NoQuotaDataView(compact: compact)
    }
}

private struct WidgetPlanLine: View {
    let plan: QuotaResetPlan
    let settings: WidgetDisplaySettings
    var dense = false

    var body: some View {
        Text(plan.compactGuidance(settings: settings, dense: dense))
            .font(dense ? .system(size: 9.5, weight: .semibold) : .caption2.weight(.semibold))
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            .accessibilityLabel("\(plan.headline). \(plan.guidance(settings: settings))")
    }
}

private struct PlannedQuotaWidget<Face: View>: View {
    let quota: ProviderQuota
    let now: Date
    let settings: WidgetDisplaySettings
    let palette: PacePalette
    var supportsForecast = false
    @ViewBuilder let face: () -> Face

    var body: some View {
        let plan = QuotaResetPlan(quota: quota, now: now)
        VStack(spacing: 0) {
            if plan.hasCurrentPair {
                face()
            } else {
                VStack(alignment: .leading, spacing: 6) {
                    if settings.showProviderIcons || settings.showHeaderTitle {
                        HStack(spacing: 6) {
                            if settings.showProviderIcons { ProviderIconView(provider: quota.provider, size: 15) }
                            if settings.showHeaderTitle { Text(quota.displayTitle).font(.caption.weight(.semibold)) }
                        }
                        .lineLimit(1)
                    }
                    ForEach(plan.windows.indices, id: \.self) { index in
                        let window = plan.windows[index]
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 6) {
                                Text(window.name)
                                    .font(.caption.weight(.semibold))
                                Spacer(minLength: 4)
                                Text(fallbackStatus(window))
                                    .font(.caption)
                            }
                            if supportsForecast, settings.showForecastText,
                               let forecast = window.depletionForecast(schedule: settings.paceSchedule) {
                                Text(forecast)
                                    .font(.caption2)
                                    .foregroundStyle(palette.muted)
                            }
                        }
                        .lineLimit(1)
                        .accessibilityElement(children: .combine)
                    }
                }
                .foregroundStyle(palette.ink)
                .padding(.horizontal, WidgetLayout.outerPadding)
                .frame(maxHeight: .infinity)
            }

            WidgetPlanLine(plan: plan, settings: settings)
                .foregroundStyle(plan.limitingWindow?.exhausted == true ? palette.hotColor : palette.ink)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, WidgetLayout.outerPadding)
                .padding(.bottom, 8)
        }
    }

    private func fallbackStatus(_ window: QuotaResetPlan.Window) -> String {
        let status = window.status(settings: settings)
        guard window.state == .current else { return status }
        let level = settings.showPercentageText ? status : "Current"
        let reset = settings.showResetTime ? " · \(window.resetTime(settings: settings, compact: true))" : ""
        return level + reset
    }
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
        PlannedQuotaWidget(quota: quota, now: now, settings: settings, palette: p, supportsForecast: true) {
            widgetFace(palette: p)
        }
    }

    @ViewBuilder
    private func widgetFace(palette p: PacePalette) -> some View {
        let windows = QuotaResetPlan(quota: quota, now: now).windows
        let sub = settings.showUsedPercent ? "Used" : "Remaining"
        let inlineIcon = usesInlineIconOnlyHeader(settings)
        let showsBothDetailLabels = settings.showPaceLabels && settings.showResetTime && settings.showForecastText

        if inlineIcon && settings.useSculptedIconNotch {
            // Unified split card with top-left icon cutout and horizontal divider
            ZStack(alignment: .topLeading) {
                TopLeftNotchShape()
                    .fill(p.tileBackground)
                    .overlay(TopLeftNotchShape().strokeBorder(p.tileBorder, lineWidth: 0.7))

                VStack(spacing: 0) {
                    sculptedRow(windows[0], indentLeading: true, palette: p)
                    if windows.count > 1 {
                        Rectangle()
                            .fill(p.isDark ? Color(red: 0.118, green: 0.125, blue: 0.149) : Color.white.opacity(0.92))
                            .frame(height: 2)
                        sculptedRow(windows[1], indentLeading: false, palette: p)
                    }
                }

                CornerProviderBadge(provider: quota.provider, palette: p)
            }
            .padding(.horizontal, WidgetLayout.outerPadding)
            .padding(.vertical, 8)
        } else {
            VStack(alignment: .leading, spacing: 0) {
                if !inlineIcon {
                    ProviderHeaderView(
                        title: quota.displayTitle,
                        provider: quota.provider,
                        showIcon: settings.showProviderIcons,
                        showTitle: settings.showHeaderTitle,
                        subtitle: settings.showPaceTick ? "\(sub) · Pace tick" : sub,
                        showSubtitle: settings.showHeaderSubtitle,
                        palette: p
                    )
                }

                Spacer(minLength: inlineIcon || showsBothDetailLabels ? 0 : WidgetLayout.microGap)

                VStack(spacing: showsBothDetailLabels ? 4 : (inlineIcon ? 10 : 8)) {
                    row(windows[0], showInlineIcon: inlineIcon, compact: windows.count > 1 && showsBothDetailLabels, palette: p)
                    if windows.count > 1 {
                        if inlineIcon {
                            Rectangle()
                                .fill(p.tileBorder)
                                .frame(height: 1)
                        }
                        row(windows[1], showInlineIcon: false, compact: showsBothDetailLabels, palette: p)
                    }
                }

                Spacer(minLength: 0)
            }
            .padding(.horizontal, WidgetLayout.outerPadding)
            .padding(.vertical, showsBothDetailLabels ? 6 : 8)
        }
    }

    private func sculptedRow(_ reading: QuotaResetPlan.Window, indentLeading: Bool, palette p: PacePalette) -> some View {
        let w = reading.displayMetrics
        let paceAt = reading.paceReferenceDate
        let status = w.status(at: paceAt, schedule: settings.paceSchedule)
        return VStack(alignment: .leading, spacing: WidgetLayout.microGap) {
            HStack(alignment: .center, spacing: 6) {
                WindowLabelView(metrics: w, settings: settings, palette: p)
                if settings.showPercentageText {
                    Text(QuotaResetPlan.displayPercent(w.displayedPercent(showUsed: settings.showUsedPercent)))
                        .font(.system(size: 17, weight: .semibold).monospacedDigit())
                        .foregroundStyle(p.numeralColor(for: status, provider: quota.provider))
                }
                Spacer(minLength: WidgetLayout.microGap)
                if settings.showPaceLabels {
                    pacePill(reading, palette: p)
                } else if settings.showResetTime {
                    Text(w.formattedReset(from: now, settings: settings))
                        .font(.system(size: 9.8, weight: .medium, design: .monospaced))
                        .foregroundStyle(p.muted)
                        .lineLimit(1)
                }
            }

            PaceTickBarView(metrics: w, provider: quota.provider, settings: settings, palette: p, now: paceAt, height: 4.5)

            detail(reading, palette: p)
        }
        .padding(.leading, indentLeading ? 44 : WidgetLayout.tilePaddingH)
        .padding(.trailing, WidgetLayout.tilePaddingH)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func row(_ reading: QuotaResetPlan.Window, showInlineIcon: Bool, compact: Bool, palette p: PacePalette) -> some View {
        let w = reading.displayMetrics
        let paceAt = reading.paceReferenceDate
        let showLabel = settings.showColumnHeaders && settings.windowLabelStyle != .hidden
        let hasTopLine = showInlineIcon || showLabel || settings.showPercentageText || settings.showPaceLabels || settings.showResetTime
        let status = w.status(at: paceAt, schedule: settings.paceSchedule)
        return VStack(alignment: .leading, spacing: compact ? 2 : 3) {
            if hasTopLine {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    if showInlineIcon {
                        ProviderIconView(provider: quota.provider, size: 14)
                            .alignmentGuide(.firstTextBaseline) { d in d[.bottom] - 2 }
                    }
                    if settings.showPercentageText {
                        Text(QuotaResetPlan.displayPercent(w.displayedPercent(showUsed: settings.showUsedPercent)))
                            .font(.system(size: compact ? 18 : 20, weight: .semibold).monospacedDigit())
                            .tracking(-0.5)
                            .foregroundStyle(p.numeralColor(for: status, provider: quota.provider))
                    }
                    if let name = reading.distinguishingName {
                        Text(name).font(.caption2.weight(.semibold))
                    } else if showLabel {
                        WindowLabelView(metrics: w, settings: settings, palette: p, compact: true)
                    } else {
                        Text(w.shortWindow)
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(p.faint)
                    }
                    Spacer(minLength: WidgetLayout.microGap)
                    if settings.showPaceLabels {
                        pacePill(reading, palette: p)
                    } else if settings.showResetTime {
                        Text(w.formattedReset(from: now, settings: settings))
                            .font(.system(size: 10, weight: .medium, design: .monospaced))
                            .foregroundStyle(p.muted)
                            .lineLimit(1)
                    }
                }
            }

            PaceTickBarView(metrics: w, provider: quota.provider, settings: settings, palette: p, now: paceAt, height: compact ? 3.5 : 4.5)

            detail(reading, palette: p)
        }
    }

    private func pacePill(_ reading: QuotaResetPlan.Window, palette: PacePalette) -> some View {
        let badge = reading.paceTickBadge(settings: settings)
        return PacePillView(text: badge.text, status: badge.status, provider: quota.provider, palette: palette)
    }

    @ViewBuilder
    private func detail(_ reading: QuotaResetPlan.Window, palette p: PacePalette) -> some View {
        let showsReset = settings.showPaceLabels && settings.showResetTime
        let forecast = settings.showForecastText ? reading.depletionForecast(schedule: settings.paceSchedule) : nil
        if showsReset || forecast != nil {
            HStack(spacing: WidgetLayout.microGap) {
                if showsReset {
                    Text(reading.resetTime(settings: settings))
                        .font(.system(size: 9.5, weight: .medium, design: .monospaced))
                    if forecast != nil { Text("·").foregroundStyle(p.faint) }
                }
                if let forecast {
                    Text(forecast)
                        .font(.system(size: 9.8, weight: .medium))
                }
            }
            .foregroundStyle(p.muted)
            .lineLimit(1)
            .minimumScaleFactor(0.8)
        }
    }
}

// MARK: - Design 02: Monochrome Split (Medium · Single Provider)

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
        PlannedQuotaWidget(quota: quota, now: now, settings: settings, palette: p) {
            widgetFace(palette: p)
        }
    }

    @ViewBuilder
    private func widgetFace(palette p: PacePalette) -> some View {
        let windows = QuotaResetPlan(quota: quota, now: now).windows
        let primary = windows[0].displayMetrics
        let secondary = windows.count > 1 ? windows[1].displayMetrics : nil
        let inlineIcon = usesInlineIconOnlyHeader(settings)
        let sculpted = inlineIcon && settings.useSculptedIconNotch

        if sculpted {
            ZStack(alignment: .topLeading) {
                HStack(spacing: WidgetLayout.gutter) {
                    sculptedTile(primary, sculptedNotch: true, palette: p)
                    if let secondary {
                        sculptedTile(secondary, sculptedNotch: false, palette: p)
                    }
                }
                CornerProviderBadge(provider: quota.provider, palette: p)
            }
            .padding(WidgetLayout.outerPadding)
        } else {
            // Open two-column split layout (or single full-width column for 1-window plans)
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .center, spacing: 6) {
                    if settings.showProviderIcons {
                        ProviderIconView(provider: quota.provider, size: 15)
                    }
                    if settings.showHeaderTitle {
                        Text(quota.displayTitle)
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(p.ink)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 4)
                    if settings.showHeaderSubtitle {
                        let unit = settings.showUsedPercent ? "Used" : "Left"
                        let subtitle = secondary.map { "\(primary.shortWindow) & \($0.shortWindow) \(unit)" } ?? "\(primary.shortWindow) \(unit)"
                        Text(subtitle)
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(p.muted)
                            .lineLimit(1)
                    } else if settings.showResetTime && settings.resetTimeStyle == .both {
                        let countdown = secondary.map { "\(primary.countdownString(from: now)) · \($0.countdownString(from: now))" } ?? primary.countdownString(from: now)
                        Text(countdown)
                            .font(.system(size: 10.5, weight: .medium).monospacedDigit())
                            .foregroundStyle(p.muted)
                            .lineLimit(1)
                    }
                }

                Spacer(minLength: 4)

                HStack(alignment: .bottom, spacing: 18) {
                    editorialColumn(primary, palette: p)
                    if let secondary {
                        editorialColumn(secondary, palette: p)
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
        }
    }

    private func editorialColumn(_ w: QuotaWindowMetrics, palette p: PacePalette) -> some View {
        let status = w.status(at: now, schedule: settings.paceSchedule)
        let numColor = p.numeralColor(for: status, provider: quota.provider)

        return VStack(alignment: .leading, spacing: 5) {
            HStack(alignment: .firstTextBaseline, spacing: 2) {
                if settings.showPercentageText {
                    HStack(alignment: .firstTextBaseline, spacing: 1) {
                        Text(QuotaResetPlan.displayPercent(w.displayedPercent(showUsed: settings.showUsedPercent)).dropLast())
                            .font(.system(size: 36, weight: .medium).monospacedDigit())
                            .tracking(-1.5)
                            .foregroundStyle(numColor)
                        Text("%")
                            .font(.system(size: 15, weight: .regular))
                            .foregroundStyle(p.faint)
                    }
                }
                Spacer(minLength: 2)
                if settings.showPaceLabels {
                    PacePillView(text: w.paceBadgeShort(at: now, schedule: settings.paceSchedule), status: status, provider: quota.provider, palette: p)
                } else if settings.showColumnHeaders && settings.windowLabelStyle != .hidden {
                    WindowLabelView(metrics: w, settings: settings, palette: p, compact: true)
                } else {
                    Text(w.shortWindow)
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(p.faint)
                }
            }

            PaceTickBarView(metrics: w, provider: quota.provider, settings: settings, palette: p, now: now, height: 5.5)

            if settings.showResetTime {
                let resetLabel: String = {
                    switch settings.resetTimeStyle {
                    case .both, .clockOnly:
                        return "Resets \(w.resetClockString(from: now, use24Hour: settings.use24HourClock))"
                    case .countdownOnly:
                        return "Resets in \(w.countdownString(from: now))"
                    }
                }()
                Text(resetLabel)
                    .font(.system(size: 10, weight: .medium).monospacedDigit())
                    .foregroundStyle(p.muted)
                    .lineLimit(1)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func sculptedTile(_ w: QuotaWindowMetrics, sculptedNotch: Bool, palette p: PacePalette) -> some View {
        let status = w.status(at: now, schedule: settings.paceSchedule)
        let numColor = p.numeralColor(for: status, provider: quota.provider)

        let content = VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .center, spacing: WidgetLayout.microGap) {
                Spacer(minLength: 2)
                if settings.showPaceLabels {
                    PacePillView(text: w.paceBadgeShort(at: now, schedule: settings.paceSchedule), status: status, provider: quota.provider, palette: p)
                } else if settings.showColumnHeaders && settings.windowLabelStyle != .hidden {
                    WindowLabelView(metrics: w, settings: settings, palette: p, compact: true)
                } else {
                    Text(w.shortWindow.uppercased())
                        .font(.system(size: 9.5, weight: .medium, design: .monospaced))
                        .foregroundStyle(p.faint)
                }
            }
            .frame(minHeight: 16)

            Spacer(minLength: 6)

            if settings.showPercentageText {
                HStack(alignment: .firstTextBaseline, spacing: 1) {
                    Text(QuotaResetPlan.displayPercent(w.displayedPercent(showUsed: settings.showUsedPercent)).dropLast())
                        .font(.system(size: 32, weight: .medium).monospacedDigit())
                        .tracking(-1.2)
                        .foregroundStyle(numColor)
                    Text("%")
                        .font(.system(size: 14, weight: .regular))
                        .foregroundStyle(p.faint)
                }
            }

            Spacer(minLength: WidgetLayout.microGap)

            PaceTickBarView(metrics: w, provider: quota.provider, settings: settings, palette: p, now: now, height: 4)

            if settings.showResetTime {
                HStack {
                    switch settings.resetTimeStyle {
                    case .both:
                        Text(w.countdownString(from: now))
                        Spacer(minLength: 2)
                        Text(w.resetClockString(from: now, use24Hour: settings.use24HourClock))
                    case .countdownOnly:
                        Text(w.countdownString(from: now))
                    case .clockOnly:
                        Text(w.resetClockString(from: now, use24Hour: settings.use24HourClock))
                    }
                }
                .font(.system(size: 9.5, weight: .medium, design: .monospaced))
                .foregroundStyle(p.muted)
                .lineLimit(1)
                .padding(.top, WidgetLayout.microGap)
            }
        }
        .padding(.horizontal, WidgetLayout.tilePaddingH)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, maxHeight: .infinity)

        return Group {
            if sculptedNotch {
                content
                    .background(TopLeftNotchShape().fill(p.tileBackground))
                    .overlay(TopLeftNotchShape().strokeBorder(p.tileBorder, lineWidth: 0.7))
            } else {
                content
                    .background(RoundedRectangle(cornerRadius: WidgetLayout.innerRadius, style: .continuous).fill(p.tileBackground))
                    .overlay(RoundedRectangle(cornerRadius: WidgetLayout.innerRadius, style: .continuous).strokeBorder(p.tileBorder, lineWidth: 0.7))
            }
        }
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
        PlannedQuotaWidget(quota: quota, now: now, settings: settings, palette: p) {
            widgetFace(palette: p)
        }
    }

    @ViewBuilder
    private func widgetFace(palette p: PacePalette) -> some View {
        let windows = QuotaResetPlan(quota: quota, now: now).windows
        let primary = windows[0].displayMetrics
        let secondary = windows.count > 1 ? windows[1].displayMetrics : nil
        let inlineIcon = usesInlineIconOnlyHeader(settings)
        let sculpted = inlineIcon && settings.useSculptedIconNotch
        let hasRightText = (settings.showColumnHeaders && settings.windowLabelStyle != .hidden) || settings.showPaceLabels || settings.showResetTime

        if sculpted {
            ZStack(alignment: .topLeading) {
                TopLeftNotchShape()
                    .fill(p.tileBackground)
                    .overlay(TopLeftNotchShape().strokeBorder(p.tileBorder, lineWidth: 0.7))

                HStack(spacing: WidgetLayout.gutter) {
                    ringBlock(primary, showInlineIcon: false, expanded: true, palette: p)
                    if let secondary {
                        ringBlock(secondary, showInlineIcon: false, expanded: true, palette: p)
                    }
                }
                .padding(.leading, 32)
                .padding(.trailing, WidgetLayout.tilePaddingH)
                .frame(maxWidth: .infinity, maxHeight: .infinity)

                CornerProviderBadge(provider: quota.provider, palette: p)
            }
            .padding(WidgetLayout.outerPadding)
        } else {
            VStack(alignment: .leading, spacing: 0) {
                if !inlineIcon {
                    let quotaLabel = secondary.map { "\(primary.shortWindow) & \($0.shortWindow) Quotas" } ?? "\(primary.shortWindow) Quota"
                    ProviderHeaderView(
                        title: quota.displayTitle,
                        provider: quota.provider,
                        showIcon: settings.showProviderIcons,
                        showTitle: settings.showHeaderTitle,
                        subtitle: settings.showPaceTick ? "Dot = even pace" : quotaLabel,
                        showSubtitle: settings.showHeaderSubtitle,
                        palette: p
                    )
                }

                Spacer(minLength: inlineIcon ? 0 : WidgetLayout.gutter)

                HStack(spacing: WidgetLayout.gutter) {
                    ringBlock(primary, showInlineIcon: inlineIcon && hasRightText, expanded: inlineIcon || secondary == nil, palette: p)
                    if let secondary {
                        if inlineIcon && !hasRightText {
                            ProviderIconView(provider: quota.provider, size: 18)
                        }
                        ringBlock(secondary, showInlineIcon: false, expanded: inlineIcon, palette: p)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .padding(WidgetLayout.outerPadding)
        }
    }

    private func ringBlock(_ w: QuotaWindowMetrics, showInlineIcon: Bool, expanded: Bool, palette p: PacePalette) -> some View {
        let showLabel = settings.showColumnHeaders && settings.windowLabelStyle != .hidden
        let hasRightText = showLabel || settings.showPaceLabels || settings.showResetTime
        let status = w.status(at: now, schedule: settings.paceSchedule)
        let ringSize: CGFloat = hasRightText ? (expanded ? 68 : 64) : (expanded ? 80 : 76)

        return HStack(spacing: WidgetLayout.gutter) {
            PaceRingView(metrics: w, provider: quota.provider, settings: settings, palette: p, now: now, size: ringSize, lineWidth: expanded ? 6.8 : 6.5)

            if hasRightText {
                VStack(alignment: .leading, spacing: WidgetLayout.microGap) {
                    if showInlineIcon || showLabel {
                        HStack(spacing: WidgetLayout.microGap) {
                            if showInlineIcon {
                                ProviderIconView(provider: quota.provider, size: 14)
                            }
                            WindowLabelView(metrics: w, settings: settings, palette: p, compact: true)
                        }
                    }
                    if settings.showPaceLabels {
                        PacePillView(text: w.paceBadgeShort(at: now, schedule: settings.paceSchedule), status: status, provider: quota.provider, palette: p)
                    }
                    if settings.showResetTime {
                        VStack(alignment: .leading, spacing: 2) {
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
        PlannedQuotaWidget(quota: quota, now: now, settings: settings, palette: p) {
            widgetFace(palette: p)
        }
    }

    @ViewBuilder
    private func widgetFace(palette p: PacePalette) -> some View {
        let windows = QuotaResetPlan(quota: quota, now: now).windows
        let primary = windows[0].displayMetrics
        let secondary = windows.count > 1 ? windows[1].displayMetrics : nil
        let inlineIcon = usesInlineIconOnlyHeader(settings)

        if inlineIcon && settings.useSculptedIconNotch {
            ZStack(alignment: .topLeading) {
                TopLeftNotchShape()
                    .fill(p.tileBackground)
                    .overlay(TopLeftNotchShape().strokeBorder(p.tileBorder, lineWidth: 0.7))

                VStack(spacing: 0) {
                    timelineRow(primary, showInlineIcon: false, indentLeading: true, palette: p)
                        .frame(maxHeight: .infinity)
                    if let secondary {
                        Rectangle()
                            .fill(p.isDark ? Color(red: 0.118, green: 0.125, blue: 0.149) : Color.white.opacity(0.92))
                            .frame(height: 2)
                        timelineRow(secondary, showInlineIcon: false, indentLeading: false, palette: p)
                            .frame(maxHeight: .infinity)
                    }
                }

                CornerProviderBadge(provider: quota.provider, palette: p)
            }
            .padding(WidgetLayout.outerPadding)
        } else {
            VStack(alignment: .leading, spacing: 0) {
                if !inlineIcon {
                    ProviderHeaderView(
                        title: quota.displayTitle,
                        provider: quota.provider,
                        showIcon: settings.showProviderIcons,
                        showTitle: settings.showHeaderTitle,
                        subtitle: "Reset Schedule",
                        showSubtitle: settings.showHeaderSubtitle,
                        palette: p
                    )
                }

                Spacer(minLength: inlineIcon ? 0 : WidgetLayout.gutter)

                VStack(spacing: inlineIcon ? 16 : WidgetLayout.sectionGap) {
                    timelineRow(primary, showInlineIcon: inlineIcon, indentLeading: false, palette: p)
                    if let secondary {
                        timelineRow(secondary, showInlineIcon: false, indentLeading: false, palette: p)
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(WidgetLayout.outerPadding)
        }
    }

    private func timelineRow(_ w: QuotaWindowMetrics, showInlineIcon: Bool, indentLeading: Bool, palette p: PacePalette) -> some View {
        let status = w.status(at: now, schedule: settings.paceSchedule)
        let showLabel = settings.showColumnHeaders && settings.windowLabelStyle != .hidden
        return VStack(alignment: .leading, spacing: WidgetLayout.microGap) {
            if showInlineIcon || showLabel || settings.showResetTime || settings.showPaceLabels {
                HStack(alignment: .center, spacing: 6) {
                    if showInlineIcon {
                        ProviderIconView(provider: quota.provider, size: 15)
                    }
                    WindowLabelView(metrics: w, settings: settings, palette: p, compact: true)
                    if settings.showResetTime {
                        if settings.resetTimeStyle == .clockOnly {
                            Text(w.resetClockString(from: now, use24Hour: settings.use24HourClock))
                                .font(.system(size: 12, weight: .semibold).monospacedDigit())
                                .foregroundStyle(p.ink)
                        } else {
                            Text(w.countdownString(from: now))
                                .font(.system(size: 12, weight: .semibold).monospacedDigit())
                                .foregroundStyle(p.ink)
                            if settings.resetTimeStyle == .both {
                                Text("→ \(w.resetClockString(from: now, use24Hour: settings.use24HourClock))")
                                    .font(.system(size: 10.5, weight: .medium).monospacedDigit())
                                    .foregroundStyle(p.muted)
                            }
                        }
                    }
                    Spacer(minLength: WidgetLayout.microGap)
                    if settings.showPaceLabels {
                        PacePillView(text: w.paceBadgeShort(at: now, schedule: settings.paceSchedule), status: status, provider: quota.provider, palette: p)
                    }
                }
                .lineLimit(1)
            }

            HStack(spacing: WidgetLayout.gutter) {
                if settings.showPercentageText {
                    Text(QuotaResetPlan.displayPercent(w.displayedPercent(showUsed: settings.showUsedPercent)))
                        .font(.system(size: 13, weight: .semibold).monospacedDigit())
                        .foregroundStyle(p.numeralColor(for: status, provider: quota.provider))
                        .frame(width: 36, alignment: .leading)
                }

                PaceTickBarView(metrics: w, provider: quota.provider, settings: settings, palette: p, now: now, height: 4.5)

                if settings.showColumnHeaders && settings.windowLabelStyle == .standard {
                    Text("Reset")
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(p.muted)
                }
            }
        }
        .padding(.leading, indentLeading ? 44 : (settings.useSculptedIconNotch && usesInlineIconOnlyHeader(settings) ? WidgetLayout.tilePaddingH : 0))
        .padding(.trailing, settings.useSculptedIconNotch && usesInlineIconOnlyHeader(settings) ? WidgetLayout.tilePaddingH : 0)
    }
}

// MARK: - Designs 09 & 10: All Accounts (Medium Rows & Large Overview)

/// What both all-account widgets share: which accounts fit, and how one limit is drawn.
private struct AllAccountsStyle {
    let settings: WidgetDisplaySettings
    let palette: PacePalette
    let now: Date
    let accounts: [ProviderQuota]
    let hiddenCount: Int

    init(snapshot: PaceSnapshot, now: Date, colorScheme: ColorScheme, limit: Int) {
        let all = snapshot.orderedProviders
        settings = snapshot.settings
        palette = PacePalette(colorScheme: colorScheme, theme: snapshot.settings.colorTheme, settings: snapshot.settings)
        self.now = now
        accounts = Array(all.prefix(limit))
        hiddenCount = max(0, all.count - limit)
    }

    /// Icons alone cannot tell two accounts of one provider apart, so names always show then.
    var showsNames: Bool {
        settings.showProviderNames || Set(accounts.map(\.provider)).count < accounts.count
    }

    var summary: String? {
        var parts: [String] = []
        if settings.showHeaderSubtitle { parts.append(settings.showUsedPercent ? "Used" : "Left") }
        if hiddenCount > 0 { parts.append("+\(hiddenCount) more") }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    func percentColor(_ window: QuotaResetPlan.Window, provider: TrackedProvider) -> Color {
        if window.state != .current { return palette.muted }
        if window.exhausted { return palette.hotColor }
        return palette.numeralColor(for: window.metrics.status(at: now, schedule: settings.paceSchedule), provider: provider)
    }

    /// The full reset time, or just the day where a small iPhone has no room for both.
    func resetLabel(_ window: QuotaResetPlan.Window, fontSize: CGFloat) -> some View {
        let full = window.matrixResetText(settings: settings)
        let short = switch window.state {
        case .current: window.resetTime(settings: settings, compact: true)
        case .crossedReset: "Passed"
        case .unknown, .unscheduled: "Unknown"
        case .unverified: "Check limit"
        case .stale: "Stale"
        case .unavailable: "Unavailable"
        }
        return ViewThatFits(in: .horizontal) {
            Text(full).fixedSize()
            Text(short).minimumScaleFactor(0.8)
        }
        .font(.system(size: fontSize).monospacedDigit())
        .foregroundStyle(palette.muted)
        .accessibilityLabel(full)
    }

    @ViewBuilder
    func bar(_ reading: QuotaResetPlan.Window, of account: ProviderQuota, height: CGFloat) -> some View {
        if reading.state == .current {
            PaceTickBarView(metrics: reading.metrics, provider: account.provider, settings: barSettings(reading.metrics), palette: palette, now: now, height: height, mergesOnPace: true)
                .accessibilityHidden(true)
        } else {
            Capsule()
                .fill(palette.trackBackground)
                .frame(height: height)
                .padding(.vertical, 2.5)
                .accessibilityHidden(true)
        }
    }

    /// Even pace only helps on the weekly limit; on a five-hour bar the tick is noise.
    private func barSettings(_ window: QuotaWindowMetrics) -> WidgetDisplaySettings {
        var copy = settings
        copy.showPaceTick = settings.showPaceTick && window.isWeeklyWindow
        return copy
    }

    func advice(_ plan: QuotaResetPlan, dense: Bool = false) -> some View {
        WidgetPlanLine(plan: plan, settings: settings, dense: dense)
            .foregroundStyle(plan.limitingWindow?.exhausted == true ? palette.hotColor : palette.ink)
    }
}

public struct CompactAllWidgetView: View {
    let snapshot: PaceSnapshot
    let now: Date
    @Environment(\.colorScheme) private var colorScheme

    public init(snapshot: PaceSnapshot, now: Date) {
        self.snapshot = snapshot
        self.now = now
    }

    nonisolated static func showsWindowHeadings(settings: WidgetDisplaySettings) -> Bool {
        settings.showColumnHeaders && settings.windowLabelStyle != .hidden
    }

    nonisolated static func cellPresentation(_ reading: QuotaResetPlan.Window,
                                             settings: WidgetDisplaySettings) -> (heading: String?, showsDetails: Bool) {
        let heading = showsWindowHeadings(settings: settings) ? reading.distinguishingName : nil
        let showsDetails = settings.showPercentageText || settings.showResetTime || reading.state != .current
        return (heading, showsDetails)
    }

    public var body: some View {
        let style = AllAccountsStyle(snapshot: snapshot, now: now, colorScheme: colorScheme, limit: 4)
        let nameWidth: CGFloat = 110

        VStack(spacing: 0) {
            if style.accounts.isEmpty {
                NoQuotaDataView()
            } else {
                header(style, nameWidth: nameWidth)
                ForEach(style.accounts) { account in
                    if account.id != style.accounts.first?.id {
                        Rectangle().fill(style.palette.tileBorder).frame(height: 0.5)
                    }
                    HStack(spacing: 10) {
                        identity(account, style: style).frame(width: nameWidth, alignment: .leading)
                        let windows = QuotaResetPlan(quota: account, now: now).windows
                        switch account.planWindowLayout {
                        case .dual:
                            cell(windows[0], of: account, style: style)
                            cell(windows[1], of: account, style: style)
                        case .weeklyOnly:
                            notApplicableCell(column: "Session", style: style)
                            cell(windows[0], of: account, style: style)
                        case .sessionOnly:
                            cell(windows[0], of: account, style: style)
                            notApplicableCell(column: "Weekly", style: style)
                        }
                    }
                    .frame(maxHeight: .infinity)
                    .accessibilityElement(children: .contain)
                    .accessibilityLabel(account.displayTitle)
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 6)
    }

    @ViewBuilder
    private func header(_ style: AllAccountsStyle, nameWidth: CGFloat) -> some View {
        if let first = style.accounts.first(where: { !$0.isSingleWindow }) ?? style.accounts.first,
           Self.showsWindowHeadings(settings: style.settings) {
            HStack(spacing: 10) {
                Text(style.summary ?? "")
                    .font(.system(size: 9.5, weight: .medium))
                    .foregroundStyle(style.palette.muted)
                    .lineLimit(1)
                    .frame(width: nameWidth, alignment: .leading)
                let headerMetrics: [QuotaWindowMetrics] = first.isSingleWindow
                    ? [
                        QuotaWindowMetrics.make(label: "Session", shortWindow: "5h", windowMinutes: 300, leftPercent: 100, resetsAt: nil, now: now),
                        QuotaWindowMetrics.make(label: "Weekly", shortWindow: "7d", windowMinutes: 10_080, leftPercent: 100, resetsAt: nil, now: now)
                    ]
                    : QuotaResetPlan(quota: first, now: now).windows.map(\.displayMetrics)
                ForEach(headerMetrics.indices, id: \.self) { index in
                    WindowLabelView(metrics: headerMetrics[index], settings: style.settings, palette: style.palette, compact: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .frame(height: 11)
        } else if let summary = style.summary {
            Text(summary)
                .font(.system(size: 9.5, weight: .medium))
                .foregroundStyle(style.palette.muted)
                .frame(maxWidth: .infinity, alignment: .trailing)
                .frame(height: 11)
        }
    }

    private func identity(_ account: ProviderQuota, style: AllAccountsStyle) -> some View {
        return HStack(spacing: 6) {
            if style.settings.showProviderIcons {
                ProviderIconView(provider: account.provider, size: 15)
            }
            VStack(alignment: .leading, spacing: 0) {
                if style.showsNames {
                    Text(account.displayTitle)
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(style.palette.ink)
                        .minimumScaleFactor(0.8)
                }
                style.advice(QuotaResetPlan(quota: account, now: now), dense: true)
            }
            .lineLimit(1)
        }
    }

    private func notApplicableCell(column: String, style: AllAccountsStyle) -> some View {
        Text("—")
            .font(.system(size: 11, weight: .medium))
            .foregroundStyle(style.palette.faint)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(column), not included in this plan")
    }

    private func cell(_ reading: QuotaResetPlan.Window, of account: ProviderQuota, style: AllAccountsStyle) -> some View {
        let s = style.settings
        let presentation = Self.cellPresentation(reading, settings: s)
        return VStack(spacing: 0) {
            if let name = presentation.heading {
                let heading = Text(name)
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(style.palette.muted)
                if s.showResetTime || reading.state != .current {
                    VStack(alignment: .leading, spacing: 0) {
                        heading.lineLimit(1)
                        cellDetails(reading, of: account, style: style)
                    }
                } else {
                    cellDetails(reading, of: account, style: style, heading: heading)
                }
            } else if presentation.showsDetails {
                cellDetails(reading, of: account, style: style)
            }
            style.bar(reading, of: account, height: 3)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(reading.matrixAccessibilityLabel(settings: s))
    }

    private func cellDetails(_ reading: QuotaResetPlan.Window, of account: ProviderQuota,
                             style: AllAccountsStyle, heading: Text? = nil) -> some View {
        let s = style.settings
        return HStack(alignment: .firstTextBaseline, spacing: 3) {
            heading
            if s.showPercentageText && reading.hasPercentage {
                Text(reading.percent(showUsed: s.showUsedPercent))
                    .font(.system(size: 12, weight: .semibold).monospacedDigit())
                    .foregroundStyle(style.percentColor(reading, provider: account.provider))
                    .fixedSize()
            }
            Spacer(minLength: 2)
            if s.showResetTime || reading.state != .current {
                style.resetLabel(reading, fontSize: 9.5)
            }
        }
        .lineLimit(1)
    }
}

public struct LargeAllWidgetView: View {
    let snapshot: PaceSnapshot
    let now: Date
    @Environment(\.colorScheme) private var colorScheme

    public init(snapshot: PaceSnapshot, now: Date) {
        self.snapshot = snapshot
        self.now = now
    }

    public var body: some View {
        let style = AllAccountsStyle(snapshot: snapshot, now: now, colorScheme: colorScheme, limit: 5)

        VStack(spacing: 0) {
            if style.accounts.isEmpty {
                NoQuotaDataView()
            } else {
                ForEach(style.accounts) { account in
                    if account.id != style.accounts.first?.id {
                        Rectangle().fill(style.palette.tileBorder).frame(height: 0.5)
                    }
                    row(account, style: style)
                        .frame(maxHeight: .infinity)
                        .accessibilityElement(children: .contain)
                        .accessibilityLabel(account.displayTitle)
                }
                if let summary = style.summary {
                    Text(summary)
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(style.palette.muted)
                        .frame(maxWidth: .infinity, alignment: .trailing)
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }

    private func row(_ account: ProviderQuota, style: AllAccountsStyle) -> some View {
        let plan = QuotaResetPlan(quota: account, now: now)
        return VStack(alignment: .leading, spacing: 5) {
            if let badge = plan.weeklyPaceBadge(settings: style.settings) {
                ViewThatFits(in: .horizontal) {
                    header(account, plan: plan, style: style,
                           badge: PacePillView(text: badge.text, status: badge.status, provider: account.provider, palette: style.palette))
                    header(account, plan: plan, style: style)
                }
            } else {
                header(account, plan: plan, style: style)
            }

            if plan.windows.contains(where: { $0.distinguishingName != nil }) {
                ViewThatFits(in: .horizontal) {
                    columns(plan, of: account, style: style)
                    columns(plan, of: account, style: style, stackNames: true)
                }
            } else {
                columns(plan, of: account, style: style)
            }
        }
    }

    private func columns(_ plan: QuotaResetPlan, of account: ProviderQuota, style: AllAccountsStyle,
                         stackNames: Bool = false) -> some View {
        HStack(alignment: stackNames ? .bottom : .center, spacing: 14) {
            column(plan.windows[0], of: account, style: style, stackName: stackNames)
            if plan.windows.count > 1 {
                column(plan.windows[1], of: account, style: style, stackName: stackNames)
            }
        }
    }

    private func header(_ account: ProviderQuota, plan: QuotaResetPlan, style: AllAccountsStyle,
                        badge: PacePillView? = nil) -> some View {
        HStack(spacing: 6) {
            if style.settings.showProviderIcons {
                ProviderIconView(provider: account.provider, size: 15)
            }
            if style.showsNames {
                Text(account.displayTitle)
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(style.palette.ink)
            }
            Spacer(minLength: 4)
            style.advice(plan)
                .layoutPriority(1)
            if let badge { badge }
        }
        .lineLimit(1)
    }

    private func column(_ reading: QuotaResetPlan.Window, of account: ProviderQuota, style: AllAccountsStyle,
                        stackName: Bool) -> some View {
        let s = style.settings
        let heading = Text(reading.shortName)
            .font(.system(size: 10))
            .foregroundStyle(style.palette.muted)
        return VStack(spacing: 2) {
            if stackName {
                VStack(alignment: .leading, spacing: 0) {
                    heading.lineLimit(1)
                    columnDetails(reading, of: account, style: style)
                }
            } else {
                columnDetails(reading, of: account, style: style, heading: heading)
            }
            style.bar(reading, of: account, height: 4)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(reading.matrixAccessibilityLabel(settings: s))
    }

    private func columnDetails(_ reading: QuotaResetPlan.Window, of account: ProviderQuota,
                               style: AllAccountsStyle, heading: Text? = nil) -> some View {
        let s = style.settings
        return HStack(alignment: .firstTextBaseline, spacing: 4) {
            if s.showPercentageText && reading.hasPercentage {
                Text(reading.percent(showUsed: s.showUsedPercent))
                    .font(.system(size: 15, weight: .semibold).monospacedDigit())
                    .foregroundStyle(style.percentColor(reading, provider: account.provider))
                    .fixedSize()
            }
            heading
            Spacer(minLength: 0)
            if s.showResetTime || reading.state != .current {
                style.resetLabel(reading, fontSize: 10)
            }
        }
        .lineLimit(1)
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
        let plan = QuotaResetPlan(quota: quota, now: now)
        VStack(alignment: .leading, spacing: 2) {
            header(plan)
            ForEach(plan.windows.indices, id: \.self) { index in
                lockRow(plan.windows[index])
            }
            WidgetPlanLine(plan: plan, settings: settings)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(quota.displayTitle)
    }

    @ViewBuilder
    private func header(_ plan: QuotaResetPlan) -> some View {
        if let badge = plan.weeklyPaceBadge(settings: settings) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 4) {
                    if settings.showProviderNames {
                        providerTitle
                        Spacer(minLength: 2)
                    }
                    Text(badge.text)
                        .font(.system(size: 9.5, weight: .semibold))
                        .opacity(0.85)
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                }
                if settings.showProviderNames { providerTitle }
            }
        } else if settings.showProviderNames {
            providerTitle
        }
    }

    private var providerTitle: some View {
        Text(quota.displayTitle)
            .font(.caption2.weight(.bold))
            .lineLimit(1)
            .minimumScaleFactor(0.8)
    }

    private func lockRow(_ reading: QuotaResetPlan.Window) -> some View {
        let w = reading.metrics
        let pct = w.displayedPercent(showUsed: settings.showUsedPercent)
        let tgt = w.displayedTargetPercent(showUsed: settings.showUsedPercent, schedule: settings.paceSchedule, now: now)
        let labels = reading.rectangularRowLabels(settings: settings)
        return HStack(spacing: 5) {
            if let header = labels.header {
                Text(header)
                    .font(.system(size: 9, weight: .semibold))
                    .opacity(0.8)
                    .frame(minWidth: 18, alignment: .leading)
            }
            if reading.state == .current {
                GeometryReader { geo in
                    let width = max(1, geo.size.width)
                    let fill = width * (pct / 100.0)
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
                    Text(reading.percent(showUsed: settings.showUsedPercent))
                        .font(.system(size: 10, weight: .bold).monospacedDigit())
                }
            } else {
                Text(labels.status)
                    .font(.system(size: 10, weight: .medium))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(labels.accessibilityLabel)
    }
}

public struct LockScreenCircularWidgetView: View {
    let quota: ProviderQuota
    let now: Date
    let settings: WidgetDisplaySettings

    public init(quota: ProviderQuota, now: Date = Date(), settings: WidgetDisplaySettings = WidgetDisplaySettings()) {
        self.quota = quota
        self.now = now
        self.settings = settings
    }

    public var body: some View {
        let plan = QuotaResetPlan(quota: quota, now: now)
        let limit = plan.limitingWindow
        ZStack {
            Circle().stroke(.primary.opacity(0.22), lineWidth: 5)
            if let limit {
                let fraction = limit.metrics.displayedPercent(showUsed: settings.showUsedPercent) / 100.0
                Circle()
                    .trim(from: 0, to: fraction)
                    .stroke(.primary, style: StrokeStyle(lineWidth: 5, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                if settings.showPaceTick {
                    GeometryReader { geo in
                        let target = limit.metrics.displayedTargetPercent(showUsed: settings.showUsedPercent, schedule: settings.paceSchedule, now: now)
                        let angle = (target / 100 * 360 - 90) * .pi / 180
                        let radius = min(geo.size.width, geo.size.height) / 2
                        Circle()
                            .fill(.primary)
                            .frame(width: 5.5, height: 5.5)
                            .position(x: geo.size.width / 2 + cos(angle) * radius,
                                      y: geo.size.height / 2 + sin(angle) * radius)
                    }
                }
            }
            VStack(spacing: 0) {
                if settings.showProviderNames {
                    Text(String((quota.accountBadgeLabel ?? quota.provider.displayName).prefix(3)).uppercased())
                        .font(.system(size: 7.5, weight: .semibold))
                }
                if let limit {
                    if limit.exhausted {
                        Text("Wait")
                            .font(.caption2.weight(.bold))
                    } else if settings.showPercentageText {
                        Text(limit.percent(showUsed: settings.showUsedPercent))
                            .font(.caption2.weight(.bold).monospacedDigit())
                    }
                    let name = plan.hasCurrentPair ? limit.shortName : "\(limit.shortName) only"
                    Text(plan.windows.filter(\.exhausted).count == 2 ? "Both" : name)
                        .font(.system(size: 8, weight: .semibold))
                } else {
                    Text(circularStatus(plan))
                        .font(.caption2.weight(.bold))
                }
            }
            .lineLimit(1)
            .minimumScaleFactor(0.75)
            .padding(6)
        }
        .padding(3)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(plan.circularAccessibilityLabel(settings: settings))
    }

    private func circularStatus(_ plan: QuotaResetPlan) -> String {
        if plan.staleAge != nil { return "Stale" }
        if plan.windows.contains(where: { $0.state == .crossedReset }) { return "Check" }
        if plan.windows.contains(where: { $0.state == .unverified }) { return "Check" }
        if plan.windows.contains(where: { $0.state == .unknown || $0.state == .unscheduled }) { return "Unknown" }
        return "No data"
    }
}
