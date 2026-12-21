import AppKit
import Foundation
import SwiftUI
import UniformTypeIdentifiers
import WidgetKit

// MARK: - Entry Point (CLI + Studio + Menu Bar)

@main
enum AgentPaceEntryPoint {
    static func main() {
        let args = CommandLine.arguments

        if args.contains("--sync-once") {
            let sem = DispatchSemaphore(value: 0)
            var exitCode: Int32 = 1
            let forceReload = args.contains("--force")

            Task.detached(priority: .userInitiated) {
                defer { sem.signal() }
                let prefs = FetchPreferences.loadFromDefaults()
                let general = GeneralPreferences.loadFromDefaults()
                if general.lowPowerModeThrottle && ProcessInfo.processInfo.isLowPowerModeEnabled && !forceReload {
                    // Throttle background syncs under Low Power Mode to at most once every 30 min
                    if let existing = SnapshotStore.loadSnapshot(),
                       let gen = existing.generatedAt,
                       Date().timeIntervalSince(gen) < 30 * 60 {
                        print("AgentPace skipped sync (Low Power Mode active, snapshot <30m old)")
                        fflush(stdout)
                        exitCode = 0
                        return
                    }
                }

                let start = CFAbsoluteTimeGetCurrent()
                let (snapshot, results) = await StandaloneQuotaFetcher.fetchAll(preferences: prefs, forceRefresh: forceReload)
                let totalMs = (CFAbsoluteTimeGetCurrent() - start) * 1000.0

                if snapshot.isLiveData {
                    let changed: Bool
                    do {
                        changed = try SnapshotStore.saveNormalizedSnapshot(snapshot, forceWrite: forceReload)
                    } catch {
                        fputs("AgentPace: fetched quotas but could not save the snapshot: \(error.localizedDescription)\n", stderr)
                        return
                    }
                    QuotaNotificationManager.shared.evaluate(
                        snapshot: snapshot,
                        notifPrefs: NotificationPreferences.loadFromDefaults(),
                        displaySettings: snapshot.settings
                    )
                    if changed || forceReload {
                        WidgetCenter.shared.reloadAllTimelines()
                    }
                    let summary = results.map { r in
                        "\(r.provider.rawValue)=\(r.source.rawValue)(\(Int(r.elapsedMs))ms)"
                    }.joined(separator: " ")
                    print("AgentPace synced in \(Int(totalMs))ms [\(summary)] written=\(changed)")
                    fflush(stdout)
                    exitCode = 0
                } else {
                    fputs("AgentPace: no provider quota available.\n", stderr)
                    exitCode = 1
                }
            }

            _ = sem.wait(timeout: .now() + 12)
            exit(exitCode)
        }

        if let idx = args.firstIndex(of: "--export-showcase"), idx + 1 < args.count {
            let outputPath = args[idx + 1]
            let themeDark = args.contains("--dark")
            let iconOnly = args.contains("--icon-only")
            let _ = NSApplication.shared
            var snapshot: PaceSnapshot
            if args.contains("--demo") {
                snapshot = PaceSnapshot.demo(.realistic)
            } else {
                snapshot = SnapshotStore.loadSnapshot() ?? .unavailable
            }
            if iconOnly {
                snapshot = snapshot.withSettings(.iconOnlyPreset)
            }
            let ok = MainActor.assumeIsolated {
                ShowcaseExporter.exportPNG(
                    snapshot: snapshot,
                    provider: .codex,
                    backdrop: .sequoia,
                    colorScheme: themeDark ? .dark : .light,
                    to: URL(fileURLWithPath: outputPath)
                )
            }
            exit(ok ? 0 : 1)
        }

        AgentPaceApp.main()
    }
}

// MARK: - SwiftUI macOS App (Static Scene Graph + Native AppKit Menu Bar Controller)

struct AgentPaceApp: App {
    @NSApplicationDelegateAdaptor(AgentPaceAppDelegate.self) private var appDelegate

    var body: some Scene {
        WindowGroup("AgentPace", id: "studio") {
            StudioRootView(model: StudioViewModel.shared)
                .frame(minWidth: 960, idealWidth: 1080, minHeight: 700, idealHeight: 820)
                .task {
                    await StudioViewModel.shared.refreshOnLaunchIfNeeded()
                }
        }
        .defaultSize(width: 1210, height: 820)
        .windowStyle(.hiddenTitleBar)
        .windowResizability(.contentMinSize)
    }
}

// MARK: - AppDelegate & Menu Bar Controller

@MainActor
final class AgentPaceAppDelegate: NSObject, NSApplicationDelegate, NSPopoverDelegate {
    private var statusItem: NSStatusItem?
    private var popover: NSPopover?
    private var fallbackStudioWindow: NSWindow?
    private var lastRenderKey: String = ""
    private var appearanceObserver: NSKeyValueObservation?
    private var buttonAppearanceObserver: NSKeyValueObservation?

    func applicationDidFinishLaunching(_ notification: Notification) {
        installNativeMenuItems()
        StatusBarBridge.shared.onUpdate = { [weak self] in
            self?.syncStatusBar()
        }
        appearanceObserver = NSApp.observe(\.effectiveAppearance, options: [.new]) { [weak self] _, _ in
            Task { @MainActor [weak self] in
                self?.lastRenderKey = ""
                self?.syncStatusBar()
            }
        }
        syncStatusBar()
    }

    func applicationWillTerminate(_ notification: Notification) {
        appearanceObserver?.invalidate()
        appearanceObserver = nil
        buttonAppearanceObserver?.invalidate()
        buttonAppearanceObserver = nil
        popover?.close()
        popover = nil
        if let item = statusItem {
            NSStatusBar.system.removeStatusItem(item)
            statusItem = nil
        }
    }

    func syncStatusBar() {
        let model = StudioViewModel.shared
        guard model.menuBarPrefs.enabled else {
            popover?.close()
            popover = nil
            if let item = statusItem {
                buttonAppearanceObserver?.invalidate()
                buttonAppearanceObserver = nil
                NSStatusBar.system.removeStatusItem(item)
                statusItem = nil
                lastRenderKey = ""
            }
            return
        }

        if statusItem == nil {
            let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
            if let btn = item.button {
                btn.target = self
                btn.action = #selector(togglePopover(_:))
                btn.sendAction(on: [.leftMouseUp, .rightMouseUp])
                // The menu bar's tint follows the desktop wallpaper and is not
                // reflected by NSApp.effectiveAppearance (the app can be in
                // light mode over a dark menu bar). Track the status button's
                // own appearance instead so the label stays legible.
                buttonAppearanceObserver = btn.observe(\.effectiveAppearance, options: [.new]) { [weak self] _, _ in
                    Task { @MainActor [weak self] in
                        self?.syncStatusBar()
                    }
                }
            }
            statusItem = item
            lastRenderKey = ""
        }

        let menuBarAppearance = statusItem?.button?.effectiveAppearance ?? NSApp.effectiveAppearance
        let isDark = menuBarAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua

        if model.menuBarPrefs.style == .appIcon {
            let iconStyle = model.menuBarPrefs.appIconStyle
            let key = "appIcon|\(iconStyle.rawValue)"
            guard key != lastRenderKey else { return }
            lastRenderKey = key
            statusItem?.button?.title = ""
            statusItem?.button?.toolTip = "AgentPace: All Accounts"
            statusItem?.button?.image = MenuBarLabelRenderer.renderAppIcon(style: iconStyle)
            return
        }

        guard let quota = model.menuBarQuota else {
            lastRenderKey = ""
            statusItem?.button?.image = nil
            statusItem?.button?.title = "--"
            statusItem?.button?.toolTip = "AgentPace: No quota data"
            return
        }
        let sPct = quota.session.displayedRoundedPercent(showUsed: model.displaySettings.showUsedPercent)
        let wPct = quota.weekly.displayedRoundedPercent(showUsed: model.displaySettings.showUsedPercent)
        let sDelta = quota.session.signedPaceDeltaString(
            reserveIsPositive: model.menuBarPrefs.reserveIsPositive,
            at: model.clockNow,
            schedule: model.displaySettings.paceSchedule
        )
        let wDelta = quota.weekly.signedPaceDeltaString(
            reserveIsPositive: model.menuBarPrefs.reserveIsPositive,
            at: model.clockNow,
            schedule: model.displaySettings.paceSchedule
        )
        let key = "\(quota.accountID)|\(quota.displayTitle)|\(model.menuBarPrefs.style.rawValue)|\(model.menuBarPrefs.showPaceDelta)|\(model.menuBarPrefs.colorPaceIndicator)|\(sPct)|\(wPct)|\(sDelta)|\(wDelta)|\(isDark)"
        guard key != lastRenderKey else { return }
        lastRenderKey = key

        let img = MenuBarLabelRenderer.render(
            quota: quota,
            prefs: model.menuBarPrefs,
            displaySettings: model.displaySettings,
            now: model.clockNow,
            forDarkBackground: isDark
        )
        statusItem?.button?.title = ""
        statusItem?.button?.toolTip = quota.displayTitle
        statusItem?.button?.image = img
    }

    @objc private func togglePopover(_ sender: AnyObject?) {
        guard let button = statusItem?.button else { return }
        if let pop = popover, pop.isShown {
            pop.performClose(sender)
            return
        }

        let pop = NSPopover()
        pop.behavior = .transient
        pop.animates = true
        pop.delegate = self
        let contentView = MenuBarPopoverView(model: StudioViewModel.shared, close: { [weak pop] in
            pop?.performClose(nil)
        }) { [weak self] in
            self?.popover?.performClose(nil)
            self?.openStudioWindow()
        }
        let host = NSHostingController(rootView: contentView)
        pop.contentViewController = host
        popover = pop
        pop.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        pop.contentViewController?.view.window?.makeKey()
    }

    func popoverDidClose(_ notification: Notification) {
        // Release the SwiftUI hosting tree immediately when closed so background RAM stays minimal.
        popover?.contentViewController = nil
        popover = nil
    }

    func openStudioWindow() {
        NSApp.activate(ignoringOtherApps: true)
        for win in NSApp.windows where !(win is NSPanel) && win.title == "AgentPace" {
            win.makeKeyAndOrderFront(nil)
            return
        }
        if let existing = fallbackStudioWindow {
            existing.makeKeyAndOrderFront(nil)
            return
        }
        let host = NSHostingController(
            rootView: StudioRootView(model: StudioViewModel.shared)
                .frame(minWidth: 960, idealWidth: 1080, minHeight: 700, idealHeight: 820)
        )
        let win = NSWindow(contentViewController: host)
        win.title = "AgentPace"
        win.setContentSize(NSSize(width: 1080, height: 820))
        win.styleMask = [.titled, .closable, .miniaturizable, .resizable]
        win.isReleasedWhenClosed = false
        win.center()
        win.makeKeyAndOrderFront(nil)
        fallbackStudioWindow = win
    }

