import AppKit
import Foundation
import Network
import Security
import ServiceManagement
import SwiftUI
import UserNotifications

// MARK: - Menu Bar Preferences (Inspired by CodexBar)

public enum MenuBarDisplayStyle: String, CaseIterable, Codable, Sendable, Identifiable {
    case stackedTwoLine = "Stacked (Session + Weekly)"
    case singleLine = "Compact Single Line"
    case paceDots = "Pace Dots (Per Provider)"
    case iconOnly = "Icon Only"
    case appIcon = "App Icon (All Accounts)"

    public var id: String { rawValue }

    /// Opens the all-accounts popover list on click.
    public var showsAllAccounts: Bool { self == .appIcon || self == .paceDots }
    /// Renders the monochrome AgentPace app icon in the menu bar.
    public var usesAppIcon: Bool { self == .appIcon }
    /// Renders selected accounts side-by-side as compact icons with pace dots.
    public var isMultiAccountPace: Bool { self == .paceDots }
}

public enum MenuBarIconStyle: String, CaseIterable, Codable, Sendable, Identifiable {
    case paceBars = "Pace Bars"
    case gauge = "Gauge"
    case clock = "Clock"
    case pulse = "Pulse"
    case signalBars = "Signal Bars"

    public var id: String { rawValue }
}

public enum MenuBarPaceDotMode: String, CaseIterable, Codable, Sendable, Identifiable {
    case singleDot = "Single Dot"
    case windowDots = "Session + Weekly"
    case miniBars = "Mini Pace Bars"

    public var id: String { rawValue }

    public var subtitle: String {
        switch self {
        case .singleDot: return "One dot per account (tightest pace)"
        case .windowDots: return "Session top, Weekly bottom"
        case .miniBars: return "Tiny bars with even-pace ticks"
        }
    }
}

public enum PopoverAccountSubnameMode: String, CaseIterable, Codable, Sendable, Identifiable {
    case duplicatesBadgeAndText = "Badge + name (duplicates)"
    case duplicatesBadge = "Badge only (duplicates)"
    case duplicatesText = "Name only (duplicates)"
    case always = "Always show names"

    public var id: String { rawValue }

    public var showsBadgeForDuplicates: Bool {
        self == .duplicatesBadge || self == .duplicatesBadgeAndText
    }

    public func showsSubnameText(isDuplicateProvider: Bool) -> Bool {
        switch self {
        case .always: return true
        case .duplicatesText, .duplicatesBadgeAndText: return isDuplicateProvider
        case .duplicatesBadge: return false
        }
    }
}

public struct MenuBarPreferences: Codable, Sendable, Equatable, DefaultsStorable {
    public var enabled: Bool
    public var style: MenuBarDisplayStyle
    public var showPaceDelta: Bool
    public var colorPaceIndicator: Bool
    public var reserveIsPositive: Bool
    public var refreshWhenMenuOpens: Bool
    public var selectedProviderRaw: String
    public var selectedAccountIDRaw: String?
    public var appIconStyleRaw: String?
    /// Explicit account IDs displayed in `paceDots` style (in left-to-right order). `nil` defaults to all enabled accounts with readings.
    public var paceDotAccountIDs: [String]?
    /// Indicator style inside `paceDots` mode (`Single Dot`, `Session + Weekly`, or `Mini Pace Bars`).
    public var paceDotModeRaw: String?
    /// Explicit account display order in the menu bar popover list (top to bottom). `nil` uses default account order.
    public var accountOrderIDs: [String]?
    /// Show the summary banner ("N over pace · Next reset …") at the top of the popover list. `nil` defaults to `true`.
    public var showPopoverPaceSummaryRaw: Bool?
    /// Controls subname labels ("Primary", "work") and non-text duplicate account badges in the popover list.
    public var popoverAccountSubnameModeRaw: String?

    public init(
        enabled: Bool = true,
        style: MenuBarDisplayStyle = .stackedTwoLine,
        showPaceDelta: Bool = true,
        colorPaceIndicator: Bool = true,
        reserveIsPositive: Bool = true,
        refreshWhenMenuOpens: Bool = true,
        selectedProviderRaw: String = TrackedProvider.codex.rawValue,
        selectedAccountIDRaw: String? = nil,
        appIconStyleRaw: String? = nil,
        paceDotAccountIDs: [String]? = nil,
        paceDotModeRaw: String? = nil,
        accountOrderIDs: [String]? = nil,
        showPopoverPaceSummaryRaw: Bool? = nil,
        popoverAccountSubnameModeRaw: String? = nil
    ) {
        self.enabled = enabled
        self.style = style
        self.showPaceDelta = showPaceDelta
        self.colorPaceIndicator = colorPaceIndicator
        self.reserveIsPositive = reserveIsPositive
        self.refreshWhenMenuOpens = refreshWhenMenuOpens
        self.selectedProviderRaw = selectedProviderRaw
        self.selectedAccountIDRaw = selectedAccountIDRaw
        self.appIconStyleRaw = appIconStyleRaw
        self.paceDotAccountIDs = paceDotAccountIDs
        self.paceDotModeRaw = paceDotModeRaw
        self.accountOrderIDs = accountOrderIDs
        self.showPopoverPaceSummaryRaw = showPopoverPaceSummaryRaw
        self.popoverAccountSubnameModeRaw = popoverAccountSubnameModeRaw
    }

    public var paceDotMode: MenuBarPaceDotMode {
        get { paceDotModeRaw.flatMap(MenuBarPaceDotMode.init(rawValue:)) ?? .windowDots }
        set { paceDotModeRaw = newValue.rawValue }
    }

    public var showPopoverPaceSummary: Bool {
        get { showPopoverPaceSummaryRaw ?? true }
        set { showPopoverPaceSummaryRaw = newValue }
    }

    public var popoverAccountSubnameMode: PopoverAccountSubnameMode {
        get { popoverAccountSubnameModeRaw.flatMap(PopoverAccountSubnameMode.init(rawValue:)) ?? .duplicatesBadgeAndText }
        set { popoverAccountSubnameModeRaw = newValue.rawValue }
    }

    public func isAccountShownInPaceDots(_ accountID: String, defaultVisibleIDs: [String]) -> Bool {
        if let explicit = paceDotAccountIDs {
            return explicit.contains(accountID)
        }
        return defaultVisibleIDs.contains(accountID)
    }

    public mutating func setAccountShownInPaceDots(_ accountID: String, shown: Bool, defaultVisibleIDs: [String]) {
        var current = paceDotAccountIDs ?? defaultVisibleIDs
        if shown {
            if !current.contains(accountID) {
                current.append(accountID)
            }
        } else {
            current.removeAll { $0 == accountID }
        }
        paceDotAccountIDs = current
    }

    public mutating func moveAccountInPaceDots(_ accountID: String, offset: Int, defaultVisibleIDs: [String]) {
        var current = paceDotAccountIDs ?? defaultVisibleIDs
        guard let index = current.firstIndex(of: accountID) else { return }
        let target = max(0, min(current.count - 1, index + offset))
        guard target != index else { return }
        let item = current.remove(at: index)
        current.insert(item, at: target)
        paceDotAccountIDs = current
    }

    public mutating func reorderAccount(
        from sourceID: String,
        to targetID: String,
        currentIDs: [String],
        defaultPaceDotIDs: [String]
    ) {
        guard sourceID != targetID else { return }
        var order = accountOrderIDs ?? currentIDs
        for id in currentIDs where !order.contains(id) {
            order.append(id)
        }
        guard let fromIdx = order.firstIndex(of: sourceID),
              let toIdx = order.firstIndex(of: targetID) else { return }
        let moved = order.remove(at: fromIdx)
        order.insert(moved, at: toIdx)
        accountOrderIDs = order

        // Keep explicit Pace Dots left-to-right order aligned with the authoritative dragged order.
        if let dots = paceDotAccountIDs {
            let rank = Dictionary(uniqueKeysWithValues: order.enumerated().map { ($1, $0) })
            paceDotAccountIDs = dots.enumerated().sorted { lhs, rhs in
                let lRank = rank[lhs.element] ?? Int.max
                let rRank = rank[rhs.element] ?? Int.max
                return lRank != rRank ? lRank < rRank : lhs.offset < rhs.offset
            }.map(\.element)
        } else if defaultPaceDotIDs.contains(sourceID) && defaultPaceDotIDs.contains(targetID) {
            // defaultPaceDotAccountIDs already reads orderedPopoverAccounts automatically.
        }
    }

