import AppKit
import SwiftUI

// MARK: - T3 Code-style Settings Visual System & Components

enum SettingsTheme {
    private static func pair(_ day: UInt32, _ night: UInt32, alpha: Bool = false) -> Color {
        func color(_ n: UInt32) -> NSColor {
            let rgb = alpha ? n >> 8 : n
            return NSColor(
                srgbRed: CGFloat(rgb >> 16) / 255,
                green: CGFloat(rgb >> 8 & 255) / 255,
                blue: CGFloat(rgb & 255) / 255,
                alpha: alpha ? CGFloat(n & 255) / 255 : 1
            )
        }
        let light = color(day)
        let dark = color(night)
        return Color(nsColor: NSColor(name: nil) {
            $0.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? dark : light
        })
    }

    static let background = pair(0xfafafa, 0x000000)
    static let sidebar = pair(0xfafafa, 0x111111)
    static let card = pair(0xffffff, 0x111111)
    static let field = pair(0xffffff, 0x151518)
    static let fieldHover = pair(0xf4f4f5, 0x1d1d21)
    static let fieldBorder = pair(0xe4e4e7, 0x343438)
    static let border = pair(0xe4e4e7, 0x2b2b2f)
    static let divider = pair(0xe9e9eb, 0x242427)
    static let foreground = pair(0x18181b, 0xf4f4f5)
    static let muted = pair(0x71717a, 0xa1a1aa)
    static let faint = pair(0x9b9ba3, 0x77777f)
    static let navActive = pair(0xe7e7ea, 0x26262a)
    static let rowHover = pair(0x0000000a, 0xffffff0a, alpha: true)
    static let cardHighlight = pair(0x1b4ed819, 0x346bf126, alpha: true)
    static let controlHover = pair(0xf4f4f5, 0x1f1f23)
    static let switchOff = pair(0xd4d4d8, 0x3f3f46)
    static let primary = pair(0x1b4ed8, 0x346bf1)
    static let primarySoft = pair(0x1b4ed81a, 0x346bf126, alpha: true)
    static let primaryBorder = pair(0x1b4ed866, 0x346bf180, alpha: true)
    static let warning = pair(0xb45309, 0xfbbf24)
    static let success = pair(0x15803d, 0x4ade80)
    static let scrim = Color.studioAdaptive(
        light: NSColor.black.withAlphaComponent(0.30),
        dark: NSColor.black.withAlphaComponent(0.56)
    )
    static let cardShadow = Color.black.opacity(0.035)
}

enum SettingsPage: String, CaseIterable, Identifiable {
    case general, appearance, menuBar, alerts, sync, security, about

    var id: String { rawValue }

    var title: String {
        switch self {
        case .general: return "General"
        case .appearance: return "Appearance"
        case .menuBar: return "Menu Bar"
        case .alerts: return "Alerts"
        case .sync: return "Sync"
        case .security: return "Security"
        case .about: return "About"
        }
    }

    var symbol: String {
        switch self {
        case .general: return "slider.horizontal.3"
        case .appearance: return "paintpalette"
        case .menuBar: return "menubar.rectangle"
        case .alerts: return "bell"
        case .sync: return "arrow.triangle.2.circlepath"
        case .security: return "lock.shield"
        case .about: return "info.circle"
        }
    }

    var searchKeywords: String {
        switch self {
        case .general:
            return "general startup setup guide preferences portable export import cli command line login"
        case .appearance:
            return "appearance widgets theme color scheme light dark system palette preview presets labels markers"
        case .menuBar:
            return "menu bar status item status bar popover pin account style delta pace"
        case .alerts:
            return "notifications alerts thresholds warning critical pace reset sound provider overrides"
        case .sync:
            return "sync auto refresh interval polling launch agent low power snapshot iphone json background"
        case .security:
            return "security privacy credential free keychain oauth data sources"
        case .about:
            return "about version updates release channel links GitHub sponsor credits"
        }
    }
}

struct SettingsNavGroup: Identifiable {
    let id: String
    let heading: String?
    let pages: [SettingsPage]

    static let all: [SettingsNavGroup] = [
        SettingsNavGroup(id: "preferences", heading: nil, pages: [.general, .appearance]),
        SettingsNavGroup(id: "device", heading: "Device", pages: [.menuBar, .alerts]),
        SettingsNavGroup(id: "data", heading: "Data", pages: [.sync, .security]),
        SettingsNavGroup(id: "more", heading: nil, pages: [.about]),
    ]
}

