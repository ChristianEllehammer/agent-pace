import SwiftUI
import AppKit

struct ProviderDetailPane: View {
    @ObservedObject var model: StudioViewModel
    let provider: TrackedProvider
    @State private var showGuide = false
    @State private var connectionAccount: ProviderAccount?
    @State private var accountAwaitingConnection: ProviderAccount?

    private var accounts: [ProviderAccount] { model.accounts(for: provider) }
    private var account: ProviderAccount {
        accounts.first { $0.id == model.detailAccountID } ?? accounts.first ?? .defaultAccount(for: provider)
    }
    private var quota: StudioAccountQuota? { StudioAccountQuota(account: account, model: model) }
    private var result: ProviderFetchResult? { model.result(for: provider,accountID: account.id) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                StudioHeader(model: model,title: "Providers")
                tabs
                identity.padding(.vertical, 16)
                VStack(alignment: .leading,spacing: 15) {
                    ResetCreditPanel(model: model, account: account, quota: quota)
                        .id(account.id)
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
                    if model.managingAccounts {
                        ProviderAccountManagementCard(model: model,provider: provider) { account in
                            model.detailAccountID = account.id
                            connectionAccount = account
                        }
                    }
                    if let quota {
                        ViewThatFits(in: .horizontal) {
                            HStack(alignment: .top, spacing: 14) {
                                ForEach(quota.windows, id: \.self) { window in
                                    quotaDetail(quota, window: window).frame(minWidth: 200)
                                }
                            }
                            VStack(alignment: .leading, spacing: 14) {
                                ForEach(quota.windows, id: \.self) { window in
                                    quotaDetail(quota, window: window)
                                }
                            }
                        }
                    } else {
                        HStack {
                            Image(systemName: "tray").font(.title2)
                            Text("No snapshot yet").studioHeading(18)
                            Spacer()
                            Button("Manage accounts") { model.managingAccounts.toggle() }.buttonStyle(StudioButton())
                        }.padding(18).studioPanel()
                    }
                    Button {
                        model.labAccountID = account.id
                        model.pacingReturn = .provider(provider)
                        model.selection = .pacing
                    } label: { Label("Open in Pacing", systemImage: "chart.xyaxis.line") }
                        .buttonStyle(StudioButton())
                        .disabled((quota == nil && model.studioResetEvidence(for: account.id) == nil)
                                  || !model.displaySettings.isProviderEnabled(provider))
                    if provider == .codex {
                        CodexPublicResetSignalsCard(model: model)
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
                            }
                            SettingsCard("Account") {
                                Button(model.managingAccounts ? "Hide accounts" : "Manage accounts") { model.managingAccounts.toggle() }.buttonStyle(.link)
                                Button(model.menuBarPrefs.selectedAccountID == account.id ? "Pinned in menu bar" : "Pin in menu bar") {
                                    model.pin(account)
                                }.buttonStyle(.link).disabled(model.menuBarPrefs.selectedAccountID == account.id)
                                if provider.usesInAppConnection {
                                    Button(provider.connectionStyle == .openRouterSignIn ? "Connect or manage key…" : "Edit usage…") {
                                        connectionAccount = account
                                    }.buttonStyle(.link)
                                        .disabled(AppVariant.isDev && provider.connectionStyle == .openRouterSignIn)
                                    if AppVariant.isDev && provider.connectionStyle == .openRouterSignIn {
                                        Text("Off in demo builds").font(.caption).foregroundStyle(StudioTheme.sub)
                                    }
                                }
                                if let url = provider.statusPageURL { Link("Status page ↗",destination: url) }
                            }
                        }.frame(maxWidth: 350)
                    }
                }
            }.studioPage()
        }
        .sheet(item: $model.nameRequest, onDismiss: {
            connectionAccount = accountAwaitingConnection
            accountAwaitingConnection = nil
        }) { request in
            AccountNameSheet(request: request) { name in
                if let account = request.account {
                    model.renameAccount(account, to: name)
                } else if let added = model.addAccount(for: request.provider, label: name) {
                    model.managingAccounts = true
                    if request.provider.usesInAppConnection { accountAwaitingConnection = added }
                }
            }
        }
        .onDisappear { model.managingAccounts = false; model.nameRequest = nil }
        .sheet(item: $connectionAccount) { account in
            ProviderConnectionSheet(model: model, provider: account.provider, account: account)
        }
        .onChange(of: provider) { _,_ in showGuide = false; model.managingAccounts = false; connectionAccount = nil }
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
                Button {
                    let id = p == provider ? account.id : (model.studioAccountQuotas.first { $0.provider == p }?.id ?? p.id)
                    model.openAccount(id, provider: p)
                } label: {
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

    private func quotaDetail(_ quota: StudioAccountQuota, window: ResetWindow) -> some View {
        let metric = quota.metric(for: window)
        let now = model.clockNow
        let known = metric.map { quota.isKnown($0, at: now) } ?? false
        let title = window == .monthly ? window.studioTitle : metric?.label ?? window.studioTitle
        let oldReading = quota.isStale(at: now)
        return VStack(alignment: .leading, spacing: 6) {
            if let metric, known && !oldReading {
                QuotaCard(model: model, metric: metric, windowTitle: title)
                if metric.resetsAt != nil {
                    let evenPace = Int(metric.effectiveTimeLeftPercent(at: now, schedule: model.displaySettings.paceSchedule).rounded())
                    let pace = "\(metric.roundedLeft)% remaining · \(evenPace)% at even pace"
                    Text(pace).studioResetNote()
                        .padding(.leading, 14)
                }
            } else {
                SettingsCard(title) {
                    if let metric, known, let checked = quota.observedAt {
                        Text("\(metric.roundedLeft)% left at last check").studioHeading(16)
                        Text("Saved reading · \(StudioResetText.date(checked))").studioResetNote()
                    } else {
                        Text("No current quota reading").studioHeading(16)
                    }
                }
            }
        }
    }

    private var identity: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 10) {
                accountIdentity
                Spacer(minLength: 0)
                accountActions
            }
            VStack(alignment: .leading, spacing: 10) {
                accountIdentity
                FlowLayout(spacing: 8) { accountActions }
            }
        }.buttonStyle(StudioButton())
    }

    private var accountIdentity: some View {
        HStack(spacing: 10) {
            ProviderIconView(provider: provider,size: 34)
            Text(provider.displayName).studioHeading(23)
            if accounts.count > 1 {
                Picker("Account",selection: Binding(get: { account.id },set: { model.detailAccountID = $0 })) {
                    ForEach(accounts) { a in Text(a.shortName).tag(a.id) }
                }.labelsHidden().frame(maxWidth: 240)
                    .accessibilityValue(account.shortName)
                    .help(account.shortName)
            } else if let name = account.customName {
                Text(name).font(.system(size: 13)).foregroundStyle(StudioTheme.sub)
            }
            if !provider.isCustom {
                Button {
                    model.nameRequest = AccountNameRequest(provider: provider, account: account)
                } label: { Image(systemName: "pencil") }
                    .help("Rename this account")
                    .accessibilityLabel("Rename \(account.displayName)")
            }
        }
    }

    @ViewBuilder private var accountActions: some View {
        if !provider.isCustom {
            Button {
                model.nameRequest = AccountNameRequest(provider: provider, account: nil)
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
    }

    private var connection: some View {
        SettingsCard("Connection") {
            if let quota, quota.isCached || quota.isStale(at: model.clockNow) {
                Label("Showing a saved reading",systemImage: "clock").foregroundStyle(StudioTheme.sub)
            }
            LabeledContent("Source",value: quota?.partial?.source.rawValue ?? result?.source.rawValue ?? (quota == nil ? "Not checked" : "Saved snapshot"))
            StudioRule()
            LabeledContent("Response time",value: quota?.partial == nil ? result.map { $0.source.isStandalone ? "\(Int($0.elapsedMs)) ms" : "--" } ?? "--" : "--")
            StudioRule()
            LabeledContent("Last check",value: quota?.partial?.observedAt.formatted(date: .omitted, time: .standard) ?? model.lastCheck.flatMap { time in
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
                    Button("Credential-free mode · Security") { model.openSettings(.security) }.buttonStyle(.link)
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

struct WidgetStage: View {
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
                model.openSettings(.appearance)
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

enum WidgetPreset: String, CaseIterable, Identifiable {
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
