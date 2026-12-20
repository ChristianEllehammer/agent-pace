import SwiftUI
import AppKit

struct ProviderDetailPane: View {
    @ObservedObject var model: StudioViewModel
    let provider: TrackedProvider
    @State private var showGuide = false
    @State private var manage = false
    @State private var connectionAccount: ProviderAccount?

    private var accounts: [ProviderAccount] { model.accounts(for: provider) }
    private var account: ProviderAccount {
        accounts.first { $0.id == model.detailAccountID } ?? accounts.first ?? .defaultAccount(for: provider)
    }
    private var quota: ProviderQuota? { model.studioSnapshot.quota(forAccountID: account.id) }
    private var result: ProviderFetchResult? { model.result(for: provider,accountID: account.id) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                StudioHeader(model: model,title: "Providers")
                tabs
                identity.padding(.vertical, 16)
                VStack(alignment: .leading,spacing: 15) {
                    if provider.isCustom {
                        SettingsCard("Drop-in JSON") {
                            Text("Custom providers are discovered automatically from any valid `<id>.json` file in `~/.config/agentpace/providers`. Add optional `name`, `accent` (`#RRGGBB`), `statusPageURL`, or `dashboardURL` fields to customize how this provider appears.")
                                .font(.caption)
                                .foregroundStyle(StudioTheme.sub)
                                .fixedSize(horizontal: false, vertical: true)
                            LabeledContent("File") {
                                Text(account.dropInPath)
                                    .font(.system(size: 11, design: .monospaced))
                                    .textSelection(.enabled)
                            }
                        }
                    }
                    if manage {
                        ProviderAccountManagementCard(model: model,provider: provider) { account in
                            model.detailAccountID = account.id
                            connectionAccount = account
                        }
                    }
                    if let quota {
                        HStack(spacing: 14) {
                            QuotaCard(model: model,quota: quota,weekly: false,detail: true)
                            QuotaCard(model: model,quota: quota,weekly: true,detail: true)
                        }
                    } else {
                        HStack {
                            Image(systemName: "tray").font(.title2)
                            Text("No snapshot yet").studioHeading(18)
                            Spacer()
                            Button("Manage accounts") { manage.toggle() }.buttonStyle(StudioButton())
                        }.padding(18).studioPanel()
                    }
                    if showGuide || quota == nil {
                        ProviderSetupCard(model: model,provider: provider,account: account,result: result) {
                            connectionAccount = account
                        }
                    }
                    HStack(alignment: .top,spacing: 15) {
                        connection
                        VStack(spacing: 15) {
                            SettingsCard("Provider alerts") {
                                ProviderOverride(model: model,provider: provider)
                                Button {
                                    model.labAccountID = account.id
                                    model.pacingReturn = .provider(provider)
                                    model.selection = .pacing
                                } label: { Label("Open in Pacing",systemImage: "chart.xyaxis.line") }
                                    .buttonStyle(StudioButton()).disabled(quota == nil || !model.displaySettings.isProviderEnabled(provider))
                            }
                            SettingsCard("Account") {
                                Button(manage ? "Hide accounts" : "Manage accounts") { manage.toggle() }.buttonStyle(.link)
                                Button(model.menuBarPrefs.selectedAccountID == account.id ? "Pinned in menu bar" : "Pin in menu bar") {
                                    model.pin(account)
                                }.buttonStyle(.link).disabled(model.menuBarPrefs.selectedAccountID == account.id)
                                if provider.usesInAppConnection {
                                    Button(provider.connectionStyle == .openRouterSignIn ? "Connect or manage key…" : "Edit usage…") {
                                        connectionAccount = account
                                    }.buttonStyle(.link)
                                }
                                if let url = provider.statusPageURL { Link("Status page ↗",destination: url) }
                            }
                        }.frame(maxWidth: 350)
                    }
                }
            }.studioPage()
        }
        .sheet(item: $connectionAccount) { account in
            ProviderConnectionSheet(model: model, provider: provider, account: account)
        }
        .onChange(of: provider) { _,_ in showGuide = false; manage = false; connectionAccount = nil }
    }

    private var orderedProviders: [TrackedProvider] {
        let order = TrackedProvider.topUsedProviders
        return model.allProviders.sorted { lhs, rhs in
            let l = order.firstIndex(of: lhs) ?? Int.max
            let r = order.firstIndex(of: rhs) ?? Int.max
            return l == r ? lhs.displayName.localizedCaseInsensitiveCompare(rhs.displayName) == .orderedAscending : l < r
        }
    }

    private var tabs: some View {
        FlowLayout(spacing: 4) {
            ForEach(orderedProviders) { p in
                Button { model.openAccount(model.studioSnapshot.quota(for: p)?.id ?? p.id,provider: p) } label: {
                    HStack(spacing: 6) {
                        ProviderIconView(provider: p,size: 17)
                        Text(p.displayName).font(.system(size: 12,weight: .medium)).lineLimit(1)
                    }.foregroundStyle(p == provider ? StudioTheme.ink : StudioTheme.sub)
                        .padding(.horizontal, 8).frame(height: 34)
                        .background { if p == provider { Color.clear.studioPanel(radius: 8) } }
                        .contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityAddTraits(p == provider ? .isSelected : [])
            }
        }.padding(3)
    }

    private var identity: some View {
        HStack(spacing: 10) {
            ProviderIconView(provider: provider,size: 34)
            Text(provider.displayName).studioHeading(23)
            if accounts.count > 1 {
                Picker("Account",selection: Binding(get: { account.id },set: { model.detailAccountID = $0 })) {
                    ForEach(accounts) { a in Text(a.isDefault ? "Primary" : a.displayName).tag(a.id) }
                }.labelsHidden().frame(maxWidth: 148)
            }
            Spacer(minLength: 0)
            if !provider.isCustom {
                Button {
                    let before = Set(accounts.map(\.id))
                    model.addAccount(for: provider)
                    manage = true
                    if provider.usesInAppConnection,
                       let added = model.accounts(for: provider).first(where: { !before.contains($0.id) }) {
                        connectionAccount = added
                    }
                } label: { Label("Add account",systemImage: "plus") }
                    .disabled(accounts.count >= ProviderAccountStore.maxAccountsPerProvider)
            }
            if let url = provider.usageDashboardURL {
                Button { NSWorkspace.shared.open(url) } label: {
                    HStack(spacing: 5) {
                        Text("Usage dashboard")
                        Image(systemName: "arrow.up.right")
                    }
                }
            }
            if quota != nil { Button(showGuide ? "Hide guide" : "Setup guide") { showGuide.toggle() } }
        }.buttonStyle(StudioButton()).lineLimit(1)
    }

    private var connection: some View {
        SettingsCard("Connection") {
            if let quota,model.isCached(quota) {
                Label("Showing a saved reading",systemImage: "clock").foregroundStyle(StudioTheme.sub)
            }
            LabeledContent("Source",value: result?.source.rawValue ?? (quota == nil ? "Not checked" : "Saved snapshot"))
            StudioRule()
            LabeledContent("Response time",value: result.map { $0.source.isStandalone ? "\(Int($0.elapsedMs)) ms" : "--" } ?? "--")
            StudioRule()
            LabeledContent("Last check",value: model.lastCheck.flatMap { time in
                result == nil ? nil : time.formatted(date: .omitted,time: .standard)
            } ?? "--")
            StudioRule()
            HStack {
                Text("Provider accent")
                Spacer()
                let hex = model.displaySettings.customAccentHex[provider.id] ?? provider.defaultAccentHex
                Menu {
                    ForEach(["#4F5EF7","#D97757","#4185F4","#10B981","#8B5CF6","#14B8A6","#F59E0B","#EC4899"],id: \.self) { color in
                        Button(color) {
                            model.displaySettings.customAccentHex[provider.id] = color
                            model.applyDisplaySettings()
                        }
                    }
                    Divider()
                    Button("Reset") {
                        model.displaySettings.customAccentHex.removeValue(forKey: provider.id)
                        model.applyDisplaySettings()
                    }
                } label: {
                    HStack {
                        RoundedRectangle(cornerRadius: 4).fill(provider.resolvedAccentColor(settings: model.displaySettings)).frame(width: 14,height: 14)
                        Text(hex).monospaced()
                    }
                }.menuStyle(.borderlessButton).fixedSize().help("Used by the Provider brand palette")
            }
            StudioRule()
            Toggle("Show in widgets and Overview",isOn: Binding(
                get: { model.displaySettings.isProviderEnabled(provider) },
                set: { model.displaySettings.setProvider(provider,enabled: $0); model.applyDisplaySettings() }
            ))
            if provider == .claude {
                Toggle("Direct Claude OAuth lookup",isOn: Binding(
                    get: { model.allowClaudeKeychainOAuth },
                    set: { model.allowClaudeKeychainOAuth = $0; model.updateFetchPreferences() }
                )).disabled(!model.fetchPreferences.credentialUseAllowed)
                if model.disableKeychainAccess {
                    Button("Credential-free mode · Sync & Security") { model.selection = .security }.buttonStyle(.link)
                }
            }
        }.toggleStyle(StudioSwitchToggleStyle())
    }
}