struct SettingsFocusTarget: Equatable {
    let id: String
    let nonce: UUID

    init(id: String, nonce: UUID = UUID()) {
        self.id = id
        self.nonce = nonce
    }
}

private struct SettingsHighlightedIDKey: EnvironmentKey {
    static let defaultValue: String? = nil
}

extension EnvironmentValues {
    var settingsHighlightedID: String? {
        get { self[SettingsHighlightedIDKey.self] }
        set { self[SettingsHighlightedIDKey.self] = newValue }
    }
}

private struct SettingsRowHighlight: ViewModifier {
    let targetID: String?
    var rounded: Bool = true
    @Environment(\.settingsHighlightedID) private var highlightedID

    private var active: Bool {
        guard let targetID else { return false }
        return highlightedID == targetID
    }

    func body(content: Content) -> some View {
        content
            .background(active ? SettingsTheme.cardHighlight : Color.clear)
            .overlay {
                if active {
                    RoundedRectangle(cornerRadius: rounded ? 10 : 0, style: .continuous)
                        .strokeBorder(SettingsTheme.primary.opacity(0.65), lineWidth: 1.5)
                        .padding(2)
                }
            }
            .animation(.easeInOut(duration: 0.22), value: active)
            .id(targetID)
    }
}

extension View {
    func settingsHighlight(_ targetID: String?, rounded: Bool = true) -> some View {
        modifier(SettingsRowHighlight(targetID: targetID, rounded: rounded))
    }
}

// MARK: - Layout

struct SettingsPageScroll<Content: View>: View {
    let focusTarget: SettingsFocusTarget?
    private let content: Content

    init(focusTarget: SettingsFocusTarget?, @ViewBuilder content: () -> Content) {
        self.focusTarget = focusTarget
        self.content = content()
    }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    content
                }
                .frame(maxWidth: 896, alignment: .leading)
                .frame(maxWidth: .infinity, alignment: .center)
                .padding(.horizontal, 24)
                .padding(.top, 24)
                .padding(.bottom, 48)
            }
            .onAppear { scrollToTarget(proxy) }
            .onChange(of: focusTarget) { _, _ in scrollToTarget(proxy) }
        }
    }

    private func scrollToTarget(_ proxy: ScrollViewProxy) {
        guard let target = focusTarget else { return }
        let id = target.id
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) {
            withAnimation(.easeInOut(duration: 0.28)) {
                proxy.scrollTo(id, anchor: .center)
            }
        }
    }
}

struct SettingsSection<Content: View>: View {
    let title: String
    var targetID: String? = nil
    var grouped: Bool = true
    private let content: Content

    init(_ title: String, targetID: String? = nil, grouped: Bool = true, @ViewBuilder content: () -> Content) {
        self.title = title
        self.targetID = targetID
        self.grouped = grouped
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if !title.isEmpty {
                Text(title)
                    .font(.system(size: 13, weight: .regular))
                    .foregroundStyle(SettingsTheme.foreground.opacity(0.7))
                    .padding(.horizontal, 16)
                    .padding(.top, 2)
            }
            if grouped {
                SettingsGroupCard(targetID: targetID) {
                    content
                }
            } else {
                content
                    .settingsHighlight(targetID, rounded: false)
            }
        }
    }
}

struct SettingsGroupCard<Content: View>: View {
    let targetID: String?
    private let content: Content
    @Environment(\.settingsHighlightedID) private var highlightedID

    init(targetID: String? = nil, @ViewBuilder content: () -> Content) {
        self.targetID = targetID
        self.content = content()
    }

    private var active: Bool {
        guard let targetID else { return false }
        return highlightedID == targetID
    }

    var body: some View {
        VStack(spacing: 0) {
            content
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(SettingsTheme.card)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(
                    active ? SettingsTheme.primary.opacity(0.7) : SettingsTheme.border.opacity(0.9),
                    lineWidth: active ? 1.5 : 1
                )
        }
        .shadow(color: SettingsTheme.cardShadow, radius: 1.5, y: 1)
        .animation(.easeInOut(duration: 0.22), value: active)
        .id(targetID)
    }
}

