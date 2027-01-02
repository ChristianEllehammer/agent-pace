import SwiftUI
import AppKit

extension Color {
    static func studioAdaptive(light: NSColor, dark: NSColor) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? dark : light
        })
    }
}

enum StudioTheme {
    private static func pair(_ day: UInt32, _ night: UInt32, alpha: Bool = false) -> Color {
        func color(_ n: UInt32) -> NSColor {
            let rgb = alpha ? n >> 8 : n
            return NSColor(srgbRed: CGFloat(rgb >> 16) / 255, green: CGFloat(rgb >> 8 & 255) / 255,
                           blue: CGFloat(rgb & 255) / 255, alpha: alpha ? CGFloat(n & 255) / 255 : 1)
        }
        let light = color(day), dark = color(night)
        return Color(nsColor: NSColor(name: nil) {
            $0.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? dark : light
        })
    }

    // Neutral macOS surfaces. One system accent drives selection and links;
    // the remaining hues are reserved for quota status only.
    static let bg = pair(0xf4f4f5, 0x1c1c1e)
    static let cardFill = pair(0xffffff, 0x2c2c2e)
    static let glass = cardFill
    static let sidebar = pair(0xebebed, 0x242426)
    static let ink = pair(0x1d1d1f, 0xf5f5f7)
    static let sub = pair(0x515154, 0xa1a1a6)
    static let muted = pair(0x6e6e73, 0x8e8e93)
    static let cardBorder = pair(0xdcdcde, 0x3a3a3c)
    static let softFill = pair(0x0000000d, 0xffffff12, alpha: true)
    static let rail = pair(0xe3e3e5, 0x48484a)
    static let selection = pair(0x00000014, 0xffffff1f, alpha: true)
    static let accent = Color(nsColor: .controlAccentColor)
    static let sidebarSelection = Color(nsColor: NSColor(name: nil) { appearance in
        NSColor.controlAccentColor.withAlphaComponent(appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? 0.24 : 0.14)
    })
    static let good = pair(0x117a4e, 0x4cd98a)
    static let pace = pair(0x1b5fa8, 0x74b4ff)
    static let hot = pair(0xb3261e, 0xff7b6b)
    static let mint = pair(0x2c9d6c, 0x41c6a5)
    static let blue = pair(0x3f83cf, 0x74aefa)
    static let coral = pair(0xd3543f, 0xfa8965)
    static let accentGreen = good, accentBlue = accent, accentIndigo = pace, accentAmber = hot
    static let selectionFill = selection
    static let selectionBorder = accent.opacity(0.4)
    static let hairline = cardBorder
    static let sidebarFill = sidebar
    static let raisedFill = cardFill
    static let brandGradient = LinearGradient(colors: [accent, blue], startPoint: .topLeading, endPoint: .bottomTrailing)
}

extension View {
    func studioHeading(_ size: CGFloat) -> some View {
        font(.system(size: size, weight: .semibold))
    }

    func studioPanel(radius: CGFloat = 10, fill: Color = StudioTheme.cardFill) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        return background(shape.fill(fill).overlay(shape.strokeBorder(StudioTheme.cardBorder, lineWidth: 1)))
    }

    func studioControl() -> some View {
        font(.system(size: 12, weight: .medium)).padding(.horizontal, 9).frame(height: 26).studioPanel(radius: 6)
    }

    func studioPage() -> some View {
        padding(.horizontal, 22).padding(.bottom, 20).frame(maxWidth: 1120, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .center)
    }
}

// MARK: - Rolling figures & boxed reset countdown
//
// SwiftUI re-implementation of two behaviours from Gelatin UI's free
// RollingNumber and Countdown items (MIT + Commons Clause): digits roll when a
// value changes, and a reset countdown splits into boxed unit segments.

struct RollingNumber: View {
    let value: Int
    var suffix = ""
    let font: Font
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Text(verbatim: "\(value)\(suffix)")
            .font(font.monospacedDigit())
            .contentTransition(.numericText(value: Double(value)))
            .animation(reduceMotion ? nil : .snappy(duration: 0.35, extraBounce: 0.05), value: value)
    }
}

struct ResetCountdown: View {
    let resetsAt: Date?
    let now: Date
    var boxHeight: CGFloat = 24
    var valueSize: CGFloat = 13
    var labelSize: CGFloat = 8.5

    private struct Segment {
        let value: String
        let spoken: String
        let label: String
    }