// MARK: - Alerts

private struct Thresholds: View {
    @Binding var values: QuotaWarningThresholds

    private func slider(_ label: String, _ key: WritableKeyPath<QuotaWarningThresholds,Int>,
                        range: ClosedRange<Double>) -> some View {
        PercentSlider(title: label, value: Binding(
            get: { min(range.upperBound,max(range.lowerBound,Double(values[keyPath: key]))) },
            set: { values[keyPath: key] = Int($0) }
        ), range: range)
    }

    var body: some View {
        Text("Session · 5h").fontWeight(.semibold)
        slider("Warning",\.sessionWarning,range: Double(min(98,max(2,values.sessionCritical+1)))...99)
        slider("Critical",\.sessionCritical,range: 1...Double(max(2,min(98,values.sessionWarning-1))))
        StudioRule()
        Text("Weekly · 7d").fontWeight(.semibold)
        slider("Warning",\.weeklyWarning,range: Double(min(98,max(2,values.weeklyCritical+1)))...99)
        slider("Critical",\.weeklyCritical,range: 1...Double(max(2,min(98,values.weeklyWarning-1))))
    }
}

private struct ProviderOverride: View {
    @ObservedObject var model: StudioViewModel
    let provider: TrackedProvider
    var showName = false

    private var override: Binding<ProviderWarningOverride> {
        Binding(get: {
            model.displaySettings.providerWarningOverrides[provider.id] ?? ProviderWarningOverride(thresholds: model.displaySettings.warningThresholds)
        },set: {
            model.displaySettings.providerWarningOverrides[provider.id] = $0
            model.applyDisplaySettings()
        })
    }