    private func installNativeMenuItems() {
        guard let mainMenu = NSApp.mainMenu else { return }
        if mainMenu.items.contains(where: { $0.title == "AgentPace" && $0 != mainMenu.items.first }) {
            return
        }
        let item = NSMenuItem(title: "AgentPace", action: nil, keyEquivalent: "")
        let submenu = NSMenu(title: "AgentPace")

        let updateItem = NSMenuItem(title: "Check for Updates…", action: #selector(menuCheckForUpdates), keyEquivalent: "")
        updateItem.target = self
        submenu.addItem(updateItem)
        submenu.addItem(.separator())

        let syncItem = NSMenuItem(title: "Sync & Reload Now", action: #selector(menuSyncNow), keyEquivalent: "r")
        syncItem.target = self
        submenu.addItem(syncItem)

        let exportItem = NSMenuItem(title: "Export Showcase PNG…", action: #selector(menuExportPNG), keyEquivalent: "E")
        exportItem.keyEquivalentModifierMask = [.command, .shift]
        exportItem.target = self
        submenu.addItem(exportItem)

        item.submenu = submenu
        let insertIndex = min(2, mainMenu.items.count)
        mainMenu.insertItem(item, at: insertIndex)
    }

    @objc private func menuCheckForUpdates() {
        openStudioWindow()
        StudioViewModel.shared.openAboutAndCheckForUpdates()
    }

    @objc private func menuSyncNow() {
        Task { await StudioViewModel.shared.refreshNow(forceReload: true) }
    }

    @objc private func menuExportPNG() {
        StudioViewModel.shared.exportShowcaseImage()
    }
}

@MainActor
final class StatusBarBridge {
    static let shared = StatusBarBridge()
    var onUpdate: (() -> Void)?
    func notifyChanged() {
        onUpdate?()
    }
}

// MARK: - Navigation & Studio Enums

enum SidebarDestination: Hashable, Identifiable {
    case overview, providers, widgets, pacing, notifications, customize
    case menuBar, general, security, about
    case provider(TrackedProvider)

    var id: String { title }

    var title: String {
        switch self {
        case .overview: return "Overview"
        case .providers: return "Providers"
        case .widgets: return "Widgets"
        case .pacing: return "Pacing"
        case .notifications: return "Alerts"
        case .customize: return "Settings"
        case .menuBar: return "Menu Bar"
        case .general: return "General"
        case .security: return "Sync & Security"
        case .about: return "About"
        case .provider(let provider): return provider.displayName
        }
    }

    var symbol: String {
        switch self {
        case .overview: return "square.grid.2x2"
        case .providers, .provider: return "square.stack.3d.up"
        case .widgets: return "rectangle.3.group"
        case .pacing: return "chart.xyaxis.line"
        case .notifications: return "bell"
        case .customize: return "gearshape"
        case .menuBar: return "menubar.rectangle"
        case .general: return "slider.horizontal.3"
        case .security: return "lock.shield"
        case .about: return "info.circle"
        }
    }

    static let mainSections: [Self] = [.overview, .providers, .widgets]
    static let advanced: [Self] = [.general, .menuBar, .notifications, .security, .about]
}

enum SettingsSection: String, CaseIterable, Identifiable {
    case widgets = "Widgets"
    case app = "Application"

    var id: String { rawValue }
}

enum StageBackdrop: String, CaseIterable, Identifiable {
    case sequoia = "Sequoia"
    case midnight = "Midnight"
    case sunset = "Sunset"
    case studio = "Studio"

    var id: String { rawValue }

    var gradient: LinearGradient {
        switch self {
        case .sequoia:
            return LinearGradient(
                colors: [Color(red: 0.14, green: 0.25, blue: 0.19), Color(red: 0.09, green: 0.18, blue: 0.19), Color(red: 0.09, green: 0.14, blue: 0.22)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        case .midnight:
            return LinearGradient(
                colors: [Color(red: 0.08, green: 0.10, blue: 0.19), Color(red: 0.13, green: 0.11, blue: 0.25), Color(red: 0.06, green: 0.08, blue: 0.14)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        case .sunset:
            return LinearGradient(
                colors: [Color(red: 0.30, green: 0.16, blue: 0.23), Color(red: 0.42, green: 0.22, blue: 0.20), Color(red: 0.18, green: 0.14, blue: 0.26)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        case .studio:
            return LinearGradient(
                colors: [Color.secondary.opacity(0.14), Color.secondary.opacity(0.08)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        }
    }
}

enum WidgetAppearanceMode: String, CaseIterable, Identifiable {
    case system = "System"
    case light = "Light"
    case dark = "Dark"

    var id: String { rawValue }

    var scheme: ColorScheme? {
        switch self {
        case .system: return nil
        case .light: return .light
        case .dark: return .dark
        }
    }
}

enum DataPreviewMode: String, CaseIterable, Identifiable {
    case live = "Live"
    case balanced = "Balanced"
    case burningHot = "Heavy Burn"
    case freshReset = "Fresh Reset"

    var id: String { rawValue }
}

enum ShowcaseWidgetKind: String, CaseIterable, Identifiable {
    case paceTickBars = "Pace-Tick Bars"
    case dualSplitTiles = "Dual Split Tiles"
    case nativeTwinRings = "Native Twin Rings"
    case countdownTimeline = "Countdown Timeline"
    case compactAll = "3-in-1 Compact Stack"
    case largeAll = "All-in-One Overview"
    case lockScreen = "Lock Screen pace"

    var id: String { rawValue }
    var title: String { rawValue }

    var symbol: String {
        switch self {
        case .paceTickBars: return "chart.bar.xaxis"
        case .dualSplitTiles: return "rectangle.split.2x1"
        case .nativeTwinRings: return "circle.circle"
        case .countdownTimeline: return "timer"
        case .compactAll: return "square.stack"
        case .largeAll: return "rectangle.grid.2x2"
        case .lockScreen: return "lock"
        }
    }

    var tagline: String {
        switch self {
        case .lockScreen: return "Session and weekly pace on the iPhone Lock Screen."
        case .compactAll: return "Compact rows for all 3 providers with percentages, reset times, and pace bars."
        case .dualSplitTiles: return "Two-column monochrome layout with large percentages and reset times."
        case .paceTickBars: return "Session and weekly bars with pace ticks and reset times."
        case .nativeTwinRings: return "Circular rings with an even-pace dot on each track."
        case .countdownTimeline: return "Shows reset countdowns first, along with remaining quota and pace."
        case .largeAll: return "Large layout with full countdowns and reset times for all 3 providers."
        }
    }

    var sizeLabel: String {
        if self == .lockScreen { return "Rectangular" }
        return self == .largeAll ? "Large" : "Medium"
    }

    var isAllProviders: Bool {
        self == .compactAll || self == .largeAll
    }

    var widgetSize: CGSize {
        if self == .lockScreen { return CGSize(width: 174, height: 76) }
        return self == .largeAll ? CGSize(width: 338, height: 332) : CGSize(width: 338, height: 158)
    }
}

// MARK: - Studio ViewModel & Coordinator

struct StudioSnapshotCacheEntry {
    let live: PaceSnapshot
    let settings: WidgetDisplaySettings
    let accounts: [ProviderAccount]
    let now: Date
    let value: PaceSnapshot
}

@MainActor
final class StudioViewModel: ObservableObject {
    static let shared = StudioViewModel()

    @Published var selection: SidebarDestination? = .overview
    @Published var settingsSection: SettingsSection = .widgets
    @Published var sidebarSearch: String = ""

    @Published var liveSnapshot: PaceSnapshot = SnapshotStore.loadSnapshot() ?? .unavailable
    @Published var fetchResults: [ProviderFetchResult] = []
    @Published var accounts: [ProviderAccount] = ProviderAccountStore.loadFromDefaults()
    @Published var detailAccountID = ""
    @Published var widgetAccountID = ""
    @Published var labAccountID = ""
    @Published var pacingReturn: SidebarDestination = .overview
    @Published var widgetKind: ShowcaseWidgetKind = .paceTickBars
    @Published var lastCheck: Date?
    @Published var dataMode: DataPreviewMode = .live
    @Published var backdrop: StageBackdrop = .sequoia
    @Published var appearance: WidgetAppearanceMode = .light
    @Published var isSyncing: Bool = false
    @Published var lastSyncSummary: String = "Ready"
    @Published var lastSyncMs: Int?
    @Published var launchAgentInstalled: Bool = false
    @Published var launchAtLogin: Bool = SystemIntegrationHelper.isLaunchAtLoginEnabled

    @Published var allowClaudeKeychainOAuth: Bool = FetchPreferences.loadFromDefaults().allowClaudeKeychainOAuth
    @Published var disableKeychainAccess: Bool = FetchPreferences.loadFromDefaults().disableKeychainAccess

    @Published var displaySettings: WidgetDisplaySettings = WidgetDisplaySettings.loadFromDefaults()
    @Published var menuBarPrefs: MenuBarPreferences = MenuBarPreferences.loadFromDefaults()
    @Published var notificationPrefs: NotificationPreferences = NotificationPreferences.loadFromDefaults()
    @Published var generalPrefs: GeneralPreferences = GeneralPreferences.loadFromDefaults()
    @Published var updateChannel: UpdateChannel = AppUpdateChecker.loadSavedChannel()
    @Published var updateState: UpdateCheckState = .idle
    @Published var onboarding: OnboardingProgress = .loadFromDefaults()
    @Published var onboardingPrefs: OnboardingPreferences = .loadFromDefaults()
    @Published var isOnboardingPresented: Bool = false

    @Published var httpServerRunning: Bool = false
    @Published var httpServerToken: String = LocalSnapshotHTTPServer.shared.currentToken()
    @Published var showServerToken: Bool = false

    @Published var inspectedWidget: ShowcaseWidgetKind?
    @Published var toastMessage: String?
    @Published var clockNow: Date = Date()

    private let watcher = SnapshotDirectoryWatcher()
    private var clockTimer: Timer?
    private var autoRefreshTimer: Timer?
    private var hasRunInitialLaunchSync: Bool = false
    private var pendingRefresh = false
    private var pendingForceRefresh = false
    var studioSnapshotCacheEntry: StudioSnapshotCacheEntry?

    init() {
        checkLaunchAgent()
        startWatchers()
        if generalPrefs.httpServerEnabled {
            startHTTPServer()
        }
    }

    func refreshOnLaunchIfNeeded() async {
        guard !hasRunInitialLaunchSync else { return }
        hasRunInitialLaunchSync = true
        QuotaNotificationManager.shared.requestAuthorizationIfNeeded()
        // Respect the recent-snapshot reuse window at launch: the LaunchAgent
        // usually synced seconds ago, and a forced refetch would stall startup
        // on slow CLI/network round trips for identical data.
        await refreshNow(forceReload: false)
    }

    var activeSnapshot: PaceSnapshot {
        let base: PaceSnapshot
        switch dataMode {
        case .live: base = studioSnapshot
        case .balanced: base = PaceSnapshot.demo(.realistic, now: clockNow)
        case .burningHot: base = PaceSnapshot.demo(.burningHot, now: clockNow)
        case .freshReset: base = PaceSnapshot.demo(.freshReset, now: clockNow)
        }
        return base.withSettings(displaySettings)
    }

    var menuBarQuota: ProviderQuota? {
        let snapshot = studioSnapshot
        // A pinned account is exact: if it has no reading, show no data for it
        // rather than silently falling back to the primary account's quota.
        if let selectedID = menuBarPrefs.selectedAccountIDRaw, !selectedID.isEmpty,
           let pinned = displayAccounts.first(where: { $0.id == selectedID }),
           displaySettings.isProviderEnabled(pinned.provider) {
            return snapshot.quota(forAccountID: pinned.id)
        }
        let target = menuBarPrefs.selectedProvider
        if displaySettings.isProviderEnabled(target), let targetQuota = snapshot.quota(for: target) {
            return targetQuota
        }
        return snapshot.orderedProviders.first
    }

    var allProviders: [TrackedProvider] {
        liveSnapshot.availableProviders
    }

    /// Stored accounts plus synthesized primary accounts for discovered custom providers.
    var displayAccounts: [ProviderAccount] {
        let customDefaults = allProviders
            .filter { $0.isCustom }
            .map { ProviderAccount.defaultAccount(for: $0) }
        let existing = Set(accounts.map(\.id))
        return accounts + customDefaults.filter { !existing.contains($0.id) }
    }

    var enabledProviderCount: Int {
        allProviders.filter { displaySettings.isProviderEnabled($0) }.count
    }

    func isProviderLive(_ provider: TrackedProvider) -> Bool {
        displaySettings.isProviderEnabled(provider) && liveSnapshot.quota(for: provider) != nil
    }

    func accounts(for provider: TrackedProvider) -> [ProviderAccount] {
        let resolved = ProviderAccountStore.accounts(for: provider, in: accounts)
        if resolved.isEmpty {
            return [ProviderAccount.defaultAccount(for: provider)]
        }
        return resolved
    }

    func result(for provider: TrackedProvider, accountID: String? = nil) -> ProviderFetchResult? {
        if let accountID {
            return fetchResults.first(where: { $0.accountID == accountID })
        }
        return fetchResults.first(where: { $0.provider == provider && $0.accountID == provider.rawValue })
            ?? fetchResults.first(where: { $0.provider == provider })
    }

    func addAccount(for provider: TrackedProvider) {
        guard !provider.isCustom else {
            showToast("Custom providers use a single drop-in JSON file")
            return
        }
        guard let added = ProviderAccountStore.addAccount(for: provider, label: "", to: accounts) else {
            showToast("Up to \(ProviderAccountStore.maxAccountsPerProvider) accounts per provider")
            return
        }
        detailAccountID = added.account.id
        accounts = added.accounts
        ProviderAccountStore.saveToDefaults(accounts)
        showToast("Added a new \(provider.displayName) account")
        Task { await refreshNow(forceReload: true) }
    }

    func updateAccount(_ account: ProviderAccount) {
        guard let idx = accounts.firstIndex(where: { $0.id == account.id }) else { return }
        accounts[idx] = ProviderAccount(
            id: account.id,
            provider: account.provider,
            label: account.label,
            configDirectory: account.configDirectory,
            customDropInPath: account.customDropInPath
        )
        ProviderAccountStore.saveToDefaults(accounts)
    }

    func removeAccount(id: String) {
        guard let target = accounts.first(where: { $0.id == id }), !target.isDefault else { return }
        if target.provider == .openrouter {
            ProviderCredentialStore.deleteToken(for: target)
        }
        if target.provider.connectionStyle == .inAppUsage {
            InAppUsageStore.clear(for: id)
        }
        accounts = ProviderAccountStore.removeAccount(id: id, from: accounts)
        ProviderAccountStore.saveToDefaults(accounts)
        if menuBarPrefs.selectedAccountID == id {
            menuBarPrefs.selectedAccountID = target.provider.rawValue
            saveMenuBarPrefs()
        }
        showToast("Removed account")
        Task { await refreshNow(forceReload: true) }
    }

    /// Drops an account's reading immediately so an explicit Disconnect/Clear is not
    /// resurrected by the fetcher's 15-minute transient-failure fallback.
    func forgetQuota(accountID: String) {
        var providers = liveSnapshot.providers
        providers.removeValue(forKey: accountID)
        if providers.isEmpty {
            liveSnapshot = .unavailable
            SnapshotStore.removeSnapshot()
        } else {
            liveSnapshot = PaceSnapshot(
                generatedAt: liveSnapshot.generatedAt,
                providers: providers,
                isLiveData: true,
                settings: displaySettings,
                customProviders: liveSnapshot.customProviders
            )
            _ = try? SnapshotStore.saveNormalizedSnapshot(liveSnapshot, forceWrite: true)
        }
        WidgetCenter.shared.reloadAllTimelines()
        StatusBarBridge.shared.notifyChanged()
    }

    func applyDisplaySettings() {
        displaySettings.saveToDefaults()
        let updated = liveSnapshot.withSettings(displaySettings)
        liveSnapshot = updated
        if updated.isLiveData {
            do {
                try SnapshotStore.saveNormalizedSnapshot(updated, forceWrite: true)
                WidgetCenter.shared.reloadAllTimelines()
            } catch {
                showToast("Snapshot save failed: \(error.localizedDescription)")
            }
        }
        StatusBarBridge.shared.notifyChanged()
    }

    func saveMenuBarPrefs() {
        menuBarPrefs.saveToDefaults()
        StatusBarBridge.shared.notifyChanged()
    }

    func saveNotificationPrefs() {
        notificationPrefs.saveToDefaults()
        QuotaNotificationManager.shared.requestAuthorizationIfNeeded()
    }

    func saveGeneralPrefs(reinstallAgentIfActive: Bool = true) {
        generalPrefs.saveToDefaults()
        scheduleAutoRefreshTimer()
        if reinstallAgentIfActive && launchAgentInstalled {
            try? SnapshotStore.installLaunchAgent(intervalSeconds: generalPrefs.refreshInterval.rawValue)
        }
    }

    var fetchPreferences: FetchPreferences {
        FetchPreferences(
            allowClaudeKeychainOAuth: allowClaudeKeychainOAuth,
            disableKeychainAccess: disableKeychainAccess
        )
    }

    func updateFetchPreferences() {
        fetchPreferences.saveToDefaults()
        Task { await refreshNow(forceReload: true) }
    }

    func setLaunchAtLogin(_ enabled: Bool) {
        do {
            try SystemIntegrationHelper.setLaunchAtLogin(enabled)
            launchAtLogin = SystemIntegrationHelper.isLaunchAtLoginEnabled
            showToast(enabled ? "AgentPace will start at login" : "Removed from Login Items")
        } catch {
            launchAtLogin = SystemIntegrationHelper.isLaunchAtLoginEnabled
            showToast("Login Item error: \(error.localizedDescription)")
        }
    }

    func refreshNow(forceReload: Bool = false) async {
        if isSyncing {
            // Coalesce overlapping requests (watcher + timer) instead of dropping them,
            // and preserve whether the queued request actually needs a forced fetch.
            pendingRefresh = true
            pendingForceRefresh = pendingForceRefresh || forceReload
            return
        }
        isSyncing = true
        defer {
            isSyncing = false
            if pendingRefresh {
                let force = pendingForceRefresh
                pendingRefresh = false
                pendingForceRefresh = false
                Task { @MainActor [weak self] in
                    await self?.refreshNow(forceReload: force)
                }
            }
        }

        let start = CFAbsoluteTimeGetCurrent()
        let fetchNow = Date()
        let (snap, results) = await StandaloneQuotaFetcher.fetchAll(
            preferences: fetchPreferences,
            now: fetchNow,
            forceRefresh: forceReload,
            onPartial: { [weak self] result in
                guard let quota = result.quota, quota.hasValidTiming(at: fetchNow) else { return }
                Task { @MainActor [weak self] in
                    guard let self, self.isSyncing else { return }
                    var providers = self.liveSnapshot.providers
                    providers[result.accountID] = quota
                    self.liveSnapshot = PaceSnapshot(
                        generatedAt: self.liveSnapshot.generatedAt ?? fetchNow,
                        providers: providers,
                        isLiveData: true,
                        settings: self.displaySettings,
                        customProviders: self.liveSnapshot.customProviders
                    )
                    if let idx = self.fetchResults.firstIndex(where: { $0.accountID == result.accountID }) {
                        self.fetchResults[idx] = result
                    } else {
                        self.fetchResults.append(result)
                    }
                }
            }
        )
        let totalMs = Int((CFAbsoluteTimeGetCurrent() - start) * 1000)

        clockNow = Date()
        lastCheck = clockNow
        fetchResults = results
        lastSyncMs = totalMs

        if snap.isLiveData {
            let withSettings = snap.withSettings(displaySettings)
            liveSnapshot = withSettings
            let activeCount = results.filter { $0.quota != nil }.count
            let clock = String(formatClockSeconds(clockNow).prefix(5))
            lastSyncSummary = "\(activeCount) live · updated \(clock)"
            do {
                let changed = try SnapshotStore.saveNormalizedSnapshot(withSettings, forceWrite: forceReload)
                if changed {
                    WidgetCenter.shared.reloadAllTimelines()
                }
            } catch {
                lastSyncSummary += " · Snapshot save failed: \(error.localizedDescription)"
            }
            QuotaNotificationManager.shared.evaluate(
                snapshot: withSettings,
                notifPrefs: notificationPrefs,
                displaySettings: displaySettings,
                now: clockNow
            )
        } else {
            // The fetcher has already applied its 15-minute fallback policy.
            // Expired readings must not linger in Studio after a failed sync.
            liveSnapshot = .unavailable
            lastSyncSummary = "No live provider detected"
        }
        checkLaunchAgent()
        StatusBarBridge.shared.notifyChanged()
    }

    func toggleLaunchAgent() {
        do {
            if launchAgentInstalled {
                try SnapshotStore.uninstallLaunchAgent()
                showToast("Background auto-sync disabled")
            } else {
                try SnapshotStore.installLaunchAgent(intervalSeconds: generalPrefs.refreshInterval.rawValue)
                showToast("Auto-sync LaunchAgent installed (\(generalPrefs.refreshInterval.label))")
            }
        } catch {
            showToast("LaunchAgent error: \(error.localizedDescription)")
        }
        checkLaunchAgent()
        StatusBarBridge.shared.notifyChanged()
    }

    // MARK: - Localhost HTTP Sync Server

    func startHTTPServer() {
        LocalSnapshotHTTPServer.shared.start(port: generalPrefs.httpServerPort) {
            guard let snap = SnapshotStore.loadSnapshot() else { return nil }
            return try? SnapshotStore.encodeNormalized(snap)
        }
        httpServerRunning = LocalSnapshotHTTPServer.shared.isRunning
        if !httpServerRunning, let err = LocalSnapshotHTTPServer.shared.lastError {
            showToast("HTTP Server error: \(err)")
        }
    }

    func stopHTTPServer() {
        LocalSnapshotHTTPServer.shared.stop()
        httpServerRunning = false
    }

    func toggleHTTPServer(_ enabled: Bool) {
        generalPrefs.httpServerEnabled = enabled
        generalPrefs.saveToDefaults()
        if enabled {
            startHTTPServer()
            if httpServerRunning {
                showToast("Localhost sync server listening on 127.0.0.1:\(generalPrefs.httpServerPort)")
            }
        } else {
            stopHTTPServer()
            showToast("Localhost sync server stopped")
        }
    }

    func regenerateServerToken() {
        httpServerToken = LocalSnapshotHTTPServer.shared.regenerateToken()
        if httpServerRunning {
            startHTTPServer()
        }
        showToast("Generated new 192-bit Bearer token")
    }

    // MARK: - Portable Preferences Export / Import (Dotfiles-Safe)

    func exportPortablePreferences() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.nameFieldStringValue = "agentpace-preferences.json"
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let url = panel.url else { return }

        let env = PortablePreferencesEnvelope(
            displaySettings: displaySettings,
            menuBar: menuBarPrefs,
            notifications: notificationPrefs,
            general: generalPrefs
        )
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        do {
            let data = try enc.encode(env)
            try data.write(to: url, options: .atomic)
            showToast("Exported preferences to \(url.lastPathComponent)")
        } catch {
            showToast("Export failed: \(error.localizedDescription)")
        }
    }

    func importPortablePreferences() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url else { return }

        do {
            guard let file = SecureFile.read(at: url, maxBytes: 262_144, policy: .userSelected) else {
                showToast("Preferences file must be a regular file under 256 KB")
                return
            }
            let env = try JSONDecoder().decode(PortablePreferencesEnvelope.self, from: file.data)
            displaySettings = env.displaySettings
            menuBarPrefs = env.menuBar
            notificationPrefs = env.notifications
            generalPrefs.refreshInterval = env.refreshInterval
            generalPrefs.lowPowerModeThrottle = env.lowPowerModeThrottle
            applyDisplaySettings()
            saveMenuBarPrefs()
            saveNotificationPrefs()
            saveGeneralPrefs()
            showToast("Imported preferences from \(url.lastPathComponent)")
        } catch {
            showToast("Import failed: \(error.localizedDescription)")
        }
    }

    func installCLI() {
        do {
            let path = try SystemIntegrationHelper.installCLISymlink()
            showToast("Installed CLI at \(path)")
        } catch {
            showToast(error.localizedDescription)
        }
    }

    func copySnapshotJSONToClipboard() {
        guard liveSnapshot.isLiveData,
              let data = try? SnapshotStore.encodeNormalized(liveSnapshot.withSettings(displaySettings)),
              let text = String(data: data, encoding: .utf8) else {
            showToast("No live snapshot available to copy")
            return
        }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        showToast("Copied snapshot JSON to clipboard")
    }

    func exportShowcaseImage() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.png]
        panel.nameFieldStringValue = "agentpace-showcase.png"
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let url = panel.url else { return }

        let scheme: ColorScheme = appearance.scheme ?? (NSApp.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? .dark : .light)
        let ok = ShowcaseExporter.exportPNG(
            snapshot: activeSnapshot,
            provider: widgetQuota?.provider ?? .codex,
            accountID: widgetQuota?.id,
            backdrop: backdrop,
            colorScheme: scheme,
            to: url
        )
        showToast(ok ? "Saved PNG to \(url.lastPathComponent)" : "Export failed")
    }

    func copyToPasteboard(_ text: String, toast: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        showToast(toast)
    }

    func enableClaudeOAuthAndAuthorize() {
        allowClaudeKeychainOAuth = true
        fetchPreferences.saveToDefaults()
        StandaloneQuotaFetcher.authorizeClaudeKeychain(preferences: fetchPreferences)
        Task { await refreshNow(forceReload: true) }
    }

    func showToast(_ message: String) {
        toastMessage = message
        Task {
            try? await Task.sleep(nanoseconds: 2_800_000_000)
            if toastMessage == message {
                toastMessage = nil
            }
        }
    }

    private func checkLaunchAgent() {
        launchAgentInstalled = FileManager.default.fileExists(atPath: SnapshotPaths.launchAgentURL.path)
    }

    private func startWatchers() {
        let localDir = SnapshotPaths.localConfigDirectoryURL
        if FileManager.default.fileExists(atPath: localDir.path) {
            watcher.start(watching: SnapshotPaths.claudeLocalCacheURL) { [weak self] in
                Task { @MainActor [weak self] in
                    await self?.refreshNow(forceReload: false)
                }
            }
        }
        clockTimer = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.clockNow = Date()
                StatusBarBridge.shared.notifyChanged()
            }
        }
        scheduleAutoRefreshTimer()
    }

    private func scheduleAutoRefreshTimer() {
        autoRefreshTimer?.invalidate()
        let baseSec = Double(generalPrefs.refreshInterval.rawValue)
        autoRefreshTimer = Timer.scheduledTimer(withTimeInterval: baseSec, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                if self.generalPrefs.lowPowerModeThrottle && ProcessInfo.processInfo.isLowPowerModeEnabled {
                    if let gen = self.liveSnapshot.generatedAt, Date().timeIntervalSince(gen) < 30 * 60 {
                        return
                    }
                }
                await self.refreshNow(forceReload: false)
            }
        }
    }
}

// MARK: - Studio Design System

private let studioAppIconCache: NSImage? = {
    Bundle.main.url(forResource: "AppIcon", withExtension: "icns").flatMap(NSImage.init(contentsOf:)) ?? NSApp.applicationIconImage
}()

func studioAppIcon() -> NSImage? {
    studioAppIconCache
}

struct StudioPageHeader<Trailing: View>: View {
    let eyebrow: String
    let title: String
    let subtitle: String
    @ViewBuilder let trailing: () -> Trailing

    init(eyebrow: String, title: String, subtitle: String, @ViewBuilder trailing: @escaping () -> Trailing) {
        self.eyebrow = eyebrow
        self.title = title
        self.subtitle = subtitle
        self.trailing = trailing
    }

    var body: some View {
        HStack(alignment: .center, spacing: 14) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.system(size: 22, weight: .semibold))
                    .foregroundStyle(StudioTheme.ink)
                Text(subtitle)
                    .font(.system(size: 12.5))
                    .foregroundStyle(StudioTheme.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 12)
            trailing()
        }
    }
}

extension StudioPageHeader where Trailing == EmptyView {
    init(eyebrow: String, title: String, subtitle: String) {
        self.init(eyebrow: eyebrow, title: title, subtitle: subtitle) { EmptyView() }
    }
}

struct StudioIconTile: View {
    let systemImage: String
    let gradient: [Color]
    var size: CGFloat = 22
    var radius: CGFloat = 6

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: radius, style: .continuous)
                .fill(LinearGradient(colors: gradient, startPoint: .topLeading, endPoint: .bottomTrailing))
            Image(systemName: systemImage)
                .font(.system(size: size * 0.5, weight: .semibold))
                .foregroundStyle(.white)
        }
        .frame(width: size, height: size)
    }
}