    public var appIconStyle: MenuBarIconStyle {
        get { appIconStyleRaw.flatMap(MenuBarIconStyle.init(rawValue:)) ?? .paceBars }
        set { appIconStyleRaw = newValue.rawValue }
    }

    public var selectedProvider: TrackedProvider {
        get { TrackedProvider(rawValue: selectedProviderRaw) ?? .codex }
        set { selectedProviderRaw = newValue.rawValue }
    }

    public var selectedAccountID: String {
        get { selectedAccountIDRaw ?? selectedProviderRaw }
        set { selectedAccountIDRaw = newValue }
    }

    public static let defaultsKey = "agentpace.menuBarPrefs.v1"
    public static var defaultInstance: MenuBarPreferences { MenuBarPreferences() }
}

// MARK: - Notification Preferences

public struct NotificationPreferences: Codable, Sendable, Equatable, DefaultsStorable {
    public var quotaDepletedAndRestored: Bool
    public var thresholdWarnings: Bool
    public var paceWarnings: Bool
    public var resetNotifications: Bool
    public var playSound: Bool

    public init(
        quotaDepletedAndRestored: Bool = true,
        thresholdWarnings: Bool = true,
        paceWarnings: Bool = true,
        resetNotifications: Bool = false,
        playSound: Bool = true
    ) {
        self.quotaDepletedAndRestored = quotaDepletedAndRestored
        self.thresholdWarnings = thresholdWarnings
        self.paceWarnings = paceWarnings
        self.resetNotifications = resetNotifications
        self.playSound = playSound
    }

    public static let defaultsKey = "agentpace.notificationPrefs.v1"
    public static var defaultInstance: NotificationPreferences { NotificationPreferences() }
}

// MARK: - General & Sync Preferences

public enum RefreshIntervalOption: Int, CaseIterable, Codable, Sendable, Identifiable {
    case oneMinute = 60
    case threeMinutes = 180
    case fiveMinutes = 300
    case fifteenMinutes = 900

    public var id: Int { rawValue }

    public var label: String {
        switch self {
        case .oneMinute: return "1 min"
        case .threeMinutes: return "3 min"
        case .fiveMinutes: return "5 min"
        case .fifteenMinutes: return "15 min"
        }
    }
}

public struct GeneralPreferences: Codable, Sendable, Equatable, DefaultsStorable {
    public var refreshInterval: RefreshIntervalOption
    public var lowPowerModeThrottle: Bool
    public var httpServerEnabled: Bool
    public var httpServerPort: Int
    /// Opt-in only. When enabled, update checks run on launch and once a day.
    public var autoCheckUpdates: Bool
    /// Opt-in only. When enabled, Studio fetches public Codex reset signals from codex-reset.com.
    public var codexPublicResetSignalsEnabled: Bool

    public init(
        refreshInterval: RefreshIntervalOption = .threeMinutes,
        lowPowerModeThrottle: Bool = true,
        httpServerEnabled: Bool = false,
        httpServerPort: Int = 8765,
        autoCheckUpdates: Bool = false,
        codexPublicResetSignalsEnabled: Bool = false
    ) {
        self.refreshInterval = refreshInterval
        self.lowPowerModeThrottle = lowPowerModeThrottle
        self.httpServerEnabled = httpServerEnabled
        self.httpServerPort = max(1024, min(65535, httpServerPort))
        self.autoCheckUpdates = autoCheckUpdates
        self.codexPublicResetSignalsEnabled = codexPublicResetSignalsEnabled
    }

    private enum CodingKeys: String, CodingKey {
        case refreshInterval, lowPowerModeThrottle, httpServerEnabled, httpServerPort, autoCheckUpdates, codexPublicResetSignalsEnabled
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        refreshInterval = try container.decodeIfPresent(RefreshIntervalOption.self, forKey: .refreshInterval) ?? .threeMinutes
        lowPowerModeThrottle = try container.decodeIfPresent(Bool.self, forKey: .lowPowerModeThrottle) ?? true
        httpServerEnabled = try container.decodeIfPresent(Bool.self, forKey: .httpServerEnabled) ?? false
        let port = try container.decodeIfPresent(Int.self, forKey: .httpServerPort) ?? 8765
        httpServerPort = max(1024, min(65535, port))
        autoCheckUpdates = try container.decodeIfPresent(Bool.self, forKey: .autoCheckUpdates) ?? false
        codexPublicResetSignalsEnabled = try container.decodeIfPresent(Bool.self, forKey: .codexPublicResetSignalsEnabled) ?? false
    }

    public static let defaultsKey = "agentpace.generalPrefs.v1"
    public static var defaultInstance: GeneralPreferences { GeneralPreferences() }
}

// MARK: - Dotfiles-Safe Portable Preferences (Strictly Zero Credentials / Tokens / Paths)

public struct PortablePreferencesEnvelope: Codable, Sendable {
    public let schemaVersion: Int
    public let exportedAt: Date
    public let displaySettings: WidgetDisplaySettings
    public let menuBar: MenuBarPreferences
    public let notifications: NotificationPreferences
    public let refreshInterval: RefreshIntervalOption
    public let lowPowerModeThrottle: Bool

    public init(
        displaySettings: WidgetDisplaySettings,
        menuBar: MenuBarPreferences,
        notifications: NotificationPreferences,
        general: GeneralPreferences
    ) {
        self.schemaVersion = 1
        self.exportedAt = Date()
        self.displaySettings = displaySettings
        self.menuBar = menuBar
        self.notifications = notifications
        self.refreshInterval = general.refreshInterval
        self.lowPowerModeThrottle = general.lowPowerModeThrottle
    }
}

// MARK: - Menu Bar Image Renderer

enum MenuBarLabelRenderer {
    /// Renders directly into a 2x Retina NSBitmapImageRep with zero retained drawing closures.
    private static func makeBitmapImage(size: NSSize, draw: () -> Void) -> NSImage {
        let scale: CGFloat = 2.0
        let pxW = max(1, Int(ceil(size.width * scale)))
        let pxH = max(1, Int(ceil(size.height * scale)))
        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: pxW,
            pixelsHigh: pxH,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ) else {
            return NSImage(size: size)
        }
        rep.size = size
        NSGraphicsContext.saveGraphicsState()
        if let ctx = NSGraphicsContext(bitmapImageRep: rep) {
            NSGraphicsContext.current = ctx
            ctx.imageInterpolation = .high
            draw()
        }
        NSGraphicsContext.restoreGraphicsState()