    var body: some View {
        HStack {
            if showName {
                ProviderIconView(provider: provider,size: 21)
                Text(provider.displayName).fontWeight(.medium)
            } else { Text("Threshold alerts") }
            Spacer()
            Picker("Thresholds for \(provider.displayName)",selection: override.mode) {
                Text("Use defaults").tag(ProviderWarningOverrideMode.global)
                Text("Custom").tag(ProviderWarningOverrideMode.custom)
                Text("Off").tag(ProviderWarningOverrideMode.off)
            }.labelsHidden().frame(width: 128)
        }
        if override.wrappedValue.mode == .custom {
            Thresholds(values: override.thresholds)
        }
    }
}

struct NotificationsSettingsPane: View {
    @ObservedObject var model: StudioViewModel
    @State private var previous: NotificationPreferences?
    private var enabled: Bool {
        let p = model.notificationPrefs
        return p.thresholdWarnings || p.paceWarnings || p.resetNotifications || p.quotaDepletedAndRestored
    }

    private var master: Binding<Bool> {
        Binding(get: { enabled },set: { on in
            var p = model.notificationPrefs
            if on {
                let restore = previous ?? NotificationPreferences()
                p.thresholdWarnings = restore.thresholdWarnings
                p.paceWarnings = restore.paceWarnings
                p.resetNotifications = restore.resetNotifications
                p.quotaDepletedAndRestored = restore.quotaDepletedAndRestored
            } else {
                previous = p
                p.thresholdWarnings = false
                p.paceWarnings = false
                p.resetNotifications = false
                p.quotaDepletedAndRestored = false
            }
            model.notificationPrefs = p
        })
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading,spacing: 0) {
                StudioHeader(model: model,title: "Alerts", onBack: { model.returnToSettings() })
                HStack(alignment: .top,spacing: 16) {
                    VStack(spacing: 15) {
                        SettingsCard("Notifications") {
                            Toggle("Enable alerts",isOn: master)
                            StudioRule()
                            Toggle("Over pace",isOn: $model.notificationPrefs.paceWarnings)
                            Toggle("Quota resets",isOn: $model.notificationPrefs.resetNotifications)
                            Toggle("Quota depleted and restored",isOn: $model.notificationPrefs.quotaDepletedAndRestored)
                            Toggle("Warning and critical thresholds",isOn: $model.notificationPrefs.thresholdWarnings)
                            Toggle("Play sound",isOn: $model.notificationPrefs.playSound)
                        }.toggleStyle(StudioSwitchToggleStyle())
                        SettingsCard("Default thresholds") {
                            Text("Notify when remaining quota falls below these levels.").font(.caption).foregroundStyle(StudioTheme.sub)
                            Thresholds(values: model.displayBinding(\.warningThresholds))
                        }
                    }
                    VStack(alignment: .leading,spacing: 15) {
                        SettingsCard("Provider overrides") {
                            Text("Overrides apply to threshold alerts for every account with that provider.")
                                .font(.caption).foregroundStyle(StudioTheme.sub)
                            ForEach(model.allProviders) { provider in
                                StudioRule()
                                ProviderOverride(model: model,provider: provider,showName: true)
                            }
                        }
                        Button {
                            QuotaNotificationManager.shared.sendTestNotification(playSound: model.notificationPrefs.playSound)
                            model.showToast("Sent test notification")
                        } label: { Label("Preview notification",systemImage: "bell.badge") }.buttonStyle(StudioButton())
                    }
                }
            }.studioPage()
        }
        .onChange(of: model.notificationPrefs) { _,_ in model.saveNotificationPrefs() }
    }
}