struct StudioPill: View {
    let text: String
    var color: Color = StudioTheme.muted
    var filled: Bool = false

    var body: some View {
        Text(text)
            .font(.system(size: 10.5, weight: .medium))
            .foregroundStyle(filled ? Color.white : color)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(filled ? color : color.opacity(0.1), in: RoundedRectangle(cornerRadius: 4, style: .continuous))
            .lineLimit(1)
    }
}

struct PopoverActionRow: View {
    let title: String
    let systemImage: String
    var shortcut: String? = nil
    var keyShortcut: KeyboardShortcut? = nil
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Group {
            if let keyShortcut {
                actionButton.keyboardShortcut(keyShortcut)
            } else {
                actionButton
            }
        }
        .onHover { hovering = $0 }
    }

    private var actionButton: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: systemImage)
                    .font(.system(size: 12.5, weight: .regular))
                    .frame(width: 16)
                    .foregroundStyle(hovering ? Color.primary : Color.secondary)
                Text(title)
                    .font(.system(size: 12.5, weight: .regular))
                Spacer()
                if let shortcut {
                    Text(shortcut)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.tertiary)
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .fill(hovering ? Color.primary.opacity(0.07) : Color.clear)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Native Sidebar Studio Root (Inspired by macOS System Settings & CodexBar)