        let image = NSImage(size: size)
        image.addRepresentation(rep)
        image.isTemplate = false
        return image
    }

    /// Puts a dev build's coloured name tag in front of its menu bar image.
    static func devTagged(_ image: NSImage?) -> NSImage {
        let text = DevBuild.shortName as NSString
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 10.5, weight: .bold),
            .foregroundColor: NSColor.white,
        ]
        let textSize = text.size(withAttributes: attributes)
        let tagWidth = ceil(textSize.width) + 12
        let gap: CGFloat = image == nil ? 0 : 4
        let size = NSSize(width: tagWidth + gap + (image?.size.width ?? 0), height: 22)
        return makeBitmapImage(size: size) {
            DevBuild.nsColor.setFill()
            NSBezierPath(roundedRect: NSRect(x: 0, y: 3, width: tagWidth, height: 16), xRadius: 8, yRadius: 8).fill()
            text.draw(at: NSPoint(x: 6, y: (22 - textSize.height) / 2), withAttributes: attributes)
            if let image {
                image.draw(in: NSRect(x: tagWidth + gap, y: (22 - image.size.height) / 2,
                                      width: image.size.width, height: image.size.height))
            }
        }
    }

    /// Renders a monochrome menu bar glyph. Template by default, so macOS
    /// tints it light or dark to match the menu bar.
    static func renderAppIcon(style: MenuBarIconStyle = .paceBars, tint: NSColor? = nil) -> NSImage {
        let barHeight: CGFloat = 22
        let glyphSize: CGFloat = 17
        let size = NSSize(width: 22, height: barHeight)
        let image = makeBitmapImage(size: size) {
            let originX = (size.width - glyphSize) / 2
            let originY = (barHeight - glyphSize) / 2
            let bounds = NSRect(x: originX, y: originY, width: glyphSize, height: glyphSize)

            let strokeWidth: CGFloat = 1.5
            let color = tint ?? NSColor.black
            color.setStroke()
            color.setFill()

            switch style {
            case .paceBars:
                let pillHeight = bounds.height * 0.27
                let pillWidth = bounds.width - strokeWidth
                let topPill = NSRect(
                    x: bounds.minX + strokeWidth / 2,
                    y: bounds.minY + bounds.height * 0.61,
                    width: pillWidth,
                    height: pillHeight
                )
                let bottomPill = NSRect(
                    x: bounds.minX + strokeWidth / 2,
                    y: bounds.minY + bounds.height * 0.12,
                    width: pillWidth,
                    height: pillHeight
                )
                for pill in [topPill, bottomPill] {
                    let path = NSBezierPath(roundedRect: pill, xRadius: pill.height / 2, yRadius: pill.height / 2)
                    path.lineWidth = strokeWidth
                    path.stroke()
                }

                let markerX = bounds.minX + bounds.width * 0.62
                let marker = NSBezierPath()
                marker.move(to: NSPoint(x: markerX, y: bounds.minY + bounds.height * 0.02))
                marker.line(to: NSPoint(x: markerX, y: bounds.minY + bounds.height * 0.98))
                marker.lineWidth = strokeWidth
                marker.lineCapStyle = .round
                marker.stroke()

            case .gauge:
                let center = NSPoint(x: bounds.midX, y: bounds.minY + bounds.height * 0.29)
                let radius = bounds.width * 0.42
                let arc = NSBezierPath()
                arc.appendArc(withCenter: center, radius: radius, startAngle: 0, endAngle: 180, clockwise: false)
                arc.lineWidth = strokeWidth
                arc.lineCapStyle = .round
                arc.stroke()

                let needleAngle: CGFloat = 52 * .pi / 180
                let needle = NSBezierPath()
                needle.move(to: center)
                needle.line(to: NSPoint(
                    x: center.x + cos(needleAngle) * radius * 0.68,
                    y: center.y + sin(needleAngle) * radius * 0.68
                ))
                needle.lineWidth = strokeWidth
                needle.lineCapStyle = .round
                needle.stroke()

                let hub = NSBezierPath(ovalIn: NSRect(x: center.x - 1.4, y: center.y - 1.4, width: 2.8, height: 2.8))
                hub.fill()

            case .clock:
                let center = NSPoint(x: bounds.midX, y: bounds.midY)
                let radius = bounds.width * 0.42
                let ring = NSBezierPath(ovalIn: NSRect(
                    x: center.x - radius,
                    y: center.y - radius,
                    width: radius * 2,
                    height: radius * 2
                ))
                ring.lineWidth = strokeWidth
                ring.stroke()

                let hands = NSBezierPath()
                hands.move(to: NSPoint(x: center.x, y: center.y))
                hands.line(to: NSPoint(x: center.x, y: center.y + radius * 0.55))
                hands.move(to: NSPoint(x: center.x, y: center.y))
                hands.line(to: NSPoint(x: center.x + radius * 0.40, y: center.y - radius * 0.18))
                hands.lineWidth = strokeWidth
                hands.lineCapStyle = .round
                hands.stroke()

            case .pulse:
                let points: [(CGFloat, CGFloat)] = [
                    (0.06, 0.50), (0.27, 0.50), (0.38, 0.78), (0.50, 0.12),
                    (0.62, 0.86), (0.72, 0.50), (0.94, 0.50)
                ]
                let path = NSBezierPath()
                for (index, point) in points.enumerated() {
                    let location = NSPoint(
                        x: bounds.minX + bounds.width * point.0,
                        y: bounds.minY + bounds.height * point.1
                    )
                    if index == 0 { path.move(to: location) } else { path.line(to: location) }
                }
                path.lineWidth = strokeWidth
                path.lineJoinStyle = .round
                path.lineCapStyle = .round
                path.stroke()

            case .signalBars:
                let barWidth: CGFloat = 2.8
                let heights: [CGFloat] = [0.36, 0.62, 0.88]
                let gap = (bounds.width - barWidth * 3) / 2
                for (index, heightRatio) in heights.enumerated() {
                    let rect = NSRect(
                        x: bounds.minX + CGFloat(index) * (barWidth + gap),
                        y: bounds.minY,
                        width: barWidth,
                        height: bounds.height * heightRatio
                    )
                    NSBezierPath(roundedRect: rect, xRadius: barWidth / 2, yRadius: barWidth / 2).fill()
                }
            }
        }
        image.isTemplate = tint == nil
        return image
    }

    /// Renders a 2x NSImage for the 22pt macOS menu bar.
    static func render(
        quota: ProviderQuota,
        prefs: MenuBarPreferences,
        displaySettings: WidgetDisplaySettings,
        now: Date = Date(),
        forDarkBackground: Bool? = nil
    ) -> NSImage {
        let iconImg = ProviderIconCache.shared.nsImage(for: quota.provider)
        let isDark: Bool = {
            if let forced = forDarkBackground { return forced }
            let match = NSApp.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua])
            return match == .darkAqua
        }()

        let primaryColor: NSColor = isDark ? .white : NSColor(white: 0.1, alpha: 1)
        let secondaryColor: NSColor = isDark ? NSColor(white: 0.88, alpha: 1) : NSColor(white: 0.18, alpha: 1)
        let goodBarColor = NSColor(red: 0.204, green: 0.827, blue: 0.600, alpha: 1)
        let hotBarColor = NSColor(red: 0.949, green: 0.373, blue: 0.361, alpha: 1)
        let paceBarColor = NSColor(red: 0.376, green: 0.647, blue: 0.980, alpha: 1)

        func barColor(for status: PaceStatus) -> NSColor {
            guard prefs.colorPaceIndicator else { return primaryColor.withAlphaComponent(0.65) }
            switch status {
            case .good: return goodBarColor
            case .pace: return paceBarColor
            case .hot: return hotBarColor
            }
        }

        let barHeight: CGFloat = 22
        let iconSize: CGFloat = 15

        if prefs.style == .iconOnly {
            let size = NSSize(width: 20, height: barHeight)
            return makeBitmapImage(size: size) {
                iconImg?.draw(in: NSRect(x: 2, y: (barHeight - iconSize) / 2, width: iconSize, height: iconSize))
            }
        }

        let showUsed = displaySettings.showUsedPercent
        let schedule = displaySettings.paceSchedule
        func reading(_ metric: QuotaWindowMetrics) -> (percent: String, delta: String?) {
            guard quota.isKnown(metric, at: now) else { return ("—", nil) }
            let percent = "\(metric.displayedRoundedPercent(showUsed: showUsed))%"
            let delta = prefs.showPaceDelta
                ? metric.signedPaceDeltaString(reserveIsPositive: prefs.reserveIsPositive, at: now, schedule: schedule)
                : nil
            return (percent, delta)
        }
        let session = reading(quota.session)
        let weekly = reading(quota.weekly)

        if quota.isSingleWindow, let onlyMetric = quota.activeWindows.first {
            let only = reading(onlyMetric)
            let font = NSFont.monospacedDigitSystemFont(ofSize: 11.5, weight: .semibold)
            let pctAttrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: primaryColor]
            let deltaAttrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: secondaryColor]
            let pctStr = NSAttributedString(string: only.percent, attributes: pctAttrs)
            let deltaStr = only.delta.map { NSAttributedString(string: $0, attributes: deltaAttrs) }
            let pctW = pctStr.size().width
            let paceW: CGFloat = deltaStr.map { 10.5 + $0.size().width } ?? 0
            let textX: CGFloat = iconSize + 5
            let totalWidth = ceil(textX + pctW + paceW + 3)

            return makeBitmapImage(size: NSSize(width: totalWidth, height: barHeight)) {
                iconImg?.draw(in: NSRect(x: 1, y: (barHeight - iconSize) / 2, width: iconSize, height: iconSize))
                let textY = (barHeight - pctStr.size().height) / 2
                pctStr.draw(at: NSPoint(x: textX, y: textY))
                if let deltaStr {
                    let pillX = textX + pctW + 3.0
                    let pillRect = NSRect(x: pillX, y: (barHeight - 9.0) / 2, width: 3.0, height: 9.0)
                    barColor(for: onlyMetric.status(at: now, schedule: schedule)).setFill()
                    NSBezierPath(roundedRect: pillRect, xRadius: 1.2, yRadius: 1.2).fill()
                    deltaStr.draw(at: NSPoint(x: pillX + 5.5, y: textY))
                }
            }
        }

        if prefs.style == .singleLine {
            let font = NSFont.monospacedDigitSystemFont(ofSize: 11.5, weight: .semibold)
            let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: primaryColor]
            let text = "\(session.percent) · \(weekly.percent)" + (weekly.delta.map { " \($0)" } ?? "")
            let attrStr = NSAttributedString(string: text, attributes: attrs)
            let textSize = attrStr.size()
            let totalWidth = ceil(iconSize + 5 + textSize.width + 4)

            return makeBitmapImage(size: NSSize(width: totalWidth, height: barHeight)) {
                iconImg?.draw(in: NSRect(x: 1, y: (barHeight - iconSize) / 2, width: iconSize, height: iconSize))
                attrStr.draw(at: NSPoint(x: iconSize + 5, y: (barHeight - textSize.height) / 2))
            }
        }

        // Stacked 2-line style (inspired by CodexBar)
        let lineFont = NSFont.monospacedDigitSystemFont(ofSize: 9.4, weight: .semibold)
        let pctAttrs: [NSAttributedString.Key: Any] = [.font: lineFont, .foregroundColor: primaryColor]
        let deltaAttrs: [NSAttributedString.Key: Any] = [.font: lineFont, .foregroundColor: secondaryColor]

        let sPctStr = NSAttributedString(string: session.percent, attributes: pctAttrs)
        let wPctStr = NSAttributedString(string: weekly.percent, attributes: pctAttrs)
        let sDeltaStr = session.delta.map { NSAttributedString(string: $0, attributes: deltaAttrs) }
        let wDeltaStr = weekly.delta.map { NSAttributedString(string: $0, attributes: deltaAttrs) }

        let maxPctW = max(sPctStr.size().width, wPctStr.size().width)
        let maxDeltaW = max(sDeltaStr?.size().width ?? 0, wDeltaStr?.size().width ?? 0)
        let paceWidth: CGFloat = sDeltaStr == nil && wDeltaStr == nil ? 0 : 9.5 + maxDeltaW
        let textX: CGFloat = iconSize + 5
        let totalWidth = ceil(textX + maxPctW + paceWidth + 2)

        return makeBitmapImage(size: NSSize(width: totalWidth, height: barHeight)) {
            iconImg?.draw(in: NSRect(x: 0.5, y: (barHeight - iconSize) / 2, width: iconSize, height: iconSize))

            func drawLine(_ percent: NSAttributedString, delta: NSAttributedString?, metric: QuotaWindowMetrics, y: CGFloat) {
                percent.draw(at: NSPoint(x: textX, y: y))
                guard let delta else { return }
                let pillX = textX + maxPctW + 2.5
                let pillRect = NSRect(x: pillX, y: y + 2.0, width: 3.0, height: 7.5)
                barColor(for: metric.status(at: now, schedule: schedule)).setFill()
                NSBezierPath(roundedRect: pillRect, xRadius: 1.2, yRadius: 1.2).fill()
                delta.draw(at: NSPoint(x: pillX + 5.0, y: y))
            }

            drawLine(sPctStr, delta: sDeltaStr, metric: quota.session, y: 11)
            drawLine(wPctStr, delta: wDeltaStr, metric: quota.weekly, y: 0.5)
        }
    }

    struct PaceDotEntry: Sendable {
        let account: ProviderAccount
        let quota: ProviderQuota?
        let isStale: Bool
    }

    /// Renders compact per-provider icons with pace dots or mini pace-tick bars for the 22pt macOS menu bar.
    static func renderMultiAccountPaceDots(
        entries: [PaceDotEntry],
        prefs: MenuBarPreferences,
        displaySettings: WidgetDisplaySettings,
        now: Date = Date(),
        forDarkBackground: Bool? = nil
    ) -> NSImage {
        let isDark: Bool = {
            if let forced = forDarkBackground { return forced }
            let match = NSApp.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua])
            return match == .darkAqua
        }()
        let primaryColor: NSColor = isDark ? .white : NSColor(white: 0.1, alpha: 1)
        guard !entries.isEmpty else {
            return renderAppIcon(style: prefs.appIconStyle, tint: forDarkBackground != nil ? primaryColor : nil)
        }

        let goodColor = NSColor(red: 0.204, green: 0.827, blue: 0.600, alpha: 1)
        let paceColor = NSColor(red: 0.376, green: 0.647, blue: 0.980, alpha: 1)
        let hotColor = NSColor(red: 0.949, green: 0.373, blue: 0.361, alpha: 1)
        let unknownColor = primaryColor.withAlphaComponent(0.32)
        let trackColor = primaryColor.withAlphaComponent(isDark ? 0.22 : 0.16)
        let tickColor: NSColor = isDark ? NSColor.white.withAlphaComponent(0.95) : NSColor(white: 0.08, alpha: 0.92)

        let mode = prefs.paceDotMode
        let barHeight: CGFloat = 22
        let iconSize: CGFloat = 14
        let iconToIndicatorGap: CGFloat = 3.5
        let indicatorWidth: CGFloat = {
            switch mode {
            case .singleDot: return 6.0
            case .windowDots: return 5.5
            case .miniBars: return 16.0
            }
        }()
        let itemWidth: CGFloat = iconSize + iconToIndicatorGap + indicatorWidth
        let itemGap: CGFloat = mode == .miniBars ? 9.0 : 8.0
        let horizontalPad: CGFloat = 2.0
        let totalWidth = ceil(
            horizontalPad * 2
                + CGFloat(entries.count) * itemWidth
                + CGFloat(max(0, entries.count - 1)) * itemGap
        )
        let schedule = displaySettings.paceSchedule
        let showUsed = displaySettings.showUsedPercent
        let providerCounts = Dictionary(grouping: entries, by: { $0.account.provider }).mapValues(\.count)

        func fillColor(for status: PaceStatus?) -> NSColor {
            guard let status else { return unknownColor }
            guard prefs.colorPaceIndicator else {
                switch status {
                case .good: return primaryColor
                case .pace: return primaryColor.withAlphaComponent(0.68)
                case .hot: return primaryColor
                }
            }
            switch status {
            case .good: return goodColor
            case .pace: return paceColor
            case .hot: return hotColor
            }
        }

        func worstStatus(in quota: ProviderQuota) -> PaceStatus? {
            let knownStatuses = quota.activeWindows.compactMap { window -> PaceStatus? in
                guard quota.isKnown(window, at: now) else { return nil }
                return window.status(at: now, schedule: schedule)
            }
            if knownStatuses.contains(.hot) { return .hot }
            if knownStatuses.contains(.pace) { return .pace }
            if knownStatuses.contains(.good) { return .good }
            return nil
        }

        func drawDot(in rect: NSRect, status: PaceStatus?) {
            guard let status else {
                unknownColor.setFill()
                NSBezierPath(ovalIn: rect).fill()
                return
            }
            if prefs.colorPaceIndicator {
                fillColor(for: status).setFill()
                NSBezierPath(ovalIn: rect).fill()
            } else {
                primaryColor.setFill()
                primaryColor.setStroke()
                switch status {
                case .good:
                    NSBezierPath(ovalIn: rect).fill()
                case .pace:
                    primaryColor.withAlphaComponent(0.62).setFill()
                    NSBezierPath(ovalIn: rect).fill()
                case .hot:
                    let ring = NSBezierPath(ovalIn: rect.insetBy(dx: 0.7, dy: 0.7))
                    ring.lineWidth = 1.35
                    ring.stroke()
                }
            }
        }

        func drawMiniBar(in rect: NSRect, quota: ProviderQuota?, metric: QuotaWindowMetrics?, stale: Bool) {
            let radius = rect.height / 2
            trackColor.setFill()
            NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).fill()
            guard let quota, let metric, !stale, quota.isKnown(metric, at: now) else { return }

            let pct = max(0, min(100, metric.displayedPercent(showUsed: showUsed))) / 100.0
            let status = metric.status(at: now, schedule: schedule)
            if pct > 0 {
                let fillW = max(2.2, rect.width * CGFloat(pct))
                let fillRect = NSRect(x: rect.minX, y: rect.minY, width: min(rect.width, fillW), height: rect.height)
                fillColor(for: status).setFill()
                NSBezierPath(roundedRect: fillRect, xRadius: radius, yRadius: radius).fill()
            }
            let target = max(0, min(100, metric.displayedTargetPercent(showUsed: showUsed, schedule: schedule, now: now))) / 100.0
            let tickW: CGFloat = 1.2
            let tickX = rect.minX + max(0, min(rect.width - tickW, rect.width * CGFloat(target) - tickW / 2))
            let tickRect = NSRect(x: tickX, y: rect.minY - 0.8, width: tickW, height: rect.height + 1.6)
            tickColor.setFill()
            NSBezierPath(roundedRect: tickRect, xRadius: 0.5, yRadius: 0.5).fill()
        }

        func drawInitialBadge(for account: ProviderAccount, iconRect: NSRect) {
            guard let first = account.shortName.trimmingCharacters(in: .whitespacesAndNewlines).first else { return }
            let letter = String(first).uppercased() as NSString
            let badgeSize: CGFloat = 8.0
            let badgeRect = NSRect(
                x: iconRect.maxX - badgeSize + 1.8,
                y: iconRect.minY - 1.2,
                width: badgeSize,
                height: badgeSize
            )
            let bgColor = isDark ? NSColor(white: 0.14, alpha: 0.96) : NSColor(white: 0.97, alpha: 0.96)
            let borderColor = isDark ? NSColor.white.withAlphaComponent(0.32) : NSColor.black.withAlphaComponent(0.24)
            bgColor.setFill()
            let path = NSBezierPath(roundedRect: badgeRect, xRadius: 2.5, yRadius: 2.5)
            path.fill()
            borderColor.setStroke()
            path.lineWidth = 0.75
            path.stroke()

            let attrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: 5.8, weight: .bold),
                .foregroundColor: primaryColor,
            ]
            let sz = letter.size(withAttributes: attrs)
            letter.draw(
                at: NSPoint(x: badgeRect.midX - sz.width / 2, y: badgeRect.midY - sz.height / 2 - 0.2),
                withAttributes: attrs
            )
        }

        return makeBitmapImage(size: NSSize(width: totalWidth, height: barHeight)) {
            for (index, entry) in entries.enumerated() {
                let originX = horizontalPad + CGFloat(index) * (itemWidth + itemGap)
                let iconRect = NSRect(x: originX, y: (barHeight - iconSize) / 2, width: iconSize, height: iconSize)
                let iconAlpha: CGFloat = (entry.quota == nil || entry.isStale) ? 0.48 : 1.0
                if let iconImg = ProviderIconCache.shared.nsImage(for: entry.account.provider) {
                    iconImg.draw(in: iconRect, from: .zero, operation: .sourceOver, fraction: iconAlpha)
                }
                if providerCounts[entry.account.provider, default: 0] > 1 {
                    drawInitialBadge(for: entry.account, iconRect: iconRect)
                }

                let indicatorX = originX + iconSize + iconToIndicatorGap
                switch mode {
                case .singleDot:
                    let status: PaceStatus? = if let quota = entry.quota, !entry.isStale {
                        worstStatus(in: quota)
                    } else {
                        nil
                    }
                    let d: CGFloat = 6.0
                    let rect = NSRect(x: indicatorX, y: (barHeight - d) / 2, width: d, height: d)
                    drawDot(in: rect, status: status)

                case .windowDots:
                    if let quota = entry.quota, !entry.isStale {
                        if quota.isSingleWindow, let only = quota.activeWindows.first {
                            let status: PaceStatus? = quota.isKnown(only, at: now)
                                ? only.status(at: now, schedule: schedule) : nil
                            let d: CGFloat = 5.5
                            let rect = NSRect(x: indicatorX, y: (barHeight - d) / 2, width: d, height: d)
                            drawDot(in: rect, status: status)
                        } else {
                            let d: CGFloat = 4.6
                            let x = indicatorX + (indicatorWidth - d) / 2
                            let sStatus: PaceStatus? = quota.isKnown(quota.session, at: now)
                                ? quota.session.status(at: now, schedule: schedule) : nil
                            let wStatus: PaceStatus? = quota.isKnown(quota.weekly, at: now)
                                ? quota.weekly.status(at: now, schedule: schedule) : nil
                            drawDot(in: NSRect(x: x, y: 12.2, width: d, height: d), status: sStatus)
                            drawDot(in: NSRect(x: x, y: 5.2, width: d, height: d), status: wStatus)
                        }
                    } else {
                        let d: CGFloat = 5.0
                        let x = indicatorX + (indicatorWidth - d) / 2
                        drawDot(in: NSRect(x: x, y: (barHeight - d) / 2, width: d, height: d), status: nil)
                    }

                case .miniBars:
                    if let quota = entry.quota, !entry.isStale, quota.isSingleWindow, let only = quota.activeWindows.first {
                        let h: CGFloat = 4.2
                        let rect = NSRect(x: indicatorX, y: (barHeight - h) / 2, width: indicatorWidth, height: h)
                        drawMiniBar(in: rect, quota: quota, metric: only, stale: false)
                    } else if let quota = entry.quota, !entry.isStale {
                        let h: CGFloat = 3.2
                        drawMiniBar(
                            in: NSRect(x: indicatorX, y: 12.6, width: indicatorWidth, height: h),
                            quota: quota, metric: quota.session, stale: false
                        )
                        drawMiniBar(
                            in: NSRect(x: indicatorX, y: 6.2, width: indicatorWidth, height: h),
                            quota: quota, metric: quota.weekly, stale: false
                        )
                    } else {
                        let h: CGFloat = 3.6
                        drawMiniBar(
                            in: NSRect(x: indicatorX, y: (barHeight - h) / 2, width: indicatorWidth, height: h),
                            quota: nil, metric: nil, stale: true
                        )
                    }
                }
            }
        }
    }
}