// MARK: - Widgets

extension StudioViewModel {
    var widgetQuota: ProviderQuota? {
        let list = activeSnapshot.orderedProviders
        return list.first { $0.id == widgetAccountID } ?? list.first
    }
    var inspectorQuota: ProviderQuota? {
        inspectedWidget?.isAllProviders == true ? activeSnapshot.orderedProviders.first : widgetQuota
    }
}

struct QuotaPicker: View {
    let quotas: [ProviderQuota]
    @Binding var selectedID: String
    var maxWidth: CGFloat = 222
    var body: some View {
        if let first = quotas.first {
            Picker("Account",selection: Binding(get: {
                quotas.contains { $0.id == selectedID } ? selectedID : first.id
            },set: { selectedID = $0 })) {
                ForEach(quotas) { q in Text(q.displayTitle).tag(q.id) }
            }.labelsHidden().frame(maxWidth: maxWidth)
        } else {
            Text("No snapshot yet").foregroundStyle(StudioTheme.muted)
        }
    }
}

private struct WidgetTheme: View {
    @ObservedObject var model: StudioViewModel
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        Segments(second: Binding(get: { (model.appearance.scheme ?? scheme) == .dark },
                                 set: { model.appearance = $0 ? .dark : .light }),
                 firstTitle: "Light",secondTitle: "Dark")
        .frame(width: 128)
        .contextMenu { Button("Follow system") { model.appearance = .system } }
    }
}

private struct WidgetPreview: View {
    let kind: ShowcaseWidgetKind
    let snapshot: PaceSnapshot
    let quota: ProviderQuota?
    let now: Date
    let scheme: ColorScheme

    var body: some View {
        WidgetKindRouter(kind: kind,snapshot: snapshot,quota: quota,now: now)
            .foregroundStyle(Color.primary)
            .frame(width: kind.widgetSize.width,height: kind.widgetSize.height)
            .background(scheme == .dark ? Color(white: 0.095) : .white)
            .clipShape(RoundedRectangle(cornerRadius: WidgetLayout.outerRadius,style: .continuous))
            .environment(\.colorScheme,scheme)
    }
}

private struct WidgetStage: View {
    @ObservedObject var model: StudioViewModel
    let kind: ShowcaseWidgetKind
    var compact = false
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let snapshot = model.activeSnapshot
        let quota = snapshot.orderedProviders.first(where: { $0.id == model.widgetAccountID }) ?? snapshot.orderedProviders.first
        GeometryReader { geo in
            let size = kind.widgetSize
            let factor = max(0.1, min((geo.size.width-32)/size.width,(geo.size.height-36)/size.height,1.65))
            ZStack {
                StudioLandscape(backdrop: model.backdrop)
                Button {
                    model.inspectedWidget = kind
                } label: {
                    WidgetPreview(kind: kind,snapshot: snapshot,quota: quota,now: model.clockNow,scheme: model.appearance.scheme ?? scheme)
                        .scaleEffect(factor)
                        .frame(width: size.width * factor,height: size.height * factor)
                        .shadow(color: .black.opacity(0.23),radius: 14,y: 8)
                }.buttonStyle(.plain).accessibilityLabel("Inspect \(kind.title)")
            }
        }
        .frame(height: compact ? 232 : 405)
        .clipShape(RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(StudioTheme.cardBorder))
    }
}