struct StudioRootView: View {
    @AppStorage("studioAppearance") private var theme: WidgetAppearanceMode = .system
    @ObservedObject var model: StudioViewModel

    var body: some View {
        ZStack(alignment: .bottom) {
            HStack(spacing: 0) {
                StudioSidebarView(model: model)

                ZStack {
                    StudioTheme.bg.ignoresSafeArea()
                    detailContent
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }

            if let toast = model.toastMessage {
                HStack(spacing: 7) {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(StudioTheme.accentGreen)
                    Text(toast)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(StudioTheme.ink)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 9)
                .background(.ultraThinMaterial, in: Capsule())
                .overlay(Capsule().strokeBorder(StudioTheme.cardBorder, lineWidth: 1))
                .shadow(color: .black.opacity(0.18), radius: 12, y: 5)
                .padding(.bottom, 18)
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .frame(minWidth: 960, minHeight: 700)
        .overlay {
            if model.isOnboardingPresented {
                OnboardingOverlay(model: model)
                    .transition(.opacity)
            }
        }
        .animation(.easeInOut(duration: 0.2), value: model.isOnboardingPresented)
        .onAppear { model.prepareOnboardingIfNeeded() }
        .foregroundStyle(StudioTheme.ink)
        .tint(StudioTheme.accent)
        .monospacedDigit()
        .preferredColorScheme(theme.scheme)
        .animation(.easeOut(duration: 0.18), value: model.toastMessage)
        .sheet(item: $model.inspectedWidget) { kind in
            WidgetInspectorSheet(
                kind: kind,
                baseSnapshot: model.activeSnapshot,
                provider: model.inspectorQuota?.provider ?? .codex,
                accountID: model.inspectorQuota?.id,
                backdrop: model.backdrop,
                now: model.clockNow
            )
        }
    }

    @ViewBuilder
    private var detailContent: some View {
        switch model.selection ?? .overview {
        case .providers:
            ProviderDetailPane(model: model, provider: model.studioSnapshot.orderedProviders.first?.provider ?? .codex)
        case .pacing:
            PacingLabPane(model: model, onBack: { model.selection = model.pacingReturn })
        case .overview:
            OverviewPane(model: model)
        case .widgets:
            WidgetsGalleryPane(model: model)
        case .customize:
            CustomizePane(model: model)
        case .menuBar:
            MenuBarSettingsPane(model: model)
        case .notifications:
            NotificationsSettingsPane(model: model)
        case .general:
            GeneralSettingsPane(model: model)
        case .security:
            SyncAndSecurityPane(model: model)
        case .about:
            AboutPane(model: model)
        case .provider(let prov):
            ProviderDetailPane(model: model, provider: prov)
        }
    }
}

// MARK: - Provider Setup Guidance

struct ProviderSetupStep {
    let title: String
    let detail: String
    let command: String?
}

struct ProviderSetupGuide {
    let summary: String
    let steps: [ProviderSetupStep]
}

extension TrackedProvider {
    var connectGuide: ProviderSetupGuide {
        switch rawValue {
        case "codex":
            return ProviderSetupGuide(
                summary: "Reads Codex rate limits from the Codex CLI. No browser cookies or extra apps.",
                steps: [
                    ProviderSetupStep(
                        title: "Sign in to Codex",
                        detail: "Run this in Terminal and finish the sign-in.",
                        command: "codex login"
                    ),
                    ProviderSetupStep(
                        title: "Start one Codex session",
                        detail: "Quota data appears after Codex runs once. AgentPace picks it up automatically on the next refresh.",
                        command: nil
                    ),
                ]
            )
        case "claude":
            return ProviderSetupGuide(
                summary: "Use a local hook, or let AgentPace fetch Claude usage with your existing Claude Code login.",
                steps: [
                    ProviderSetupStep(
                        title: "Open Claude Code once",
                        detail: "Run `claude` in Terminal and sign in if needed, so a local Claude Code login exists.",
                        command: "claude"
                    ),
                    ProviderSetupStep(
                        title: "Share Claude quotas with AgentPace",
                        detail: "Turn on direct usage lookup below, or configure the statusLine hook from Scripts/claude-statusline-hook.sh.",
                        command: nil
                    ),
                ]
            )
        case "antigravity":
            return ProviderSetupGuide(
                summary: "Reads quota from the official Antigravity CLI.",
                steps: [
                    ProviderSetupStep(
                        title: "Sign in to Antigravity",
                        detail: "Run this in Terminal and complete the login.",
                        command: "agy login"
                    ),
                    ProviderSetupStep(
                        title: "Let AgentPace check usage",
                        detail: "AgentPace runs `agy usage --json` in the background on each refresh.",
                        command: nil
                    ),
                ]
            )
        case "copilot":
            return ProviderSetupGuide(
                summary: "Reads GitHub Copilot quota using your existing GitHub CLI login.",
                steps: [
                    ProviderSetupStep(
                        title: "Sign in with GitHub CLI",
                        detail: "Run this and complete the browser sign-in.",
                        command: "gh auth login"
                    ),
                    ProviderSetupStep(
                        title: "Refresh Copilot access",
                        detail: "If Copilot quota still doesn't appear, refresh your GitHub CLI token.",
                        command: "gh auth refresh -h github.com"
                    ),
                ]
            )
        case "openrouter":
            return ProviderSetupGuide(
                summary: "Sign in with OpenRouter in your browser. AgentPace stores the key in your Keychain and fetches usage automatically.",
                steps: [
                    ProviderSetupStep(
                        title: "Continue with OpenRouter",
                        detail: "Open the connection sheet and sign in through your browser.",
                        command: nil
                    ),
                    ProviderSetupStep(
                        title: "Usage refreshes automatically",
                        detail: "Your daily allowance and any key budget or account credits appear here after sign-in.",
                        command: nil
                    ),
                ]
            )
        case "gemini", "cursor", "windsurf":
            return ProviderSetupGuide(
                summary: "\(displayName) has no personal usage API yet. Enter your current usage here.",
                steps: [
                    ProviderSetupStep(
                        title: "Open \(displayName) usage",
                        detail: "Check your remaining session and weekly quota on the provider’s site.",
                        command: nil
                    ),
                    ProviderSetupStep(
                        title: "Save it in AgentPace",
                        detail: "Choose Set usage, drag the two sliders, and pick reset times. Widgets, alerts, and the menu bar update immediately.",
                        command: nil
                    ),
                ]
            )
        default:
            let path = "~/.config/agentpace/providers/\(rawValue).json"
            return ProviderSetupGuide(
                summary: "Custom providers are discovered automatically from drop-in JSON files in ~/.config/agentpace/providers.",
                steps: [
                    ProviderSetupStep(
                        title: "Create the drop-in file",
                        detail: "Save a JSON file at \(path) with sessionLeft/weeklyLeft and optional name, accent, statusPageURL, or dashboardURL fields.",
                        command: nil
                    ),
                    ProviderSetupStep(
                        title: "Refresh AgentPace",
                        detail: "The provider flows through Studio, the menu bar, notifications, widgets, and iOS after the next sync.",
                        command: nil
                    ),
                ]
            )
        }
    }
}

// MARK: - Pane 0: Overview Dashboard

struct MenuBarSettingsPane: View {
    @ObservedObject var model: StudioViewModel

    var body: some View {
        let quota = model.menuBarQuota
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                StudioHeader(
                    model: model,
                    title: "Menu Bar",
                    subtitle: "Show quota usage in the macOS menu bar with a popover for details.",
                    onBack: { model.returnToSettings() }
                )
                VStack(alignment: .leading, spacing: 15) {
                // Live Menu Bar Preview Strip
                SettingsCard("Live Menu Bar Preview") {
                    HStack(spacing: 16) {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("Dark Menu Bar")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(.secondary)
                            HStack(spacing: 14) {
                                menuBarPreview(quota: quota, dark: true)
                                Spacer()
                                Text("11:42")
                                    .font(.system(size: 12, weight: .medium).monospacedDigit())
                                    .foregroundStyle(.white.opacity(0.9))
                            }
                            .padding(.horizontal, 14)
                            .frame(height: 30)
                            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color(red: 0.09, green: 0.14, blue: 0.15)))
                        }

                        VStack(alignment: .leading, spacing: 6) {
                            Text("Light Menu Bar")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(.secondary)
                            HStack(spacing: 14) {
                                menuBarPreview(quota: quota, dark: false)
                                Spacer()
                                Text("11:42")
                                    .font(.system(size: 12, weight: .medium).monospacedDigit())
                                    .foregroundStyle(.black.opacity(0.85))
                            }
                            .padding(.horizontal, 14)
                            .frame(height: 30)
                            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color(white: 0.94)))
                        }
                    }
                }