// MARK: - Quota Notification Manager (Transition-Based)

final class QuotaNotificationManager: @unchecked Sendable {
    static let shared = QuotaNotificationManager()

    struct ProviderAlertState: Codable {
        // An omitted percentage means this window has never established an alert baseline.
        var sessionLeft: Int?
        var weeklyLeft: Int?
        var sessionPaceAlerted: Bool
        var weeklyPaceAlerted: Bool
    }

    private let stateKey = "agentpace.alertState.v1"

    func requestAuthorizationIfNeeded() {
        guard Bundle.main.bundleIdentifier != nil, !AppVariant.isDev else { return }
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    func evaluate(
        snapshot: PaceSnapshot,
        notifPrefs: NotificationPreferences,
        displaySettings: WidgetDisplaySettings,
        now: Date = Date()
    ) {
        guard Bundle.main.bundleIdentifier != nil else { return }
        var state = loadState()

        for quota in snapshot.providers.values {
            state[quota.accountID] = Self.evaluateReading(
                quota, previous: state[quota.accountID], notifPrefs: notifPrefs,
                displaySettings: displaySettings, now: now
            ) { title, body in
                post(title: title, body: body, sound: notifPrefs.playSound)
            }
        }

        saveState(state)
    }

    static func evaluateReading(
        _ quota: ProviderQuota, previous: ProviderAlertState?, notifPrefs: NotificationPreferences,
        displaySettings: WidgetDisplaySettings, now: Date, notify: (String, String) -> Void
    ) -> ProviderAlertState? {
        let provider = quota.provider
        guard displaySettings.isProviderEnabled(provider) else { return previous }
        let sessionKnown = quota.planWindowLayout != .weeklyOnly && !quota.session.isUnknown && (provider != .antigravity || quota.isKnown(quota.session, at: now))
        let weeklyKnown = quota.planWindowLayout != .sessionOnly && !quota.weekly.isUnknown && (provider != .antigravity || quota.isKnown(quota.weekly, at: now))
        let session = sessionKnown ? quota.session : nil
        let weekly = weeklyKnown ? quota.weekly : nil
        guard session != nil || weekly != nil else { return previous }

        let sLeft = session?.roundedLeft
        let wLeft = weekly?.roundedLeft
        let titlePrefix = quota.displayTitle
        let thresholds = displaySettings.effectiveThresholds(for: provider)

        if notifPrefs.quotaDepletedAndRestored, let session, let sLeft, let old = previous?.sessionLeft {
            if old > 0 && sLeft == 0 {
                notify("\(titlePrefix) Session Depleted",
                       "Session quota reached 0%. Resets in \(session.countdownString(from: now)).")
            } else if old == 0 && sLeft > 0 {
                notify("\(titlePrefix) Session Restored", "Session quota is available again (\(sLeft)% left).")
            }
        }

        if notifPrefs.thresholdWarnings, let thr = thresholds {
            if let session, let sLeft, let old = previous?.sessionLeft {
                if old > thr.sessionCritical && sLeft <= thr.sessionCritical && sLeft > 0 {
                    notify("\(titlePrefix) Session Critical (\(sLeft)% left)",
                           "Crossed \(thr.sessionCritical)% critical threshold · Resets in \(session.countdownString(from: now)).")
                } else if old > thr.sessionWarning && sLeft <= thr.sessionWarning && sLeft > thr.sessionCritical {
                    notify("\(titlePrefix) Session Low (\(sLeft)% left)",
                           "Crossed \(thr.sessionWarning)% warning threshold · Resets in \(session.countdownString(from: now)).")
                }
            }

            if let weekly, let wLeft, let old = previous?.weeklyLeft {
                if old > thr.weeklyCritical && wLeft <= thr.weeklyCritical && wLeft > 0 {
                    notify("\(titlePrefix) Weekly Critical (\(wLeft)% left)",
                           "Crossed \(thr.weeklyCritical)% critical threshold · Resets in \(weekly.countdownString(from: now)).")
                } else if old > thr.weeklyWarning && wLeft <= thr.weeklyWarning && wLeft > thr.weeklyCritical {
                    notify("\(titlePrefix) Weekly Low (\(wLeft)% left)",
                           "Crossed \(thr.weeklyWarning)% warning threshold · Resets in \(weekly.countdownString(from: now)).")
                }
            }
        }

        if notifPrefs.resetNotifications {
            if let sLeft, let old = previous?.sessionLeft, sLeft - old >= 30 {
                notify("\(titlePrefix) Session Reset", "Session quota refreshed to \(sLeft)% left.")
            }
            if let wLeft, let old = previous?.weeklyLeft, wLeft - old >= 30 {
                notify("\(titlePrefix) Weekly Reset", "Weekly quota refreshed to \(wLeft)% left.")
            }
        }

        func paceAlerted(_ window: QuotaWindowMetrics?, name: String, hasPrior: Bool, alerted: Bool) -> Bool {
            guard notifPrefs.paceWarnings, let window else { return alerted }
            let schedule = displaySettings.paceSchedule
            guard window.willRunOutBeforeReset(at: now, schedule: schedule) else { return false }
            if hasPrior && !alerted {
                notify("\(titlePrefix) \(name) Over Pace", window.forecastSummary(from: now, schedule: schedule))
                return true
            }
            return alerted
        }

        return ProviderAlertState(
            sessionLeft: sLeft ?? previous?.sessionLeft,
            weeklyLeft: wLeft ?? previous?.weeklyLeft,
            sessionPaceAlerted: paceAlerted(session, name: "Session", hasPrior: previous?.sessionLeft != nil,
                                           alerted: previous?.sessionPaceAlerted ?? false),
            weeklyPaceAlerted: paceAlerted(weekly, name: "Weekly", hasPrior: previous?.weeklyLeft != nil,
                                          alerted: previous?.weeklyPaceAlerted ?? false)
        )
    }

    func sendTestNotification(playSound: Bool) {
        requestAuthorizationIfNeeded()
        post(
            title: "AgentPace Test Notification",
            body: "Notifications are enabled for your tracked providers.",
            sound: playSound
        )
    }

    private func post(title: String, body: String, sound: Bool) {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        if sound {
            content.sound = .default
        }
        let req = UNNotificationRequest(identifier: "agentpace-\(UUID().uuidString)", content: content, trigger: nil)
        UNUserNotificationCenter.current().add(req, withCompletionHandler: nil)
    }

    private func loadState() -> [String: ProviderAlertState] {
        guard let data = UserDefaults.standard.data(forKey: stateKey),
              let decoded = try? JSONDecoder().decode([String: ProviderAlertState].self, from: data) else {
            return [:]
        }
        return decoded
    }

    private func saveState(_ state: [String: ProviderAlertState]) {
        if let data = try? JSONEncoder().encode(state) {
            UserDefaults.standard.set(data, forKey: stateKey)
        }
    }
}

// MARK: - Secure Localhost-Only HTTP Sync Server (127.0.0.1 + Bearer Token, Zero Dependencies)

final class LocalSnapshotHTTPServer: @unchecked Sendable {
    static let shared = LocalSnapshotHTTPServer()

