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

    private var tabs: some View {
        FlowLayout(spacing: 4) {
            ForEach(TrackedProvider.topUsedProviders) { p in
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
                StudioHeader(model: model,title: "Alerts", onBack: { model.selection = .customize })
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
                            ForEach(TrackedProvider.allCases) { provider in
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
    var body: some View {
        if let first = quotas.first {
            Picker("Account",selection: Binding(get: {
                quotas.contains { $0.id == selectedID } ? selectedID : first.id
            },set: { selectedID = $0 })) {
                ForEach(quotas) { q in Text(q.displayTitle).tag(q.id) }
            }.labelsHidden().frame(maxWidth: 222)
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
    var small = false
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let snapshot = small ? model.studioSnapshot : model.activeSnapshot
        let quota = snapshot.orderedProviders.first(where: { $0.id == model.widgetAccountID }) ?? snapshot.orderedProviders.first
        GeometryReader { geo in
            let size = kind.widgetSize
            let factor = min((geo.size.width-32)/size.width,(geo.size.height-36)/size.height,1.65)
            ZStack {
                StudioLandscape(backdrop: model.backdrop)
                Button {
                    if small {
                        model.dataMode = .live
                        model.widgetAccountID = quota?.id ?? ""
                    }
                    model.inspectedWidget = kind
                } label: {
                    WidgetPreview(kind: kind,snapshot: snapshot,quota: quota,now: model.clockNow,scheme: model.appearance.scheme ?? scheme)
                        .shadow(color: .black.opacity(0.23),radius: 14,y: 8)
                        .scaleEffect(max(0.1,factor))
                }.buttonStyle(.plain).accessibilityLabel("Inspect \(kind.title)")
            }
        }
        .frame(height: small ? 212 : 405)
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
            Button { model.selection = .customize } label: {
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

struct CustomizePane: View {
    @ObservedObject var model: StudioViewModel
    @State private var advanced = false

    private enum Preset: String,CaseIterable {
        case minimal = "Minimal", ultra = "OpenAI Mono", detailed = "Detailed", raycast = "Raycast", custom = "Custom"
        var settings: WidgetDisplaySettings? {
            switch self {
            case .minimal: .minimalPreset
            case .ultra: .ultraZenPreset
            case .detailed: .detailedPreset
            case .raycast: .raycastPreset
            case .custom: nil
            }
        }
    }

    private var preset: Binding<Preset> {
        Binding(get: {
            let current = model.displaySettings
            return Preset.allCases.first { p in
                guard let s = p.settings else { return false }
                return current == current.applyingPreset(s)
            } ?? .custom
        },set: { p in
            if let s = p.settings {
                model.displaySettings = model.displaySettings.applyingPreset(s)
                model.applyDisplaySettings()
            } else { advanced = true }
        })
    }

    var body: some View {
        VStack(spacing: 0) {
            StudioHeader(model: model,title: "Settings")
            HStack(alignment: .top,spacing: 16) {
                ScrollView {
                    VStack(spacing: 15) {
                        settingsNavigation
                        customize
                        SettingsCard("Details") {
                            ForEach(DetailOption.allCases,id: \.self) { option in
                                Toggle(option.rawValue,isOn: model.displayBinding(option.key))
                            }
                            StudioRule()
                            DisclosureGroup("More widget options",isExpanded: $advanced) { options }
                        }.toggleStyle(StudioSwitchToggleStyle())
                    }.padding(3)
                }.scrollBounceBehavior(.basedOnSize)
                ScrollView {
                    VStack(spacing: 15) {
                        livePreview
                    }.padding(3)
                }.frame(maxWidth: 365).scrollBounceBehavior(.basedOnSize)
            }
        }.studioPage()
    }

    private var settingsNavigation: some View {
        SettingsCard("Settings") {
            ForEach(SidebarDestination.advanced) { page in
                Button { model.selection = page } label: {
                    HStack {
                        Image(systemName: page.symbol).frame(width: 18)
                        Text(page.title)
                        Spacer()
                        Image(systemName: "chevron.right").foregroundStyle(StudioTheme.muted)
                    }
                    .padding(.vertical, 3)
                    .contentShape(Rectangle())
                }.buttonStyle(.plain)
            }
        }
    }

    private var customize: some View {
        SettingsCard("Customize widgets") {
            Picker("Preset",selection: preset) {
                ForEach(Preset.allCases,id: \.self) { Text($0.rawValue).tag($0) }
            }
            StudioRule()
            Picker("Palette",selection: model.displayBinding(\.colorTheme)) {
                Text("Classic").tag(PaceColorTheme.semantic)
                Text("Monochrome").tag(PaceColorTheme.monochrome)
                Text("Provider brand").tag(PaceColorTheme.brand)
                Text("Raycast").tag(PaceColorTheme.surgical)
            }
            StudioRule()
            LabeledContent("Quota") {
                Segments(second: model.displayBinding(\.showUsedPercent),firstTitle: "Remaining",secondTitle: "Used").frame(width: 177)
            }
            LabeledContent("Clock") {
                Segments(second: Binding(get: { !model.displaySettings.use24HourClock },set: {
                    model.displayBinding(\.use24HourClock).wrappedValue = !$0
                }),firstTitle: "24-hour",secondTitle: "12-hour").frame(width: 177)
            }
            StudioRule()
            Picker("Weekly pacing",selection: model.displayBinding(\.paceSchedule)) {
                Text("7 calendar days").tag(PaceScheduleMode.calendar7)
                Text("5 workdays").tag(PaceScheduleMode.workdays5)
            }
        }
    }

    private var options: some View {
        VStack(alignment: .leading,spacing: 12) {
            Picker("Window labels",selection: model.displayBinding(\.windowLabelStyle)) {
                ForEach(WindowLabelStyle.allCases) { Text($0.displayLabel).tag($0) }
            }
            Picker("Reset format",selection: model.displayBinding(\.resetTimeStyle)) {
                ForEach(ResetTimeStyle.allCases) { Text($0.rawValue).tag($0) }
            }
            Toggle("Header title",isOn: model.displayBinding(\.showHeaderTitle))
            Toggle("Header subtitle",isOn: model.displayBinding(\.showHeaderSubtitle))
            Toggle("Column headers",isOn: model.displayBinding(\.showColumnHeaders))
            Toggle("Window durations",isOn: model.displayBinding(\.showWindowDurations))
            Toggle("Provider names",isOn: model.displayBinding(\.showProviderNames))
            Toggle("Percentage numbers",isOn: model.displayBinding(\.showPercentageText))
            Toggle("Forecast text",isOn: model.displayBinding(\.showForecastText))
            Toggle("Warning markers",isOn: model.displayBinding(\.showWarningMarkers))
            Toggle("Corner icon cutout",isOn: model.displayBinding(\.useSculptedIconNotch))
        }.padding(.top,10)
    }

    private var livePreview: some View {
        SettingsCard {
            HStack {
                Text("Live preview").studioHeading(15)
                Spacer()
                WidgetTheme(model: model)
            }
            WidgetStage(model: model,kind: .paceTickBars,small: true)
            HStack {
                QuotaPicker(quotas: model.studioSnapshot.orderedProviders,selectedID: $model.widgetAccountID)
                Spacer()
                Button("All layouts ›") { model.dataMode = .live; model.selection = .widgets }.buttonStyle(.link)
            }
        }
    }

}
