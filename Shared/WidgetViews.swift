#if os(macOS)
import AppKit
private typealias PlatformImage = NSImage
#elseif os(iOS)
import UIKit
private typealias PlatformImage = UIImage
#endif
import SwiftUI

// MARK: - Zero-I/O In-Memory Provider Icon Cache (macOS + iOS)

private final class ProviderIconCache: @unchecked Sendable {
    static let shared = ProviderIconCache()
    private let lock = NSLock()
    private var cache: [TrackedProvider: PlatformImage] = [:]

    func image(for provider: TrackedProvider) -> PlatformImage? {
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

// MARK: - Semantic Palette (Light & Dark Native)

public struct PacePalette {
    public let colorScheme: ColorScheme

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

    public func foreground(for status: PaceStatus) -> Color {
        switch status {
        case .good:
            return isDark ? Color(red: 0.263, green: 0.773, blue: 0.475) : Color(red: 0.122, green: 0.541, blue: 0.298)
        case .pace:
            return isDark ? Color(red: 0.416, green: 0.631, blue: 1.000) : Color(red: 0.184, green: 0.424, blue: 0.878)
        case .hot:
            return isDark ? Color(red: 0.949, green: 0.424, blue: 0.365) : Color(red: 0.769, green: 0.231, blue: 0.169)
        }
    }

    public func pillBackground(for status: PaceStatus) -> Color {
        foreground(for: status).opacity(isDark ? 0.18 : 0.12)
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
    let subtitle: String
    let palette: PacePalette

    public init(title: String, provider: TrackedProvider? = nil, subtitle: String, palette: PacePalette) {
        self.title = title
        self.provider = provider
        self.subtitle = subtitle
        self.palette = palette
    }

    public var body: some View {
        HStack(spacing: 6) {
            if let provider {
                ProviderIconView(provider: provider, size: 15)
            }
            Text(title)
                .font(.system(size: 13.5, weight: .semibold))
                .foregroundStyle(palette.ink)
                .lineLimit(1)
            Spacer(minLength: 4)
            Text(subtitle)
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(palette.muted)
                .lineLimit(1)
        }
    }
}

public struct PacePillView: View {
    let text: String
    let status: PaceStatus
    let palette: PacePalette

    public var body: some View {
        Text(text)
            .font(.system(size: 10, weight: .semibold))
            .foregroundStyle(palette.foreground(for: status))
            .padding(.horizontal, 6.5)
            .padding(.vertical, 2.5)
            .background(Capsule().fill(palette.pillBackground(for: status)))
            .lineLimit(1)
            .fixedSize(horizontal: true, vertical: true)
    }
}

/// Crisp diagonal hatched deficit strip rendered via GPU-backed SwiftUI Canvas.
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
    let leftPercent: Double
    let timeLeftPercent: Double
    let status: PaceStatus
    let palette: PacePalette
    var height: CGFloat = 7

    public var body: some View {
        GeometryReader { geo in
            let w = max(1, geo.size.width)
            let clampedLeft = max(0, min(100, leftPercent)) / 100.0
            let clampedTime = max(0, min(100, timeLeftPercent)) / 100.0
            let fillW = max(clampedLeft > 0 ? 3 : 0, w * clampedLeft)
            let tickX = min(max(2, w * clampedTime), w - 2)

            ZStack(alignment: .leading) {
                Capsule()
                    .fill(palette.trackBackground)
                    .frame(height: height)

                if clampedLeft < clampedTime {
                    let defW = max(0, tickX - fillW)
                    if defW > 2 {
                        HatchedDeficitStrip(
                            color: palette.foreground(for: .hot),
                            width: defW,
                            height: max(3, height - 1.5)
                        )
                        .offset(x: fillW)
                    }
                }

                Capsule()
                    .fill(palette.foreground(for: status))
                    .frame(width: fillW, height: height)

                RoundedRectangle(cornerRadius: 1.5)
                    .fill(palette.tickColor)
                    .frame(width: 2.2, height: height + 6)
                    .overlay(
                        RoundedRectangle(cornerRadius: 1.5)
                            .stroke(palette.tickHalo, lineWidth: 0.8)
                    )
                    .offset(x: tickX - 1.1)
            }
            .frame(height: height + 6, alignment: .center)
        }
        .frame(height: height + 6)
    }
}

public struct PaceRingView: View {
    let metrics: QuotaWindowMetrics
    let palette: PacePalette
    var size: CGFloat = 64
    var lineWidth: CGFloat = 6.5

    public var body: some View {
        let fraction = max(0, min(1, metrics.leftPercent / 100.0))
        let timeFraction = max(0, min(1, metrics.timeLeftPercent / 100.0))
        let radius = (size - lineWidth) / 2
        let angle = (-90.0 + timeFraction * 360.0) * .pi / 180.0
        let dotX = cos(angle) * radius
        let dotY = sin(angle) * radius

        ZStack {
            Circle()
                .stroke(palette.trackBackground, lineWidth: lineWidth)

            Circle()
                .trim(from: 0, to: max(fraction, 0.015))
                .stroke(
                    palette.foreground(for: metrics.status),
                    style: StrokeStyle(lineWidth: lineWidth, lineCap: .round)
                )
                .rotationEffect(.degrees(-90))

            Circle()
                .fill(palette.tickColor)
                .frame(width: 7, height: 7)
                .overlay(Circle().stroke(palette.tickHalo, lineWidth: 1.5))
                .offset(x: dotX, y: dotY)

            VStack(spacing: 1) {
                Text("\(metrics.roundedLeft)%")
                    .font(.system(size: 14.5, weight: .bold).monospacedDigit())
                    .foregroundStyle(palette.ink)
                Text("LEFT")
                    .font(.system(size: 8, weight: .semibold))
                    .foregroundStyle(palette.muted)
                    .tracking(0.4)
            }
        }
        .frame(width: size, height: size)
    }
}

// MARK: - Design 01: Pace-Tick Bars (Medium · Single Provider)

public struct PaceTickBarsWidgetView: View {
    let quota: ProviderQuota
    let now: Date
    @Environment(\.colorScheme) private var colorScheme

    public init(quota: ProviderQuota, now: Date) {
        self.quota = quota
        self.now = now
    }

    public var body: some View {
        let p = PacePalette(colorScheme: colorScheme)
        VStack(alignment: .leading, spacing: 0) {
            ProviderHeaderView(
                title: quota.provider.displayName,
                provider: quota.provider,
                subtitle: "Remaining · Pace tick",
                palette: p
            )

            Spacer(minLength: 6)

            VStack(spacing: 10) {
                row(quota.session, palette: p)
                row(quota.weekly, palette: p)
            }
        }
        .padding(14)
    }

    private func row(_ w: QuotaWindowMetrics, palette p: PacePalette) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(w.label)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(p.muted)
                Text("\(w.roundedLeft)%")
                    .font(.system(size: 15.5, weight: .bold).monospacedDigit())
                    .foregroundStyle(p.foreground(for: w.status))
                Spacer(minLength: 4)
                PacePillView(text: w.paceBadgeLong, status: w.status, palette: p)
            }

            PaceTickBarView(
                leftPercent: w.leftPercent,
                timeLeftPercent: w.timeLeftPercent,
                status: w.status,
                palette: p,
                height: 7
            )

            HStack(spacing: 3) {
                Text("Resets in")
                    .foregroundStyle(p.muted)
                Text(w.countdownString(from: now))
                    .fontWeight(.semibold)
                    .foregroundStyle(p.ink.opacity(0.85))
                Text("· \(w.resetClockString(from: now))")
                    .foregroundStyle(p.muted)
            }
            .font(.system(size: 10).monospacedDigit())
            .lineLimit(1)
        }
    }
}