                SettingsCard("Menu Bar Item") {
                    VStack(alignment: .leading, spacing: 12) {
                        Toggle("Show AgentPace in the macOS menu bar", isOn: $model.menuBarPrefs.enabled)
                            .toggleStyle(StudioSwitchToggleStyle())

                        StudioRule()

                        HStack {
                            Text("Menu bar style")
                            Spacer()
                            Picker("Style", selection: $model.menuBarPrefs.style) {
                                ForEach(MenuBarDisplayStyle.allCases) { style in
                                    Text(style.rawValue).tag(style)
                                }
                            }
                            .pickerStyle(.menu)
                            .labelsHidden()
                            .frame(width: 220)
                        }

                        StudioRule()

                        if model.menuBarPrefs.style.showsAllAccounts {
                            VStack(alignment: .leading, spacing: 12) {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text("Menu bar icon")
                                        .font(.system(size: 12, weight: .semibold))
                                        .foregroundStyle(StudioTheme.ink)
                                    Text("Monochrome icon shown in the menu bar. Clicking it lists every enabled account.")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }

                                HStack(spacing: 8) {
                                    ForEach(MenuBarIconStyle.allCases) { iconStyle in
                                        MenuBarIconChoice(
                                            style: iconStyle,
                                            selected: model.menuBarPrefs.appIconStyle == iconStyle
                                        ) {
                                            model.menuBarPrefs.appIconStyle = iconStyle
                                        }
                                    }
                                }
                            }
                        } else {
                            HStack {
                                Text("Pinned account")
                                Spacer()
                                Picker("Pinned account", selection: Binding(
                                    get: { model.menuBarPrefs.selectedAccountID },
                                    set: { accountID in
                                        model.menuBarPrefs.selectedAccountID = accountID
                                        if let account = model.displayAccounts.first(where: { $0.id == accountID }) {
                                            model.menuBarPrefs.selectedProvider = account.provider
                                        }
                                        model.saveMenuBarPrefs()
                                    }
                                )) {
                                    ForEach(model.displayAccounts.filter { model.displaySettings.isProviderEnabled($0.provider) }) { account in
                                        Text(account.accountDisplayTitle).tag(account.id)
                                    }
                                }
                                .pickerStyle(.menu)
                                .labelsHidden()
                                .frame(width: 210)
                            }
                        }

                        StudioRule()

                        Toggle("Show pace delta (+31% / -24%)", isOn: $model.menuBarPrefs.showPaceDelta)
                            .toggleStyle(StudioSwitchToggleStyle())
                        Toggle("Color pace indicator bar (green reserve, red deficit)", isOn: $model.menuBarPrefs.colorPaceIndicator)
                            .toggleStyle(StudioSwitchToggleStyle())

                        HStack {
                            Text("Pace sign convention")
                            Spacer()
                            Picker("Pace Sign", selection: $model.menuBarPrefs.reserveIsPositive) {
                                Text("Reserve is +").tag(true)
                                Text("Deficit is +").tag(false)
                            }
                            .pickerStyle(.segmented)
                            .labelsHidden()
                            .frame(width: 210)
                        }

                        StudioRule()

                        Toggle("Refresh quotas automatically when opening menu bar popover", isOn: $model.menuBarPrefs.refreshWhenMenuOpens)
                            .toggleStyle(StudioSwitchToggleStyle())
                    }
                }
                }
            }
            .studioPage()
        }
        .onChange(of: model.menuBarPrefs) { _, _ in
            model.saveMenuBarPrefs()
        }
    }

    @ViewBuilder
    private func menuBarPreview(quota: ProviderQuota?, dark: Bool) -> some View {
        if model.menuBarPrefs.style.showsAllAccounts {
            Image(nsImage: MenuBarLabelRenderer.renderAppIcon(
                style: model.menuBarPrefs.appIconStyle,
                tint: dark ? .white : NSColor(white: 0.1, alpha: 1)
            ))
            .interpolation(.high)
        } else if let quota {
            Image(nsImage: MenuBarLabelRenderer.render(
                quota: quota,
                prefs: model.menuBarPrefs,
                displaySettings: model.displaySettings,
                now: model.clockNow,
                forDarkBackground: dark
            ))
            .interpolation(.high)
        } else {
            Text("--").foregroundStyle(dark ? Color.white : Color.black)
        }
    }
}

private struct MenuBarIconChoice: View {
    let style: MenuBarIconStyle
    let selected: Bool
    let action: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            VStack(spacing: 6) {
                Image(nsImage: MenuBarLabelRenderer.renderAppIcon(
                    style: style,
                    tint: colorScheme == .dark ? .white : NSColor(white: 0.1, alpha: 1)
                ))
                .interpolation(.high)
                .frame(height: 22)
                Text(style.rawValue)
                    .font(.system(size: 10.5, weight: selected ? .semibold : .medium))
                    .foregroundStyle(selected ? StudioTheme.accentBlue : StudioTheme.muted)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 10)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(selected ? StudioTheme.selectionFill : (hovering ? StudioTheme.softFill : Color.clear))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(
                        selected ? StudioTheme.accentBlue.opacity(0.55) : StudioTheme.hairline,
                        lineWidth: selected ? 1.4 : 0.8
                    )
            )
            .overlay(alignment: .topTrailing) {
                if selected {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(StudioTheme.accentBlue)
                        .padding(5)
                }
            }
            .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .accessibilityLabel(style.rawValue)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

struct GeneralSettingsPane: View {
    @ObservedObject var model: StudioViewModel

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                StudioHeader(
                    model: model,
                    title: "General",
                    subtitle: "Startup behavior, refresh interval, preference export, and CLI setup.",
                    onBack: { model.returnToSettings() }
                )
                VStack(alignment: .leading, spacing: 15) {
                SettingsCard("Setup Guide") {
                    HStack(alignment: .center, spacing: 12) {
                        StudioIconTile(
                            systemImage: "sparkles",
                            gradient: [StudioTheme.accentBlue, StudioTheme.accentIndigo],
                            size: 30,
                            radius: 8
                        )
                        VStack(alignment: .leading, spacing: 2) {
                            Text(generalOnboardingTitle)
                                .font(.system(size: 13, weight: .semibold))
                            Text(model.onboardingStatusSummary)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer(minLength: 12)
                        HStack(spacing: 8) {
                            if model.onboardingPrefs.hidesSidebarResumeCard && (model.onboarding.status == .inProgress || model.onboarding.status == .skipped) {
                                Button("Show in Sidebar") {
                                    model.showOnboardingResumeCard()
                                }
                                .buttonStyle(StudioButton())
                                .help("Show the setup guide reminder in the sidebar again")
                                .accessibilityIdentifier("onboarding-show-sidebar")
                            }
                            Button(generalOnboardingActionTitle) {
                                if model.onboarding.status == .completed {
                                    model.replayOnboarding()
                                } else {
                                    model.presentOnboarding()
                                }
                            }
                            .buttonStyle(StudioButton())
                            .accessibilityIdentifier("onboarding-general-action")
                        }
                    }
                }

                SettingsCard("System & Refreshing") {
                    VStack(alignment: .leading, spacing: 12) {
                        Toggle("Start AgentPace at login", isOn: Binding(
                            get: { model.launchAtLogin },
                            set: { model.setLaunchAtLogin($0) }
                        ))
                        .toggleStyle(StudioSwitchToggleStyle())

                        StudioRule()

                        HStack(alignment: .center) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Refresh interval")
                                    .font(.system(size: 12.5))
                                Text("Applies to both in-app polling and the background LaunchAgent.")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            Spacer(minLength: 12)
                            Picker("Refresh interval", selection: $model.generalPrefs.refreshInterval) {
                                ForEach(RefreshIntervalOption.allCases) { opt in
                                    Text(opt.label).tag(opt)
                                }
                            }
                            .pickerStyle(.menu)
                            .labelsHidden()
                            .frame(width: 110)
                        }

                        StudioRule()

                        Toggle(isOn: $model.generalPrefs.lowPowerModeThrottle) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Low Power Mode throttle")
                                Text("Limits automatic background syncs to every 30 minutes in Low Power Mode. Manual refresh still runs immediately.")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                        .toggleStyle(StudioSwitchToggleStyle())

                        StudioRule()

                        HStack(alignment: .center) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Background Auto-Sync LaunchAgent")
                                    .font(.system(size: 12.5))
                                Text("Updates Notification Center widgets even when AgentPace is closed.")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            Spacer(minLength: 12)
                            Button(model.launchAgentInstalled ? "Disable" : "Install") {
                                model.toggleLaunchAgent()
                            }
                            .buttonStyle(StudioButton())
                        }
                    }
                }

                SettingsCard("Portable Preferences") {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack(spacing: 10) {
                            Button("Export Preferences…") {
                                model.exportPortablePreferences()
                            }
                            .buttonStyle(StudioButton())

                            Button("Import Preferences…") {
                                model.importPortablePreferences()
                            }
                            .buttonStyle(StudioButton())
                        }
                        Text("Saves widget layout, menu bar, and notification preferences to JSON. Credentials, server tokens, and local paths are never included.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                SettingsCard("Command Line") {
                    HStack(alignment: .center) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Install `agentpace` CLI")
                                .font(.system(size: 12.5))
                            Text("Symlinks AgentPace into `/opt/homebrew/bin/agentpace` (or `~/.local/bin/agentpace`) for `agentpace --sync-once`.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer(minLength: 12)
                        Button("Install CLI") {
                            model.installCLI()
                        }
                        .buttonStyle(StudioButton())
                    }
                }
                }
            }
            .studioPage()
        }
        .onChange(of: model.generalPrefs) { _, _ in
            model.saveGeneralPrefs()
        }
    }

    private var generalOnboardingTitle: String {
        switch model.onboarding.status {
        case .notStarted: return "Guided setup"
        case .inProgress: return "Guided setup in progress"
        case .skipped: return "Guided setup skipped"
        case .completed: return "Guided setup complete"
        }
    }

    private var generalOnboardingActionTitle: String {
        switch model.onboarding.status {
        case .notStarted: return "Start Guide"
        case .inProgress, .skipped: return "Resume Guide"
        case .completed: return "Replay Guide"
        }
    }
}

// MARK: - Pane 6: Sync & Security

struct SyncAndSecurityPane: View {
    @ObservedObject var model: StudioViewModel

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                StudioHeader(
                    model: model,
                    title: "Sync & Security",
                    subtitle: "Local credentials, Hardened Runtime, and no browser cookie access.",
                    onBack: { model.returnToSettings() }
                )
                VStack(alignment: .leading, spacing: 15) {
                SettingsCard("Privacy & Data Sources") {
                    VStack(alignment: .leading, spacing: 12) {
                        Toggle(isOn: $model.disableKeychainAccess) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Credential-free mode")
                                Text("Uses local quota logs, caches, and in-app usage entries. Disables authenticated CLIs, credential file reads, and Keychain access.")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                        .toggleStyle(StudioSwitchToggleStyle())
                        .onChange(of: model.disableKeychainAccess) { _, _ in model.updateFetchPreferences() }

                        StudioRule()

                        Toggle("Allow direct Claude OAuth using Claude Code’s credential file or Keychain", isOn: $model.allowClaudeKeychainOAuth)
                            .toggleStyle(StudioSwitchToggleStyle())
                            .disabled(!model.fetchPreferences.credentialUseAllowed)
                            .onChange(of: model.allowClaudeKeychainOAuth) { _, _ in model.updateFetchPreferences() }

                        if model.fetchPreferences.effectiveClaudeOAuth {
                            Button("Authorize Claude Keychain Access…") {
                                StandaloneQuotaFetcher.authorizeClaudeKeychain(preferences: model.fetchPreferences)
                                Task { await model.refreshNow(forceReload: true) }
                            }
                            .buttonStyle(StudioButton())
                        }
                    }
                }

                SettingsCard("Security") {
                    VStack(alignment: .leading, spacing: 8) {
                        securityBullet("Never reads browser cookies from Chrome, Safari, Arc, or Firefox.")
                        securityBullet("Widget extensions run in the App Sandbox with no network access.")
                        securityBullet("Built with Hardened Runtime and no third-party Swift packages.")
                        securityBullet("Runs CLI binaries directly without a shell and checks file ownership and permissions.")
                        securityBullet("Saved snapshot files use 0600 permissions, reject symlinks, and omit emails, account IDs, and tokens.")
                    }
                }

                SettingsCard("Snapshot") {
                    HStack(alignment: .center, spacing: 12) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Copy Snapshot JSON for iPhone")
                                .font(.system(size: 12.5))
                            Text("Zero-PII quota data only. Credentials and account identifiers are never included.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer(minLength: 12)
                        Button("Copy JSON") { model.copySnapshotJSONToClipboard() }
                            .buttonStyle(StudioButton())
                    }
                }
                }
            }
            .studioPage()
        }
    }

    private func securityBullet(_ text: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "checkmark.shield.fill")
                .foregroundStyle(StudioTheme.good)
                .font(.system(size: 11.5))
                .padding(.top, 1)
            Text(text)
                .font(.system(size: 12))
                .foregroundStyle(StudioTheme.sub)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