struct SettingsDivider: View {
    var body: some View {
        Rectangle()
            .fill(SettingsTheme.divider)
            .frame(height: 1)
    }
}

struct SettingsRow<Control: View, Detail: View>: View {
    let title: String
    let description: String?
    let targetID: String?
    let enabled: Bool
    private let control: Control
    private let detail: Detail

    init(
        title: String,
        description: String? = nil,
        targetID: String? = nil,
        enabled: Bool = true,
        @ViewBuilder control: () -> Control,
        @ViewBuilder detail: () -> Detail
    ) {
        self.title = title
        self.description = description
        self.targetID = targetID
        self.enabled = enabled
        self.control = control()
        self.detail = detail()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center, spacing: 24) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(title)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(SettingsTheme.foreground)
                        .fixedSize(horizontal: false, vertical: true)
                    if let description, !description.isEmpty {
                        Text(description)
                            .font(.system(size: 11.5))
                            .foregroundStyle(SettingsTheme.muted)
                            .lineSpacing(1.5)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                control
                    .fixedSize(horizontal: true, vertical: false)
            }
            detail
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .opacity(enabled ? 1 : 0.5)
        .settingsHighlight(targetID, rounded: false)
    }
}

extension SettingsRow where Detail == EmptyView {
    init(
        title: String,
        description: String? = nil,
        targetID: String? = nil,
        enabled: Bool = true,
        @ViewBuilder control: () -> Control
    ) {
        self.init(
            title: title,
            description: description,
            targetID: targetID,
            enabled: enabled,
            control: control,
            detail: { EmptyView() }
        )
    }
}

/// A row with custom content, matching the padding and search highlight of `SettingsRow`.
struct SettingsCustomRow<Content: View>: View {
    var targetID: String? = nil
    var verticalPadding: CGFloat = 12
    private let content: Content

    init(targetID: String? = nil, verticalPadding: CGFloat = 12, @ViewBuilder content: () -> Content) {
        self.targetID = targetID
        self.verticalPadding = verticalPadding
        self.content = content()
    }

    var body: some View {
        content
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 16)
            .padding(.vertical, verticalPadding)
            .settingsHighlight(targetID, rounded: false)
    }
}

// MARK: - Controls

struct T3Button: View {
    enum Kind { case primary, outline, ghost, link }
    enum Size { case sm, xs }

    let title: String
    var systemImage: String? = nil
    var kind: Kind = .outline
    var size: Size = .sm
    var fullWidth: Bool = false
    let action: () -> Void

    @State private var hovering = false
    @Environment(\.isEnabled) private var isEnabled

    private var height: CGFloat { size == .sm ? 28 : 26 }
    private var horizontalPadding: CGFloat { size == .sm ? 10 : 8 }
    private var fontSize: CGFloat { size == .sm ? 12.5 : 11.5 }

    private var foreground: Color {
        switch kind {
        case .primary: return .white
        case .outline, .ghost: return SettingsTheme.foreground.opacity(hovering ? 1 : 0.9)
        case .link: return hovering ? SettingsTheme.foreground : SettingsTheme.muted
        }
    }

    private var background: Color {
        switch kind {
        case .primary: return hovering ? SettingsTheme.primary.opacity(0.88) : SettingsTheme.primary
        case .outline: return hovering ? SettingsTheme.fieldHover : SettingsTheme.field
        case .ghost, .link: return hovering ? SettingsTheme.rowHover : .clear
        }
    }

    private var border: Color {
        switch kind {
        case .primary: return .clear
        case .outline: return hovering ? SettingsTheme.fieldBorder.opacity(1) : SettingsTheme.fieldBorder
        case .ghost, .link: return .clear
        }
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                if let systemImage {
                    Image(systemName: systemImage)
                        .font(.system(size: size == .sm ? 11.5 : 10.5, weight: .medium))
                }
                Text(title)
                    .font(.system(size: fontSize, weight: .medium))
                    .lineLimit(1)
            }
            .foregroundStyle(foreground)
            .padding(.horizontal, kind == .link ? 0 : horizontalPadding)
            .frame(height: height)
            .frame(maxWidth: fullWidth ? .infinity : nil)
            .background(background, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(border, lineWidth: border == .clear ? 0 : 1)
            }
            .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .opacity(isEnabled ? 1 : 0.42)
    }
}