struct WidgetsGalleryPane: View {
    @ObservedObject var model: StudioViewModel
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        ScrollView {
            VStack(alignment: .leading,spacing: 0) {
                StudioHeader(model: model,title: "Widgets")
                HStack(alignment: .top,spacing: 16) {
                    layouts
                    VStack(alignment: .leading,spacing: 14) {
                        HStack {
                            if model.widgetKind.isAllProviders {
                                let count = min(3,model.activeSnapshot.orderedProviders.count)
                                Text(count == 3 ? "Three primary accounts" : "\(count) of 3 accounts")
                                    .fontWeight(.medium)
                            } else {
                                QuotaPicker(quotas: model.activeSnapshot.orderedProviders,selectedID: $model.widgetAccountID)
                            }
                            Spacer()
                            WidgetTheme(model: model)
                        }
                        WidgetStage(model: model,kind: model.widgetKind)
                        backdrops
                        HStack {
                            Picker("Data",selection: $model.dataMode) {
                                ForEach(DataPreviewMode.allCases) { mode in
                                    Text(mode == .live ? "Live" : "Demo · \(mode.rawValue)").tag(mode)
                                }
                            }.frame(width: 190)
                            Spacer()
                            Button(action: export) { Label("Export @2x PNG",systemImage: "square.and.arrow.up") }
                                .buttonStyle(StudioButton())
                        }
                        Text("Click the preview to inspect both appearances. To add a widget, choose Edit Widgets on your desktop and search for AgentPace.")
                            .foregroundStyle(StudioTheme.muted).font(.caption).fixedSize(horizontal: false,vertical: true)
                    }
                }
            }.studioPage()
        }
    }

    private var layouts: some View {
        VStack(spacing: 13) {
            VStack(spacing: 2) {
                ForEach(ShowcaseWidgetKind.allCases) { kind in
                    let selected = kind == model.widgetKind
                    Button { model.widgetKind = kind } label: {
                        HStack(spacing: 10) {
                            Image(systemName: kind.symbol).font(.system(size: 17)).frame(width: 23)
                            VStack(alignment: .leading,spacing: 3) {
                                Text(kind.title).font(.system(size: 12,weight: .semibold))
                                    .lineLimit(1).minimumScaleFactor(0.82)
                                Text(kind.sizeLabel).font(.system(size: 11)).foregroundStyle(StudioTheme.muted)
                            }
                            Spacer(minLength: 0)
                        }
                        .foregroundStyle(selected ? StudioTheme.accent : StudioTheme.ink)
                        .padding(.horizontal,9).frame(height: 58)
                        .background(selected ? StudioTheme.selection : .clear,in: RoundedRectangle(cornerRadius: 8))
                        .contentShape(Rectangle())
                    }.buttonStyle(.plain).accessibilityAddTraits(selected ? .isSelected : [])
                }
            }.padding(7).studioPanel()
            Button {
                model.settingsSection = .widgets
                model.selection = .customize
            } label: {
                Label("Customize widgets",systemImage: "slider.horizontal.3").frame(maxWidth: .infinity)
            }.buttonStyle(StudioButton())
        }.frame(width: 214)
    }

    private var backdrops: some View {
        HStack(spacing: 10) {
            ForEach(StageBackdrop.allCases) { scene in
                Button { model.backdrop = scene } label: {
                    HStack(spacing: 6) {
                        StudioLandscape(backdrop: scene).frame(width: 27,height: 21).clipShape(RoundedRectangle(cornerRadius: 5))
                            .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(model.backdrop == scene ? StudioTheme.accent : .clear,lineWidth: 2).padding(-3))
                        Text(scene.rawValue).font(.system(size: 11.5))
                    }.padding(4)
                }.buttonStyle(.plain).accessibilityAddTraits(model.backdrop == scene ? .isSelected : [])
            }
        }
    }

    private func export() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.png]
        panel.nameFieldStringValue = "AgentPace \(model.widgetKind.title)@2x.png"
        guard panel.runModal() == .OK,let url = panel.url else { return }
        let widget = WidgetPreview(kind: model.widgetKind,snapshot: model.activeSnapshot,quota: model.widgetQuota,
                                   now: model.clockNow,scheme: model.appearance.scheme ?? scheme)
        let renderer = ImageRenderer(content: widget)
        renderer.scale = 2
        guard let image = renderer.cgImage, let data = NSBitmapImageRep(cgImage: image).representation(using: .png,properties: [:])
        else { model.showToast("Unable to render widget"); return }
        do {
            try data.write(to: url,options: .atomic)
            model.showToast("Saved \(url.lastPathComponent)")
        } catch { model.showToast(error.localizedDescription) }
    }
}