    private var segments: [Segment]? {
        guard let resetsAt else { return nil }
        let seconds = resetsAt.timeIntervalSince(now)
        guard seconds.isFinite, seconds > 30 else { return nil }
        let totalMinutes = Int((max(60, seconds) / 60).rounded(.down))
        let days = totalMinutes / 1440
        let hours = (totalMinutes % 1440) / 60
        let mins = totalMinutes % 60
        if days > 0 {
            return [
                Segment(value: "\(days)", spoken: "\(days) \(days == 1 ? "day" : "days")", label: "days"),
                Segment(value: String(format: "%02d", hours), spoken: "\(hours) \(hours == 1 ? "hour" : "hours")", label: "hrs"),
            ]
        }
        if hours > 0 {
            return [
                Segment(value: "\(hours)", spoken: "\(hours) \(hours == 1 ? "hour" : "hours")", label: "hrs"),
                Segment(value: String(format: "%02d", mins), spoken: "\(mins) \(mins == 1 ? "minute" : "minutes")", label: "min"),
            ]
        }
        let minutes = max(1, mins)
        return [Segment(value: "\(minutes)", spoken: "\(minutes) \(minutes == 1 ? "minute" : "minutes")", label: "min")]
    }

    private var fallback: String {
        guard let resetsAt, resetsAt.timeIntervalSince(now).isFinite else { return "--" }
        return "Resetting"
    }

    var body: some View {
        Group {
            if let segments {
                HStack(alignment: .top, spacing: 5) {
                    ForEach(Array(segments.enumerated()), id: \.offset) { index, segment in
                        if index > 0 {
                            Text(":")
                                .font(.system(size: valueSize, weight: .semibold).monospacedDigit())
                                .foregroundStyle(StudioTheme.muted)
                                .frame(height: boxHeight)
                        }
                        VStack(spacing: 2) {
                            Text(segment.value)
                                .font(.system(size: valueSize, weight: .semibold).monospacedDigit())
                                .foregroundStyle(StudioTheme.ink)
                                .lineLimit(1)
                                .padding(.horizontal, 6)
                                .frame(minWidth: boxHeight * 1.5, minHeight: boxHeight)
                                .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(StudioTheme.softFill))
                                .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(StudioTheme.cardBorder.opacity(0.6), lineWidth: 0.5))
                            Text(segment.label.uppercased())
                                .font(.system(size: labelSize, weight: .semibold))
                                .tracking(0.5)
                                .foregroundStyle(StudioTheme.muted)
                        }
                    }
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(segments.map(\.spoken).joined(separator: ", "))
            } else {
                Text(fallback)
                    .font(.system(size: valueSize, weight: .medium).monospacedDigit())
                    .foregroundStyle(StudioTheme.sub)
            }
        }
    }
}

struct StudioButton: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.studioControl()
            .opacity(isEnabled ? (configuration.isPressed ? 0.6 : 1) : 0.45)
    }
}

/// Full-width settings toggle: label on the left, switch aligned to the trailing edge.
struct StudioSwitchToggleStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(alignment: .center, spacing: 10) {
            configuration.label
                .font(.system(size: 12.5))
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 8)
            Toggle("", isOn: configuration.$isOn)
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.small)
        }
    }
}

/// Wraps chips onto multiple rows so long tab strips never clip at the page edge.
struct FlowLayout: Layout {
    var spacing: CGFloat = 4

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxWidth = proposal.width ?? .infinity
        var x: CGFloat = 0, y: CGFloat = 0, rowHeight: CGFloat = 0, width: CGFloat = 0
        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x > 0 && x + size.width > maxWidth {
                x = 0
                y += rowHeight + spacing
                rowHeight = 0
            }
            width = max(width, x + size.width)
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
        return CGSize(width: proposal.width ?? width, height: y + rowHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x: CGFloat = 0, y: CGFloat = 0, rowHeight: CGFloat = 0
        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x > 0 && x + size.width > bounds.width {
                x = 0
                y += rowHeight + spacing
                rowHeight = 0
            }
            subview.place(at: CGPoint(x: bounds.minX + x, y: bounds.minY + y), anchor: .topLeading,
                          proposal: ProposedViewSize(size))
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
    }
}

struct StudioRule: View {
    var body: some View { StudioTheme.cardBorder.frame(height: 1) }
}

struct BrandMark: View {
    let size: CGFloat
    var body: some View {
        if let icon = studioAppIcon() {
            Image(nsImage: icon).resizable().interpolation(.high).frame(width: size, height: size).accessibilityHidden(true)
        }
    }
}

