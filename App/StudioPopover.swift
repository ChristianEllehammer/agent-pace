import SwiftUI
import AppKit

struct MenuBarPopoverView: View {
    @ObservedObject var model: StudioViewModel
    let close: () -> Void
    let onOpenStudio: () -> Void
    @State private var single: Bool
    @State private var accountID: String
    @State private var hover: String?
    @AppStorage("studioAppearance") private var theme: WidgetAppearanceMode = .system

    init(model: StudioViewModel, close: @escaping () -> Void, onOpenStudio: @escaping () -> Void) {
        self.model = model
        self.close = close
        self.onOpenStudio = onOpenStudio
        _single = State(initialValue: !model.menuBarPrefs.style.showsAllAccounts)
        _accountID = State(initialValue: model.menuBarPrefs.selectedAccountID)
    }

    private var accounts: [ProviderAccount] { model.enabledAccounts }
    private var selected: ProviderAccount? { accounts.first { $0.id == accountID } ?? accounts.first { $0.id == model.menuBarQuota?.id } ?? accounts.first }

    var body: some View {
        VStack(spacing: 0) {
            header
            if let selected {
                if single { detail(selected) }
                else { list }
            } else {
                VStack(spacing: 10) {
                    Text("No providers enabled").font(.system(size: 12.5)).foregroundStyle(StudioTheme.sub)
                    Button("Choose providers") { open(.providers) }.buttonStyle(StudioButton())
                }.padding(.vertical, 16)
            }
            StudioRule()
            footer
            if let message = model.toastMessage {
                Text(message).font(.caption).foregroundStyle(StudioTheme.muted).lineLimit(2).padding(.top, 6)
            }
        }
        .padding(12).frame(width: 340)
        .foregroundStyle(StudioTheme.ink).monospacedDigit().tint(StudioTheme.accent)
        .preferredColorScheme(theme.scheme)
        .onAppear {
            if model.menuBarPrefs.refreshWhenMenuOpens {
                Task { await model.refreshNow(forceReload: false) }
            }
        }
    }

    private var header: some View {
        HStack(spacing: 6) {
            BrandMark(size: 18)
            Text("AgentPace").font(.system(size: 13, weight: .semibold))
            if AppVariant.isProfileBuild && !AppVariant.profile.isEmpty {
                Text(AppVariant.profile)
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(StudioTheme.sub)
                    .lineLimit(1)
                    .padding(.horizontal, 6)
                    .frame(height: 18)
                    .background(Capsule().fill(StudioTheme.muted.opacity(0.14)))
            }
            Spacer()
            StudioRefresh(model: model).keyboardShortcut("r")
            Button {
                model.openSettings()
                onOpenStudio()
            } label: {
                Image(systemName: "gearshape").font(.system(size: 12, weight: .regular)).frame(width: 24, height: 24)
            }
            .buttonStyle(.borderless).foregroundStyle(StudioTheme.sub)
            .keyboardShortcut(",", modifiers: .command)
            .help("Settings… (⌘,)").accessibilityLabel("Settings")
            Button(action: close) {
                Image(systemName: "xmark").font(.system(size: 10.5, weight: .semibold)).frame(width: 24, height: 24)
            }
            .buttonStyle(.borderless).foregroundStyle(StudioTheme.sub)
            .keyboardShortcut(.cancelAction).accessibilityLabel("Close menu")
        }
        .padding(.horizontal, 4).padding(.bottom, 8)
    }

