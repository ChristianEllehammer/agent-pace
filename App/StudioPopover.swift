import SwiftUI
import AppKit
import UniformTypeIdentifiers

enum PopoverQuotaReading {
    case current(QuotaWindowMetrics)
    case saved(QuotaWindowMetrics, Date)
    case unavailable

    init(quota: StudioAccountQuota?, window: ResetWindow, at now: Date) {
        guard let quota else {
            self = .unavailable
            return
        }
        if let current = quota.currentMetric(for: window, at: now) {
            self = .current(current)
        } else if let metric = quota.metric(for: window), quota.isKnown(metric, at: now),
                  let observedAt = quota.observedAt {
            self = .saved(metric, observedAt)
        } else {
            self = .unavailable
        }
    }
}

struct MenuBarPopoverView: View {
    @ObservedObject var model: StudioViewModel
    let close: () -> Void
    let onOpenStudio: () -> Void
    let onRefresh: (@MainActor () -> Void)?
    let onQuit: (@MainActor () -> Void)?
    @State private var single: Bool
    @State private var accountID: String
    @State private var hover: String?
    @State private var draggingID: String?
    @State private var dropTargetID: String?
    @AppStorage("studioAppearance") private var theme: WidgetAppearanceMode = .system

    init(
        model: StudioViewModel,
        close: @escaping () -> Void,
        onOpenStudio: @escaping () -> Void,
        onRefresh: (@MainActor () -> Void)? = nil,
        onQuit: (@MainActor () -> Void)? = nil,
        initialSingle: Bool? = nil,
        initialAccountID: String? = nil
    ) {
        self.model = model
        self.close = close
        self.onOpenStudio = onOpenStudio
        self.onRefresh = onRefresh
        self.onQuit = onQuit
        _single = State(initialValue: initialSingle ?? !model.menuBarPrefs.style.showsAllAccounts)
        _accountID = State(initialValue: initialAccountID ?? model.menuBarPrefs.selectedAccountID)
    }

    private var accounts: [ProviderAccount] { model.orderedPopoverAccounts }
    private var selected: ProviderAccount? { accounts.first { $0.id == accountID } ?? accounts.first { $0.id == model.menuBarQuota?.id } ?? accounts.first }

    var body: some View {
        VStack(spacing: 0) {
            header
            if DevBuild.isMarked {
                DevBuildBadge().frame(maxWidth: .infinity, alignment: .leading).padding(.bottom, 8)
            }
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
        .padding(12).frame(width: 356)
        .overlay(alignment: .top) {
            if DevBuild.isMarked { DevBuildStripe() }
        }
        .foregroundStyle(StudioTheme.ink).monospacedDigit().tint(StudioTheme.accent)
        .focusEffectDisabled()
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
            Spacer()
            StudioRefresh(model: model, onRefresh: onRefresh).keyboardShortcut("r").focusEffectDisabled()
            Button {
                model.openSettings()
                onOpenStudio()
            } label: {
                Image(systemName: "gearshape").font(.system(size: 12, weight: .regular)).frame(width: 24, height: 24)
            }
            .buttonStyle(.borderless).foregroundStyle(StudioTheme.sub)
            .focusEffectDisabled()
            .keyboardShortcut(",", modifiers: .command)
            .help("Settings… (⌘,)").accessibilityLabel("Settings")
            Button(action: close) {
                Image(systemName: "xmark").font(.system(size: 10.5, weight: .semibold)).frame(width: 24, height: 24)
            }
            .buttonStyle(.borderless).foregroundStyle(StudioTheme.sub)
            .focusEffectDisabled()
            .keyboardShortcut(.cancelAction).accessibilityLabel("Close menu")
        }
        .padding(.horizontal, 4).padding(.bottom, 8)
    }