struct Segments: View {
    @Binding var second: Bool
    var firstTitle = "Session · 5h"
    var secondTitle = "Weekly · 7d"
    var body: some View {
        Picker("Window", selection: Binding(get: { second }, set: { second = $0 })) {
            Text(firstTitle).tag(false)
            Text(secondTitle).tag(true)
        }
        .labelsHidden()
        .pickerStyle(.segmented)
        .controlSize(.regular)
    }
}

struct StudioHeader: View {
    @ObservedObject var model: StudioViewModel
    let title: String
    var subtitle: String? = nil
    var onBack: (() -> Void)? = nil

    var body: some View {
        HStack(alignment: .center, spacing: 14) {
            if let onBack {
                Button(action: onBack) {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 12, weight: .semibold))
                        .frame(width: 28, height: 28)
                        .background(StudioTheme.softFill, in: Circle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(StudioTheme.sub)
                .help("Back")
                .accessibilityLabel("Back")
            }
            VStack(alignment: .leading, spacing: 3) {
                Text(title).studioHeading(22)
                if let subtitle {
                    Text(subtitle).font(.system(size: 12.5)).foregroundStyle(StudioTheme.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .padding(.top, 20).padding(.bottom, 14)
    }
}

struct StudioRefresh: View {
    @ObservedObject var model: StudioViewModel
    var onRefresh: (@MainActor () -> Void)? = nil
    @State private var hovering = false

    var body: some View {
        Button {
            if let onRefresh {
                onRefresh()
            } else {
                Task { await model.refreshNow(forceReload: true) }
            }
        } label: {
            ZStack {
                if model.isSyncing { ProgressView().controlSize(.small) }
                else {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 12.5, weight: .semibold))
                }
            }
            .frame(width: 26, height: 26)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(hovering && !model.isSyncing ? StudioTheme.selection : .clear)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .strokeBorder(hovering && !model.isSyncing ? StudioTheme.cardBorder : .clear, lineWidth: 0.75)
            )
            .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        }
        .buttonStyle(.plain)
        .foregroundStyle(StudioTheme.sub)
        .onHover { hovering = $0 }
        .disabled(model.isSyncing)
        .help(model.isSyncing ? "Refreshing readings…" : "Refresh readings (⌘R)")
        .accessibilityLabel(model.isSyncing ? "Refreshing readings" : "Refresh readings")
    }
}

extension StudioViewModel {
    // The fetcher keeps recent readings briefly during outages. Never substitute
    // a demo or another account when the selected account has no snapshot.
    var studioSnapshot: PaceSnapshot {
        if let cached = studioSnapshotCacheEntry,
           cached.live == liveSnapshot,
           cached.settings == displaySettings,
           cached.accounts == accounts,
           cached.now == clockNow {
            return cached.value
        }
        let customIDs = liveSnapshot.customProviders.map(\.id)
        let ids = Set(accounts.map(\.id) + customIDs)
        let readings = liveSnapshot.providers.filter {
            ids.contains($0.key) && !quotaAccountsAwaitingProfileReading.contains($0.key) && !studioQuotaWasSuperseded($0.value)
        }
        let value = PaceSnapshot(
            generatedAt: liveSnapshot.generatedAt,
            providers: readings,
            isLiveData: liveSnapshot.isLiveData,
            settings: displaySettings,
            customProviders: liveSnapshot.customProviders
        ).naming(accounts).projected(at: clockNow)
        studioSnapshotCacheEntry = StudioSnapshotCacheEntry(
            live: liveSnapshot,
            settings: displaySettings,
            accounts: accounts,
            now: clockNow,
            value: value
        )
        return value
    }

    func isCached(_ quota: ProviderQuota) -> Bool {
        guard let source = result(for: quota.provider, accountID: quota.id)?.source else { return true }
        return !source.isStandalone || liveSnapshot.isStale(at: clockNow)
    }

    func label(_ quota: ProviderQuota) -> String {
        return accounts.first { $0.id == quota.id }?.shortName
            ?? quota.accountLabel ?? (quota.isDefaultAccount ? "Primary" : "Account")
    }

    func openAccount(_ id: String, provider: TrackedProvider) {
        detailAccountID = id
        selection = .provider(provider)
    }

    func pin(_ account: ProviderAccount) {
        menuBarPrefs.selectedAccountID = account.id
        menuBarPrefs.selectedProvider = account.provider
        saveMenuBarPrefs()
    }

    var enabledAccounts: [ProviderAccount] {
        accounts.filter { displaySettings.isProviderEnabled($0.provider) }
    }