// MARK: - Pane 7: About & Credits

struct AboutPane: View {
    @ObservedObject var model: StudioViewModel

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                StudioHeader(
                    model: model,
                    title: "About AgentPace",
                    subtitle: "Local quota monitor and widgets for AI coding tools.",
                    onBack: { model.returnToSettings() }
                )
                VStack(alignment: .leading, spacing: 15) {
                heroCard

                updateCard

                SettingsCard("Links & Open Source") {
                    VStack(alignment: .leading, spacing: 10) {
                        linkRow("GitHub Repository", url: "https://github.com/ChristianEllehammer/agent-pace", icon: "chevron.left.forwardslash.chevron.right")
                        StudioRule()
                        linkRow("Website & Documentation", url: "https://christianellehammer.github.io/agent-pace/", icon: "globe")
                        StudioRule()
                        linkRow("Security Architecture (SECURITY.md)", url: "https://github.com/ChristianEllehammer/agent-pace/blob/main/SECURITY.md", icon: "lock.shield")
                    }
                }

                SettingsCard("Support AgentPace") {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("AgentPace is free and MIT-licensed, with no ads, accounts, or telemetry. If it saves you time, you can support development through GitHub Sponsors.")
                            .font(.system(size: 12))
                            .foregroundStyle(StudioTheme.muted)
                            .fixedSize(horizontal: false, vertical: true)
                        linkRow("Sponsor on GitHub", url: "https://github.com/sponsors/ChristianEllehammer", icon: "heart")
                    }
                }

                SettingsCard("Acknowledgements & Inspiration") {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Inspired by CodexBar by Peter Steinberger (@steipete).")
                            .font(.system(size: 12))
                            .foregroundStyle(StudioTheme.sub)
                        HStack(spacing: 14) {
                            Link("CodexBar on GitHub ↗", destination: URL(string: "https://github.com/steipete/CodexBar")!)
                            Link("@steipete on GitHub ↗", destination: URL(string: "https://github.com/steipete")!)
                        }
                        .font(.caption.weight(.semibold))
                    }
                }
                }
            }
            .studioPage()
        }
    }

    private var heroCard: some View {
        HStack(spacing: 16) {
            if let icon = studioAppIcon() {
                ZStack {
                    RoundedRectangle(cornerRadius: 20, style: .continuous)
                        .fill(StudioTheme.brandGradient)
                        .frame(width: 88, height: 88)
                        .blur(radius: 18)
                        .opacity(0.35)
                    Image(nsImage: icon)
                        .resizable()
                        .interpolation(.high)
                        .frame(width: 74, height: 74)
                        .clipShape(RoundedRectangle(cornerRadius: 17, style: .continuous))
                        .shadow(color: .black.opacity(0.24), radius: 10, y: 5)
                }
            }
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 0) {
                    Text("Agent")
                        .foregroundStyle(StudioTheme.ink)
                    Text("Pace")
                        .foregroundStyle(StudioTheme.accentGreen)
                }
                .font(.system(size: 24, weight: .bold))
                .tracking(-0.4)

                Text("Quota widgets and menu bar tracking for AI coding tools.")
                    .font(.system(size: 12.5))
                    .foregroundStyle(StudioTheme.muted)

                HStack(spacing: 6) {
                    StudioPill(
                        text: AppUpdateChecker.currentVersionDisplay,
                        color: buildKindColor
                    )
                    StudioPill(text: AppUpdateChecker.buildKindLabel, color: buildKindColor)
                    StudioPill(text: "macOS 14+", color: StudioTheme.accentGreen)
                    StudioPill(text: "iOS 17+", color: StudioTheme.accentIndigo)
                    StudioPill(text: "No dependencies", color: StudioTheme.muted)
                    StudioPill(text: "MIT", color: StudioTheme.muted)
                }
                .padding(.top, 2)
            }
            Spacer(minLength: 0)
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(StudioTheme.cardFill)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(StudioTheme.cardBorder, lineWidth: 1)
        )
        .overlay(alignment: .topTrailing) {
            Circle()
                .fill(StudioTheme.accentGreen.opacity(0.14))
                .frame(width: 150, height: 150)
                .blur(radius: 40)
                .offset(x: 30, y: -50)
                .allowsHitTesting(false)
        }
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private var buildKindColor: Color {
        let version = AppUpdateChecker.currentVersion
        if version.isDeveloperBuild { return StudioTheme.accentIndigo }
        if version.isBetaBuild { return StudioTheme.accentAmber }
        return StudioTheme.accentBlue
    }

    private var updateCard: some View {
        let build = AppUpdateChecker.currentBuildString
        return SettingsCard("Updates") {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .center, spacing: 12) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("AgentPace \(AppUpdateChecker.currentVersionDisplay)" + (build.isEmpty ? "" : " (\(build))") + " · \(AppUpdateChecker.buildKindLabel)")
                            .font(.system(size: 12.5, weight: .semibold))
                        Text(updateStatusText)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 12)
                    Button(updateButtonTitle) {
                        Task { await model.checkForUpdates() }
                    }
                    .buttonStyle(StudioButton())
                    .disabled(model.updateState.isChecking)
                }

                StudioRule()

                HStack(alignment: .center, spacing: 12) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Update channel")
                            .font(.system(size: 12.5))
                        Text(model.updateChannel.blurb)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 12)
                    Picker("Update channel", selection: Binding(
                        get: { model.updateChannel },
                        set: { model.setUpdateChannel($0) }
                    )) {
                        ForEach(UpdateChannel.allCases) { channel in
                            Text(channel.label).tag(channel)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .frame(width: 170)
                }

                if case .available(let release) = model.updateState {
                    StudioRule()
                    VStack(alignment: .leading, spacing: 9) {
                        HStack(spacing: 8) {
                            StudioPill(text: "v\(release.version.description)", color: StudioTheme.accentGreen)
                            Text(release.name)
                                .font(.system(size: 12, weight: .semibold))
                                .lineLimit(1)
                            Spacer(minLength: 8)
                            Button("Download Update") {
                                model.openUpdateDownload(release)
                            }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.small)
                            Button("Release Page") {
                                model.openReleasePage(release)
                            }
                            .buttonStyle(StudioButton())
                        }
                        let notes = release.notes.trimmingCharacters(in: .whitespacesAndNewlines)
                        if !notes.isEmpty {
                            ScrollView {
                                Text(notes)
                                    .font(.system(size: 11))
                                    .foregroundStyle(.secondary)
                                    .textSelection(.enabled)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                            .frame(maxHeight: 140)
                            .padding(10)
                            .background(
                                RoundedRectangle(cornerRadius: 9, style: .continuous)
                                    .fill(StudioTheme.softFill)
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 9, style: .continuous)
                                    .strokeBorder(StudioTheme.cardBorder, lineWidth: 0.7)
                            )
                        }
                    }
                }
            }
        }
    }

    private var updateButtonTitle: String {
        switch model.updateState {
        case .checking: return "Checking…"
        case .available: return "Check Again"
        case .idle, .upToDate, .failed: return "Check for Updates"
        }
    }

    private var updateStatusText: String {
        switch model.updateState {
        case .idle:
            return "\(model.updateChannel.label) channel · current version \(currentVersionLine)"
        case .checking:
            return "Checking the \(model.updateChannel.label.lowercased()) channel on GitHub…"
        case .upToDate(let latestVersion):
            if let latestVersion {
                return "Up to date on the \(model.updateChannel.label.lowercased()) channel (latest release: v\(latestVersion))."
            }
            return "No releases have been published on the \(model.updateChannel.label.lowercased()) channel yet."
        case .available(let release):
            return "Update available: v\(release.version.description) is available on the \(model.updateChannel.label.lowercased()) channel."
        case .failed(let message):
            return message
        }
    }

    private var currentVersionLine: String {
        let build = AppUpdateChecker.currentBuildString
        return build.isEmpty
            ? AppUpdateChecker.currentVersionDisplay
            : "\(AppUpdateChecker.currentVersionDisplay) (\(build))"
    }

    private func linkRow(_ title: String, url: String, icon: String) -> some View {
        Link(destination: URL(string: url)!) {
            HStack {
                Label(title, systemImage: icon)
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(StudioTheme.ink)
                Spacer()
                Image(systemName: "arrow.up.right")
                    .font(.caption)
                    .foregroundStyle(StudioTheme.muted)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Pane 8: Per-Provider Detail Pane (Inspired by CodexBar's Provider Detail)

struct ProviderAccountManagementCard: View {
    @ObservedObject var model: StudioViewModel
    let provider: TrackedProvider
    var onConfigure: (ProviderAccount) -> Void = { _ in }

    var body: some View {
        let accounts = model.accounts(for: provider)
        let projected = model.studioSnapshot
        SettingsCard("Accounts") {
            VStack(alignment: .leading, spacing: 12) {
                Text(provider.isCustom
                     ? "This custom provider is read from a single drop-in JSON file."
                     : "Track multiple \(provider.displayName) accounts side by side. Each account keeps its own sign-in or usage values, so personal and work quotas stay separate.")
                    .font(.caption)
                    .foregroundStyle(StudioTheme.muted)
                    .fixedSize(horizontal: false, vertical: true)

                ForEach(accounts) { account in
                    ProviderAccountRow(
                        model: model,
                        provider: provider,
                        account: account,
                        quota: projected.quota(forAccountID: account.id),
                        result: model.result(for: provider, accountID: account.id),
                        onConfigure: { onConfigure(account) }
                    )
                    if account.id != accounts.last?.id {
                        StudioRule().opacity(0.55)
                    }
                }

                if !provider.isCustom {
                    HStack {
                        Button {
                            let before = Set(accounts.map(\.id))
                            model.addAccount(for: provider)
                            if provider.usesInAppConnection,
                               let added = model.accounts(for: provider).first(where: { !before.contains($0.id) }) {
                                onConfigure(added)
                            }
                        } label: {
                            Label("Add Another \(provider.displayName) Account", systemImage: "plus")
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(StudioTheme.accentBlue)
                        .controlSize(.small)
                        .disabled(accounts.count >= ProviderAccountStore.maxAccountsPerProvider)

                        Text("\(accounts.count) of \(ProviderAccountStore.maxAccountsPerProvider)")
                            .font(.caption)
                            .foregroundStyle(StudioTheme.muted)
                        Spacer()
                    }
                }
            }
        }
    }
}

private struct ProviderAccountRow: View {
    @ObservedObject var model: StudioViewModel
    let provider: TrackedProvider
    let account: ProviderAccount
    let quota: ProviderQuota?
    let result: ProviderFetchResult?
    var onConfigure: (() -> Void)? = nil

    private var labelBinding: Binding<String> {
        Binding(
            get: { account.label },
            set: { newValue in
                var updated = account
                updated.label = newValue
                model.updateAccount(updated)
            }
        )
    }

    private var configBinding: Binding<String> {
        Binding(
            get: { account.configDirectory ?? "" },
            set: { newValue in
                var updated = account
                updated.configDirectory = newValue
                model.updateAccount(updated)
            }
        )
    }

    private var supportsConfigFolder: Bool {
        provider == .codex || provider == .claude || provider == .copilot
    }

    private var hasOpenRouterToken: Bool {
        ProviderCredentialStore.hasToken(for: account)
    }

    private var inAppUsage: InAppUsageEntry? {
        InAppUsageStore.entry(for: account.id)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 9) {
                ProviderIconView(provider: provider, size: 16)
                    .frame(width: 24, height: 24)
                    .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(StudioTheme.softFill))
                if account.isDefault {
                    Text(provider.displayName)
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(StudioTheme.ink)
                    StudioPill(text: "Primary", color: StudioTheme.accentBlue)
                } else {
                    TextField("Account name", text: labelBinding)
                        .textFieldStyle(.plain)
                        .font(.system(size: 12.5, weight: .medium))
                        .padding(.horizontal, 8)
                        .frame(height: 24)
                        .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(StudioTheme.softFill))
                        .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .strokeBorder(StudioTheme.cardBorder.opacity(0.85), lineWidth: 0.75))
                        .frame(maxWidth: 190)
                    StudioPill(text: account.displayName, color: StudioTheme.muted)
                }
                Spacer(minLength: 8)
                if let quota {
                    Text("\(quota.session.displayedRoundedPercent(showUsed: model.displaySettings.showUsedPercent))% · \(quota.weekly.displayedRoundedPercent(showUsed: model.displaySettings.showUsedPercent))%")
                        .font(.system(size: 11, weight: .semibold).monospacedDigit())
                        .foregroundStyle(StudioTheme.ink)
                        .help("Session · Weekly remaining")
                }
                StudioPill(
                    text: quota != nil ? (result?.source.isStandalone == true ? "Live" : "Cached") : (model.isSyncing ? "Checking" : "No data"),
                    color: quota != nil ? StudioTheme.accentGreen : StudioTheme.accentAmber
                )
                if !account.isDefault {
                    Button {
                        model.removeAccount(id: account.id)
                    } label: {
                        Image(systemName: "trash")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(StudioTheme.muted)
                    }
                    .buttonStyle(.plain)
                    .help("Remove this account from AgentPace")
                }
            }

            if supportsConfigFolder {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Config folder (optional)")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(StudioTheme.sub)
                    TextField(provider.configDirectoryPlaceholder, text: configBinding)
                        .textFieldStyle(.plain)
                        .font(.system(size: 11.5, design: .monospaced))
                        .padding(.horizontal, 8)
                        .frame(height: 24)
                        .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(StudioTheme.softFill))
                        .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .strokeBorder(StudioTheme.cardBorder.opacity(0.85), lineWidth: 0.75))
                }
            } else if provider.connectionStyle == .openRouterSignIn {
                HStack(spacing: 8) {
                    Image(systemName: hasOpenRouterToken ? "checkmark.circle.fill" : "key")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(hasOpenRouterToken ? StudioTheme.good : StudioTheme.muted)
                    Text(hasOpenRouterToken ? "Sign-in stored in Keychain" : "Not connected yet")
                        .font(.system(size: 11.5))
                        .foregroundStyle(StudioTheme.sub)
                    Spacer(minLength: 8)
                    Button(hasOpenRouterToken ? "Manage…" : "Connect…") { onConfigure?() }
                        .buttonStyle(StudioButton())
                        .controlSize(.small)
                }
            } else {
                HStack(spacing: 8) {
                    Image(systemName: inAppUsage == nil ? "slider.horizontal.3" : "checkmark.circle.fill")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(inAppUsage == nil ? StudioTheme.muted : StudioTheme.good)
                    Text(inAppUsage.map { "Usage saved \($0.updatedAt.formatted(date: .abbreviated, time: .shortened))" } ?? "No usage entered yet")
                        .font(.system(size: 11.5))
                        .foregroundStyle(StudioTheme.sub)
                    Spacer(minLength: 8)
                    Button(inAppUsage == nil ? "Set usage…" : "Edit usage…") { onConfigure?() }
                        .buttonStyle(StudioButton())
                        .controlSize(.small)
                }
            }

            if let note = result?.note, !note.isEmpty, quota == nil {
                Text(note.replacingOccurrences(of: "`", with: ""))
                    .font(.system(size: 10.5))
                    .foregroundStyle(StudioTheme.muted)
            }
        }
    }
}