// MARK: - Settings

private enum WidgetPreset: String, CaseIterable, Identifiable {
    case raycast = "Raycast"
    case openAIMono = "OpenAI Mono"
    case minimal = "Minimal"
    case detailed = "Detailed"

    var id: String { rawValue }

    var settings: WidgetDisplaySettings {
        switch self {
        case .raycast: .raycastPreset
        case .openAIMono: .openAIMonoPreset
        case .minimal: .minimalPreset
        case .detailed: .detailedPreset
        }
    }

    var summary: String {
        switch self {
        case .raycast: return "Clean bars, neutral numerals"
        case .openAIMono: return "Monochrome ink and tracks"
        case .minimal: return "Provider names and 5H / 7D"
        case .detailed: return "Every label, forecast, and marker"
        }
    }

    var symbol: String {
        switch self {
        case .raycast: return "command"
        case .openAIMono: return "circle.lefthalf.filled"
        case .minimal: return "minus"
        case .detailed: return "list.bullet"
        }
    }
}

private struct PresetChoiceTile: View {
    let preset: WidgetPreset
    let selected: Bool
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Image(systemName: preset.symbol)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(selected ? StudioTheme.accent : StudioTheme.sub)
                    Text(preset.rawValue)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(StudioTheme.ink)
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                    Spacer(minLength: 0)
                    if selected {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(StudioTheme.accent)
                    }
                }
                Text(preset.summary)
                    .font(.system(size: 10.5))
                    .foregroundStyle(StudioTheme.muted)
                    .multilineTextAlignment(.leading)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 9)
            .frame(maxWidth: .infinity, minHeight: 58, alignment: .topLeading)
            .background(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(selected ? StudioTheme.selection : (hovering ? StudioTheme.softFill : Color.clear))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .strokeBorder(selected ? StudioTheme.selectionBorder : StudioTheme.cardBorder, lineWidth: selected ? 1.3 : 0.75)
            )
            .contentShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

struct CustomizePane: View {
    @ObservedObject var model: StudioViewModel

    private var activePreset: WidgetPreset? {
        let current = model.displaySettings
        return WidgetPreset.allCases.first { current == current.applyingPreset($0.settings) }
    }

    private var iconOnlyHeader: Bool {
        let s = model.displaySettings
        return s.showProviderIcons && !s.showHeaderTitle && !s.showHeaderSubtitle
    }

    private var settingsSubtitle: String {
        switch model.settingsSection {
        case .widgets: return "Customize widget appearance. Changes preview live and save automatically."
        case .app: return "Manage the app, menu bar, alerts, and local data."
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            StudioHeader(model: model, title: "Settings", subtitle: settingsSubtitle)
            Picker("Settings section", selection: $model.settingsSection) {
                ForEach(SettingsSection.allCases) { section in
                    Text(section.rawValue).tag(section)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(width: 240)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.bottom, 14)
            switch model.settingsSection {
            case .widgets:
                widgetSettings
            case .app:
                appSettings
            }
        }
        .studioPage()
    }

    // MARK: Widget settings

    private var widgetSettings: some View {
        HStack(alignment: .top, spacing: 16) {
            ScrollView {
                VStack(spacing: 15) {
                    presetsCard
                    formatCard
                    headerCard
                    labelsCard
                    markersCard
                }
                .padding(.bottom, 8)
                .padding(.trailing, 2)
            }
            .scrollBounceBehavior(.basedOnSize)

            livePreview
                .frame(width: 360)
                .frame(maxHeight: .infinity, alignment: .top)
        }
    }

    private var presetsCard: some View {
        SettingsCard {
            HStack(spacing: 6) {
                Text("Presets").studioHeading(13)
                if activePreset == nil {
                    StudioPill(text: "Custom", color: StudioTheme.accent)
                }
                Spacer()
            }
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)], spacing: 8) {
                ForEach(WidgetPreset.allCases) { preset in
                    PresetChoiceTile(preset: preset, selected: activePreset == preset) {
                        applyPreset(preset)
                    }
                }
            }
            Text("Presets reset text and detail options. Provider visibility, accents, clock, and pacing are kept.")
                .font(.system(size: 10.5))
                .foregroundStyle(StudioTheme.muted)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var formatCard: some View {
        SettingsCard("Format") {
            pickerRow("Palette", selection: model.displayBinding(\.colorTheme)) {
                ForEach(PaceColorTheme.allCases) { theme in
                    Text(theme.rawValue).tag(theme)
                }
            }
            StudioRule()
            HStack(spacing: 10) {
                Text("Quota")
                Spacer(minLength: 8)
                Segments(second: model.displayBinding(\.showUsedPercent), firstTitle: "Remaining", secondTitle: "Used")
                    .frame(width: 176)
            }
            HStack(spacing: 10) {
                Text("Clock")
                Spacer(minLength: 8)
                Segments(second: Binding(get: { !model.displaySettings.use24HourClock }, set: {
                    model.displayBinding(\.use24HourClock).wrappedValue = !$0
                }), firstTitle: "24-hour", secondTitle: "12-hour")
                    .frame(width: 176)
            }
            StudioRule()
            pickerRow("Weekly pacing", selection: model.displayBinding(\.paceSchedule)) {
                ForEach(PaceScheduleMode.allCases) { mode in
                    Text(mode == .calendar7 ? "7 calendar days" : "5 workdays").tag(mode)
                }
            }
        }
        .font(.system(size: 12.5))
        .foregroundStyle(StudioTheme.ink)
    }