    func displayBinding<T>(_ key: WritableKeyPath<WidgetDisplaySettings,T>) -> Binding<T> {
        Binding(get: { self.displaySettings[keyPath: key] }, set: {
            self.displaySettings[keyPath: key] = $0
            self.applyDisplaySettings()
        })
    }
}

struct StudioSidebarView: View {
    @ObservedObject var model: StudioViewModel
    @AppStorage("studioSidebarProvidersExpanded") private var providersExpanded = true
    @FocusState private var focused: Bool
    @State private var hover: String?
    @State private var refreshHovered = false
    private var query: String { model.sidebarSearch.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var pages: [SidebarDestination] {
        let main = SidebarDestination.mainSections
        guard !query.isEmpty else { return main }
        return (main + [.customize, .pacing])
            .filter { $0.title.localizedCaseInsensitiveContains(query) }
    }
    private var providers: [TrackedProvider] {
        let matched = model.allProviders.filter { p in
            query.isEmpty ? model.displaySettings.isProviderEnabled(p) :
                p.displayName.localizedCaseInsensitiveContains(query)
        }
        let order = TrackedProvider.topUsedProviders
        return matched.sorted { lhs, rhs in
            let l = order.firstIndex(of: lhs) ?? Int.max
            let r = order.firstIndex(of: rhs) ?? Int.max
            return l == r ? lhs.displayName < rhs.displayName : l < r
        }
    }
    private var matches: [ProviderAccount] {
        guard !query.isEmpty else { return [] }
        return model.accounts.filter { (!$0.isDefault || $0.customName != nil) && $0.displayName.localizedCaseInsensitiveContains(query) }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                BrandMark(size: 26)
                Text("AgentPace").studioHeading(16)
                Spacer()
            }.padding(.horizontal, 14).frame(height: 44)
            search
            ScrollView {
                VStack(alignment: .leading, spacing: 1) {
                    ForEach(pages) { page in
                        if page == .providers {
                            providersGroup
                        } else {
                            row(page)
                        }
                    }
                    if !pages.contains(.providers) && !providers.isEmpty {
                        providersGroup
                    }
                    if !matches.isEmpty {
                        Text("Accounts")
                            .font(.system(size: 11, weight: .semibold)).foregroundStyle(StudioTheme.muted)
                            .padding(.leading, 8).padding(.top, 18).padding(.bottom, 5)
                        ForEach(matches) { account in
                            accountRow(account)
                        }
                    }
                    if pages.isEmpty && providers.isEmpty && matches.isEmpty {
                        Text("No matches").font(.system(size: 12)).foregroundStyle(StudioTheme.muted).padding()
                    }
                }.padding(.top, 8).padding(.horizontal, 8)
            }
            if query.isEmpty && model.showsOnboardingResume {
                onboardingResumeCard.padding(.horizontal, 8).padding(.bottom, 4)
            }
            if query.isEmpty {
                HStack(spacing: 4) {
                    row(.customize)
                        .frame(maxWidth: .infinity)
                    SidebarUpdateButton(model: model)
                }
                .padding(.horizontal, 8)
            }
            StudioRule().padding(.horizontal, 14).padding(.top, 8).padding(.bottom, 6)
            Button { Task { await model.refreshNow(forceReload: true) } } label: {
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    HStack(spacing: 7) {
                        Circle().fill(autoSyncColor).frame(width: 6, height: 6)
                        Text(syncText(at: context.date)).lineLimit(1)
                        Spacer(minLength: 4)
                        if model.isSyncing {
                            ProgressView().controlSize(.small).scaleEffect(0.72).frame(width: 14, height: 14)
                        } else {
                            Image(systemName: "arrow.clockwise")
                                .font(.system(size: 11.5, weight: .semibold))
                        }
                    }
                    .font(.system(size: 11)).foregroundStyle(StudioTheme.sub)
                    .padding(.horizontal, 9)
                    .frame(height: 28)
                    .frame(maxWidth: .infinity)
                    .background(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .fill(refreshHovered && !model.isSyncing ? StudioTheme.selection : StudioTheme.cardFill)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .strokeBorder(refreshHovered && !model.isSyncing ? StudioTheme.accent.opacity(0.45) : StudioTheme.cardBorder, lineWidth: 0.75)
                    )
                    .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                }
            }
            .buttonStyle(.plain)
            .onHover { refreshHovered = $0 }
            .disabled(model.isSyncing)
            .help(syncTooltip(at: Date()))
            .accessibilityLabel(accessibilitySyncLabel(at: Date()))
            .accessibilityHint(model.lastSyncSummary)
            .keyboardShortcut("r", modifiers: .command)
            .padding(.horizontal, 8).padding(.bottom, 10)
        }
        .frame(width: 216)
        .background(StudioTheme.sidebar.ignoresSafeArea())
        .overlay(alignment: .trailing) { StudioTheme.cardBorder.frame(width: 1).ignoresSafeArea() }
        .onAppear {
            DispatchQueue.main.async { focused = false }
        }
    }

    @ViewBuilder
    private var providersGroup: some View {
        let searching = !query.isEmpty
        let expanded = providersExpanded || searching
        let selected = model.selection == .providers
        let hovered = hover == SidebarDestination.providers.id
        Button {
            guard !searching else { return }
            withAnimation(.easeInOut(duration: 0.16)) {
                providersExpanded.toggle()
            }
            if providersExpanded && !isViewingProviderDetail {
                model.selection = .providers
            }
        } label: {
            HStack(spacing: 9) {
                Image(systemName: SidebarDestination.providers.symbol)
                    .font(.system(size: 15, weight: .regular))
                    .foregroundStyle(selected ? StudioTheme.accent : StudioTheme.sub).frame(width: 20)
                Text("Providers").lineLimit(1)
                    .foregroundStyle(selected ? StudioTheme.accent : StudioTheme.ink)
                Spacer(minLength: 0)
                Image(systemName: "chevron.right")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(StudioTheme.muted)
                    .rotationEffect(.degrees(expanded ? 90 : 0))
            }
            .font(.system(size: 13, weight: selected ? .medium : .regular))
            .padding(.horizontal, 8).frame(height: 32)
            .background(selected ? StudioTheme.sidebarSelection : hovered ? StudioTheme.softFill : .clear,
                        in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 ? SidebarDestination.providers.id : nil }
        .help(searching ? "Providers" : (expanded ? "Collapse providers" : "Expand providers"))
        .accessibilityLabel("Providers")
        .accessibilityValue(expanded ? "Expanded" : "Collapsed")
        .accessibilityHint(expanded ? "Collapse provider list" : "Expand provider list")
        .accessibilityAddTraits(selected ? .isSelected : [])

        if expanded {
            ForEach(providers) { row(.provider($0)) }
        }
    }

    private var isViewingProviderDetail: Bool {
        if case .provider = model.selection { return true }
        return model.selection == .providers
    }

    private var onboardingResumeCard: some View {
        HStack(spacing: 0) {
            Button { model.presentOnboarding() } label: {
                HStack(spacing: 8) {
                    Image(systemName: "checklist").font(.system(size: 13)).foregroundStyle(StudioTheme.sub).frame(width: 20)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(model.onboarding.status == .skipped ? "Resume setup guide" : "Continue setup guide")
                            .font(.system(size: 12.5, weight: .medium)).foregroundStyle(StudioTheme.ink).lineLimit(1)
                        Text("Step \(model.onboardingStepNumber) of \(model.onboardingTotalSteps) · \(model.onboarding.step.title)")
                            .font(.system(size: 10.5)).foregroundStyle(StudioTheme.muted).lineLimit(1)
                    }
                    Spacer(minLength: 0)
                }
                .padding(.leading, 8)
                .frame(height: 40)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Resume the setup guide where you left off")
            .accessibilityIdentifier("onboarding-resume")

            Button { model.hideOnboardingResumeCard() } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(StudioTheme.muted)
                    .frame(width: 24, height: 40)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Hide setup guide from sidebar")
            .accessibilityLabel("Hide setup guide from sidebar")
            .accessibilityIdentifier("onboarding-hide")
            .padding(.trailing, 2)
        }
        .background(StudioTheme.cardFill, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(StudioTheme.cardBorder, lineWidth: 0.75))
    }

    private var autoSyncColor: Color {
        if model.isSyncing { return StudioTheme.accent }
        return model.launchAgentInstalled ? StudioTheme.mint : StudioTheme.muted
    }
    private func syncAgeText(at now: Date) -> String? {
        guard let time = model.liveSnapshot.generatedAt else { return nil }
        let seconds = max(0, Int(now.timeIntervalSince(time)))
        if seconds < 5 { return "just now" }
        if seconds < 60 { return "\(seconds)s ago" }
        if seconds < 3600 { return "\(seconds / 60)m ago" }
        if seconds < 86400 { return "\(seconds / 3600)h ago" }
        return "\(seconds / 86400)d ago"
    }
    private func syncText(at now: Date) -> String {
        if model.isSyncing { return "Syncing…" }
        guard let age = syncAgeText(at: now) else { return "No snapshot yet" }
        return (model.fetchResults.contains { $0.source.isStandalone } ? "Synced " : "Snapshot ") + age
    }

    private var backgroundSyncText: String {
        model.launchAgentInstalled ? "Background sync on" : "Background sync off"
    }

    private func nextInAppSyncText(at now: Date) -> String? {
        guard let next = model.nextInAppSyncDate(at: now) else { return nil }
        return "Next in-app sync: \(next.formatted(date: .omitted, time: .shortened))"
    }

    private func syncTooltip(at now: Date) -> String {
        if model.isSyncing { return "Refreshing readings…" }
        var lines = [backgroundSyncText]
        lines.append("Last sync: \(syncAgeText(at: now) ?? "never")")
        if let next = nextInAppSyncText(at: now) { lines.append(next) }
        return lines.joined(separator: "\n")
    }

    private func accessibilitySyncLabel(at now: Date) -> String {
        if model.isSyncing { return "Refreshing readings" }
        let next = nextInAppSyncText(at: now).map { ". \($0)" } ?? ""
        return "Refresh readings. \(syncText(at: now)). \(backgroundSyncText)\(next)"
    }

    private var search: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass").font(.system(size: 12, weight: .medium)).foregroundStyle(StudioTheme.muted)
            TextField("Search", text: $model.sidebarSearch).textFieldStyle(.plain)
                .font(.system(size: 12.5)).foregroundStyle(StudioTheme.ink)
                .focused($focused)
                .onExitCommand { clearSearch() }
                .onSubmit {
                    if let first = pages.first { select(first) }
                    else if let p = providers.first { select(.provider(p)) }
                    else if let a = matches.first { select(.provider(a.provider), a.id) }
                }
            if query.isEmpty {
                Button { focused = true } label: { Text("⌘K").font(.system(size: 10.5, weight: .medium)) }
                    .buttonStyle(.plain).keyboardShortcut("k").help("Search Studio")
            } else {
                Button { clearSearch() } label: {
                    Image(systemName: "xmark.circle.fill").font(.system(size: 11)).foregroundStyle(StudioTheme.muted)
                }
                .buttonStyle(.plain).help("Clear search")
            }
        }
        .padding(.horizontal, 8).frame(height: 30)
        .background(StudioTheme.softFill, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous)
            .strokeBorder(focused ? StudioTheme.accent : StudioTheme.cardBorder.opacity(0.8), lineWidth: focused ? 1.5 : 0.75))
        .padding(.horizontal, 12)
    }

    private func clearSearch() { model.sidebarSearch = ""; focused = false }
    private func select(_ page: SidebarDestination, _ account: String? = nil) {
        if case .provider(let p) = page {
            let id = account ?? model.studioSnapshot.quota(for: p)?.id ?? p.id
            model.openAccount(id, provider: p)
        } else if page == .customize {
            model.openSettings()
        } else {
            if page == .pacing { model.pacingReturn = .overview }
            model.selection = page
        }
        clearSearch()
    }

    private func accountRow(_ account: ProviderAccount) -> some View {
        let selected = model.selection == .provider(account.provider) && model.detailAccountID == account.id
        let hovered = hover == "account-\(account.id)"
        return Button { select(.provider(account.provider), account.id) } label: {
            HStack(spacing: 9) {
                ProviderIconView(provider: account.provider, size: 17).frame(width: 20)
                Text(account.accountDisplayTitle).lineLimit(1)
                    .foregroundStyle(selected ? StudioTheme.accent : StudioTheme.ink)
                Spacer(minLength: 0)
            }
            .font(.system(size: 13, weight: selected ? .medium : .regular))
            .padding(.horizontal, 8).frame(height: 32)
            .background(selected ? StudioTheme.sidebarSelection : hovered ? StudioTheme.softFill : .clear,
                        in: RoundedRectangle(cornerRadius: 7, style: .continuous)).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 ? "account-\(account.id)" : nil }
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func providerIndent(_ page: SidebarDestination) -> CGFloat {
        if case .provider = page { return 12 }
        return 0
    }

    private func row(_ page: SidebarDestination) -> some View {
        let selection = model.selection ?? .overview
        let pacingDetail = selection == .pacing
        let selected: Bool
        if page == .customize {
            selected = model.isSettingsPresented
        } else {
            selected = model.selection == page || (page == .overview && pacingDetail)
        }
        return Button { select(page) } label: {
            HStack(spacing: 9) {
                if case .provider(let p) = page {
                    ProviderIconView(provider: p, size: 17).frame(width: 20)
                } else {
                    Image(systemName: page.symbol).font(.system(size: 15, weight: .regular))
                        .foregroundStyle(selected ? StudioTheme.accent : StudioTheme.sub).frame(width: 20)
                }
                Text(page.title).lineLimit(1)
                    .foregroundStyle(selected ? StudioTheme.accent : StudioTheme.ink)
                Spacer(minLength: 0)
                if case .provider(let p) = page {
                    let count = model.accounts(for: p).count
                    if count > 1 {
                        Text("\(count)").font(.system(size: 10.5, weight: .medium)).foregroundStyle(StudioTheme.muted)
                            .padding(.horizontal, 6).padding(.vertical, 1)
                            .background(StudioTheme.softFill, in: Capsule())
                    }
                }
            }
            .padding(.leading, providerIndent(page))
            .font(.system(size: 13, weight: selected ? .medium : .regular))
            .padding(.horizontal, 8).frame(height: 32)
            .background(selected ? StudioTheme.sidebarSelection : hover == page.id ? StudioTheme.softFill : .clear,
                        in: RoundedRectangle(cornerRadius: 7, style: .continuous)).contentShape(Rectangle())
        }.buttonStyle(.plain).onHover { hover = $0 ? page.id : nil }.accessibilityAddTraits(selected ? .isSelected : [])
    }
}