struct T3IconButton: View {
    let systemImage: String
    let label: String
    var size: CGFloat = 28
    var iconSize: CGFloat = 11.5
    var foreground: Color = SettingsTheme.muted
    let action: () -> Void

    @State private var hovering = false
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: iconSize, weight: .semibold))
                .foregroundStyle(hovering ? SettingsTheme.foreground : foreground)
                .frame(width: size, height: size)
                .background(hovering ? SettingsTheme.rowHover : Color.clear, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .opacity(isEnabled ? 1 : 0.4)
        .help(label)
        .accessibilityLabel(label)
    }
}

struct T3Switch: View {
    @Binding var isOn: Bool
    var enabled: Bool = true

    var body: some View {
        Button {
            guard enabled else { return }
            withAnimation(.easeOut(duration: 0.14)) {
                isOn.toggle()
            }
        } label: {
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(isOn ? SettingsTheme.primary : SettingsTheme.switchOff)
                    .frame(width: 36, height: 20)
                Circle()
                    .fill(Color.white)
                    .frame(width: 16, height: 16)
                    .shadow(color: .black.opacity(0.18), radius: 1, y: 0.5)
                    .offset(x: isOn ? 18 : 2)
            }
            .frame(width: 36, height: 20)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.45)
        .accessibilityLabel(isOn ? "On" : "Off")
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

struct T3SelectOption<Value: Hashable> {
    let value: Value
    let label: String
}

struct T3Select<Value: Hashable>: View {
    let options: [T3SelectOption<Value>]
    @Binding var selection: Value
    var width: CGFloat? = nil
    var enabled: Bool = true

    @State private var hovering = false

    private var selectedLabel: String {
        options.first { $0.value == selection }?.label ?? options.first?.label ?? ""
    }

    var body: some View {
        Menu {
            ForEach(Array(options.enumerated()), id: \.offset) { _, option in
                Button {
                    selection = option.value
                } label: {
                    if option.value == selection {
                        Label(option.label, systemImage: "checkmark")
                    } else {
                        Text(option.label)
                    }
                }
            }
        } label: {
            HStack(spacing: 6) {
                Text(selectedLabel)
                    .font(.system(size: 12.5, weight: .medium))
                    .lineLimit(1)
                Spacer(minLength: 8)
                Image(systemName: "chevron.down")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(SettingsTheme.muted)
            }
            .foregroundStyle(SettingsTheme.foreground)
            .padding(.horizontal, 10)
            .frame(height: 28)
            .frame(width: width, alignment: .leading)
            .background(hovering ? SettingsTheme.fieldHover : SettingsTheme.field, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(SettingsTheme.fieldBorder, lineWidth: 1)
            }
            .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize(horizontal: true, vertical: false)
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.45)
        .onHover { hovering = $0 }
    }
}

struct T3Slider: View {
    @Binding var value: Double
    let range: ClosedRange<Double>
    var step: Double = 1
    var width: CGFloat = 200