    private let queue = DispatchQueue(label: "com.christian.agentpace.httpserver", qos: .utility)
    private let stateLock = NSLock()
    private var listener: NWListener?
    private var currentPort: UInt16 = 8765
    private var snapshotProvider: () -> Data? = {
        guard let snap = SnapshotStore.loadSnapshot() else { return nil }
        return try? SnapshotStore.encodeNormalized(snap)
    }
    private var _isRunning = false
    private var _lastError: String?
    private var generation: UInt64 = 0

    var isRunning: Bool {
        stateLock.lock(); defer { stateLock.unlock() }
        return _isRunning
    }

    var lastError: String? {
        stateLock.lock(); defer { stateLock.unlock() }
        return _lastError
    }

    private func setState(running: Bool, error: String? = nil, ifGeneration matches: UInt64? = nil) {
        stateLock.lock(); defer { stateLock.unlock() }
        if let matches, matches != generation { return }
        _isRunning = running
        _lastError = error
    }

    private var tokenFileURL: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true).appendingPathComponent("Library/Application Support")
        return base.appendingPathComponent(AppVariant.supportDirectoryName, isDirectory: true).appendingPathComponent(".server-token")
    }

    private func readPersistedToken() -> String? {
        guard let file = SecureFile.read(at: tokenFileURL, maxBytes: 256, policy: .ownerOnlyFile),
              let existing = String(data: file.data, encoding: .utf8)?
                .trimmingCharacters(in: .whitespacesAndNewlines),
              existing.count == 48,
              existing.allSatisfy({ $0.isHexDigit }) else {
            return nil
        }
        return existing
    }

    func currentToken() -> String {
        if let existing = readPersistedToken() {
            return existing
        }
        return regenerateToken()
    }

    @discardableResult
    func regenerateToken() -> String {
        var bytes = [UInt8](repeating: 0, count: 24)
        if SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes) != errSecSuccess {
            var rng = SystemRandomNumberGenerator()
            bytes = (0..<24).map { _ in UInt8.random(in: 0...255, using: &rng) }
        }
        let token = bytes.map { String(format: "%02x", $0) }.joined()
        try? SecureFile.writeAtomic(
            Data(token.utf8),
            to: tokenFileURL,
            permissions: 0o600,
            replaceExisting: true,
            replaceSymlink: true
        )
        return token
    }

    func start(port: Int, snapshotProvider: @escaping () -> Data?) {
        stop()
        // Demo builds must not take the installed app's port.
        guard !AppVariant.isDev else {
            setState(running: false, error: "Off in demo builds.")
            return
        }
        self.snapshotProvider = snapshotProvider
        let clampedPort = UInt16(max(1024, min(65535, port)))
        currentPort = clampedPort
        let expectedToken = currentToken()

        do {
            let params = NWParameters.tcp
            params.allowLocalEndpointReuse = true
            params.requiredLocalEndpoint = NWEndpoint.hostPort(host: .ipv4(.loopback), port: NWEndpoint.Port(rawValue: clampedPort)!)
            let newListener = try NWListener(using: params)

            stateLock.lock()
            generation &+= 1
            let myGeneration = generation
            listener = newListener
            stateLock.unlock()

            newListener.stateUpdateHandler = { [weak self] state in
                switch state {
                case .ready:
                    self?.setState(running: true, error: nil, ifGeneration: myGeneration)
                case .failed(let err):
                    self?.setState(running: false, error: err.localizedDescription, ifGeneration: myGeneration)
                case .cancelled:
                    self?.setState(running: false, error: nil, ifGeneration: myGeneration)
                default:
                    break
                }
            }

            newListener.newConnectionHandler = { [weak self] conn in
                self?.handleConnection(conn, expectedToken: expectedToken, port: clampedPort)
            }

            newListener.start(queue: queue)
            setState(running: true, error: nil, ifGeneration: myGeneration)
        } catch {
            setState(running: false, error: error.localizedDescription)
        }
    }

    func stop() {
        stateLock.lock()
        generation &+= 1
        let current = listener
        listener = nil
        _isRunning = false
        _lastError = nil
        stateLock.unlock()
        current?.cancel()
    }

    private func handleConnection(_ connection: NWConnection, expectedToken: String, port: UInt16) {
        // Bound every connection lifetime so a stalled client cannot pin receive buffers.
        queue.asyncAfter(deadline: .now() + 5) {
            connection.cancel()
        }
        connection.start(queue: queue)
        receiveRequest(connection, buffer: Data(), expectedToken: expectedToken, port: port)
    }

    private func receiveRequest(_ connection: NWConnection, buffer: Data, expectedToken: String, port: UInt16) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 8192) { [weak self] data, _, isComplete, error in
            guard let self else {
                connection.cancel()
                return
            }
            var combined = buffer
            if let data { combined.append(data) }
            guard combined.count <= 16_384 else {
                self.sendHTTP(connection, status: "431 Request Header Fields Too Large", body: Data("{\"error\":\"request_too_large\"}".utf8))
                return
            }
            let terminator = Data("\r\n\r\n".utf8)
            if let range = combined.range(of: terminator) {
                let head = combined.subdata(in: 0..<range.lowerBound)
                self.processRequest(connection, head: head, expectedToken: expectedToken, port: port)
            } else if isComplete || error != nil {
                connection.cancel()
            } else {
                self.receiveRequest(connection, buffer: combined, expectedToken: expectedToken, port: port)
            }
        }
    }

    private func processRequest(_ connection: NWConnection, head: Data, expectedToken: String, port: UInt16) {
        guard let reqText = String(data: head, encoding: .utf8) else {
            sendHTTP(connection, status: "400 Bad Request", body: Data("{\"error\":\"bad_request\"}".utf8))
            return
        }
        let lines = reqText.components(separatedBy: "\r\n")
        guard let requestLine = lines.first else {
            sendHTTP(connection, status: "400 Bad Request", body: Data("{\"error\":\"bad_request\"}".utf8))
            return
        }
        let parts = requestLine.split(separator: " ", omittingEmptySubsequences: false)
        guard parts.count == 3, parts[2] == "HTTP/1.1" else {
            sendHTTP(connection, status: "400 Bad Request", body: Data("{\"error\":\"bad_request\"}".utf8))
            return
        }
        let method = String(parts[0])
        let path = String(parts[1])
        guard method == "GET" else {
            sendHTTP(connection, status: "405 Method Not Allowed", body: Data("{\"error\":\"method_not_allowed\"}".utf8))
            return
        }
        guard path.hasPrefix("/"), path.utf8.count <= 128,
              !path.contains("?"), !path.contains("#"),
              !path.unicodeScalars.contains(where: { $0.value < 0x20 || $0.value == 0x7F }) else {
            sendHTTP(connection, status: "400 Bad Request", body: Data("{\"error\":\"bad_request\"}".utf8))
            return
        }
        guard let headers = Self.parseHeaders(lines) else {
            sendHTTP(connection, status: "400 Bad Request", body: Data("{\"error\":\"bad_request\"}".utf8))
            return
        }
        guard let hostHeader = headers["host"], Self.isAllowedHost(hostHeader) else {
            sendHTTP(connection, status: "403 Forbidden", body: Data("{\"error\":\"forbidden_host\"}".utf8))
            return
        }

        // Reject browser-originated cross-site requests (DNS rebinding / localhost web page probing)
        // while still allowing Tailscale Serve and CLI clients, which send no Origin header.
        if let origin = headers["origin"] {
            guard Self.isLoopbackOrigin(origin, port: port) else {
                sendHTTP(connection, status: "403 Forbidden", body: Data("{\"error\":\"forbidden_origin\"}".utf8))
                return
            }
        }
        if let site = headers["sec-fetch-site"]?.lowercased(),
           site != "same-origin" && site != "none" {
            sendHTTP(connection, status: "403 Forbidden", body: Data("{\"error\":\"forbidden_origin\"}".utf8))
            return
        }

        // Constant-time Bearer token check (exactly one Authorization header).
        let authHeader = headers["authorization"] ?? ""
        let expectedHeader = "Bearer \(expectedToken)"
        guard Self.constantTimeEquals(authHeader, expectedHeader) else {
            sendHTTP(connection, status: "401 Unauthorized", body: Data("{\"error\":\"unauthorized\"}".utf8))
            return
        }

        if path == "/health" {
            sendHTTP(connection, status: "200 OK", body: Data("{\"status\":\"ok\",\"bind\":\"127.0.0.1\"}".utf8))
            return
        }

        if path == "/snapshot.json" {
            if let json = snapshotProvider() {
                sendHTTP(connection, status: "200 OK", body: json)
            } else {
                sendHTTP(connection, status: "503 Service Unavailable", body: Data("{\"error\":\"no_snapshot\"}".utf8))
            }
            return
        }

        sendHTTP(connection, status: "404 Not Found", body: Data("{\"error\":\"not_found\"}".utf8))
    }

    private static func parseHeaders(_ lines: [String]) -> [String: String]? {
        var result: [String: String] = [:]
        for line in lines.dropFirst() {
            guard !line.isEmpty else { continue }
            guard let colon = line.firstIndex(of: ":"), colon != line.startIndex else { return nil }
            let name = line[..<colon].lowercased()
            let value = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            guard !name.isEmpty,
                  name.utf8.count <= 64,
                  name.unicodeScalars.allSatisfy({ scalar in
                      (scalar.value >= 0x61 && scalar.value <= 0x7A)
                          || (scalar.value >= 0x30 && scalar.value <= 0x39)
                          || scalar.value == 0x2D
                  }),
                  value.utf8.count <= 4096,
                  !value.unicodeScalars.contains(where: { scalar in
                      (scalar.value < 0x20 && scalar.value != 0x09) || scalar.value == 0x7F
                  }),
                  result[name] == nil else {
                return nil
            }
            result[name] = value
        }
        return result
    }

    private static func isAllowedHost(_ hostHeader: String) -> Bool {
        let trimmed = hostHeader.trimmingCharacters(in: .whitespaces).lowercased()
        guard !trimmed.isEmpty, trimmed.utf8.count <= 255 else { return false }
        var host = trimmed
        if host.hasPrefix("[") {
            guard let close = host.firstIndex(of: "]") else { return false }
            let address = String(host[host.index(after: host.startIndex)..<close])
            let rest = host[host.index(after: close)...]
            if !rest.isEmpty {
                guard rest.hasPrefix(":"), Int(rest.dropFirst()) != nil else { return false }
            }
            host = address
        } else if let colon = host.lastIndex(of: ":"), host.firstIndex(of: ":") == colon {
            let portPart = host[host.index(after: colon)...]
            guard let value = Int(portPart), (1...65535).contains(value) else { return false }
            host = String(host[..<colon])
        } else if host.contains(":") {
            return false
        }
        if ["127.0.0.1", "localhost", "::1"].contains(host) { return true }
        // Tailscale Serve forwards the MagicDNS hostname; accept its ts.net suffix.
        if host.hasSuffix(".ts.net") {
            let labels = host.split(separator: ".", omittingEmptySubsequences: false)
            let validLabels = labels.count >= 3 && labels.allSatisfy { label in
                let bytes = Array(label.utf8)
                guard !bytes.isEmpty, bytes.count <= 63,
                      bytes.first != 0x2D, bytes.last != 0x2D else { return false }
                return bytes.allSatisfy { byte in
                    (byte >= 0x61 && byte <= 0x7A)
                        || (byte >= 0x30 && byte <= 0x39)
                        || byte == 0x2D
                }
            }
            return validLabels
        }
        return false
    }

    private static func isLoopbackOrigin(_ origin: String, port: UInt16) -> Bool {
        guard let url = URL(string: origin),
              let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              let host = url.host?.lowercased(),
              ["127.0.0.1", "localhost", "::1"].contains(host) else {
            return false
        }
        let originPort = url.port ?? (scheme == "https" ? 443 : 80)
        return originPort == Int(port)
    }

    private func sendHTTP(_ connection: NWConnection, status: String, body: Data) {
        let header =
            "HTTP/1.1 \(status)\r\n" +
            "Content-Type: application/json; charset=utf-8\r\n" +
            "Content-Length: \(body.count)\r\n" +
            "Cache-Control: no-store\r\n" +
            "Pragma: no-cache\r\n" +
            "X-Content-Type-Options: nosniff\r\n" +
            "X-Frame-Options: DENY\r\n" +
            "Referrer-Policy: no-referrer\r\n" +
            "Content-Security-Policy: default-src 'none'; frame-ancestors 'none'\r\n" +
            "Vary: Origin\r\n" +
            "Connection: close\r\n\r\n"
        var payload = Data(header.utf8)
        payload.append(body)
        connection.send(content: payload, completion: .contentProcessed { _ in
            connection.cancel()
        })
    }

    private static func constantTimeEquals(_ a: String, _ b: String) -> Bool {
        let ab = Array(a.utf8)
        let bb = Array(b.utf8)
        let count = max(ab.count, bb.count)
        var diff = ab.count ^ bb.count
        for i in 0..<count {
            let x = i < ab.count ? ab[i] : 0
            let y = i < bb.count ? bb[i] : 0
            diff |= Int(x ^ y)
        }
        return diff == 0
    }
}

