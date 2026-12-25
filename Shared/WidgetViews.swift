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
    guard settings.showWindowDurations else { return base }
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

struct NoQuotaDataView: View {
    var body: some View {
        Text("No data")
            .font(.caption.weight(.medium))
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

@ViewBuilder
func quotaWidgetContent<Content: View>(_ quota: ProviderQuota?, @ViewBuilder content: (ProviderQuota) -> Content) -> some View {
    if let quota {
        content(quota)
    } else {
        NoQuotaDataView()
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
        let sub = settings.showUsedPercent ? "Used" : "Remaining"
        let inlineIcon = usesInlineIconOnlyHeader(settings)

        if inlineIcon && settings.useSculptedIconNotch {
            // Unified split card with top-left icon cutout and horizontal divider
            ZStack(alignment: .topLeading) {
                TopLeftNotchShape()
                    .fill(p.tileBackground)
                    .overlay(TopLeftNotchShape().strokeBorder(p.tileBorder, lineWidth: 0.7))

                VStack(spacing: 0) {
                    sculptedRow(quota.session, indentLeading: true, palette: p)
                    Rectangle()
                        .fill(p.isDark ? Color(red: 0.118, green: 0.125, blue: 0.149) : Color.white.opacity(0.92))
                        .frame(height: 2)
                    sculptedRow(quota.weekly, indentLeading: false, palette: p)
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
                        subtitle: settings.showPaceTick ? "\(sub) · Pace tick" : sub,
                        showSubtitle: settings.showHeaderSubtitle,
                        palette: p
                    )
                }

                Spacer(minLength: inlineIcon ? 0 : WidgetLayout.microGap)

                VStack(spacing: inlineIcon ? 12 : WidgetLayout.sectionGap) {
                    row(quota.session, showInlineIcon: inlineIcon, palette: p)
                    if inlineIcon {
                        Rectangle()
                            .fill(p.tileBorder)
                            .frame(height: 1)
                    }
                    row(quota.weekly, showInlineIcon: false, palette: p)
                }

                Spacer(minLength: 0)
            }
            .padding(WidgetLayout.outerPadding)
        }
    }

    private func sculptedRow(_ w: QuotaWindowMetrics, indentLeading: Bool, palette p: PacePalette) -> some View {
        let status = w.status(at: now, schedule: settings.paceSchedule)
        return VStack(alignment: .leading, spacing: WidgetLayout.microGap) {
            HStack(alignment: .center, spacing: 6) {
                WindowLabelView(metrics: w, settings: settings, palette: p)
                if settings.showPercentageText {
                    Text("\(w.displayedRoundedPercent(showUsed: settings.showUsedPercent))%")
                        .font(.system(size: 17, weight: .semibold).monospacedDigit())
                        .foregroundStyle(p.numeralColor(for: status, provider: quota.provider))
                }
                Spacer(minLength: WidgetLayout.microGap)
                if settings.showPaceLabels {
                    PacePillView(text: w.paceBadgeShort(at: now, schedule: settings.paceSchedule), status: status, provider: quota.provider, palette: p)
                } else if settings.showResetTime {
                    Text(w.formattedReset(from: now, settings: settings))
                        .font(.system(size: 9.8, weight: .medium, design: .monospaced))
                        .foregroundStyle(p.muted)
                        .lineLimit(1)
                }
            }

            PaceTickBarView(metrics: w, provider: quota.provider, settings: settings, palette: p, now: now, height: 4.5)

            if settings.showPaceLabels && settings.showResetTime {
                Text(w.formattedReset(from: now, settings: settings))
                    .font(.system(size: 9.5, weight: .medium, design: .monospaced))
                    .foregroundStyle(p.muted)
                    .lineLimit(1)
            }
        }
        .padding(.leading, indentLeading ? 44 : WidgetLayout.tilePaddingH)
        .padding(.trailing, WidgetLayout.tilePaddingH)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func row(_ w: QuotaWindowMetrics, showInlineIcon: Bool, palette p: PacePalette) -> some View {
        let showLabel = settings.showColumnHeaders && settings.windowLabelStyle != .hidden
        let hasTopLine = showInlineIcon || showLabel || settings.showPercentageText || settings.showPaceLabels || settings.showResetTime
        let status = w.status(at: now, schedule: settings.paceSchedule)
        return VStack(alignment: .leading, spacing: 5) {
            if hasTopLine {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    if showInlineIcon {
                        ProviderIconView(provider: quota.provider, size: 14)
                            .alignmentGuide(.firstTextBaseline) { d in d[.bottom] - 2 }
                    }
                    if settings.showPercentageText {
                        Text("\(w.displayedRoundedPercent(showUsed: settings.showUsedPercent))%")
                            .font(.system(size: 20, weight: .semibold).monospacedDigit())
                            .tracking(-0.5)
                            .foregroundStyle(p.numeralColor(for: status, provider: quota.provider))
                    }
                    if showLabel {
                        WindowLabelView(metrics: w, settings: settings, palette: p, compact: true)
                    } else {
                        Text(w.shortWindow)
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(p.faint)
                    }
                    Spacer(minLength: WidgetLayout.microGap)
                    if settings.showPaceLabels {
                        PacePillView(text: w.paceBadgeShort(at: now, schedule: settings.paceSchedule), status: status, provider: quota.provider, palette: p)
                    } else if settings.showResetTime {
                        Text(w.formattedReset(from: now, settings: settings))
                            .font(.system(size: 10, weight: .medium, design: .monospaced))
                            .foregroundStyle(p.muted)
                            .lineLimit(1)
                    }
                }
            }

            PaceTickBarView(metrics: w, provider: quota.provider, settings: settings, palette: p, now: now, height: 4.5)

            if (settings.showPaceLabels && settings.showResetTime) || settings.showForecastText {
                HStack(spacing: WidgetLayout.microGap) {
                    if settings.showPaceLabels && settings.showResetTime {
                        Text(w.formattedReset(from: now, settings: settings))
                            .font(.system(size: 9.5, weight: .medium, design: .monospaced))
                            .foregroundStyle(p.muted)
                    }
                    if settings.showPaceLabels && settings.showResetTime && settings.showForecastText {
                        Text("·").foregroundStyle(p.faint)
                    }
                    if settings.showForecastText {
                        Text(w.forecastSummary(from: now, schedule: settings.paceSchedule, compact: true))
                            .font(.system(size: 9.8, weight: .medium))
                            .foregroundStyle(p.muted)
                    }
                }
                .lineLimit(1)
            }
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
        let inlineIcon = usesInlineIconOnlyHeader(settings)
        let sculpted = inlineIcon && settings.useSculptedIconNotch

        if sculpted {
            ZStack(alignment: .topLeading) {
                HStack(spacing: WidgetLayout.gutter) {
                    sculptedTile(quota.session, sculptedNotch: true, palette: p)
                    sculptedTile(quota.weekly, sculptedNotch: false, palette: p)
                }
                CornerProviderBadge(provider: quota.provider, palette: p)
            }
            .padding(WidgetLayout.outerPadding)
        } else {
            // Open two-column split layout without nested cards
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
                        Text(settings.showUsedPercent ? "5h & 7d Used" : "5h & 7d Left")
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(p.muted)
                            .lineLimit(1)
                    } else if settings.showResetTime && settings.resetTimeStyle == .both {
                        Text("\(quota.session.countdownString(from: now)) · \(quota.weekly.countdownString(from: now))")
                            .font(.system(size: 10.5, weight: .medium).monospacedDigit())
                            .foregroundStyle(p.muted)
                            .lineLimit(1)
                    }
                }

                Spacer(minLength: 8)

                HStack(alignment: .bottom, spacing: 18) {
                    editorialColumn(quota.session, palette: p)
                    editorialColumn(quota.weekly, palette: p)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 14)
        }
    }