// Render the seeded illustration at a fixed resolution, independent of window
// resizing, account changes, and the once-a-minute clock.
struct StudioLandscape: View {
    let backdrop: StageBackdrop
    var banner = false
    @MainActor private static let cache = NSCache<NSString, NSImage>()

    var body: some View {
        Image(nsImage: rendered()).resizable().accessibilityHidden(true).allowsHitTesting(false)
    }

    @MainActor private func rendered() -> NSImage {
        let key = "\(backdrop.id)-\(banner)" as NSString
        if let image = Self.cache.object(forKey: key) { return image }
        let art = Canvas { context, size in paint(&context, size) }
            .frame(width: 1200, height: banner ? 250 : 790)
        let renderer = ImageRenderer(content: art)
        renderer.scale = 2
        guard let image = renderer.nsImage else { return NSImage() }
        Self.cache.setObject(image, forKey: key)
        return image
    }

    private var colors: [Color] {
        let hex: String
        switch backdrop {
        case .sequoia: hex = "aed5e1 fff2d6 fff5ca 98b9c1 6b9aa6 427c87 245967 103e4b"
        case .midnight: hex = "112038 416785 e2f5f8 3d5d78 2b5069 21405a 122e43 0b1c2a"
        case .sunset: hex = "e59e7c ffe1b5 ffe6aa da9174 b66957 8b5355 553e4b 302f3d"
        case .studio: hex = "a7b3bc e2e8eb f6f7f8 acb9bf 94a6af 83949d 6d808c 556b78"
        }
        return hex.split(separator: " ").map { Color(agentPaceHex: String($0)) ?? .clear }
    }