// MARK: - Design 02: Dual Split Tiles (Medium · Single Provider)

public struct DualSplitTilesWidgetView: View {
    let quota: ProviderQuota
    let now: Date
    @Environment(\.colorScheme) private var colorScheme

    public init(quota: ProviderQuota, now: Date) {
        self.quota = quota
        self.now = now
    }

    public var body: some View {
        let p = PacePalette(colorScheme: colorScheme)
        VStack(alignment: .leading, spacing: 8) {
            ProviderHeaderView(
                title: quota.provider.displayName,
                provider: quota.provider,
                subtitle: "5h & 7d Quotas",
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
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 4) {
                Text(w.label)
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(p.muted)
                    .lineLimit(1)
                Spacer(minLength: 2)
                PacePillView(text: w.paceBadgeShort, status: w.status, palette: p)
            }

            Spacer(minLength: 2)

            HStack(alignment: .firstTextBaseline, spacing: 1) {
                Text("\(w.roundedLeft)")
                    .font(.system(size: 27, weight: .bold).monospacedDigit())
                    .foregroundStyle(p.foreground(for: w.status))
                Text("%")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(p.foreground(for: w.status).opacity(0.65))
            }

            Spacer(minLength: 3)

            PaceTickBarView(
                leftPercent: w.leftPercent,
                timeLeftPercent: w.timeLeftPercent,
                status: w.status,
                palette: p,
                height: 6
            )

            HStack {
                Text(w.countdownString(from: now))
                Spacer(minLength: 2)
                Text(w.resetClockString(from: now))
            }
            .font(.system(size: 9.8, weight: .medium).monospacedDigit())
            .foregroundStyle(p.muted)
            .lineLimit(1)
            .padding(.top, 2)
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
    @Environment(\.colorScheme) private var colorScheme

    public init(quota: ProviderQuota, now: Date) {
        self.quota = quota
        self.now = now
    }

    public var body: some View {
        let p = PacePalette(colorScheme: colorScheme)
        VStack(alignment: .leading, spacing: 0) {
            ProviderHeaderView(
                title: quota.provider.displayName,
                provider: quota.provider,
                subtitle: "Dot = even pace",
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
        HStack(spacing: 9) {
            PaceRingView(metrics: w, palette: p, size: 64, lineWidth: 6.5)

            VStack(alignment: .leading, spacing: 3.5) {
                Text(w.label)
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(p.ink)
                PacePillView(text: w.paceBadgeShort, status: w.status, palette: p)
                VStack(alignment: .leading, spacing: 1) {
                    Text(w.countdownString(from: now))
                    Text(w.resetClockString(from: now))
                }
                .font(.system(size: 10).monospacedDigit())
                .foregroundStyle(p.muted)
                .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(maxWidth: .infinity)
    }
}

// MARK: - Design 08: Countdown-First Timeline (Medium · Single Provider)

public struct CountdownTimelineWidgetView: View {
    let quota: ProviderQuota
    let now: Date
    @Environment(\.colorScheme) private var colorScheme

    public init(quota: ProviderQuota, now: Date) {
        self.quota = quota
        self.now = now
    }

    public var body: some View {
        let p = PacePalette(colorScheme: colorScheme)
        VStack(alignment: .leading, spacing: 0) {
            ProviderHeaderView(
                title: quota.provider.displayName,
                provider: quota.provider,
                subtitle: "Reset Schedule",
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
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 5) {
                Text("\(w.label): \(w.countdownString(from: now))")
                    .font(.system(size: 12, weight: .semibold).monospacedDigit())
                    .foregroundStyle(p.ink)
                Text("→ \(w.resetClockString(from: now))")
                    .font(.system(size: 10.5, weight: .medium).monospacedDigit())
                    .foregroundStyle(p.muted)
                Spacer(minLength: 4)
                PacePillView(text: w.paceBadgeShort, status: w.status, palette: p)
            }
            .lineLimit(1)

            HStack(spacing: 7) {
                Text("\(w.roundedLeft)%")
                    .font(.system(size: 12.5, weight: .bold).monospacedDigit())
                    .foregroundStyle(p.foreground(for: w.status))
                    .frame(width: 34, alignment: .leading)

                PaceTickBarView(
                    leftPercent: w.leftPercent,
                    timeLeftPercent: w.timeLeftPercent,
                    status: w.status,
                    palette: p,
                    height: 7
                )

                Text("Reset")
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundStyle(p.muted)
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
        let p = PacePalette(colorScheme: colorScheme)
        let list = snapshot.orderedProviders
        let subtitle = snapshot.isStale(at: now) ? "Stale · open app" : "\(list.count) providers · 1 widget"

        VStack(alignment: .leading, spacing: 0) {
            ProviderHeaderView(
                title: "AgentPace",
                provider: nil,
                subtitle: subtitle,
                palette: p
            )

            Spacer(minLength: 6)

            HStack(spacing: 10) {
                Text("PROVIDER")
                    .frame(width: 88, alignment: .leading)
                Text("SESSION (5H)")
                    .frame(maxWidth: .infinity, alignment: .leading)
                Text("WEEKLY (7D)")
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .font(.system(size: 9, weight: .semibold))
            .foregroundStyle(p.faint)
            .tracking(0.4)
            .padding(.bottom, 5)

            VStack(spacing: 7) {
                ForEach(list) { item in
                    HStack(spacing: 10) {
                        HStack(spacing: 6) {
                            ProviderIconView(provider: item.provider, size: 13.5)
                            Text(item.provider.displayName)
                                .font(.system(size: 11.5, weight: .semibold))
                                .foregroundStyle(p.ink)
                                .lineLimit(1)
                        }
                        .frame(width: 88, alignment: .leading)

                        compactCell(item.session, palette: p)
                        compactCell(item.weekly, palette: p)
                    }
                }
            }
            Spacer(minLength: 0)
        }
        .padding(14)
    }

    private func compactCell(_ w: QuotaWindowMetrics, palette p: PacePalette) -> some View {
        VStack(spacing: 1.5) {
            HStack(alignment: .firstTextBaseline) {
                Text("\(w.roundedLeft)%")
                    .font(.system(size: 11, weight: .bold).monospacedDigit())
                    .foregroundStyle(p.foreground(for: w.status))
                Spacer(minLength: 2)
                Text(w.resetShortDayOrTime(from: now))
                    .font(.system(size: 9.5, weight: .medium).monospacedDigit())
                    .foregroundStyle(p.muted)
            }
            .lineLimit(1)

            PaceTickBarView(
                leftPercent: w.leftPercent,
                timeLeftPercent: w.timeLeftPercent,
                status: w.status,
                palette: p,
                height: 5
            )
        }
        .frame(maxWidth: .infinity)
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
        let p = PacePalette(colorScheme: colorScheme)
        let list = snapshot.orderedProviders
        let subtitle = snapshot.isStale(at: now) ? "Stale · open app" : "Session · Weekly · Pace"

        VStack(alignment: .leading, spacing: 9) {
            ProviderHeaderView(
                title: "AgentPace",
                provider: nil,
                subtitle: subtitle,
                palette: p
            )

            VStack(spacing: 9) {
                ForEach(list) { item in
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            HStack(spacing: 6) {
                                ProviderIconView(provider: item.provider, size: 14.5)
                                Text(item.provider.displayName)
                                    .font(.system(size: 12.5, weight: .semibold))
                                    .foregroundStyle(p.ink)
                            }
                            Spacer()
                            PacePillView(text: "Wk \(item.weekly.paceBadgeShort)", status: item.weekly.status, palette: p)
                        }

                        HStack(spacing: 12) {
                            largeCol(item.session, palette: p)
                            largeCol(item.weekly, palette: p)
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

    private func largeCol(_ w: QuotaWindowMetrics, palette p: PacePalette) -> some View {
        VStack(spacing: 2.5) {
            HStack(alignment: .firstTextBaseline) {
                Text(w.label)
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(p.muted)
                Spacer(minLength: 2)
                Text("\(w.roundedLeft)%")
                    .font(.system(size: 13.5, weight: .bold).monospacedDigit())
                    .foregroundStyle(p.foreground(for: w.status))
            }

            PaceTickBarView(
                leftPercent: w.leftPercent,
                timeLeftPercent: w.timeLeftPercent,
                status: w.status,
                palette: p,
                height: 5.5
            )

            HStack {
                Text(w.countdownString(from: now))
                Spacer(minLength: 2)
                Text(w.resetClockString(from: now))
            }
            .font(.system(size: 9.5, weight: .medium).monospacedDigit())
            .foregroundStyle(p.muted)
            .lineLimit(1)
        }
        .frame(maxWidth: .infinity)
    }
}

// MARK: - iPhone Lock Screen Widgets (Accessory Rectangular & Circular)

public struct LockScreenRectangularWidgetView: View {
    let quota: ProviderQuota
    let now: Date

    public init(quota: ProviderQuota, now: Date) {
        self.quota = quota
        self.now = now
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 4) {
                Text(quota.provider.displayName)
                    .font(.system(size: 11.5, weight: .bold))
                Spacer(minLength: 2)
                Text(quota.weekly.paceBadgeShort)
                    .font(.system(size: 9.5, weight: .semibold))
                    .opacity(0.85)
            }
            .lineLimit(1)

            lockRow(quota.session)
            lockRow(quota.weekly)
        }
    }

    private func lockRow(_ w: QuotaWindowMetrics) -> some View {
        HStack(spacing: 5) {
            Text(w.shortWindow.uppercased())
                .font(.system(size: 9, weight: .semibold))
                .opacity(0.75)
                .frame(width: 18, alignment: .leading)
            GeometryReader { geo in
                let width = max(1, geo.size.width)
                let fill = max(2, width * (w.leftPercent / 100.0))
                let tick = min(max(1.5, width * (w.timeLeftPercent / 100.0)), width - 1.5)
                ZStack(alignment: .leading) {
                    Capsule().fill(.primary.opacity(0.22)).frame(height: 4.5)
                    Capsule().fill(.primary).frame(width: fill, height: 4.5)
                    RoundedRectangle(cornerRadius: 1)
                        .fill(.primary)
                        .frame(width: 1.8, height: 8.5)
                        .offset(x: tick - 0.9)
                }
                .frame(height: 9, alignment: .center)
            }
            .frame(height: 9)
            Text("\(w.roundedLeft)%")
                .font(.system(size: 10, weight: .bold).monospacedDigit())
                .frame(width: 28, alignment: .trailing)
        }
    }
}

public struct LockScreenCircularWidgetView: View {
    let quota: ProviderQuota

    public init(quota: ProviderQuota) {
        self.quota = quota
    }

    public var body: some View {
        let w = quota.weekly
        let fraction = max(0, min(1, w.leftPercent / 100.0))
        let timeFraction = max(0, min(1, w.timeLeftPercent / 100.0))
        let radius: CGFloat = 22
        let angle = (-90.0 + timeFraction * 360.0) * .pi / 180.0

        ZStack {
            Circle()
                .stroke(.primary.opacity(0.22), lineWidth: 5)
            Circle()
                .trim(from: 0, to: max(fraction, 0.02))
                .stroke(.primary, style: StrokeStyle(lineWidth: 5, lineCap: .round))
                .rotationEffect(.degrees(-90))
            Circle()
                .fill(.primary)
                .frame(width: 5.5, height: 5.5)
                .offset(x: cos(angle) * radius, y: sin(angle) * radius)
            VStack(spacing: 0) {
                Text("\(w.roundedLeft)%")
                    .font(.system(size: 13, weight: .bold).monospacedDigit())
                Text(String(quota.provider.displayName.prefix(3)).uppercased())
                    .font(.system(size: 7.5, weight: .semibold))
                    .opacity(0.75)
            }
        }
        .padding(3)
    }
}