    private func editorialColumn(_ w: QuotaWindowMetrics, palette p: PacePalette) -> some View {
        let status = w.status(at: now, schedule: settings.paceSchedule)
        let numColor = p.numeralColor(for: status, provider: quota.provider)

        return VStack(alignment: .leading, spacing: 7) {
            HStack(alignment: .firstTextBaseline, spacing: 2) {
                if settings.showPercentageText {
                    HStack(alignment: .firstTextBaseline, spacing: 1) {
                        Text("\(w.displayedRoundedPercent(showUsed: settings.showUsedPercent))")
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
                    Text("\(w.displayedRoundedPercent(showUsed: settings.showUsedPercent))")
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
        let inlineIcon = usesInlineIconOnlyHeader(settings)
        let sculpted = inlineIcon && settings.useSculptedIconNotch
        let hasRightText = (settings.showColumnHeaders && settings.windowLabelStyle != .hidden) || settings.showPaceLabels || settings.showResetTime

        if sculpted {
            ZStack(alignment: .topLeading) {
                TopLeftNotchShape()
                    .fill(p.tileBackground)
                    .overlay(TopLeftNotchShape().strokeBorder(p.tileBorder, lineWidth: 0.7))

                HStack(spacing: WidgetLayout.gutter) {
                    ringBlock(quota.session, showInlineIcon: false, expanded: true, palette: p)
                    ringBlock(quota.weekly, showInlineIcon: false, expanded: true, palette: p)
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
                    ProviderHeaderView(
                        title: quota.displayTitle,
                        provider: quota.provider,
                        showIcon: settings.showProviderIcons,
                        showTitle: settings.showHeaderTitle,
                        subtitle: settings.showPaceTick ? "Dot = even pace" : "5h & 7d Quotas",
                        showSubtitle: settings.showHeaderSubtitle,
                        palette: p
                    )
                }

                Spacer(minLength: inlineIcon ? 0 : WidgetLayout.gutter)

                HStack(spacing: WidgetLayout.gutter) {
                    ringBlock(quota.session, showInlineIcon: inlineIcon && hasRightText, expanded: inlineIcon, palette: p)
                    if inlineIcon && !hasRightText {
                        ProviderIconView(provider: quota.provider, size: 18)
                    }
                    ringBlock(quota.weekly, showInlineIcon: false, expanded: inlineIcon, palette: p)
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
        let inlineIcon = usesInlineIconOnlyHeader(settings)

        if inlineIcon && settings.useSculptedIconNotch {
            ZStack(alignment: .topLeading) {
                TopLeftNotchShape()
                    .fill(p.tileBackground)
                    .overlay(TopLeftNotchShape().strokeBorder(p.tileBorder, lineWidth: 0.7))

                VStack(spacing: 0) {
                    timelineRow(quota.session, showInlineIcon: false, indentLeading: true, palette: p)
                        .frame(maxHeight: .infinity)
                    Rectangle()
                        .fill(p.isDark ? Color(red: 0.118, green: 0.125, blue: 0.149) : Color.white.opacity(0.92))
                        .frame(height: 2)
                    timelineRow(quota.weekly, showInlineIcon: false, indentLeading: false, palette: p)
                        .frame(maxHeight: .infinity)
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
                    timelineRow(quota.session, showInlineIcon: inlineIcon, indentLeading: false, palette: p)
                    timelineRow(quota.weekly, showInlineIcon: false, indentLeading: false, palette: p)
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
                    Text("\(w.displayedRoundedPercent(showUsed: settings.showUsedPercent))%")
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

    var ageColor: Color {
        palette.isDark ? Color(red: 0.95, green: 0.75, blue: 0.38) : Color(red: 0.58, green: 0.36, blue: 0.0)
    }

    var summary: String? {
        var parts: [String] = []
        if settings.showHeaderSubtitle { parts.append(settings.showUsedPercent ? "Used" : "Left") }
        if hiddenCount > 0 { parts.append("+\(hiddenCount) more") }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    func percentText(_ window: QuotaWindowMetrics, of account: ProviderQuota) -> String {
        account.isKnown(window, at: now) ? "\(window.displayedRoundedPercent(showUsed: settings.showUsedPercent))%" : "–"
    }

    func percentColor(_ window: QuotaWindowMetrics, of account: ProviderQuota) -> Color {
        if account.staleAge(at: now) != nil || !account.isKnown(window, at: now) { return palette.muted }
        if window.leftPercent < 0.5 { return palette.hotColor }
        return palette.numeralColor(for: window.status(at: now, schedule: settings.paceSchedule), provider: account.provider)
    }

    func resetText(_ window: QuotaWindowMetrics, countdown: Bool) -> String {
        guard let resetsAt = window.resetsAt, resetsAt > now else { return "" }
        return countdown ? window.countdownString(from: now) : window.resetClockString(from: now, use24Hour: settings.use24HourClock)
    }

    /// The full reset time, or just the day where a small iPhone has no room for both.
    func resetLabel(_ window: QuotaWindowMetrics, fontSize: CGFloat) -> some View {
        let full = resetText(window, countdown: settings.resetTimeStyle == .countdownOnly)
        let short = full.isEmpty || settings.resetTimeStyle == .countdownOnly
            ? full : window.resetShortDayOrTime(from: now, use24Hour: settings.use24HourClock)
        return ViewThatFits(in: .horizontal) {
            Text(full).fixedSize()
            Text(short).minimumScaleFactor(0.75)
        }
        .font(.system(size: fontSize).monospacedDigit())
        .foregroundStyle(palette.muted)
    }

    /// Current readings use the normal pace bar. Old ones lose their status colour; unknown ones have no fill.
    @ViewBuilder
    func bar(_ window: QuotaWindowMetrics, of account: ProviderQuota, height: CGFloat) -> some View {
        if account.staleAge(at: now) == nil && account.isKnown(window, at: now) {
            PaceTickBarView(metrics: window, provider: account.provider, settings: barSettings(window), palette: palette, now: now, height: height, mergesOnPace: true)
        } else {
            let fraction = account.isKnown(window, at: now) ? window.displayedPercent(showUsed: settings.showUsedPercent) / 100 : 0
            Capsule()
                .fill(palette.trackBackground)
                .overlay(alignment: .leading) {
                    Capsule().fill(palette.muted.opacity(0.8)).scaleEffect(x: fraction, anchor: .leading)
                }
                .clipShape(Capsule())
                .frame(height: height)
                .padding(.vertical, 2.5)
        }
    }

    /// Even pace only helps on the weekly limit; on a five-hour bar the tick is noise.
    private func barSettings(_ window: QuotaWindowMetrics) -> WidgetDisplaySettings {
        var copy = settings
        copy.showPaceTick = settings.showPaceTick && window.isWeeklyWindow
        return copy
    }

    /// One line per account: its age if old, when it returns if used up, otherwise whether it lasts.
    func outlook(_ account: ProviderQuota) -> (text: String, color: Color) {
        if let age = account.staleAge(at: now) { return (age, ageColor) }
        for window in [account.weekly, account.session] where window.leftPercent < 0.5 && account.isKnown(window, at: now) {
            let reset = resetText(window, countdown: false)
            return (reset.isEmpty ? "Used up" : "Used up until \(reset)", palette.hotColor)
        }
        guard account.isKnown(account.weekly, at: now), account.weekly.resetsAt != nil else { return ("", palette.muted) }
        let forecast = account.weekly.forecastSummary(from: now, schedule: settings.paceSchedule, compact: true)
        let text = forecast.components(separatedBy: " · ").last ?? forecast
        return (text, text.hasPrefix("Runs out") ? palette.hotColor : palette.muted)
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

    public var body: some View {
        let style = AllAccountsStyle(snapshot: snapshot, now: now, colorScheme: colorScheme, limit: 4)
        let s = style.settings
        let nameWidth: CGFloat = style.showsNames ? 106 : (s.showProviderIcons ? 34 : 0)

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
                        if nameWidth > 0 {
                            identity(account, style: style).frame(width: nameWidth, alignment: .leading)
                        }
                        cell(account.session, of: account, style: style)
                        cell(account.weekly, of: account, style: style)
                    }
                    .frame(maxHeight: .infinity)
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
    }

    @ViewBuilder
    private func header(_ style: AllAccountsStyle, nameWidth: CGFloat) -> some View {
        let showsLabels = style.settings.showColumnHeaders && style.settings.windowLabelStyle != .hidden
        if let first = style.accounts.first, showsLabels || style.summary != nil {
            HStack(spacing: 10) {
                if nameWidth > 0 {
                    Text(style.summary ?? "")
                        .font(.system(size: 9.5, weight: .medium))
                        .foregroundStyle(style.palette.muted)
                        .lineLimit(1)
                        .frame(width: nameWidth, alignment: .leading)
                }
                ForEach([first.session, first.weekly], id: \.label) { window in
                    WindowLabelView(metrics: window, settings: style.settings, palette: style.palette, compact: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .frame(height: 13)
        }
    }

    private func identity(_ account: ProviderQuota, style: AllAccountsStyle) -> some View {
        let name = style.showsNames
        return HStack(spacing: 6) {
            if style.settings.showProviderIcons {
                ProviderIconView(provider: account.provider, size: 15)
            }
            VStack(alignment: .leading, spacing: 0) {
                if name {
                    Text(account.displayTitle)
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(style.palette.ink)
                        .minimumScaleFactor(0.8)
                }
                if let age = account.staleAge(at: now) {
                    Text(name ? age : String(age.dropLast(4)))
                        .font(.system(size: 9.5, weight: .medium))
                        .foregroundStyle(style.ageColor)
                }
            }
            .lineLimit(1)
        }
    }

    private func cell(_ window: QuotaWindowMetrics, of account: ProviderQuota, style: AllAccountsStyle) -> some View {
        let s = style.settings
        return VStack(spacing: 1) {
            if s.showPercentageText || s.showResetTime {
                HStack(alignment: .firstTextBaseline, spacing: 3) {
                    if s.showPercentageText {
                        Text(style.percentText(window, of: account))
                            .font(.system(size: 12.5, weight: .semibold).monospacedDigit())
                            .foregroundStyle(style.percentColor(window, of: account))
                            .fixedSize()
                    }
                    Spacer(minLength: 2)
                    if s.showResetTime {
                        style.resetLabel(window, fontSize: 9.5)
                    }
                }
                .lineLimit(1)
            }
            style.bar(window, of: account, height: 3.5)
        }
        .frame(maxWidth: .infinity)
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
                    row(account, style: style).frame(maxHeight: .infinity)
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
        let s = style.settings
        let outlook = style.outlook(account)
        return VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 6) {
                if s.showProviderIcons {
                    ProviderIconView(provider: account.provider, size: 15)
                }
                if style.showsNames {
                    Text(account.displayTitle)
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(style.palette.ink)
                }
                Spacer(minLength: 4)
                Text(outlook.text)
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(outlook.color)
                if s.showPaceLabels && account.staleAge(at: now) == nil {
                    PacePillView(
                        text: account.weekly.paceBadgeShort(at: now, schedule: s.paceSchedule),
                        status: account.weekly.status(at: now, schedule: s.paceSchedule),
                        provider: account.provider,
                        palette: style.palette
                    )
                }
            }
            .lineLimit(1)

            HStack(spacing: 14) {
                column(account.session, name: "5 hours", of: account, style: style)
                column(account.weekly, name: "Week", of: account, style: style)
            }
        }
    }

    private func column(_ window: QuotaWindowMetrics, name: String, of account: ProviderQuota, style: AllAccountsStyle) -> some View {
        let s = style.settings
        return VStack(spacing: 2) {
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                if s.showPercentageText {
                    Text(style.percentText(window, of: account))
                        .font(.system(size: 15, weight: .semibold).monospacedDigit())
                        .foregroundStyle(style.percentColor(window, of: account))
                        .fixedSize()
                }
                Text(name)
                    .font(.system(size: 10))
                    .foregroundStyle(style.palette.muted)
                Spacer(minLength: 0)
                if s.showResetTime {
                    style.resetLabel(window, fontSize: 10)
                }
            }
            .lineLimit(1)
            style.bar(window, of: account, height: 4)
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
                        Text(quota.displayTitle)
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
                        Text(String((quota.accountBadgeLabel ?? quota.provider.displayName).prefix(3)).uppercased())
                            .font(.system(size: 7.5, weight: .semibold))
                            .opacity(0.75)
                    }
                }
            }
        }
        .padding(3)
    }
}