    private func paint(_ context: inout GraphicsContext, _ size: CGSize) {
        var seed = 92
        func random() -> CGFloat {
            seed = seed * 16807 % 2147483647
            return CGFloat(seed) / 2147483647
        }
        let c = colors, w = size.width, h = size.height
        let rect = Path(CGRect(origin: .zero, size: size))
        context.fill(rect, with: .linearGradient(Gradient(colors: [c[0], c[1]]), startPoint: .zero, endPoint: CGPoint(x: 0, y: h * 0.64)))
        let sun = CGPoint(x: banner ? 792 : 784, y: banner ? 70 : 242)
        let r: CGFloat = banner ? 31 : 66
        context.fill(rect, with: .radialGradient(Gradient(colors: [c[2].opacity(0.73), c[2].opacity(0)]),
                                                 center: sun, startRadius: 0, endRadius: 4 * r))
        context.fill(Path(ellipseIn: CGRect(x: sun.x-r, y: sun.y-r, width: r*2, height: r*2)), with: .color(c[2]))
        if backdrop == .midnight {
            for _ in 0..<190 {
                context.fill(Path(CGRect(x: random()*w, y: random()*h*0.48, width: random()*1.7, height: 1)), with: .color(.white.opacity(0.6)))
            }
        }
        for _ in 0..<80 {
            let streak = CGRect(x: random()*w, y: random()*h*0.51, width: 30+random()*175, height: 0.2+random()*1.3)
            context.fill(Path(streak), with: .color(c[2].opacity(0.16)))
        }
        for layer in 0..<5 {
            let d = CGFloat(layer)
            func ridge(_ x: CGFloat) -> CGFloat {
                let t = x / w
                var y = 0.40 + 0.085*d - abs(t-0.66)*(0.35+0.15*d)
                y += 0.056*sin(16*t+d*3.1) + 0.022*sin(32*t+d*2)
                y += 0.009*cos(88*t+d*5) + 0.004*sin(177*t+d)
                return h*y
            }
            var path = Path()
            path.move(to: CGPoint(x: 0, y: h))
            for x in stride(from: CGFloat.zero, through: w, by: 1) {
                path.addLine(to: CGPoint(x: x, y: ridge(x)+random()*2))
            }
            path.addLine(to: CGPoint(x: w, y: h))
            path.closeSubpath()
            context.fill(path, with: .color(c[layer+3]))
            if layer > 0 {
                var trees = Path()
                var x: CGFloat = 0
                while x < w {
                    let height = (1+random()*random()*d*d*1.9)*(banner ? 1 : 1.75)
                    let base = ridge(x)+3
                    trees.move(to: CGPoint(x: x, y: base-height))
                    for side: CGFloat in [1, -1] {
                        for i in 1...8 {
                            let j = CGFloat(side == 1 ? i : 9-i)
                            let edge = height*(0.012+j*0.019)*(0.64+0.6*random())
                            trees.addLine(to: CGPoint(x: x+side*edge, y: base-height*(1-0.116*j)))
                            trees.addLine(to: CGPoint(x: x+side*height*j*0.008, y: base-height*(1-0.11*j)))
                        }
                        trees.addLine(to: CGPoint(x: x, y: side == 1 ? base+1 : base-height))
                    }
                    x += 0.6+random()*1.7
                }
                context.fill(trees, with: .color(c[layer+3]))
            }
            let fog = Gradient(colors: [c[1].opacity(0), c[1].opacity(layer == 4 ? 0.08 : 0.396)])
            context.fill(rect, with: .linearGradient(fog, startPoint: CGPoint(x: 0, y: h*(0.28+d*0.05)),
                                                     endPoint: CGPoint(x: 0, y: h*(0.6+d*0.064))))
        }
        let birds: [(CGFloat,CGFloat,CGFloat)] = [(603,58,8),(627,47,5),(645,61,4),(579,72,4),(681,39,3)]
        for (x,y,k) in birds {
            let v = banner ? y : y*3.5
            var bird = Path()
            bird.move(to: CGPoint(x: x-k, y: v-2))
            bird.addQuadCurve(to: CGPoint(x: x, y: v+2), control: CGPoint(x: x-2, y: v-2))
            bird.addQuadCurve(to: CGPoint(x: x+k, y: v-3), control: CGPoint(x: x+2, y: v-3))
            context.stroke(bird, with: .color(c[7]), lineWidth: 1.35)
        }
    }
}