    private var headerCard: some View {
        SettingsCard("Header & icons") {
            toggleRow("Header title", \.showHeaderTitle)
            toggleRow("Header subtitle", \.showHeaderSubtitle)
            toggleRow("Provider icons", \.showProviderIcons)
            toggleRow(
                "Corner icon cutout",
                \.useSculptedIconNotch,
                note: iconOnlyHeader
                    ? "Merges both windows into a single notched tile."
                    : "Available with an icon-only header: Provider icons on, title and subtitle off.",
                enabled: iconOnlyHeader
            )
        }
    }

    private var labelsCard: some View {
        SettingsCard("Labels & numbers") {
            toggleRow("Column headers", \.showColumnHeaders)
            dependentPickerRow("Window labels", selection: model.displayBinding(\.windowLabelStyle), enabled: model.displaySettings.showColumnHeaders) {
                ForEach(WindowLabelStyle.allCases) { style in
                    Text(style.displayLabel).tag(style)
                }
            }
            toggleRow("Window durations", \.showWindowDurations)
            toggleRow("Provider names", \.showProviderNames, note: "Used by multi-provider and Lock Screen widgets.")
            toggleRow("Percentage numbers", \.showPercentageText)
            StudioRule()
            toggleRow("Reset countdown and clock", \.showResetTime)
            dependentPickerRow("Reset format", selection: model.displayBinding(\.resetTimeStyle), enabled: model.displaySettings.showResetTime) {
                ForEach(ResetTimeStyle.allCases) { style in
                    Text(style.rawValue).tag(style)
                }
            }
            toggleRow("Pace labels", \.showPaceLabels)
            toggleRow("Forecast text", \.showForecastText, note: "Shown under the bars in Pace-Tick Bars.")
        }
    }

    private var markersCard: some View {
        SettingsCard("Bars & markers") {
            toggleRow("Pace tick", \.showPaceTick, note: "Marks the even-pace target on bars and rings.")
            toggleRow("Day dividers", \.showWorkdayTicks, note: "Adds day boundaries to weekly bars.")
            toggleRow("Deficit hatching", \.showDeficitHatch, note: "Hatches the gap when remaining quota is behind pace.")
            toggleRow("Warning markers", \.showWarningMarkers, note: "Uses warning and critical thresholds from Alerts.")
        }
    }

    private func applyPreset(_ preset: WidgetPreset) {
        withAnimation(.easeOut(duration: 0.15)) {
            model.displaySettings = model.displaySettings.applyingPreset(preset.settings)
        }
        model.applyDisplaySettings()
    }