    private var list: some View {
        let rows = accounts.map { (account: $0, quota: StudioAccountQuota(account: $0, model: model)) }
        let hasMonthly = rows.contains { $0.quota?.windows.contains(.monthly) == true && $0.quota?.isSingleWindowPlan != true }
        let summary = listPaceSummary(rows)
        return VStack(spacing: 0) {
            if let summary {
                HStack(spacing: 6) {
                    Circle()
                        .fill(summary.color)
                        .frame(width: 6, height: 6)
                    Text(summary.headline)
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(StudioTheme.ink)
                    Spacer(minLength: 6)
                    if let nextReset = summary.nextReset {
                        Text("Next reset \(nextReset)")
                            .font(.system(size: 10))
                            .foregroundStyle(StudioTheme.muted)
                    }
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 5)
                .background(StudioTheme.softFill, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                .padding(.bottom, 4)
            }
            HStack(spacing: 8) {
                Text("Account")
                    .padding(.leading, 16 + (model.displaySettings.showProviderIcons ? 24 : 0))
                    .frame(width: 128, alignment: .leading)
                Text(hasMonthly ? "Session / Monthly" : "Session").frame(maxWidth: .infinity, alignment: .leading)
                Text("Weekly").frame(maxWidth: .infinity, alignment: .leading)
                if model.menuBarPrefs.style.isMultiAccountPace {
                    Spacer().frame(width: 16)
                }
            }
            .font(.system(size: 10.5, weight: .medium)).foregroundStyle(StudioTheme.sub)
            .padding(.horizontal, 6).padding(.top, 4).padding(.bottom, 5)
            VStack(spacing: 0) {
                ForEach(Array(rows.enumerated()), id: \.element.account.id) { index, row in
                    let a = row.account
                    accountRowContainer(a, row.quota)
                        .opacity(draggingID == a.id ? 0.45 : 1.0)
                        .overlay {
                            if dropTargetID == a.id && draggingID != nil && draggingID != a.id {
                                RoundedRectangle(cornerRadius: 6, style: .continuous)
                                    .strokeBorder(StudioTheme.accent.opacity(0.75), lineWidth: 1.5)
                            }
                        }
                        .onHover { hover = $0 ? a.id : nil }
                        .onDrag {
                            draggingID = a.id
                            return NSItemProvider(object: a.id as NSString)
                        }
                        .onDrop(
                            of: [.text],
                            delegate: PopoverAccountDropDelegate(
                                targetID: a.id,
                                draggingID: $draggingID,
                                dropTargetID: $dropTargetID
                            ) { fromID, toID in
                                withAnimation(.easeInOut(duration: 0.16)) {
                                    model.reorderPopoverAccount(from: fromID, to: toID)
                                }
                            }
                        )
                    if index < accounts.count - 1 { StudioRule().padding(.leading, 6) }
                }
            }
        }
    }

    private struct PopoverPaceSummary {
        let color: Color
        let headline: String
        let nextReset: String?
    }

    private func listPaceSummary(_ rows: [(account: ProviderAccount, quota: StudioAccountQuota?)]) -> PopoverPaceSummary? {
        let schedule = model.displaySettings.paceSchedule
        var hotCount = 0
        var liveAccounts = 0
        var soonestReset: Date?

        for row in rows {
            guard let quota = row.quota else { continue }
            var hasLiveWindow = false
            var accountHot = false
            for window in quota.windows {
                guard let metric = quota.currentMetric(for: window, at: model.clockNow) else { continue }
                hasLiveWindow = true
                if metric.status(at: model.clockNow, schedule: schedule) == .hot {
                    accountHot = true
                }
                if let reset = metric.resetsAt, reset > model.clockNow {
                    if soonestReset.map({ reset < $0 }) ?? true {
                        soonestReset = reset
                    }
                }
            }
            if hasLiveWindow {
                liveAccounts += 1
                if accountHot { hotCount += 1 }
            }
        }
        guard liveAccounts > 0 else { return nil }
        let nextResetText = soonestReset.map { StudioResetText.duration($0.timeIntervalSince(model.clockNow)) }
        if hotCount > 0 {
            let other = liveAccounts - hotCount
            let headline = other > 0
                ? "\(hotCount) over pace · \(other) on pace"
                : "\(hotCount) over pace"
            return PopoverPaceSummary(color: PaceStatus.hot.ink, headline: headline, nextReset: nextResetText)
        }
        return PopoverPaceSummary(
            color: PaceStatus.good.ink,
            headline: liveAccounts == 1 ? "On pace" : "All \(liveAccounts) on pace",
            nextReset: nextResetText
        )
    }

    @ViewBuilder
    private func accountRowContainer(_ a: ProviderAccount, _ q: StudioAccountQuota?) -> some View {
        let showPinControl = model.menuBarPrefs.style.isMultiAccountPace
        let defaultIDs = model.defaultPaceDotAccountIDs
        let isPinnedInBar = showPinControl
            && model.menuBarPrefs.isAccountShownInPaceDots(a.id, defaultVisibleIDs: defaultIDs)
        HStack(spacing: 4) {
            Image(systemName: "line.3.horizontal")
                .font(.system(size: 9.5, weight: .medium))
                .foregroundStyle(StudioTheme.muted)
                .frame(width: 12, height: 24)
                .opacity(hover == a.id || draggingID == a.id ? 0.85 : 0.28)
                .help("Drag to reorder")
                .accessibilityHidden(true)
            Button { accountID = a.id; single = true } label: {
                accountRow(a, q)
            }
            .buttonStyle(.plain)
            if showPinControl {
                Button {
                    model.menuBarPrefs.setAccountShownInPaceDots(
                        a.id,
                        shown: !isPinnedInBar,
                        defaultVisibleIDs: defaultIDs
                    )
                    model.saveMenuBarPrefs()
                } label: {
                    Image(systemName: isPinnedInBar ? "menubar.rectangle" : "plus.circle")
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(isPinnedInBar ? StudioTheme.accent : StudioTheme.muted)
                        .frame(width: 20, height: 24)
                        .opacity(hover == a.id || isPinnedInBar ? (hover == a.id ? 1.0 : 0.55) : 0.0)
                }
                .buttonStyle(.plain)
                .help(isPinnedInBar ? "Hide from menu bar Pace Dots" : "Show in menu bar Pace Dots")
                .accessibilityLabel(isPinnedInBar ? "Hide \(a.accountDisplayTitle) from menu bar" : "Show \(a.accountDisplayTitle) in menu bar")
            }
        }
        .padding(.horizontal, 6)
        .frame(height: 54)
        .background(hover == a.id ? StudioTheme.softFill : .clear, in: RoundedRectangle(cornerRadius: 5))
        .contentShape(Rectangle())
    }

    private func accountRow(_ a: ProviderAccount, _ q: StudioAccountQuota?) -> some View {
        let creditCount = model.studioResetEvidence(for: a.id)?.availableResetCreditCount(at: model.clockNow) ?? 0
        return HStack(spacing: 8) {
            HStack(spacing: 6) {
                if model.displaySettings.showProviderIcons { ProviderIconView(provider: a.provider, size: 18) }
                VStack(alignment: .leading, spacing: 1) {
                    Text(a.provider.displayName).font(.system(size: 12, weight: .semibold))
                    HStack(spacing: 4) {
                        Text(a.shortName)
                            .font(.system(size: 10.5)).foregroundStyle(StudioTheme.muted)
                        if creditCount > 0 {
                            Text("· \(creditCount)r")
                                .font(.system(size: 9.5, weight: .medium))
                                .foregroundStyle(StudioTheme.accent)
                                .help("\(creditCount) reset credit\(creditCount == 1 ? "" : "s") available")
                        }
                    }
                }
            }.frame(width: 112, alignment: .leading)
            if let q {
                if q.isSingleWindowPlan, let onlyWindow = q.windows.first {
                    singleWindowListReading(q, window: onlyWindow)
                } else {
                    listReading(q, window: q.windows.contains(.monthly) ? .monthly : .session)
                    listReading(q, window: .weekly)
                }
            } else {
                Text("No snapshot yet").font(.system(size: 11.5)).foregroundStyle(StudioTheme.muted)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if !model.menuBarPrefs.style.isMultiAccountPace {
                    Image(systemName: "chevron.right").font(.system(size: 10, weight: .medium)).foregroundStyle(StudioTheme.muted)
                }
            }
        }
        .lineLimit(1)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
    }

    @ViewBuilder
    private func singleWindowListReading(_ quota: StudioAccountQuota, window: ResetWindow) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            switch PopoverQuotaReading(quota: quota, window: window, at: model.clockNow) {
            case .current(let metric):
                let settings = model.displaySettings
                let prefs = model.menuBarPrefs
                let status = metric.status(at: model.clockNow, schedule: settings.paceSchedule)
                let delta = metric.signedPaceDeltaString(reserveIsPositive: prefs.reserveIsPositive, at: model.clockNow, schedule: settings.paceSchedule)
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    RollingNumber(value: metric.displayedRoundedPercent(showUsed: settings.showUsedPercent), suffix: "%",
                                  font: .system(size: 12, weight: .semibold))
                    Image(systemName: status.symbol)
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(status.ink)
                        .accessibilityLabel(status.label)
                    if prefs.showPaceDelta {
                        Text(delta).font(.system(size: 10)).foregroundStyle(status.ink)
                    }
                    Spacer(minLength: 4)
                    Text("\(window.studioTitle) · \(metric.shortWindow)")
                        .font(.system(size: 9.5, weight: .medium))
                        .foregroundStyle(StudioTheme.sub)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(StudioTheme.softFill, in: Capsule())
                }
                StudioMeter(metric: metric, settings: settings, now: model.clockNow, height: 4)
                if settings.showResetTime {
                    Text(settings.resetTimeStyle == .clockOnly
                        ? metric.resetClockString(from: model.clockNow, use24Hour: settings.use24HourClock)
                        : metric.countdownString(from: model.clockNow))
                        .font(.system(size: 10)).foregroundStyle(StudioTheme.muted)
                }
            case .saved(let metric, let checkedAt):
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Text("\(balance(metric))%").font(.system(size: 12, weight: .semibold))
                    Text("Saved").font(.system(size: 10)).foregroundStyle(StudioTheme.sub)
                    Spacer(minLength: 4)
                    Text(window.studioTitle)
                        .font(.system(size: 9.5, weight: .medium))
                        .foregroundStyle(StudioTheme.sub)
                }
                Text(checkedAt, format: .dateTime.month(.abbreviated).day().hour().minute())
                    .font(.system(size: 10)).foregroundStyle(StudioTheme.sub)
            case .unavailable:
                Text("\(window.studioTitle) —").font(.system(size: 12)).foregroundStyle(StudioTheme.sub)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func balance(_ metric: QuotaWindowMetrics) -> Int {
        metric.displayedRoundedPercent(showUsed: model.displaySettings.showUsedPercent)
    }