// MARK: - Dev Build Marking

/// Colour and names that tell a local dev build apart from the installed app.
enum DevBuild {
    static let isMarked = AppVariant.isProfileBuild

    static let nsColor: NSColor = {
        let hex = Int(AppVariant.buildColorHex.dropFirst(), radix: 16) ?? 0xC2410C
        return NSColor(
            srgbRed: CGFloat(hex >> 16 & 255) / 255,
            green: CGFloat(hex >> 8 & 255) / 255,
            blue: CGFloat(hex & 255) / 255,
            alpha: 1
        )
    }()

    static var color: Color { Color(nsColor: nsColor) }

    static var label: String {
        AppVariant.buildLabel.isEmpty ? AppVariant.displayName : AppVariant.buildLabel
    }

    /// Profile name cut to fit the menu bar.
    static var shortName: String {
        let name = AppVariant.profile.isEmpty ? "DEV" : AppVariant.profile
        // Keep the end: similar branch names usually differ there.
        return name.count > 14 ? "\(name.prefix(7))…\(name.suffix(6))" : name
    }
}

struct DevBuildBadge: View {
    var body: some View {
        Text(DevBuild.label)
            .font(.system(size: 11, weight: .semibold))
            .lineLimit(1)
            .truncationMode(.middle)
            .foregroundStyle(.white)
            .padding(.horizontal, 10)
            .frame(height: 22)
            .background(Capsule().fill(DevBuild.color))
    }
}

struct DevBuildStripe: View {
    var body: some View {
        DevBuild.color.frame(height: 3)
    }
}