private extension TrackedProvider {
    var configDirectoryPlaceholder: String {
        switch rawValue {
        case "codex": return "~/.codex-work"
        case "claude": return "~/.claude-work"
        case "copilot": return "~/.config/gh-work"
        default: return "Optional"
        }
    }
}

struct ProviderSetupCard: View {
    @ObservedObject var model: StudioViewModel
    let provider: TrackedProvider
    let account: ProviderAccount
    let result: ProviderFetchResult?
    let onConnect: () -> Void

    private var quota: ProviderQuota? {
        model.studioSnapshot.quota(forAccountID: account.id)
    }

    private var isOpenRouterConnected: Bool {
        ProviderCredentialStore.hasToken(for: account)
    }

    private var usageEntry: InAppUsageEntry? {
        InAppUsageStore.entry(for: account.id)
    }

    private var title: String {
        switch provider.connectionStyle {
        case .openRouterSignIn:
            return isOpenRouterConnected ? "OpenRouter connected" : "Connect OpenRouter"
        case .inAppUsage:
            return usageEntry == nil ? "Set up \(provider.displayName)" : "\(provider.displayName) usage"
        case .firstPartyCLI:
            return "Connect \(provider.displayName)"
        }
    }

    private var primaryButtonTitle: String {
        switch provider.connectionStyle {
        case .openRouterSignIn:
            return isOpenRouterConnected ? "Manage connection" : "Connect OpenRouter"
        case .inAppUsage:
            return usageEntry == nil ? "Set usage" : "Edit usage"
        case .firstPartyCLI:
            return "Check again"
        }
    }

    private var primaryButtonIcon: String {
        switch provider.connectionStyle {
        case .openRouterSignIn: return "link"
        case .inAppUsage: return "slider.horizontal.3"
        case .firstPartyCLI: return "arrow.clockwise"
        }
    }

    private var iconGradient: [Color] {
        switch provider.connectionStyle {
        case .openRouterSignIn: return [StudioTheme.accentBlue, StudioTheme.accentIndigo]
        case .inAppUsage: return [provider.accentColor, StudioTheme.accentBlue]
        case .firstPartyCLI: return [StudioTheme.accentAmber, StudioTheme.accentBlue]
        }
    }

    var body: some View {
        let guide = provider.connectGuide
        SettingsCard {
            VStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .top, spacing: 12) {
                    StudioIconTile(
                        systemImage: provider.connectionStyle == .openRouterSignIn ? "link" : provider.connectionStyle == .inAppUsage ? "slider.horizontal.3" : "terminal",
                        gradient: iconGradient,
                        size: 34,
                        radius: 9
                    )
                    VStack(alignment: .leading, spacing: 3) {
                        Text(title)
                            .font(.system(size: 15, weight: .bold))
                            .foregroundStyle(StudioTheme.ink)
                        Text(guide.summary)
                            .font(.system(size: 12))
                            .foregroundStyle(StudioTheme.muted)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 8)
                    HStack(spacing: 8) {
                        if provider.usesInAppConnection {
                            Button {
                                onConnect()
                            } label: {
                                Label(primaryButtonTitle, systemImage: primaryButtonIcon)
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(StudioTheme.accentBlue)
                            .controlSize(.small)
                            if provider.connectionStyle == .openRouterSignIn, quota != nil || isOpenRouterConnected {
                                checkAgainButton
                            }
                        } else {
                            checkAgainButton
                        }
                    }
                }

                if let note = result?.note, !note.isEmpty, note != "Reused recent snapshot" {
                    HStack(spacing: 7) {
                        Image(systemName: "info.circle.fill")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(StudioTheme.accentAmber)
                        Text(note.replacingOccurrences(of: "`", with: ""))
                            .font(.system(size: 11.5))
                            .foregroundStyle(StudioTheme.muted)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(StudioTheme.accentAmber.opacity(0.10)))
                }

                switch provider.connectionStyle {
                case .openRouterSignIn:
                    openRouterStatus
                case .inAppUsage:
                    inAppStatus
                case .firstPartyCLI:
                    VStack(alignment: .leading, spacing: 11) {
                        ForEach(guide.steps.indices, id: \.self) { index in
                            setupStepRow(number: index + 1, step: guide.steps[index])
                        }
                    }
                    if provider == .claude {
                        claudeActions
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var openRouterStatus: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Circle()
                    .fill(isOpenRouterConnected ? StudioTheme.good : StudioTheme.muted.opacity(0.5))
                    .frame(width: 8, height: 8)
                Text(isOpenRouterConnected
                     ? "Connected. Usage refreshes automatically from OpenRouter."
                     : "Not connected yet")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(StudioTheme.ink)
            }
            if !isOpenRouterConnected {
                Text("Uses OpenRouter browser sign-in and stores the key in your Keychain.")
                    .font(.system(size: 11.5))
                    .foregroundStyle(StudioTheme.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if model.disableKeychainAccess {
                Button("Credential-free mode is on · Open Sync & Security") {
                    model.selection = .security
                }
                .buttonStyle(.link)
                .font(.system(size: 11.5))
            }
        }
    }

    @ViewBuilder
    private var inAppStatus: some View {
        HStack(spacing: 8) {
            Circle()
                .fill(usageEntry == nil ? StudioTheme.muted.opacity(0.5) : StudioTheme.good)
                .frame(width: 8, height: 8)
            Text(usageEntry == nil
                 ? "No usage entered yet. Add it once and widgets, alerts, and the menu bar stay in sync."
                 : "Saved in AgentPace. Edit it whenever your remaining quota changes.")
                .font(.system(size: 11.5))
                .foregroundStyle(StudioTheme.muted)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var checkAgainButton: some View {
        Button {
            Task { await model.refreshNow(forceReload: true) }
        } label: {
            HStack(spacing: 6) {
                if model.isSyncing {
                    ProgressView().controlSize(.mini)
                } else {
                    Image(systemName: "arrow.clockwise")
                }
                Text("Check again")
            }
        }
        .buttonStyle(StudioButton())
        .controlSize(.small)
        .disabled(model.isSyncing)
    }

    private func setupStepRow(number: Int, step: ProviderSetupStep) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Text("\(number)")
                .font(.system(size: 10, weight: .bold).monospacedDigit())
                .foregroundStyle(.white)
                .frame(width: 20, height: 20)
                .background(Circle().fill(StudioTheme.accentBlue))
            VStack(alignment: .leading, spacing: 4) {
                Text(step.title)
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(StudioTheme.ink)
                Text(step.detail.replacingOccurrences(of: "`", with: ""))
                    .font(.system(size: 11.5))
                    .foregroundStyle(StudioTheme.muted)
                    .fixedSize(horizontal: false, vertical: true)
                if let command = step.command {
                    HStack(spacing: 8) {
                        Text(command)
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(StudioTheme.ink)
                            .textSelection(.enabled)
                        Spacer(minLength: 0)
                        Button {
                            model.copyToPasteboard(command, toast: "Copied command")
                        } label: {
                            Image(systemName: "doc.on.doc")
                                .font(.system(size: 10.5, weight: .semibold))
                                .foregroundStyle(StudioTheme.muted)
                        }
                        .buttonStyle(.plain)
                        .help("Copy command")
                    }
                    .padding(.horizontal, 9)
                    .padding(.vertical, 6)
                    .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(StudioTheme.softFill))
                    .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(StudioTheme.cardBorder, lineWidth: 0.7))
                }
            }
        }
    }

    @ViewBuilder
    private var claudeActions: some View {
        if model.disableKeychainAccess {
            HStack(alignment: .center, spacing: 10) {
                Text("Credential-free mode is on. Turn it off to allow direct Claude usage lookup, or use the statusLine hook above.")
                    .font(.system(size: 11.5))
                    .foregroundStyle(StudioTheme.muted)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 8)
                Button("Sync & Security") {
                    model.selection = .security
                }
                .buttonStyle(StudioButton())
                .controlSize(.small)
            }
            .padding(10)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(StudioTheme.softFill))
        } else {
            HStack(alignment: .center, spacing: 10) {
                Button(model.fetchPreferences.effectiveClaudeOAuth ? "Authorize Claude Access…" : "Enable Direct Usage Lookup") {
                    model.enableClaudeOAuthAndAuthorize()
                }
                .buttonStyle(.borderedProminent)
                .tint(StudioTheme.accentBlue)
                .controlSize(.small)
                Text("Reads only your existing local Claude Code login and calls Anthropic's usage endpoint directly.")
                    .font(.system(size: 11))
                    .foregroundStyle(StudioTheme.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(10)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(StudioTheme.softFill))
        }
    }
}