    private var balanceUnit: String { model.displaySettings.showUsedPercent ? "used" : "left" }

    @ViewBuilder private func listReading(_ quota: StudioAccountQuota, window: ResetWindow) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            switch PopoverQuotaReading(quota: quota, window: window, at: model.clockNow) {
            case .current(let metric):
                if window == .monthly {
                    Text(window.studioTitle).font(.system(size: 10)).foregroundStyle(StudioTheme.sub)
                }
                currentRow(metric)
            case .saved(let metric, let checkedAt):
                let title = window == .monthly ? window.studioTitle : metric.label
                VStack(alignment: .leading, spacing: 1) {
                    if window == .monthly {
                        Text(title).font(.system(size: 10)).foregroundStyle(StudioTheme.sub)
                    }
                    HStack(alignment: .firstTextBaseline, spacing: 4) {
                        Text("\(balance(metric))%").font(.system(size: 12, weight: .semibold))
                        Text("Saved").font(.system(size: 10)).foregroundStyle(StudioTheme.sub)
                    }
                    Text(checkedAt, format: .dateTime.month(.abbreviated).day().hour().minute())
                        .font(.system(size: 10)).foregroundStyle(StudioTheme.sub).minimumScaleFactor(0.8)
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(title), \(balance(metric)) percent \(balanceUnit), saved, checked \(StudioResetText.date(checkedAt))")
            case .unavailable:
                Text("—").font(.system(size: 12)).foregroundStyle(StudioTheme.sub)
                    .accessibilityLabel(window.studioTitle + ", no current reading")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func currentRow(_ metric: QuotaWindowMetrics) -> some View {
        let settings = model.displaySettings
        let prefs = model.menuBarPrefs
        let status = metric.status(at: model.clockNow, schedule: settings.paceSchedule)
        let delta = metric.signedPaceDeltaString(reserveIsPositive: prefs.reserveIsPositive, at: model.clockNow, schedule: settings.paceSchedule)
        return VStack(alignment: .leading, spacing: 1) {
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                RollingNumber(value: metric.displayedRoundedPercent(showUsed: settings.showUsedPercent), suffix: "%",
                              font: .system(size: 12, weight: .semibold))
                Image(systemName: status.symbol)
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(status.ink)
                    .accessibilityLabel(status.label)
                if prefs.showPaceDelta {
                    Text(delta).font(.system(size: 10)).foregroundStyle(status.ink)
                }
            }
            StudioMeter(metric: metric, settings: settings, now: model.clockNow, height: 4)
            if settings.showResetTime {
                Text(settings.resetTimeStyle == .clockOnly ? metric.resetClockString(from: model.clockNow, use24Hour: settings.use24HourClock) : metric.countdownString(from: model.clockNow))
                    .font(.system(size: 10)).foregroundStyle(StudioTheme.muted)
            }
        }
        .help("\(status.label) (\(delta))")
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
        if let quota = StudioAccountQuota(account: a, model: model) {
            VStack(spacing: 8) {
                ForEach(quota.windows, id: \.self) { window in
                    detailReading(quota, window: window)
                }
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

    @ViewBuilder private func detailReading(_ quota: StudioAccountQuota, window: ResetWindow) -> some View {
        switch PopoverQuotaReading(quota: quota, window: window, at: model.clockNow) {
        case .current(let metric):
            QuotaCard(model: model, metric: metric, windowTitle: window == .monthly ? window.studioTitle : nil, compact: true)
        case .saved(let metric, let checkedAt):
            let title = "\(window == .monthly ? window.studioTitle : metric.label) · \(metric.shortWindow)"
            let checkTime = StudioResetText.date(checkedAt)
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    Text(title).studioHeading(13)
                    Spacer(minLength: 0)
                    Text("Saved").font(.system(size: 11, weight: .medium)).foregroundStyle(StudioTheme.sub)
                }
                HStack(alignment: .firstTextBaseline, spacing: 2) {
                    Text("\(balance(metric))").font(.system(size: 22, weight: .semibold))
                    Text("%").font(.system(size: 12, weight: .medium))
                    Text(balanceUnit).font(.system(size: 11.5)).foregroundStyle(StudioTheme.sub).padding(.leading, 2)
                }
                Label("Checked \(checkTime)", systemImage: "clock")
                    .font(.system(size: 11.5)).foregroundStyle(StudioTheme.sub)
            }
            .padding(12)
            .studioPanel(radius: 10)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(title), \(balance(metric)) percent \(balanceUnit), saved, checked \(checkTime)")
        case .unavailable:
            VStack(alignment: .leading, spacing: 8) {
                Text(window.studioTitle).studioHeading(13)
                Text("No current reading").font(.system(size: 11.5)).foregroundStyle(StudioTheme.sub)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(12)
            .studioPanel(radius: 10)
        }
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
            PopoverActionRow(title: "Open", systemImage: "macwindow", shortcut: "⌘O", keyShortcut: KeyboardShortcut("o")) {
                open(.overview)
            }
            PopoverActionRow(title: "Quit", systemImage: "power", shortcut: "⌘Q", keyShortcut: KeyboardShortcut("q")) {
                if let onQuit {
                    onQuit()
                } else {
                    NSApp.terminate(nil)
                }
            }
        }
        .padding(.top, 4)
    }
}

private struct PopoverAccountDropDelegate: DropDelegate {
    let targetID: String
    @Binding var draggingID: String?
    @Binding var dropTargetID: String?
    let onMove: (String, String) -> Void

    func dropEntered(info: DropInfo) {
        dropTargetID = targetID
        guard let sourceID = draggingID, sourceID != targetID else { return }
        onMove(sourceID, targetID)
    }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        DropProposal(operation: .move)
    }

    func dropExited(info: DropInfo) {
        if dropTargetID == targetID {
            dropTargetID = nil
        }
    }

    func performDrop(info: DropInfo) -> Bool {
        draggingID = nil
        dropTargetID = nil
        return true
    }
}