    private var list: some View {
        let snapshot = model.studioSnapshot
        return VStack(spacing: 0) {
            HStack(spacing: 8) {
                Text("Account")
                    .padding(.leading, model.displaySettings.showProviderIcons ? 24 : 0)
                    .frame(width: 112, alignment: .leading)
                Text("Session").frame(maxWidth: .infinity, alignment: .leading)
                Text("Weekly").frame(maxWidth: .infinity, alignment: .leading)
            }
            .font(.system(size: 10.5, weight: .medium)).foregroundStyle(StudioTheme.sub)
            .padding(.horizontal, 6).padding(.top, 4).padding(.bottom, 5)
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(Array(accounts.enumerated()), id: \.element.id) { index, a in
                        Button { accountID = a.id; single = true } label: {
                            accountRow(a, snapshot.quota(forAccountID: a.id))
                        }.buttonStyle(.plain).onHover { hover = $0 ? a.id : nil }
                        if index < accounts.count - 1 { StudioRule().padding(.leading, 6) }
                    }
                }
            }
            .frame(height: min(330, CGFloat(accounts.count) * 54)).scrollBounceBehavior(.basedOnSize)
        }
    }

    private func accountRow(_ a: ProviderAccount, _ q: ProviderQuota?) -> some View {
        HStack(spacing: 8) {
            HStack(spacing: 6) {
                if model.displaySettings.showProviderIcons { ProviderIconView(provider: a.provider, size: 18) }
                VStack(alignment: .leading, spacing: 1) {
                    Text(a.provider.displayName).font(.system(size: 12, weight: .semibold))
                    Text(a.isDefault ? "Primary" : a.displayName)
                        .font(.system(size: 10.5)).foregroundStyle(StudioTheme.muted)
                }
            }.frame(width: 112, alignment: .leading)
            if let q {
                window(q.session)
                window(q.weekly)
            } else {
                Text("No snapshot yet").font(.system(size: 11.5)).foregroundStyle(StudioTheme.muted)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "chevron.right").font(.system(size: 10, weight: .medium)).foregroundStyle(StudioTheme.muted)
            }
        }
        .lineLimit(1).padding(.horizontal, 6).frame(height: 54)
        .background(hover == a.id ? StudioTheme.softFill : .clear, in: RoundedRectangle(cornerRadius: 5))
        .contentShape(Rectangle())
    }

    private func window(_ metric: QuotaWindowMetrics) -> some View {
        let settings = model.displaySettings
        let prefs = model.menuBarPrefs
        let delta = metric.signedPaceDeltaString(reserveIsPositive: prefs.reserveIsPositive, at: model.clockNow, schedule: settings.paceSchedule)
        return VStack(alignment: .leading, spacing: 1) {
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                RollingNumber(value: metric.displayedRoundedPercent(showUsed: settings.showUsedPercent), suffix: "%",
                              font: .system(size: 12, weight: .semibold))
                if prefs.showPaceDelta {
                    Text(delta).font(.system(size: 10)).foregroundStyle(metric.status(at: model.clockNow, schedule: settings.paceSchedule).ink)
                }
            }
            StudioMeter(metric: metric, settings: settings, now: model.clockNow, height: 4)
            if settings.showResetTime {
                Text(settings.resetTimeStyle == .clockOnly ? metric.resetClockString(from: model.clockNow, use24Hour: settings.use24HourClock) : metric.countdownString(from: model.clockNow))
                    .font(.system(size: 10)).foregroundStyle(StudioTheme.muted)
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private func detail(_ a: ProviderAccount) -> some View {
        HStack(spacing: 7) {
            Button { single = false } label: {
                Image(systemName: "chevron.left").font(.system(size: 11, weight: .semibold)).frame(width: 24, height: 24)
            }
            .buttonStyle(.borderless).foregroundStyle(StudioTheme.sub).help("All accounts")
            ProviderIconView(provider: a.provider, size: 20)
            Picker("Inspect account", selection: Binding(get: { a.id }, set: { id in
                accountID = id
                if let account = accounts.first(where: { $0.id == id }), !model.menuBarPrefs.style.showsAllAccounts {
                    model.pin(account)
                }
            })) {
                ForEach(accounts) { item in Text(item.accountDisplayTitle).tag(item.id) }
            }.labelsHidden().frame(maxWidth: 190)
            Spacer(minLength: 0)
            Button { inspect(a) } label: {
                Image(systemName: "arrow.up.right").font(.system(size: 11, weight: .semibold)).frame(width: 24, height: 24)
            }
            .buttonStyle(.borderless).foregroundStyle(StudioTheme.sub).help("Open account in Studio")
        }
        .padding(.horizontal, 2).padding(.top, 4).padding(.bottom, 8)
        if let q = model.studioSnapshot.quota(forAccountID: a.id) {
            if model.isCached(q) {
                Label("Showing saved readings", systemImage: "clock").font(.system(size: 11.5))
                    .foregroundStyle(StudioTheme.sub).padding(.bottom, 6)
            }
            VStack(spacing: 8) {
                QuotaCard(model: model, quota: q, weekly: false, detail: true, compact: true)
                QuotaCard(model: model, quota: q, weekly: true, detail: true, compact: true)
            }
        } else {
            SettingsCard("No snapshot yet") {
                if let note = model.result(for: a.provider, accountID: a.id)?.note {
                    Text(note).font(.system(size: 11.5)).foregroundStyle(StudioTheme.sub).lineLimit(3)
                }
                HStack(spacing: 8) {
                    Button("Check again") { Task { await model.refreshNow(forceReload: true) } }.disabled(model.isSyncing)
                    Button("Set up provider") { inspect(a) }
                }.buttonStyle(StudioButton())
            }
        }
        VStack(spacing: 0) {
            if let url = a.provider.usageDashboardURL {
                PopoverActionRow(title: "Usage Dashboard", systemImage: "safari") { NSWorkspace.shared.open(url) }
            }
            if let url = a.provider.statusPageURL {
                PopoverActionRow(title: "Status Page", systemImage: "checkmark.seal") { NSWorkspace.shared.open(url) }
            }
        }.padding(.top, 6)
    }

    private func inspect(_ a: ProviderAccount) {
        model.openAccount(a.id, provider: a.provider)
        onOpenStudio()
    }

    private func open(_ destination: SidebarDestination) {
        model.selection = destination
        onOpenStudio()
    }

    private var footer: some View {
        VStack(spacing: 1) {
            PopoverActionRow(title: "Open", systemImage: "macwindow") { open(.overview) }
            PopoverActionRow(title: "Quit", systemImage: "power", shortcut: "⌘Q", keyShortcut: KeyboardShortcut("q")) {
                NSApp.terminate(nil)
            }
        }
        .padding(.top, 4)
    }
}