// MARK: - Reusable Apple Settings-Style Card

struct SettingsCard<Content: View>: View {
    let title: String?
    @ViewBuilder let content: () -> Content

    init(_ title: String? = nil, @ViewBuilder content: @escaping () -> Content) {
        self.title = title
        self.content = content
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let title { Text(title).studioHeading(13) }
            content()
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .studioPanel(radius: 10)
    }
}

struct WidgetKindRouter: View {
    let kind: ShowcaseWidgetKind
    let snapshot: PaceSnapshot
    let quota: ProviderQuota?
    let now: Date

    var body: some View {
        switch kind {
        case .lockScreen:
            quotaWidgetContent(quota) { LockScreenRectangularWidgetView(quota: $0, now: now, settings: snapshot.settings).padding(10) }
        case .paceTickBars:
            quotaWidgetContent(quota) { PaceTickBarsWidgetView(quota: $0, now: now, settings: snapshot.settings) }
        case .dualSplitTiles:
            quotaWidgetContent(quota) { DualSplitTilesWidgetView(quota: $0, now: now, settings: snapshot.settings) }
        case .nativeTwinRings:
            quotaWidgetContent(quota) { NativeTwinRingsWidgetView(quota: $0, now: now, settings: snapshot.settings) }
        case .countdownTimeline:
            quotaWidgetContent(quota) { CountdownTimelineWidgetView(quota: $0, now: now, settings: snapshot.settings) }
        case .compactAll:
            CompactAllWidgetView(snapshot: snapshot, now: now)
        case .largeAll:
            LargeAllWidgetView(snapshot: snapshot, now: now)
        }
    }
}

// MARK: - Interactive Widget Inspector & Pacing Lab Sheet

struct WidgetInspectorSheet: View {
    let kind: ShowcaseWidgetKind
    let baseSnapshot: PaceSnapshot
    let provider: TrackedProvider
    let accountID: String?
    let backdrop: StageBackdrop
    let now: Date

    @Environment(\.dismiss) private var dismiss
    @State private var sessionLeft: Double
    @State private var sessionTimeLeft: Double
    @State private var weeklyLeft: Double
    @State private var weeklyTimeLeft: Double

    init(kind: ShowcaseWidgetKind, baseSnapshot: PaceSnapshot, provider: TrackedProvider, accountID: String?, backdrop: StageBackdrop, now: Date) {
        self.kind = kind
        self.baseSnapshot = baseSnapshot
        self.accountID = accountID
        self.provider = provider
        self.backdrop = backdrop
        self.now = now
        let q = baseSnapshot.quota(for: provider, accountID: accountID)
        _sessionLeft = State(initialValue: q?.session.leftPercent ?? 0)
        _sessionTimeLeft = State(initialValue: q?.session.timeLeftPercent ?? 0)
        _weeklyLeft = State(initialValue: q?.weekly.leftPercent ?? 0)
        _weeklyTimeLeft = State(initialValue: q?.weekly.timeLeftPercent ?? 0)
    }

    private var simulatedQuota: ProviderQuota? {
        guard baseSnapshot.quota(for: provider, accountID: accountID) != nil else { return nil }
        let sessReset = now.addingTimeInterval((sessionTimeLeft / 100.0) * 300 * 60)
        let wkReset = now.addingTimeInterval((weeklyTimeLeft / 100.0) * 10080 * 60)
        let base = baseSnapshot.quota(for: provider, accountID: accountID)
        return ProviderQuota(
            provider: provider,
            accountID: base?.accountID,
            accountLabel: base?.accountBadgeLabel,
            session: QuotaWindowMetrics(label: "Session", shortWindow: "5h", leftPercent: sessionLeft, timeLeftPercent: sessionTimeLeft, resetsAt: sessReset, windowMinutes: 300),
            weekly: QuotaWindowMetrics(label: "Weekly", shortWindow: "7d", leftPercent: weeklyLeft, timeLeftPercent: weeklyTimeLeft, resetsAt: wkReset, windowMinutes: 10080),
            updatedAt: now
        )
    }

    private var simulatedSnapshot: PaceSnapshot {
        guard let simulatedQuota else { return baseSnapshot }
        var map = baseSnapshot.providers
        map[simulatedQuota.accountID] = simulatedQuota
        return PaceSnapshot(generatedAt: now, providers: map, isLiveData: false, settings: baseSnapshot.settings)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(kind.title)
                        .font(.title3.bold())
                    Text(kind.tagline)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button("Done") { dismiss() }
                    .keyboardShortcut(.cancelAction)
            }

            HStack(spacing: 16) {
                inspectorStage(title: "macOS Light", scheme: .light)
                inspectorStage(title: "macOS Dark", scheme: .dark)
            }

            if let simulatedQuota, let q = baseSnapshot.quota(for: provider, accountID: accountID) {
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text("Test Pacing (\(provider.displayName))")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                        Spacer()
                        Text(simulatedQuota.weekly.forecastSummary(from: now, schedule: baseSnapshot.settings.paceSchedule))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Button("Reset to Live") {
                            sessionLeft = q.session.leftPercent
                            sessionTimeLeft = q.session.timeLeftPercent
                            weeklyLeft = q.weekly.leftPercent
                            weeklyTimeLeft = q.weekly.timeLeftPercent
                        }
                        .buttonStyle(.link)
                        .font(.caption)
                    }

                    HStack(spacing: 20) {
                        VStack(spacing: 6) {
                            sliderRow("Session left", value: $sessionLeft)
                            sliderRow("Session time left", value: $sessionTimeLeft)
                        }
                        VStack(spacing: 6) {
                            sliderRow("Weekly left", value: $weeklyLeft)
                            sliderRow("Weekly time left", value: $weeklyTimeLeft)
                        }
                    }
                }
                .padding(14)
                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.primary.opacity(0.04)))
            }
        }
        .padding(22)
        .frame(width: 780)
    }

    private func inspectorStage(title: String, scheme: ColorScheme) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
            ZStack {
                RoundedRectangle(cornerRadius: 36, style: .continuous)
                    .fill(backdrop.gradient)
                    .overlay(
                        RoundedRectangle(cornerRadius: 36, style: .continuous)
                            .strokeBorder(Color.white.opacity(0.10), lineWidth: 1)
                    )
                WidgetKindRouter(kind: kind, snapshot: simulatedSnapshot, quota: simulatedQuota, now: now)
                    .environment(\.colorScheme, scheme)
                    .frame(width: kind.widgetSize.width, height: kind.widgetSize.height)
                    .background(
                        scheme == .dark
                            ? LinearGradient(colors: [Color(red: 0.086, green: 0.090, blue: 0.106), Color(red: 0.063, green: 0.067, blue: 0.078)], startPoint: .top, endPoint: .bottom)
                            : LinearGradient(colors: [Color.white, Color(red: 0.961, green: 0.965, blue: 0.973)], startPoint: .top, endPoint: .bottom)
                    )
                    .clipShape(RoundedRectangle(cornerRadius: WidgetLayout.outerRadius, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: WidgetLayout.outerRadius, style: .continuous)
                            .strokeBorder(scheme == .dark ? Color.white.opacity(0.14) : Color.black.opacity(0.08), lineWidth: 0.8)
                    )
                    .shadow(color: .black.opacity(0.24), radius: 12, y: 6)
                    .padding(12)
            }
        }
    }

    private func sliderRow(_ label: String, value: Binding<Double>) -> some View {
        HStack(spacing: 8) {
            Text(label)
                .font(.caption)
                .foregroundStyle(.secondary)
                .frame(width: 108, alignment: .leading)
            Slider(value: value, in: 0...100, step: 1)
            Text("\(Int(value.wrappedValue))%")
                .font(.caption.monospacedDigit().weight(.semibold))
                .frame(width: 34, alignment: .trailing)
        }
    }
}

// MARK: - Retina Showcase PNG Exporter (for GitHub README & Sharing)

@MainActor
enum ShowcaseExporter {
    static func exportPNG(
        snapshot: PaceSnapshot,
        provider: TrackedProvider,
        accountID: String? = nil,
        backdrop: StageBackdrop,
        colorScheme: ColorScheme,
        to url: URL
    ) -> Bool {
        let now = Date()
        let quota = snapshot.quota(for: provider, accountID: accountID)

        let view = ZStack {
            backdrop.gradient
            VStack(alignment: .leading, spacing: 20) {
                HStack(spacing: 14) {
                    if let icon = Bundle.main.url(forResource: "AppIcon", withExtension: "icns").flatMap(NSImage.init(contentsOf:)) ?? NSApp.applicationIconImage {
                        Image(nsImage: icon)
                            .resizable()
                            .interpolation(.high)
                            .frame(width: 52, height: 52)
                    }
                    VStack(alignment: .leading, spacing: 3) {
                        Text("AgentPace")
                            .font(.system(size: 26, weight: .bold))
                            .foregroundStyle(.white)
                        Text("macOS and iOS widgets plus menu bar tracking for AI coding quotas")
                            .font(.system(size: 13.5, weight: .medium))
                            .foregroundStyle(.white.opacity(0.76))
                    }
                    Spacer()
                    Text("Local · No cookies · Open source")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.88))
                        .padding(.horizontal, 11)
                        .padding(.vertical, 5)
                        .background(Capsule().fill(.white.opacity(0.14)))
                }

                HStack(alignment: .top, spacing: 20) {
                    VStack(spacing: 18) {
                        exportCard("09 · Raycast Matrix (All 3)", size: CGSize(width: 338, height: 158), scheme: colorScheme) {
                            CompactAllWidgetView(snapshot: snapshot, now: now)
                        }
                        exportCard("02 · Monochrome Split", size: CGSize(width: 338, height: 158), scheme: colorScheme) {
                            WidgetKindRouter(kind: .dualSplitTiles, snapshot: snapshot, quota: quota, now: now)
                        }
                        exportCard("01 · Pace-Tick Bars", size: CGSize(width: 338, height: 158), scheme: colorScheme) {
                            WidgetKindRouter(kind: .paceTickBars, snapshot: snapshot, quota: quota, now: now)
                        }
                    }

                    VStack(spacing: 18) {
                        exportCard("03 · Native Twin Rings", size: CGSize(width: 338, height: 158), scheme: colorScheme) {
                            WidgetKindRouter(kind: .nativeTwinRings, snapshot: snapshot, quota: quota, now: now)
                        }
                        exportCard("10 · Raycast Matrix Large", size: CGSize(width: 338, height: 334), scheme: colorScheme) {
                            LargeAllWidgetView(snapshot: snapshot, now: now)
                        }
                    }
                }
            }
            .padding(32)
        }
        .frame(width: 760)
        .fixedSize(horizontal: true, vertical: true)

        let renderer = ImageRenderer(content: view)
        renderer.scale = 2.0
        guard let nsImage = renderer.nsImage,
              let tiff = nsImage.tiffRepresentation,
              let rep = NSBitmapImageRep(data: tiff),
              let png = rep.representation(using: .png, properties: [:]) else {
            return false
        }

        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try png.write(to: url, options: .atomic)
            return true
        } catch {
            return false
        }
    }

    private static func exportCard<Content: View>(
        _ label: String,
        size: CGSize,
        scheme: ColorScheme,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(label)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.white.opacity(0.82))
            content()
                .environment(\.colorScheme, scheme)
                .frame(width: size.width, height: size.height)
                .background(
                    scheme == .dark
                        ? LinearGradient(colors: [Color(red: 0.086, green: 0.090, blue: 0.106), Color(red: 0.063, green: 0.067, blue: 0.078)], startPoint: .top, endPoint: .bottom)
                        : LinearGradient(colors: [Color.white, Color(red: 0.961, green: 0.965, blue: 0.973)], startPoint: .top, endPoint: .bottom)
                )
                .clipShape(RoundedRectangle(cornerRadius: WidgetLayout.outerRadius, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: WidgetLayout.outerRadius, style: .continuous)
                        .stroke(Color.white.opacity(scheme == .dark ? 0.12 : 0.72), lineWidth: 1)
                )
                .shadow(color: .black.opacity(0.32), radius: 14, y: 7)
        }
    }
}