    private func toggleRow(
        _ title: String,
        _ key: WritableKeyPath<WidgetDisplaySettings, Bool>,
        note: String? = nil,
        enabled: Bool = true
    ) -> some View {
        Toggle(isOn: model.displayBinding(key)) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 12.5))
                    .foregroundStyle(StudioTheme.ink)
                if let note {
                    Text(note)
                        .font(.system(size: 10.5))
                        .foregroundStyle(StudioTheme.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .toggleStyle(StudioSwitchToggleStyle())
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.55)
    }

    private func pickerRow<Value: Hashable, Options: View>(
        _ title: String,
        selection: Binding<Value>,
        @ViewBuilder options: () -> Options
    ) -> some View {
        HStack(spacing: 8) {
            Text(title)
                .lineLimit(1)
            Spacer(minLength: 4)
            Picker(title, selection: selection, content: options)
                .labelsHidden()
                .pickerStyle(.menu)
                .frame(width: 168, alignment: .trailing)
        }
    }

    private func dependentPickerRow<Value: Hashable, Options: View>(
        _ title: String,
        selection: Binding<Value>,
        enabled: Bool,
        @ViewBuilder options: () -> Options
    ) -> some View {
        HStack(spacing: 6) {
            Image(systemName: "arrow.turn.down.right")
                .font(.system(size: 9.5, weight: .semibold))
                .foregroundStyle(StudioTheme.muted)
                .frame(width: 13)
            Text(title)
            Spacer(minLength: 8)
            Picker(title, selection: selection, content: options)
                .labelsHidden()
                .pickerStyle(.menu)
                .frame(width: 156, alignment: .trailing)
        }
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.42)
    }

    // MARK: Live preview

    private var livePreview: some View {
        let snapshot = model.activeSnapshot
        return SettingsCard {
            HStack(spacing: 8) {
                Text("Live preview").studioHeading(15)
                if model.dataMode != .live {
                    StudioPill(text: "Demo data", color: StudioTheme.accentAmber)
                }
                Spacer(minLength: 4)
                WidgetTheme(model: model)
            }
            layoutPicker
            WidgetStage(model: model, kind: model.widgetKind, compact: true)
            HStack(spacing: 8) {
                QuotaPicker(quotas: snapshot.orderedProviders, selectedID: $model.widgetAccountID, maxWidth: 188)
                Spacer(minLength: 4)
                Button {
                    model.selection = .widgets
                } label: {
                    HStack(spacing: 4) {
                        Text("Open Widgets")
                        Image(systemName: "arrow.up.right")
                    }
                }
                .buttonStyle(.link)
                .help("Open this layout in the Widgets gallery")
            }
            if model.dataMode != .live {
                HStack(spacing: 6) {
                    Text("Showing \(model.dataMode.rawValue.lowercased()) demo data.")
                        .font(.system(size: 10.5))
                        .foregroundStyle(StudioTheme.muted)
                    Spacer(minLength: 4)
                    Button("Use live data") { model.dataMode = .live }
                        .buttonStyle(.link)
                        .font(.system(size: 10.5))
                }
            }
        }
    }

    private var layoutPicker: some View {
        HStack(spacing: 10) {
            Text("Layout")
                .font(.system(size: 12.5))
                .foregroundStyle(StudioTheme.ink)
            Spacer(minLength: 8)
            Picker("Layout", selection: $model.widgetKind) {
                ForEach(ShowcaseWidgetKind.allCases) { kind in
                    Text("\(kind.title) · \(kind.sizeLabel)").tag(kind)
                }
            }
            .labelsHidden()
            .pickerStyle(.menu)
            .frame(width: 230, alignment: .trailing)
            .help("Choose the widget layout to preview")
        }
    }

    // MARK: Application settings

    private var appSettings: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 15) {
                SettingsCard("Preferences") {
                    appSettingsLink(.general, subtitle: "Startup, refresh interval, setup guide, preferences, and CLI.")
                    StudioRule()
                    appSettingsLink(.menuBar, subtitle: "Menu bar item, pinned account, and display style.")
                    StudioRule()
                    appSettingsLink(.notifications, subtitle: "Thresholds, pace warnings, and reset alerts.")
                }
                SettingsCard("Data & About") {
                    appSettingsLink(.security, subtitle: "Credentials, local data sources, and snapshot sharing.")
                    StudioRule()
                    appSettingsLink(.about, subtitle: "Version, updates, links, and credits.")
                }
            }
            .frame(maxWidth: 680, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.bottom, 8)
        }
        .scrollBounceBehavior(.basedOnSize)
    }

    private func appSettingsLink(_ page: SidebarDestination, subtitle: String) -> some View {
        Button {
            model.selection = page
        } label: {
            HStack(spacing: 12) {
                Image(systemName: page.symbol)
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(StudioTheme.accent)
                    .frame(width: 32, height: 32)
                    .background(StudioTheme.selection, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                VStack(alignment: .leading, spacing: 2) {
                    Text(page.title)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(StudioTheme.ink)
                    Text(subtitle)
                        .font(.system(size: 11.5))
                        .foregroundStyle(StudioTheme.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 12)
                Image(systemName: "chevron.right")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(StudioTheme.muted)
            }
            .padding(.vertical, 4)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