    var body: some View {
        HStack(spacing: 10) {
            Slider(
                value: Binding(
                    get: { value },
                    set: { raw in
                        let rounded = (raw / step).rounded() * step
                        value = min(range.upperBound, max(range.lowerBound, rounded))
                    }
                ),
                in: range
            )
            .labelsHidden()
            .controlSize(.small)
            .tint(SettingsTheme.primary)
            .frame(width: width)
            Text("\(Int(value.rounded()))%")
                .font(.system(size: 12, weight: .medium).monospacedDigit())
                .foregroundStyle(SettingsTheme.foreground)
                .frame(width: 38, alignment: .trailing)
        }
    }
}

// MARK: - Search Index

struct SettingsSearchItem: Identifiable {
    let id: String
    let page: SettingsPage
    let targetID: String
    let title: String
    let keywords: String
}

enum SettingsSearchIndex {
    static let items: [SettingsSearchItem] = [
        // General
        .init(id: "general-setup", page: .general, targetID: "general-setup", title: "Guided setup", keywords: "onboarding setup guide resume replay start walkthrough"),
        .init(id: "general-login", page: .general, targetID: "general-login", title: "Start AgentPace at login", keywords: "login item startup launch open"),
        .init(id: "general-auto-update", page: .general, targetID: "general-auto-update", title: "Check for updates automatically", keywords: "automatic update check github launch daily background update button release"),
        .init(id: "general-codex-public-signals", page: .general, targetID: "general-codex-public-signals", title: "Codex public reset signals", keywords: "codex reset public signals forecast codex-reset.com tibo banked outage community"),
        .init(id: "general-portable", page: .general, targetID: "general-portable", title: "Portable preferences", keywords: "export import json backup settings"),
        .init(id: "general-cli", page: .general, targetID: "general-cli", title: "Install agentpace CLI", keywords: "command line symlink terminal shell"),

        // Appearance
        .init(id: "appearance-color-scheme", page: .appearance, targetID: "appearance-color-scheme", title: "Color scheme", keywords: "system light dark theme appearance studio"),
        .init(id: "appearance-preview", page: .appearance, targetID: "appearance-preview", title: "Live preview", keywords: "widget preview demo data stage"),
        .init(id: "appearance-layout", page: .appearance, targetID: "appearance-layout", title: "Widget layout", keywords: "pace tick bars dual split twin rings countdown timeline compact large lock screen"),
        .init(id: "appearance-account", page: .appearance, targetID: "appearance-account", title: "Preview account", keywords: "widget account quota provider"),
        .init(id: "appearance-preview-theme", page: .appearance, targetID: "appearance-preview-theme", title: "Preview appearance", keywords: "widget light dark system"),
        .init(id: "appearance-open-widgets", page: .appearance, targetID: "appearance-open-widgets", title: "Open Widgets gallery", keywords: "export png layout gallery"),
        .init(id: "appearance-presets", page: .appearance, targetID: "appearance-presets", title: "Widget presets", keywords: "raycast openai mono minimal detailed preset"),
        .init(id: "appearance-palette", page: .appearance, targetID: "appearance-palette", title: "Palette", keywords: "color theme raycast openai mono provider brand classic"),
        .init(id: "appearance-quota", page: .appearance, targetID: "appearance-quota", title: "Quota display", keywords: "remaining used percent"),
        .init(id: "appearance-clock", page: .appearance, targetID: "appearance-clock", title: "Clock", keywords: "24-hour 12-hour time format"),
        .init(id: "appearance-pacing", page: .appearance, targetID: "appearance-pacing", title: "Weekly pacing", keywords: "7 calendar days 5 workdays schedule"),
        .init(id: "appearance-header-title", page: .appearance, targetID: "appearance-header-title", title: "Header title", keywords: "widget header provider name title"),
        .init(id: "appearance-header-subtitle", page: .appearance, targetID: "appearance-header-subtitle", title: "Header subtitle", keywords: "widget header subtitle caption"),
        .init(id: "appearance-provider-icons", page: .appearance, targetID: "appearance-provider-icons", title: "Provider icons", keywords: "logo icon header"),
        .init(id: "appearance-icon-cutout", page: .appearance, targetID: "appearance-icon-cutout", title: "Corner icon cutout", keywords: "sculpted notch icon only header"),
        .init(id: "appearance-column-headers", page: .appearance, targetID: "appearance-column-headers", title: "Column headers", keywords: "labels session weekly"),
        .init(id: "appearance-window-labels", page: .appearance, targetID: "appearance-window-labels", title: "Window labels", keywords: "5h 7d icons style"),
        .init(id: "appearance-window-durations", page: .appearance, targetID: "appearance-window-durations", title: "Window durations", keywords: "5h 7d length"),
        .init(id: "appearance-provider-names", page: .appearance, targetID: "appearance-provider-names", title: "Provider names", keywords: "multi-provider lock screen"),
        .init(id: "appearance-percentages", page: .appearance, targetID: "appearance-percentages", title: "Percentage numbers", keywords: "percent values numbers"),
        .init(id: "appearance-reset-time", page: .appearance, targetID: "appearance-reset-time", title: "Reset countdown and clock", keywords: "reset time countdown clock"),
        .init(id: "appearance-reset-format", page: .appearance, targetID: "appearance-reset-format", title: "Reset format", keywords: "countdown clock reset style"),
        .init(id: "appearance-pace-labels", page: .appearance, targetID: "appearance-pace-labels", title: "Pace labels", keywords: "pace status label under over"),
        .init(id: "appearance-forecast-text", page: .appearance, targetID: "appearance-forecast-text", title: "Forecast text", keywords: "forecast projection under bars"),
        .init(id: "appearance-pace-tick", page: .appearance, targetID: "appearance-pace-tick", title: "Pace tick", keywords: "even pace target marker bars rings"),
        .init(id: "appearance-day-dividers", page: .appearance, targetID: "appearance-day-dividers", title: "Day dividers", keywords: "workday ticks weekly bars"),
        .init(id: "appearance-deficit-hatching", page: .appearance, targetID: "appearance-deficit-hatching", title: "Deficit hatching", keywords: "behind pace gap hatch"),
        .init(id: "appearance-warning-markers", page: .appearance, targetID: "appearance-warning-markers", title: "Warning markers", keywords: "threshold markers alerts"),

        // Menu Bar
        .init(id: "menu-bar-preview", page: .menuBar, targetID: "menu-bar-preview", title: "Menu bar preview", keywords: "dark light appearance sample"),
        .init(id: "menu-bar-popover-preview", page: .menuBar, targetID: "menu-bar-popover-preview", title: "Interactive preview", keywords: "open popover test menu bar appearance"),
        .init(id: "menu-bar-enabled", page: .menuBar, targetID: "menu-bar-enabled", title: "Show AgentPace in the menu bar", keywords: "enable visible status item"),
        .init(id: "menu-bar-style", page: .menuBar, targetID: "menu-bar-style", title: "Menu bar style", keywords: "stacked compact pace dots per provider icon app icon all accounts"),
        .init(id: "menu-bar-icon", page: .menuBar, targetID: "menu-bar-icon", title: "Menu bar icon", keywords: "pace bars gauge clock pulse signal"),
        .init(id: "menu-bar-pace-indicator-mode", page: .menuBar, targetID: "menu-bar-pace-indicator-mode", title: "Per-provider indicator", keywords: "single dot session weekly mini pace bars traffic light menu bar"),
        .init(id: "menu-bar-pace-accounts", page: .menuBar, targetID: "menu-bar-pace-accounts", title: "Displayed accounts", keywords: "pace dots select reorder providers accounts menu bar multi"),
        .init(id: "menu-bar-pinned-account", page: .menuBar, targetID: "menu-bar-pinned-account", title: "Pinned account", keywords: "menu bar account selected"),
        .init(id: "menu-bar-pace-delta", page: .menuBar, targetID: "menu-bar-pace-delta", title: "Show pace delta", keywords: "reserve deficit percentage indicator"),
        .init(id: "menu-bar-color-pace", page: .menuBar, targetID: "menu-bar-color-pace", title: "Color pace indicator", keywords: "green red pace bar"),
        .init(id: "menu-bar-pace-sign", page: .menuBar, targetID: "menu-bar-pace-sign", title: "Pace sign convention", keywords: "reserve positive deficit plus minus"),
        .init(id: "menu-bar-pace-summary", page: .menuBar, targetID: "menu-bar-pace-summary", title: "Show pace summary bar", keywords: "over pace banner next reset popover header hide"),
        .init(id: "menu-bar-account-labels", page: .menuBar, targetID: "menu-bar-account-labels", title: "Account subnames", keywords: "primary work duplicate badge icon label popover"),
        .init(id: "menu-bar-refresh", page: .menuBar, targetID: "menu-bar-refresh", title: "Refresh when opened", keywords: "menu bar popover automatic refresh"),

        // Alerts
        .init(id: "alerts-enabled", page: .alerts, targetID: "alerts-enabled", title: "Enable alerts", keywords: "notifications master toggle"),
        .init(id: "alerts-pace", page: .alerts, targetID: "alerts-pace", title: "Over pace", keywords: "pace warnings burning faster"),
        .init(id: "alerts-reset", page: .alerts, targetID: "alerts-reset", title: "Quota resets", keywords: "reset notifications"),
        .init(id: "alerts-depleted", page: .alerts, targetID: "alerts-depleted", title: "Quota depleted and restored", keywords: "depleted restored quota available"),
        .init(id: "alerts-thresholds-enabled", page: .alerts, targetID: "alerts-thresholds-enabled", title: "Warning and critical thresholds", keywords: "threshold notifications"),
        .init(id: "alerts-sound", page: .alerts, targetID: "alerts-sound", title: "Play sound", keywords: "notification sound audio"),
        .init(id: "alerts-session-warning", page: .alerts, targetID: "alerts-session-warning", title: "Session warning threshold", keywords: "5h warning remaining quota percent"),
        .init(id: "alerts-session-critical", page: .alerts, targetID: "alerts-session-critical", title: "Session critical threshold", keywords: "5h critical remaining quota percent"),
        .init(id: "alerts-weekly-warning", page: .alerts, targetID: "alerts-weekly-warning", title: "Weekly warning threshold", keywords: "7d warning remaining quota percent"),
        .init(id: "alerts-weekly-critical", page: .alerts, targetID: "alerts-weekly-critical", title: "Weekly critical threshold", keywords: "7d critical remaining quota percent"),
        .init(id: "alerts-preview", page: .alerts, targetID: "alerts-preview", title: "Preview notification", keywords: "test notification bell sound"),
        .init(id: "alerts-provider-overrides", page: .alerts, targetID: "alerts-provider-overrides", title: "Provider overrides", keywords: "per provider threshold alerts custom off"),

        // Sync
        .init(id: "sync-refresh", page: .sync, targetID: "sync-refresh", title: "Refresh interval", keywords: "polling frequency minutes launch agent auto sync"),
        .init(id: "sync-low-power", page: .sync, targetID: "sync-low-power", title: "Low Power Mode throttle", keywords: "battery background sync 30 minutes"),
        .init(id: "sync-launchagent", page: .sync, targetID: "sync-launchagent", title: "Background Auto-Sync LaunchAgent", keywords: "install disable daemon widgets closed"),
        .init(id: "sync-copy-snapshot", page: .sync, targetID: "sync-copy-snapshot", title: "Copy Snapshot JSON for iPhone", keywords: "snapshot json iphone clipboard copy"),

        // Security
        .init(id: "security-credential-free", page: .security, targetID: "security-credential-free", title: "Credential-free mode", keywords: "privacy keychain credentials logs caches"),
        .init(id: "security-claude-oauth", page: .security, targetID: "security-claude-oauth", title: "Direct Claude OAuth", keywords: "claude keychain credential file"),
        .init(id: "security-authorize-claude", page: .security, targetID: "security-authorize-claude", title: "Authorize Claude Keychain Access", keywords: "claude keychain authorize"),
        .init(id: "security-details", page: .security, targetID: "security-details", title: "Security protections", keywords: "browser cookies sandbox hardened runtime third-party snapshot permissions"),

        // About
        .init(id: "about-version", page: .about, targetID: "about-version", title: "Version and updates", keywords: "check for updates release available download"),
        .init(id: "about-update-channel", page: .about, targetID: "about-update-channel", title: "Update channel", keywords: "stable beta release track"),
        .init(id: "about-update-available", page: .about, targetID: "about-update-available", title: "Update ready to download", keywords: "release notes download update available"),
        .init(id: "about-github", page: .about, targetID: "about-github", title: "GitHub Repository", keywords: "source code links"),
        .init(id: "about-website", page: .about, targetID: "about-website", title: "Website & Documentation", keywords: "docs help website"),
        .init(id: "about-security", page: .about, targetID: "about-security", title: "Security Architecture", keywords: "security md"),
        .init(id: "about-sponsor", page: .about, targetID: "about-sponsor", title: "Sponsor on GitHub", keywords: "support donate"),
        .init(id: "about-acknowledgements", page: .about, targetID: "about-acknowledgements", title: "Acknowledgements", keywords: "codexbar steipete credits inspiration"),
    ]

    static func search(_ query: String) -> [SettingsSearchItem] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !trimmed.isEmpty else { return [] }
        let tokens = trimmed.split(whereSeparator: \.isWhitespace).map(String.init)
        let scored: [(Int, Int, SettingsSearchItem)] = items.enumerated().compactMap { index, item in
            let title = item.title.lowercased()
            let haystack = title + " " + item.page.title.lowercased() + " " + item.keywords.lowercased()
            guard tokens.allSatisfy({ haystack.contains($0) }) else { return nil }
            let score: Int
            if title == trimmed {
                score = 0
            } else if title.hasPrefix(trimmed) {
                score = 1
            } else if tokens.allSatisfy({ title.contains($0) }) {
                score = 2
            } else {
                score = 3
            }
            return (score, index, item)
        }
        return scored.sorted { lhs, rhs in
            lhs.0 == rhs.0 ? lhs.1 < rhs.1 : lhs.0 < rhs.0
        }.map(\.2)
    }
}