// MARK: - macOS System Integration (Login Item & CLI Symlink)

enum SystemIntegrationHelper {
    static var isLaunchAtLoginEnabled: Bool {
        SMAppService.mainApp.status == .enabled
    }

    static func setLaunchAtLogin(_ enabled: Bool) throws {
        if AppVariant.isDev { throw CocoaError(.featureUnsupported) }
        if enabled {
            try SMAppService.mainApp.register()
        } else {
            try SMAppService.mainApp.unregister()
        }
    }

    static func installCLISymlink() throws -> String {
        if AppVariant.isDev { throw CocoaError(.featureUnsupported) }
        let executable = Bundle.main.executablePath ?? "/Applications/AgentPace.app/Contents/MacOS/AgentPace"
        var exSt = stat()
        guard lstat(executable, &exSt) == 0,
              (exSt.st_mode & S_IFMT) == S_IFREG,
              (exSt.st_mode & S_IXUSR) != 0,
              (exSt.st_uid == 0 || exSt.st_uid == getuid()),
              (exSt.st_mode & (S_IWGRP | S_IWOTH)) == 0 else {
            throw NSError(domain: "AgentPace.CLI", code: 2, userInfo: [
                NSLocalizedDescriptionKey: "Refusing to link an untrusted executable."
            ])
        }
        let candidates = [
            "/opt/homebrew/bin/agentpace",
            "/usr/local/bin/agentpace",
            (NSHomeDirectory() as NSString).appendingPathComponent(".local/bin/agentpace"),
        ]
        let fm = FileManager.default
        let uid = getuid()
        let homePrefix = NSHomeDirectory() + "/"
        for dest in candidates {
            let parent = (dest as NSString).deletingLastPathComponent
            var parentSt = stat()
            if lstat(parent, &parentSt) != 0 {
                guard parent.hasPrefix(homePrefix) else { continue }
                try? fm.createDirectory(atPath: parent, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
                guard lstat(parent, &parentSt) == 0 else { continue }
            }
            guard (parentSt.st_mode & S_IFMT) == S_IFDIR,
                  (parentSt.st_mode & S_IWOTH) == 0,
                  (parentSt.st_uid == 0 || parentSt.st_uid == uid),
                  parentSt.st_uid == uid || (parentSt.st_mode & S_IWGRP) == 0,
                  fm.isWritableFile(atPath: parent) else { continue }

            var dstSt = stat()
            if lstat(dest, &dstSt) == 0 {
                guard (dstSt.st_mode & S_IFMT) == S_IFLNK else {
                    throw NSError(domain: "AgentPace.CLI", code: 3, userInfo: [
                        NSLocalizedDescriptionKey: "Refusing to overwrite existing non-symlink at \(dest)."
                    ])
                }
            }
            let tmp = (parent as NSString).appendingPathComponent(".agentpace-link-\(UUID().uuidString)")
            try fm.createSymbolicLink(atPath: tmp, withDestinationPath: executable)
            if rename(tmp, dest) != 0 {
                let code = errno
                unlink(tmp)
                throw POSIXError(POSIXErrorCode(rawValue: code) ?? .EIO)
            }
            return dest
        }
        throw NSError(domain: "AgentPace.CLI", code: 1, userInfo: [
            NSLocalizedDescriptionKey: "No writable bin directory found (/opt/homebrew/bin, /usr/local/bin, or ~/.local/bin)."
        ])
    }
}
