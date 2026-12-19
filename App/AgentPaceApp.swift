import AppKit
import Foundation
import SwiftUI
import UniformTypeIdentifiers
import WidgetKit

// MARK: - Entry Point (Ultra-Fast Headless CLI + Native Sidebar Studio + Menu Bar App)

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
        .windowResizability(.contentMinSize)
    }
}

// MARK: - Native AppKit AppDelegate & Menu Bar Controller (Zero SwiftUI AppGraph Churn)

@MainActor
final class AgentPaceAppDelegate: NSObject, NSApplicationDelegate, NSPopoverDelegate {
    private var statusItem: NSStatusItem?
    private var popover: NSPopover?
    private var fallbackStudioWindow: NSWindow?
    private var lastRenderKey: String = ""
    private var appearanceObserver: NSKeyValueObservation?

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
            }
            statusItem = item
            lastRenderKey = ""
        }

        guard let quota = model.menuBarQuota else {
            lastRenderKey = ""
            statusItem?.button?.image = nil
            statusItem?.button?.title = "—"
            statusItem?.button?.toolTip = "AgentPace: No quota data"
            return
        }
        let isDark = NSApp.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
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
        let contentView = MenuBarPopoverView(model: StudioViewModel.shared) { [weak self] in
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

        let syncItem = NSMenuItem(title: "Sync & Reload Now", action: #selector(menuSyncNow), keyEquivalent: "r")
        syncItem.target = self
        submenu.addItem(syncItem)

        let exportItem = NSMenuItem(title: "Export Retina Showcase PNG…", action: #selector(menuExportPNG), keyEquivalent: "E")
        exportItem.keyEquivalentModifierMask = [.command, .shift]
        exportItem.target = self
        submenu.addItem(exportItem)

        item.submenu = submenu
        let insertIndex = min(2, mainMenu.items.count)
        mainMenu.insertItem(item, at: insertIndex)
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
    case overview
    case widgets
    case customize
    case menuBar
    case notifications
    case general
    case security
    case about
    case provider(TrackedProvider)

    var id: String {
        switch self {
        case .overview: return "overview"
        case .widgets: return "widgets"
        case .customize: return "customize"
        case .menuBar: return "menuBar"
        case .notifications: return "notifications"
        case .general: return "general"
        case .security: return "security"
        case .about: return "about"
        case .provider(let p): return "provider-\(p.rawValue)"
        }
    }

    var title: String {
        switch self {
        case .overview: return "Overview"
        case .widgets: return "Widgets"
        case .customize: return "Customize"
        case .menuBar: return "Menu Bar"
        case .notifications: return "Notifications"
        case .general: return "General"
        case .security: return "Sync & Security"
        case .about: return "About"
        case .provider(let p): return p.displayName
        }
    }

    static var mainSections: [SidebarDestination] {
        [.overview, .widgets, .customize, .menuBar, .notifications, .general, .security, .about]
    }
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
    case compactAll = "09"
    case dualSplitTiles = "02"
    case paceTickBars = "01"
    case nativeTwinRings = "03"
    case countdownTimeline = "08"
    case largeAll = "10"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .compactAll: return "09 · Raycast Matrix"
        case .dualSplitTiles: return "02 · Monochrome Split"
        case .paceTickBars: return "01 · Pace-Tick Bars"
        case .nativeTwinRings: return "03 · Native Twin Rings"
        case .countdownTimeline: return "08 · Countdown Timeline"
        case .largeAll: return "10 · Raycast Matrix Large"
        }
    }

    var tagline: String {
        switch self {
        case .compactAll: return "Command-palette rows for all 3 providers · pure ink numerals & surgical bars."
        case .dualSplitTiles: return "OpenAI-inspired monochrome editorial split · calm hero numerals & pill bars."
        case .paceTickBars: return "Clean hairline-split Session & Weekly bars with mono reset times."
        case .nativeTwinRings: return "Apple Watch rings with an even-pace dot on each track."
        case .countdownTimeline: return "Reset schedule front-and-center with quota & pace."
        case .largeAll: return "Spacious Large matrix with full countdowns & reset clocks for all 3."
        }
    }

    var sizeLabel: String {
        self == .largeAll ? "Large" : "Medium"
    }

    var isAllProviders: Bool {
        self == .compactAll || self == .largeAll
    }

    var widgetSize: CGSize {
        self == .largeAll ? CGSize(width: 338, height: 332) : CGSize(width: 338, height: 158)
    }
}

// MARK: - Studio ViewModel & Coordinator

@MainActor
final class StudioViewModel: ObservableObject {
    static let shared = StudioViewModel()

    @Published var selection: SidebarDestination? = .overview
    @Published var sidebarSearch: String = ""

    @Published var liveSnapshot: PaceSnapshot = SnapshotStore.loadSnapshot() ?? .unavailable
    @Published var fetchResults: [ProviderFetchResult] = []
    @Published var accounts: [ProviderAccount] = ProviderAccountStore.loadFromDefaults()
    @Published var selectedProvider: TrackedProvider = .codex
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
    @Published var onboarding: OnboardingProgress = .loadFromDefaults()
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
        await refreshNow(forceReload: true)
    }

    var activeSnapshot: PaceSnapshot {
        let base: PaceSnapshot
        switch dataMode {
        case .live: base = liveSnapshot.projected(at: clockNow)
        case .balanced: base = PaceSnapshot.demo(.realistic, now: clockNow)
        case .burningHot: base = PaceSnapshot.demo(.burningHot, now: clockNow)
        case .freshReset: base = PaceSnapshot.demo(.freshReset, now: clockNow)
        }
        return base.withSettings(displaySettings)
    }

    var menuBarQuota: ProviderQuota? {
        let snap = liveSnapshot.projected(at: clockNow).withSettings(displaySettings)
        let selectedID = menuBarPrefs.selectedAccountID
        if let exact = snap.quota(forAccountID: selectedID),
           displaySettings.isProviderEnabled(exact.provider) {
            return exact
        }
        let target = menuBarPrefs.selectedProvider
        guard displaySettings.isProviderEnabled(target) else { return snap.orderedProviders.first }
        return snap.quota(for: target)
    }

    var enabledProviderCount: Int {
        TrackedProvider.allCases.filter { displaySettings.isProviderEnabled($0) }.count
    }

    func isProviderLive(_ provider: TrackedProvider) -> Bool {
        displaySettings.isProviderEnabled(provider) && liveSnapshot.quota(for: provider) != nil
    }

    func accounts(for provider: TrackedProvider) -> [ProviderAccount] {
        ProviderAccountStore.accounts(for: provider, in: accounts)
    }

    func result(for provider: TrackedProvider, accountID: String? = nil) -> ProviderFetchResult? {
        if let accountID {
            return fetchResults.first(where: { $0.accountID == accountID })
        }
        return fetchResults.first(where: { $0.provider == provider && $0.accountID == provider.rawValue })
            ?? fetchResults.first(where: { $0.provider == provider })
    }

    func addAccount(for provider: TrackedProvider) {
        guard let added = ProviderAccountStore.addAccount(for: provider, label: "", to: accounts) else {
            showToast("Up to \(ProviderAccountStore.maxAccountsPerProvider) accounts per provider")
            return
        }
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
        accounts = ProviderAccountStore.removeAccount(id: id, from: accounts)
        ProviderAccountStore.saveToDefaults(accounts)
        if menuBarPrefs.selectedAccountID == id {
            menuBarPrefs.selectedAccountID = target.provider.rawValue
            saveMenuBarPrefs()
        }
        showToast("Removed account")
        Task { await refreshNow(forceReload: true) }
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
            // Coalesce overlapping requests (watcher + timer) instead of dropping them.
            pendingRefresh = true
            return
        }
        isSyncing = true
        defer {
            isSyncing = false
            if pendingRefresh {
                pendingRefresh = false
                Task { @MainActor [weak self] in
                    await self?.refreshNow(forceReload: true)
                }
            }
        }

        let start = CFAbsoluteTimeGetCurrent()
        let (snap, results) = await StandaloneQuotaFetcher.fetchAll(preferences: fetchPreferences, now: Date(), forceRefresh: forceReload)
        let totalMs = Int((CFAbsoluteTimeGetCurrent() - start) * 1000)

        clockNow = Date()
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
            showToast("Exported preferences (zero credentials) to \(url.lastPathComponent)")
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
        showToast("Copied zero-PII snapshot JSON to clipboard")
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
            provider: selectedProvider,
            backdrop: backdrop,
            colorScheme: scheme,
            to: url
        )
        showToast(ok ? "Saved retina PNG to \(url.lastPathComponent)" : "Export failed")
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

extension Color {
    static func studioAdaptive(light: NSColor, dark: NSColor) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? dark : light
        })
    }
}

enum StudioTheme {
    static let accentGreen = Color(red: 0.16, green: 0.78, blue: 0.58)
    static let accentBlue = Color(red: 0.36, green: 0.55, blue: 0.98)
    static let accentIndigo = Color(red: 0.53, green: 0.45, blue: 0.98)
    static let accentAmber = Color(red: 0.96, green: 0.66, blue: 0.24)

    static let ink = Color.studioAdaptive(
        light: NSColor(calibratedRed: 0.09, green: 0.10, blue: 0.13, alpha: 1),
        dark: NSColor(calibratedRed: 0.95, green: 0.96, blue: 0.98, alpha: 1)
    )

    static let muted = Color.studioAdaptive(
        light: NSColor(calibratedRed: 0.38, green: 0.41, blue: 0.48, alpha: 1),
        dark: NSColor(calibratedRed: 0.62, green: 0.65, blue: 0.72, alpha: 1)
    )

    static let sidebarFill = Color.studioAdaptive(
        light: NSColor(calibratedRed: 0.955, green: 0.962, blue: 0.977, alpha: 1),
        dark: NSColor(calibratedRed: 0.078, green: 0.088, blue: 0.112, alpha: 1)
    )

    static let cardFill = Color.studioAdaptive(
        light: NSColor(calibratedWhite: 1.0, alpha: 0.92),
        dark: NSColor(calibratedRed: 0.115, green: 0.128, blue: 0.163, alpha: 1)
    )

    static let raisedFill = Color.studioAdaptive(
        light: NSColor(calibratedWhite: 1.0, alpha: 1),
        dark: NSColor(calibratedRed: 0.16, green: 0.176, blue: 0.22, alpha: 1)
    )

    static let softFill = Color.studioAdaptive(
        light: NSColor(calibratedRed: 0.09, green: 0.10, blue: 0.13, alpha: 0.055),
        dark: NSColor(calibratedWhite: 1.0, alpha: 0.06)
    )

    static let cardBorder = Color.studioAdaptive(
        light: NSColor(calibratedRed: 0.09, green: 0.10, blue: 0.13, alpha: 0.09),
        dark: NSColor(calibratedWhite: 1.0, alpha: 0.09)
    )

    static let hairline = Color.studioAdaptive(
        light: NSColor(calibratedRed: 0.09, green: 0.10, blue: 0.13, alpha: 0.08),
        dark: NSColor(calibratedWhite: 1.0, alpha: 0.07)
    )

    static let selectionFill = accentBlue.opacity(0.14)
    static let selectionBorder = accentBlue.opacity(0.30)

    static let brandGradient = LinearGradient(
        colors: [accentGreen, accentBlue],
        startPoint: .topLeading,
        endPoint: .bottomTrailing
    )
}

func studioAppIcon() -> NSImage? {
    Bundle.main.url(forResource: "AppIcon", withExtension: "icns").flatMap(NSImage.init(contentsOf:)) ?? NSApp.applicationIconImage
}

struct StudioCanvasBackground: View {
    var body: some View {
        ZStack {
            Color(nsColor: .windowBackgroundColor)
            LinearGradient(
                colors: [
                    StudioTheme.accentGreen.opacity(0.055),
                    Color.clear,
                    StudioTheme.accentBlue.opacity(0.06),
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        }
        .ignoresSafeArea()
    }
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
        HStack(alignment: .center, spacing: 16) {
            VStack(alignment: .leading, spacing: 3) {
                Text(eyebrow)
                    .font(.system(size: 10, weight: .bold))
                    .tracking(1.1)
                    .foregroundStyle(StudioTheme.accentGreen)
                Text(title)
                    .font(.system(size: 26, weight: .bold))
                    .tracking(-0.4)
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
            .font(.system(size: 10, weight: .semibold))
            .foregroundStyle(filled ? Color.white : color)
            .padding(.horizontal, 7)
            .padding(.vertical, 2.5)
            .background(
                Capsule().fill(filled ? color : color.opacity(0.12))
            )
            .lineLimit(1)
    }
}

// MARK: - Studio Sidebar

struct StudioSidebarView: View {
    @ObservedObject var model: StudioViewModel
    @State private var hoveredID: String?

    private var searchText: String {
        model.sidebarSearch.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var searchActive: Bool { !searchText.isEmpty }

    private var workspaceDestinations: [SidebarDestination] {
        filter([.overview, .widgets, .customize, .menuBar, .notifications])
    }

    private var systemDestinations: [SidebarDestination] {
        filter([.general, .security, .about])
    }

    private var providers: [TrackedProvider] {
        let q = searchText.lowercased()
        guard !q.isEmpty else { return TrackedProvider.allCases }
        return TrackedProvider.allCases.filter { $0.displayName.lowercased().contains(q) }
    }

    private func filter(_ destinations: [SidebarDestination]) -> [SidebarDestination] {
        let q = searchText.lowercased()
        guard !q.isEmpty else { return destinations }
        return destinations.filter { $0.title.lowercased().contains(q) }
    }

    var body: some View {
        VStack(spacing: 0) {
            brandHeader
            searchField

            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if searchActive {
                        let results = workspaceDestinations + systemDestinations
                        if results.isEmpty && providers.isEmpty {
                            VStack(spacing: 6) {
                                Image(systemName: "magnifyingglass")
                                    .font(.system(size: 18, weight: .medium))
                                    .foregroundStyle(StudioTheme.muted)
                                Text("No matches")
                                    .font(.system(size: 11.5, weight: .medium))
                                    .foregroundStyle(StudioTheme.muted)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.top, 28)
                        } else {
                            if !results.isEmpty {
                                navGroup("Results", items: results)
                            }
                            if !providers.isEmpty {
                                providersGroup
                            }
                        }
                    } else {
                        navGroup("Studio", items: workspaceDestinations)
                        navGroup("System", items: systemDestinations)
                        providersGroup
                    }
                }
                .padding(.horizontal, 10)
                .padding(.top, 6)
                .padding(.bottom, 14)
            }
            .scrollIndicators(.never)

            if model.showsOnboardingResume {
                onboardingResumeCard
            }

            Divider().opacity(0.5)
            sidebarFooter
        }
        .frame(width: 232)
        .background(StudioTheme.sidebarFill)
        .overlay(alignment: .trailing) {
            Rectangle()
                .fill(StudioTheme.hairline)
                .frame(width: 1)
        }
    }

    private var brandHeader: some View {
        HStack(spacing: 9) {
            if let icon = studioAppIcon() {
                Image(nsImage: icon)
                    .resizable()
                    .interpolation(.high)
                    .frame(width: 28, height: 28)
                    .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                    .shadow(color: .black.opacity(0.18), radius: 3, y: 1)
            }
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 0) {
                    Text("Agent")
                        .foregroundStyle(StudioTheme.ink)
                    Text("Pace")
                        .foregroundStyle(StudioTheme.accentGreen)
                }
                .font(.system(size: 15, weight: .bold))
                .tracking(-0.2)
                Text("Quota Studio")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(StudioTheme.muted)
            }
            Spacer()
        }
        .padding(.horizontal, 14)
        .padding(.top, 14)
        .padding(.bottom, 10)
    }

    private var searchField: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(StudioTheme.muted)
            TextField("Search settings", text: $model.sidebarSearch)
                .textFieldStyle(.plain)
                .font(.system(size: 12))
                .foregroundStyle(StudioTheme.ink)
                .onExitCommand { model.sidebarSearch = "" }
            if !model.sidebarSearch.isEmpty {
                Button {
                    model.sidebarSearch = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(StudioTheme.muted)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 9)
        .frame(height: 30)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(StudioTheme.softFill)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(StudioTheme.cardBorder, lineWidth: 0.8)
        )
        .padding(.horizontal, 12)
        .padding(.bottom, 8)
    }

    private func navGroup(_ title: String, items: [SidebarDestination]) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title.uppercased())
                .font(.system(size: 9.5, weight: .bold))
                .tracking(0.9)
                .foregroundStyle(StudioTheme.muted)
                .padding(.horizontal, 8)
                .padding(.bottom, 4)
            ForEach(items) { dest in
                navRow(dest)
            }
        }
    }

    private func navRow(_ dest: SidebarDestination) -> some View {
        let selected = model.selection == dest
        let hovered = hoveredID == dest.id
        let (icon, colors) = navIcon(for: dest)
        return Button {
            model.selection = dest
        } label: {
            HStack(spacing: 9) {
                StudioIconTile(systemImage: icon, gradient: colors, size: 22, radius: 6)
                    .opacity(selected ? 1 : 0.92)
                Text(dest.title)
                    .font(.system(size: 12.5, weight: selected ? .semibold : .regular))
                    .foregroundStyle(StudioTheme.ink.opacity(selected ? 1 : 0.86))
                    .lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(selected ? StudioTheme.selectionFill : (hovered ? StudioTheme.softFill : Color.clear))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(selected ? StudioTheme.selectionBorder : Color.clear, lineWidth: 0.8)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hoveredID = $0 ? dest.id : (hoveredID == dest.id ? nil : hoveredID) }
    }

    private var providersGroup: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text("PROVIDERS")
                    .font(.system(size: 9.5, weight: .bold))
                    .tracking(0.9)
                    .foregroundStyle(StudioTheme.muted)
                Spacer()
                Text("\(model.enabledProviderCount) on")
                    .font(.system(size: 9.5, weight: .semibold).monospacedDigit())
                    .foregroundStyle(StudioTheme.muted)
            }
            .padding(.horizontal, 8)
            .padding(.bottom, 4)
            ForEach(providers) { prov in
                providerRow(prov)
            }
        }
    }

    private func providerRow(_ prov: TrackedProvider) -> some View {
        let dest = SidebarDestination.provider(prov)
        let selected = model.selection == dest
        let hovered = hoveredID == dest.id
        let enabled = model.displaySettings.isProviderEnabled(prov)
        let live = model.isProviderLive(prov)
        let quota = model.liveSnapshot.projected(at: model.clockNow).quota(for: prov)
        return Button {
            model.selection = dest
        } label: {
            HStack(spacing: 8) {
                ProviderIconView(provider: prov, size: 16)
                    .opacity(enabled ? 1 : 0.38)
                    .frame(width: 22, height: 22)
                    .background(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(StudioTheme.softFill.opacity(enabled ? 1 : 0.4))
                    )
                Text(prov.displayName)
                    .font(.system(size: 12.5, weight: selected ? .semibold : .regular))
                    .foregroundStyle(StudioTheme.ink.opacity(enabled ? (selected ? 1 : 0.86) : 0.42))
                    .lineLimit(1)
                Spacer(minLength: 0)
                if live, let quota {
                    Text("\(quota.session.displayedRoundedPercent(showUsed: model.displaySettings.showUsedPercent))%")
                        .font(.system(size: 10, weight: .semibold).monospacedDigit())
                        .foregroundStyle(StudioTheme.muted)
                }
                Circle()
                    .fill(live ? StudioTheme.accentGreen : (enabled ? StudioTheme.muted.opacity(0.4) : Color.clear))
                    .frame(width: 6.5, height: 6.5)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5.5)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(selected ? StudioTheme.selectionFill : (hovered ? StudioTheme.softFill : Color.clear))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(selected ? StudioTheme.selectionBorder : Color.clear, lineWidth: 0.8)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hoveredID = $0 ? dest.id : (hoveredID == dest.id ? nil : hoveredID) }
    }

    private var onboardingResumeCard: some View {
        Button {
            model.presentOnboarding()
        } label: {
            HStack(spacing: 9) {
                ZStack {
                    Circle()
                        .fill(StudioTheme.accentBlue.opacity(0.14))
                        .frame(width: 26, height: 26)
                    Image(systemName: "sparkles")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(StudioTheme.accentBlue)
                }
                VStack(alignment: .leading, spacing: 1) {
                    Text(model.onboarding.status == .skipped ? "Resume setup guide" : "Continue setup guide")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(StudioTheme.ink)
                    Text("Step \(model.onboardingStepNumber) of \(model.onboardingTotalSteps) · \(model.onboarding.step.title)")
                        .font(.system(size: 10))
                        .foregroundStyle(StudioTheme.muted)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right")
                    .font(.system(size: 9.5, weight: .bold))
                    .foregroundStyle(StudioTheme.muted)
            }
            .padding(9)
            .background(
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .fill(StudioTheme.cardFill)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .strokeBorder(StudioTheme.selectionBorder, lineWidth: 0.9)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 10)
        .padding(.bottom, 8)
        .help("Resume the setup guide where you left off")
        .accessibilityIdentifier("onboarding-resume")
    }

    private var sidebarFooter: some View {
        let isLive = model.liveSnapshot.isLiveData
        let statusColor = isLive ? StudioTheme.accentGreen : StudioTheme.accentAmber
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                ZStack {
                    Circle()
                        .fill(statusColor.opacity(0.16))
                        .frame(width: 26, height: 26)
                    Image(systemName: isLive ? "bolt.fill" : "exclamationmark.triangle.fill")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(statusColor)
                }
                VStack(alignment: .leading, spacing: 1) {
                    Text(isLive ? "Live data" : "No live data")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(StudioTheme.ink)
                    Text(model.lastSyncSummary)
                        .font(.system(size: 10))
                        .foregroundStyle(StudioTheme.muted)
                        .lineLimit(1)
                        .minimumScaleFactor(0.78)
                        .help(model.lastSyncSummary)
                }
                Spacer(minLength: 0)
                Button {
                    Task { await model.refreshNow(forceReload: true) }
                } label: {
                    ZStack {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 11, weight: .semibold))
                            .opacity(model.isSyncing ? 0 : 1)
                        ProgressView()
                            .controlSize(.mini)
                            .opacity(model.isSyncing ? 1 : 0)
                    }
                    .frame(width: 26, height: 26)
                    .background(Circle().fill(StudioTheme.raisedFill))
                    .overlay(Circle().strokeBorder(StudioTheme.cardBorder, lineWidth: 0.8))
                }
                .buttonStyle(.plain)
                .disabled(model.isSyncing)
                .help("Sync live quotas & reload widgets (⌘R)")
            }

            Button {
                model.selection = .general
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: model.launchAgentInstalled ? "checkmark.circle.fill" : "circle.dashed")
                        .font(.system(size: 10))
                    Text(model.launchAgentInstalled ? "Auto-sync · every \(model.generalPrefs.refreshInterval.label)" : "Auto-sync off")
                        .font(.system(size: 10, weight: .medium))
                    Spacer(minLength: 0)
                    if let ms = model.lastSyncMs {
                        Text("\(ms)ms")
                            .font(.system(size: 10, weight: .medium).monospacedDigit())
                            .foregroundStyle(StudioTheme.muted)
                    }
                }
                .foregroundStyle(model.launchAgentInstalled ? StudioTheme.accentGreen : StudioTheme.muted)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Configure background auto-sync")
        }
        .padding(10)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(StudioTheme.cardFill)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(StudioTheme.cardBorder, lineWidth: 0.8)
        )
        .padding(10)
    }

    private func navIcon(for dest: SidebarDestination) -> (String, [Color]) {
        switch dest {
        case .overview: return ("speedometer", [Color(red: 0.18, green: 0.72, blue: 0.62), Color(red: 0.10, green: 0.52, blue: 0.72)])
        case .widgets: return ("square.grid.2x2.fill", [Color(red: 0.30, green: 0.55, blue: 0.98), Color(red: 0.24, green: 0.42, blue: 0.88)])
        case .customize: return ("slider.horizontal.3", [Color(red: 0.55, green: 0.45, blue: 0.98), Color(red: 0.42, green: 0.34, blue: 0.86)])
        case .menuBar: return ("menubar.rectangle", [Color(red: 0.16, green: 0.74, blue: 0.66), Color(red: 0.11, green: 0.55, blue: 0.56)])
        case .notifications: return ("bell.badge.fill", [Color(red: 0.96, green: 0.40, blue: 0.38), Color(red: 0.82, green: 0.25, blue: 0.32)])
        case .general: return ("gearshape.fill", [Color(red: 0.56, green: 0.60, blue: 0.68), Color(red: 0.42, green: 0.46, blue: 0.55)])
        case .security: return ("lock.shield.fill", [Color(red: 0.18, green: 0.76, blue: 0.52), Color(red: 0.09, green: 0.55, blue: 0.46)])
        case .about: return ("info.circle.fill", [Color(red: 0.68, green: 0.44, blue: 0.96), Color(red: 0.48, green: 0.28, blue: 0.82)])
        case .provider: return ("sparkles", [StudioTheme.accentGreen, StudioTheme.accentBlue])
        }
    }
}

// MARK: - Native Menu Bar Popover (Clean, Forecast-Rich, Zero Bloat)

struct MenuBarPopoverView: View {
    @ObservedObject var model: StudioViewModel
    var onOpenStudio: () -> Void = {}
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let snap = model.liveSnapshot.projected(at: model.clockNow).withSettings(model.displaySettings)
        let enabledAccounts = model.accounts.filter { model.displaySettings.isProviderEnabled($0.provider) }
        let activeID = model.menuBarPrefs.selectedAccountID
        let activeAccount = model.accounts.first(where: { $0.id == activeID })
        let activeProv = activeAccount?.provider ?? model.menuBarPrefs.selectedProvider
        let quota = snap.quota(forAccountID: activeID) ?? snap.quota(for: activeProv)
        let palette = PacePalette(colorScheme: colorScheme, theme: model.displaySettings.colorTheme, settings: model.displaySettings)
        let result = model.result(for: activeProv, accountID: quota?.accountID ?? activeID)

        VStack(alignment: .leading, spacing: 12) {
            providerSwitcher(enabledAccounts, snap: snap, activeID: activeID)

            HStack(alignment: .center, spacing: 9) {
                ZStack {
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(Color.primary.opacity(colorScheme == .dark ? 0.08 : 0.05))
                        .frame(width: 34, height: 34)
                    ProviderIconView(provider: activeProv, size: 20)
                }
                VStack(alignment: .leading, spacing: 1) {
                    Text(quota?.displayTitle ?? activeAccount?.accountDisplayTitle ?? activeProv.displayName)
                        .font(.system(size: 14.5, weight: .bold))
                    if let updatedAt = quota?.updatedAt {
                        Text(updatedDescription(updatedAt))
                            .font(.system(size: 10.5))
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer()
                if let result {
                    let tint = result.source.isStandalone ? StudioTheme.accentGreen : Color.secondary
                    Text(result.source.rawValue)
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(tint)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(Capsule().fill(tint.opacity(0.12)))
                }
            }

            if let quota {
                VStack(spacing: 8) {
                    popoverWindowCard(quota.session, provider: activeProv, palette: palette)
                    popoverWindowCard(quota.weekly, provider: activeProv, palette: palette)
                }
            } else {
                VStack(spacing: 6) {
                    Image(systemName: "chart.bar.xaxis")
                        .font(.system(size: 18, weight: .medium))
                        .foregroundStyle(.secondary)
                    Text("No quota data for \(activeAccount?.accountDisplayTitle ?? activeProv.displayName)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 18)
                .background(
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .fill(Color.primary.opacity(colorScheme == .dark ? 0.05 : 0.03))
                )
            }

            Divider().opacity(0.7)

            VStack(spacing: 1) {
                if let dashURL = activeProv.usageDashboardURL {
                    PopoverActionRow(title: "Usage Dashboard", systemImage: "safari") {
                        NSWorkspace.shared.open(dashURL)
                    }
                }
                if let statusURL = activeProv.statusPageURL {
                    PopoverActionRow(title: "Status Page", systemImage: "checkmark.seal") {
                        NSWorkspace.shared.open(statusURL)
                    }
                }
                PopoverActionRow(title: "Copy Snapshot JSON (iPhone)", systemImage: "doc.on.clipboard") {
                    model.copySnapshotJSONToClipboard()
                }
                if let toast = model.toastMessage {
                    Text(toast)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 8)
                        .padding(.top, 4)
                }
            }

            Divider().opacity(0.7)

            VStack(spacing: 1) {
                PopoverActionRow(title: model.isSyncing ? "Syncing…" : "Refresh", systemImage: "arrow.clockwise", shortcut: "⌘R") {
                    Task { await model.refreshNow(forceReload: true) }
                }
                .disabled(model.isSyncing)

                PopoverActionRow(title: "Open AgentPace Studio…", systemImage: "macwindow", shortcut: "⌘,") {
                    onOpenStudio()
                }

                PopoverActionRow(title: "Quit AgentPace", systemImage: "power", shortcut: "⌘Q") {
                    NSApp.terminate(nil)
                }
            }
        }
        .padding(16)
        .frame(width: 334)
        .onAppear {
            if model.menuBarPrefs.refreshWhenMenuOpens {
                Task { await model.refreshNow(forceReload: false) }
            }
        }
    }

    private func providerSwitcher(_ enabledAccounts: [ProviderAccount], snap: PaceSnapshot, activeID: String) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 3) {
                ForEach(enabledAccounts) { account in
                    let selected = account.id == activeID || (account.isDefault && activeID == account.provider.rawValue)
                    let hasLive = snap.quota(forAccountID: account.id) != nil
                    Button {
                        model.menuBarPrefs.selectedAccountID = account.id
                        model.menuBarPrefs.selectedProvider = account.provider
                        model.saveMenuBarPrefs()
                    } label: {
                        HStack(spacing: 5) {
                            ProviderIconView(provider: account.provider, size: 13)
                            Text(account.isDefault ? account.provider.displayName : account.displayName)
                                .font(.system(size: 11.5, weight: selected ? .semibold : .medium))
                            Circle()
                                .fill(hasLive ? StudioTheme.accentGreen : Color.secondary.opacity(0.35))
                                .frame(width: 5, height: 5)
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 5.5)
                        .foregroundStyle(selected ? Color.primary : Color.secondary)
                        .background(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(selected ? StudioTheme.raisedFill : Color.clear)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .strokeBorder(selected ? StudioTheme.selectionBorder : Color.clear, lineWidth: 0.8)
                        )
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(3)
        }
        .background(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .fill(Color.primary.opacity(colorScheme == .dark ? 0.06 : 0.04))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.06), lineWidth: 0.7)
        )
    }

    private func popoverWindowCard(_ w: QuotaWindowMetrics, provider: TrackedProvider, palette p: PacePalette) -> some View {
        let s = model.displaySettings
        let status = w.status(at: model.clockNow, schedule: s.paceSchedule)
        var popoverBarSettings = s
        popoverBarSettings.showWorkdayTicks = true
        popoverBarSettings.showWarningMarkers = true
        popoverBarSettings.showPaceTick = true
        let statusTint = p.foreground(for: status, provider: provider)

        return VStack(alignment: .leading, spacing: 7) {
            HStack(alignment: .firstTextBaseline, spacing: 5) {
                Image(systemName: w.isWeeklyWindow ? "calendar" : "clock")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.secondary)
                Text(w.label)
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                Text("Resets in \(w.countdownString(from: model.clockNow)) · \(w.resetClockString(from: model.clockNow, use24Hour: s.use24HourClock))")
                    .font(.system(size: 10.5).monospacedDigit())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            HStack(alignment: .firstTextBaseline, spacing: 5) {
                Text("\(w.displayedRoundedPercent(showUsed: s.showUsedPercent))%")
                    .font(.system(size: 24, weight: .bold, design: .rounded).monospacedDigit())
                    .foregroundStyle(p.ink)
                Text(s.showUsedPercent ? "used" : "left")
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(.secondary)
                Spacer()
                Text(statusLabel(status))
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundStyle(statusTint)
                    .padding(.horizontal, 6.5)
                    .padding(.vertical, 2.5)
                    .background(Capsule().fill(p.pillBackground(for: status, provider: provider)))
            }

            PaceTickBarView(
                metrics: w,
                provider: provider,
                settings: popoverBarSettings,
                palette: p,
                now: model.clockNow,
                height: 7.5
            )

            HStack(spacing: 5) {
                Circle()
                    .fill(statusTint)
                    .frame(width: 5.5, height: 5.5)
                Text(w.forecastSummary(from: model.clockNow, schedule: s.paceSchedule))
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        .padding(11)
        .background(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .fill(Color.primary.opacity(colorScheme == .dark ? 0.055 : 0.035))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .strokeBorder(Color.primary.opacity(colorScheme == .dark ? 0.08 : 0.06), lineWidth: 0.7)
        )
    }

    private func statusLabel(_ status: PaceStatus) -> String {
        switch status {
        case .good: return "Under pace"
        case .pace: return "On pace"
        case .hot: return "Over pace"
        }
    }

    private func updatedDescription(_ date: Date) -> String {
        let age = model.clockNow.timeIntervalSince(date)
        guard age.isFinite, let sec = Int(exactly: max(0, age).rounded(.down)) else { return "Update time unavailable" }
        if sec < 45 { return "Updated just now" }
        if sec < 3600 { return "Updated \(sec / 60)m ago" }
        return "Updated \(sec / 3600)h ago"
    }
}

private struct PopoverActionRow: View {
    let title: String
    let systemImage: String
    var shortcut: String? = nil
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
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
            .padding(.vertical, 6)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(hovering ? Color.primary.opacity(0.07) : Color.clear)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
    }
}

// MARK: - Native Sidebar Studio Root (Inspired by macOS System Settings & CodexBar)

struct StudioRootView: View {
    @ObservedObject var model: StudioViewModel

    var body: some View {
        ZStack(alignment: .bottom) {
            HStack(spacing: 0) {
                StudioSidebarView(model: model)

                ZStack {
                    StudioCanvasBackground()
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
        .animation(.easeOut(duration: 0.18), value: model.toastMessage)
        .overlay {
            if model.isOnboardingPresented {
                OnboardingOverlay(model: model)
                    .transition(.opacity)
            }
        }
        .animation(.easeInOut(duration: 0.2), value: model.isOnboardingPresented)
        .onAppear {
            model.prepareOnboardingIfNeeded()
        }
        .sheet(item: $model.inspectedWidget) { kind in
            WidgetInspectorSheet(
                kind: kind,
                baseSnapshot: model.activeSnapshot,
                provider: model.selectedProvider,
                backdrop: model.backdrop,
                now: model.clockNow
            )
        }
    }

    @ViewBuilder
    private var detailContent: some View {
        switch model.selection ?? .overview {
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
    var dropInPath: String {
        "~/.config/agentpace/providers/\(rawValue).json"
    }

    var connectGuide: ProviderSetupGuide {
        switch self {
        case .codex:
            return ProviderSetupGuide(
                summary: "AgentPace reads Codex's own rate limits from the Codex CLI — no browser cookies or extra apps.",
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
        case .claude:
            return ProviderSetupGuide(
                summary: "Use a zero-credential local hook, or let AgentPace fetch Claude usage directly with your existing Claude Code login.",
                steps: [
                    ProviderSetupStep(
                        title: "Open Claude Code once",
                        detail: "Run `claude` in Terminal and sign in if needed, so a local Claude Code login exists.",
                        command: "claude"
                    ),
                    ProviderSetupStep(
                        title: "Share Claude quotas with AgentPace",
                        detail: "Turn on direct usage lookup below, or configure the zero-credential statusLine hook from Scripts/claude-statusline-hook.sh.",
                        command: nil
                    ),
                ]
            )
        case .antigravity:
            return ProviderSetupGuide(
                summary: "AgentPace reads quota from the official Antigravity CLI.",
                steps: [
                    ProviderSetupStep(
                        title: "Sign in to Antigravity",
                        detail: "Run this in Terminal and complete the login.",
                        command: "agy login"
                    ),
                    ProviderSetupStep(
                        title: "Let AgentPace check usage",
                        detail: "On every refresh AgentPace runs `agy usage --json` in the background — no extra setup needed.",
                        command: nil
                    ),
                ]
            )
        case .copilot:
            return ProviderSetupGuide(
                summary: "AgentPace asks GitHub Copilot's quota API using your existing GitHub CLI login.",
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
        case .gemini, .cursor, .windsurf, .openrouter:
            return ProviderSetupGuide(
                summary: "Connect \(displayName) with a tiny local JSON hook. No browser cookies or account credentials are needed.",
                steps: [
                    ProviderSetupStep(
                        title: "Create the provider folder",
                        detail: "Run this once in Terminal.",
                        command: "mkdir -p ~/.config/agentpace/providers"
                    ),
                    ProviderSetupStep(
                        title: "Write your usage values",
                        detail: "Copy the sample JSON below to \(dropInPath), then update the percentages and reset times whenever usage changes.",
                        command: nil
                    ),
                ]
            )
        }
    }
}

enum ProviderDropInSample {
    static func json() -> String {
        let now = Date()
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        let sessionReset = formatter.string(from: now.addingTimeInterval(4 * 3600 + 30 * 60))
        let weeklyReset = formatter.string(from: now.addingTimeInterval(4 * 86400 + 6 * 3600))
        return """
        {
          "sessionLeft": 80,
          "sessionResetsAt": "\(sessionReset)",
          "sessionWindowMinutes": 300,
          "weeklyLeft": 45,
          "weeklyResetsAt": "\(weeklyReset)",
          "weeklyWindowMinutes": 10080
        }
        """
    }
}

// MARK: - Pane 0: Overview Dashboard

struct OverviewPane: View {
    @ObservedObject var model: StudioViewModel
    @Environment(\.colorScheme) private var colorScheme

    private var liveProviders: [ProviderQuota] {
        let projected = model.liveSnapshot.projected(at: model.clockNow)
        return projected.orderedProviders
    }

    private var unavailableProviders: [TrackedProvider] {
        let projected = model.liveSnapshot.projected(at: model.clockNow)
        return TrackedProvider.allCases.filter { prov in
            model.displaySettings.isProviderEnabled(prov) && projected.quotas(for: prov).isEmpty
        }
    }

    var body: some View {
        let projected = model.liveSnapshot.projected(at: model.clockNow)
        let palette = PacePalette(colorScheme: colorScheme, theme: model.displaySettings.colorTheme, settings: model.displaySettings)

        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                StudioPageHeader(
                    eyebrow: "OVERVIEW",
                    title: "At a glance",
                    subtitle: "Remaining session and weekly quotas, reset times, and pacing across every connected provider."
                ) {
                    HStack(spacing: 8) {
                        Button {
                            Task { await model.refreshNow(forceReload: true) }
                        } label: {
                            HStack(spacing: 6) {
                                if model.isSyncing {
                                    ProgressView().controlSize(.small)
                                } else {
                                    Image(systemName: "arrow.clockwise")
                                }
                                Text(model.isSyncing ? "Syncing…" : "Sync")
                            }
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(StudioTheme.accentBlue)
                        .disabled(model.isSyncing)
                        .help("Sync live quotas & reload widgets (⌘R)")
                    }
                }

                if liveProviders.isEmpty {
                    emptyStateCard
                } else {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 340, maximum: 520), spacing: 14, alignment: .top)], spacing: 14) {
                        ForEach(liveProviders) { quota in
                            OverviewQuotaCard(
                                provider: quota.provider,
                                quota: quota,
                                source: model.result(for: quota.provider, accountID: quota.accountID)?.source,
                                now: model.clockNow,
                                settings: model.displaySettings,
                                palette: palette,
                                onOpen: { model.selection = .provider(quota.provider) }
                            )
                        }
                    }
                }

                if !unavailableProviders.isEmpty {
                    unavailableSection
                }

                nextStepsCard
                legendCard
            }
            .padding(.horizontal, 26)
            .padding(.vertical, 24)
            .frame(maxWidth: 1160, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .center)
        }
    }

    private var emptyStateCard: some View {
        SettingsCard {
            VStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .top, spacing: 12) {
                    StudioIconTile(
                        systemImage: "sparkles",
                        gradient: [StudioTheme.accentAmber, StudioTheme.accentBlue],
                        size: 38,
                        radius: 10
                    )
                    VStack(alignment: .leading, spacing: 4) {
                        Text("No live quotas yet")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(StudioTheme.ink)
                        Text("AgentPace reads quotas from the CLIs you already use. Start with Codex, Claude, or Antigravity — each takes under a minute.")
                            .font(.system(size: 12))
                            .foregroundStyle(StudioTheme.muted)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                HStack(spacing: 8) {
                    ForEach(TrackedProvider.primaryThree) { prov in
                        Button {
                            model.selection = .provider(prov)
                        } label: {
                            HStack(spacing: 6) {
                                ProviderIconView(provider: prov, size: 15)
                                Text("Set up \(prov.displayName)")
                            }
                        }
                        .buttonStyle(.bordered)
                    }
                }
            }
        }
    }

    private var unavailableSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text("NEEDS SETUP")
                    .font(.system(size: 10, weight: .bold))
                    .tracking(0.9)
                    .foregroundStyle(StudioTheme.muted)
                Text("\(unavailableProviders.count)")
                    .font(.system(size: 9.5, weight: .bold).monospacedDigit())
                    .foregroundStyle(StudioTheme.muted)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 1.5)
                    .background(Capsule().fill(StudioTheme.softFill))
                Spacer()
            }
            .padding(.leading, 2)

            VStack(spacing: 0) {
                ForEach(Array(unavailableProviders.enumerated()), id: \.element) { pair in
                    let prov = pair.element
                    if pair.offset > 0 {
                        Divider().opacity(0.55)
                    }
                    HStack(spacing: 10) {
                        ProviderIconView(provider: prov, size: 18)
                            .frame(width: 26, height: 26)
                            .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(StudioTheme.softFill))
                        VStack(alignment: .leading, spacing: 1) {
                            Text(prov.displayName)
                                .font(.system(size: 12.5, weight: .semibold))
                                .foregroundStyle(StudioTheme.ink)
                            Text(unavailableReason(prov))
                                .font(.system(size: 11))
                                .foregroundStyle(StudioTheme.muted)
                                .lineLimit(1)
                        }
                        Spacer(minLength: 8)
                        Button("Set up") {
                            model.selection = .provider(prov)
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }
                    .padding(.vertical, 9)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 2)
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(StudioTheme.cardFill))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(StudioTheme.cardBorder, lineWidth: 0.9))
            .shadow(color: Color.black.opacity(0.05), radius: 8, y: 2)
        }
    }

    private func unavailableReason(_ prov: TrackedProvider) -> String {
        if let note = model.result(for: prov)?.note, !note.isEmpty {
            return note.replacingOccurrences(of: "`", with: "")
        }
        switch prov {
        case .gemini, .cursor, .windsurf, .openrouter:
            return "No local JSON hook found yet"
        case .claude:
            return "No fresh Claude usage cache found"
        case .copilot:
            return "Not connected through GitHub CLI yet"
        default:
            return "Not connected yet"
        }
    }

    private var nextStepsCard: some View {
        SettingsCard("Get set up") {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 300), spacing: 14)], spacing: 12) {
                stepRow(
                    icon: "square.grid.2x2",
                    tint: StudioTheme.accentBlue,
                    title: "Add a widget to Notification Center",
                    detail: "Open Notification Center → Edit Widgets → search “AgentPace”.",
                    isDone: false,
                    actionTitle: "Widgets"
                ) {
                    model.selection = .widgets
                }

                stepRow(
                    icon: "menubar.rectangle",
                    tint: StudioTheme.accentGreen,
                    title: "Pin a quota to the menu bar",
                    detail: "A compact live readout with a forecast-rich popover.",
                    isDone: model.menuBarPrefs.enabled,
                    actionTitle: model.menuBarPrefs.enabled ? "Settings" : "Enable"
                ) {
                    if model.menuBarPrefs.enabled {
                        model.selection = .menuBar
                    } else {
                        model.menuBarPrefs.enabled = true
                        model.saveMenuBarPrefs()
                        model.showToast("Menu bar indicator enabled")
                    }
                }

                stepRow(
                    icon: "clock.arrow.2.circlepath",
                    tint: StudioTheme.accentAmber,
                    title: "Keep quotas fresh in the background",
                    detail: "Auto-sync keeps widgets current even when AgentPace is closed.",
                    isDone: model.launchAgentInstalled,
                    actionTitle: model.launchAgentInstalled ? "Settings" : "Install"
                ) {
                    if model.launchAgentInstalled {
                        model.selection = .general
                    } else {
                        model.toggleLaunchAgent()
                    }
                }

                stepRow(
                    icon: "iphone",
                    tint: StudioTheme.accentIndigo,
                    title: "Sync to your iPhone",
                    detail: "Serve a zero-PII snapshot over loopback and Tailscale.",
                    isDone: model.httpServerRunning,
                    actionTitle: model.httpServerRunning ? "Settings" : "Set up"
                ) {
                    model.selection = .security
                }
            }
        }
    }

    private func stepRow(
        icon: String,
        tint: Color,
        title: String,
        detail: String,
        isDone: Bool,
        actionTitle: String,
        action: @escaping () -> Void
    ) -> some View {
        HStack(alignment: .top, spacing: 10) {
            ZStack {
                Circle()
                    .fill((isDone ? StudioTheme.accentGreen : tint).opacity(0.14))
                    .frame(width: 28, height: 28)
                Image(systemName: isDone ? "checkmark" : icon)
                    .font(.system(size: 11.5, weight: .bold))
                    .foregroundStyle(isDone ? StudioTheme.accentGreen : tint)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(StudioTheme.ink)
                Text(detail)
                    .font(.system(size: 11))
                    .foregroundStyle(StudioTheme.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 6)
            Button(actionTitle, action: action)
                .buttonStyle(.borderless)
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(StudioTheme.accentBlue)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(StudioTheme.softFill))
        .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).strokeBorder(StudioTheme.cardBorder.opacity(0.7), lineWidth: 0.7))
    }

    private var legendCard: some View {
        SettingsCard("How to read the bars") {
            VStack(alignment: .leading, spacing: 10) {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 260), spacing: 14)], spacing: 10) {
                    legendItem(
                        color: StudioTheme.accentGreen,
                        title: "Under pace",
                        text: "Fill reaches past the tick — you have quota in reserve."
                    )
                    legendItem(
                        color: StudioTheme.accentBlue,
                        title: "On pace",
                        text: "Fill sits on the tick — burn matches the window."
                    )
                    legendItem(
                        color: Color(red: 0.86, green: 0.30, blue: 0.29),
                        title: "Over pace",
                        text: "Fill ends short of the tick — quota runs out before reset."
                    )
                }
                Text("The vertical tick marks where your quota should be at even burn across the window. Weekly bars also show day or workday boundaries.")
                    .font(.system(size: 11))
                    .foregroundStyle(StudioTheme.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func legendItem(color: Color, title: String, text: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Circle()
                .fill(color)
                .frame(width: 8, height: 8)
                .padding(.top, 4)
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(StudioTheme.ink)
                Text(text)
                    .font(.system(size: 11))
                    .foregroundStyle(StudioTheme.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

private struct OverviewQuotaCard: View {
    let provider: TrackedProvider
    let quota: ProviderQuota
    let source: ProviderDataSource?
    let now: Date
    let settings: WidgetDisplaySettings
    let palette: PacePalette
    let onOpen: () -> Void

    @State private var isHovering = false

    private var barSettings: WidgetDisplaySettings {
        var s = settings
        s.showWorkdayTicks = true
        s.showWarningMarkers = true
        s.showPaceTick = true
        return s
    }

    private var overallStatus: PaceStatus {
        let statuses = [
            quota.session.status(at: now, schedule: settings.paceSchedule),
            quota.weekly.status(at: now, schedule: settings.paceSchedule),
        ]
        if statuses.contains(.hot) { return .hot }
        if statuses.contains(.pace) { return .pace }
        return .good
    }

    private var overallStatusTitle: String {
        switch overallStatus {
        case .good: return "In reserve"
        case .pace: return "On pace"
        case .hot: return "Over pace"
        }
    }

    private var sourceLine: String {
        let sourceText = source?.rawValue ?? "Live data"
        guard let updatedAt = quota.updatedAt else { return sourceText }
        let seconds = max(0, Int(now.timeIntervalSince(updatedAt)))
        if seconds < 45 { return "\(sourceText) · updated just now" }
        if seconds < 3600 { return "\(sourceText) · updated \(seconds / 60)m ago" }
        return "\(sourceText) · updated \(seconds / 3600)h ago"
    }

    var body: some View {
        let statusColor = palette.foreground(for: overallStatus, provider: provider)

        Button(action: onOpen) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 10) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(StudioTheme.softFill)
                            .frame(width: 36, height: 36)
                        ProviderIconView(provider: provider, size: 22)
                    }
                    VStack(alignment: .leading, spacing: 1) {
                        Text(quota.displayTitle)
                            .font(.system(size: 14, weight: .bold))
                            .foregroundStyle(StudioTheme.ink)
                        Text(sourceLine)
                            .font(.system(size: 10.5))
                            .foregroundStyle(StudioTheme.muted)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 8)
                    Text(overallStatusTitle)
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(statusColor)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(Capsule().fill(statusColor.opacity(0.12)))
                    Image(systemName: "chevron.right")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(StudioTheme.muted)
                        .opacity(isHovering ? 1 : 0.4)
                }

                Divider().opacity(0.6)

                overviewWindowRow(quota.session)
                overviewWindowRow(quota.weekly)
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(StudioTheme.cardFill))
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(isHovering ? StudioTheme.selectionBorder : StudioTheme.cardBorder, lineWidth: isHovering ? 1 : 0.9)
            )
            .shadow(color: Color.black.opacity(isHovering ? 0.08 : 0.05), radius: isHovering ? 12 : 8, y: isHovering ? 4 : 2)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover in
            withAnimation(.easeOut(duration: 0.12)) { isHovering = hover }
        }
        .help("Open \(quota.displayTitle) settings")
    }

    private func overviewWindowRow(_ w: QuotaWindowMetrics) -> some View {
        let status = w.status(at: now, schedule: settings.paceSchedule)
        let tint = palette.foreground(for: status, provider: provider)

        return VStack(alignment: .leading, spacing: 5) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(w.label)
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(StudioTheme.muted)
                Text("\(w.displayedRoundedPercent(showUsed: settings.showUsedPercent))%")
                    .font(.system(size: 22, weight: .bold, design: .rounded).monospacedDigit())
                    .foregroundStyle(StudioTheme.ink)
                Text(settings.showUsedPercent ? "used" : "left")
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(StudioTheme.muted)
                Spacer(minLength: 6)
                Text("Resets in \(w.countdownString(from: now)) · \(w.resetClockString(from: now, use24Hour: settings.use24HourClock))")
                    .font(.system(size: 10.5).monospacedDigit())
                    .foregroundStyle(StudioTheme.muted)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
            }
            PaceTickBarView(metrics: w, provider: provider, settings: barSettings, palette: palette, now: now, height: 7)
            HStack(spacing: 5) {
                Circle()
                    .fill(tint)
                    .frame(width: 5.5, height: 5.5)
                Text(w.forecastSummary(from: now, schedule: settings.paceSchedule))
                    .font(.system(size: 10.5))
                    .foregroundStyle(StudioTheme.muted)
                    .lineLimit(1)
            }
        }
    }
}

// MARK: - Pane 1: Widgets Studio Gallery

struct WidgetsGalleryPane: View {
    @ObservedObject var model: StudioViewModel

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                StudioPageHeader(
                    eyebrow: "WORKSPACE",
                    title: "Widgets Studio",
                    subtitle: "Every widget rendered live from your current quotas. Hover a card for a lift, click it to inspect light/dark and test pacing."
                ) {
                    HStack(spacing: 8) {
                        Button {
                            model.exportShowcaseImage()
                        } label: {
                            Label("Export PNG", systemImage: "photo")
                        }
                        .buttonStyle(.bordered)
                        .help("Export Retina PNG showcase of all 6 widgets")

                        Button {
                            Task { await model.refreshNow(forceReload: true) }
                        } label: {
                            HStack(spacing: 6) {
                                if model.isSyncing {
                                    ProgressView().controlSize(.small)
                                } else {
                                    Image(systemName: "arrow.clockwise")
                                }
                                Text(model.isSyncing ? "Syncing…" : "Sync")
                            }
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(StudioTheme.accentBlue)
                        .disabled(model.isSyncing)
                        .help("Sync live quotas & reload widgets (⌘R)")
                    }
                }

                sourceStrip
                controlDock
                galleryGrid
                setupFooter
            }
            .padding(.horizontal, 26)
            .padding(.vertical, 24)
            .frame(maxWidth: 1160, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .center)
        }
    }

    private var displayedProviders: [TrackedProvider] {
        TrackedProvider.allCases.filter { prov in
            if !model.displaySettings.isProviderEnabled(prov) { return false }
            if TrackedProvider.primaryThree.contains(prov) { return true }
            return model.fetchResults.first(where: { $0.provider == prov })?.quota != nil
        }
    }

    private var sourceStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(displayedProviders) { prov in
                    sourceChip(prov)
                }
                autoSyncChip
            }
            .padding(.vertical, 1)
        }
    }

    private func sourceChip(_ prov: TrackedProvider) -> some View {
        let result = model.fetchResults.first(where: { $0.provider == prov })
        let selected = model.selectedProvider == prov
        return Button {
            model.selection = .provider(prov)
        } label: {
            HStack(spacing: 8) {
                ProviderIconView(provider: prov, size: 16)
                VStack(alignment: .leading, spacing: 1) {
                    Text(prov.displayName)
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(StudioTheme.ink)
                    if let result {
                        Text(result.source.rawValue)
                            .font(.system(size: 9.5, weight: .medium))
                            .foregroundStyle(result.source.isStandalone ? StudioTheme.accentGreen : StudioTheme.muted)
                            .lineLimit(1)
                    } else {
                        Text("Checking…")
                            .font(.system(size: 9.5, weight: .medium))
                            .foregroundStyle(StudioTheme.muted)
                    }
                }
                if let result, result.quota != nil {
                    Text("\(Int(result.elapsedMs))ms")
                        .font(.system(size: 9.5, weight: .medium).monospacedDigit())
                        .foregroundStyle(StudioTheme.muted)
                        .padding(.leading, 4)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(StudioTheme.cardFill)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(selected ? StudioTheme.selectionBorder : StudioTheme.cardBorder, lineWidth: selected ? 1 : 0.8)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("Open \(prov.displayName) settings")
    }

    private var autoSyncChip: some View {
        Button {
            model.selection = .general
        } label: {
            HStack(spacing: 6) {
                Image(systemName: model.launchAgentInstalled ? "checkmark.circle.fill" : "circle.dashed")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(model.launchAgentInstalled ? StudioTheme.accentGreen : StudioTheme.accentAmber)
                Text(model.launchAgentInstalled ? "Auto-sync ON" : "Auto-sync OFF")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(StudioTheme.ink)
            }
            .padding(.horizontal, 11)
            .padding(.vertical, 9)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(StudioTheme.cardFill)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(StudioTheme.cardBorder, lineWidth: 0.8)
            )
        }
        .buttonStyle(.plain)
        .help("Configure background auto-sync")
    }

    private var controlDock: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 10) {
                providerSwitcher
                Spacer(minLength: 8)
                contextPickers
            }
            VStack(alignment: .leading, spacing: 10) {
                providerSwitcher
                contextPickers
            }
        }
        .padding(10)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(StudioTheme.cardFill)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(StudioTheme.cardBorder, lineWidth: 0.8)
        )
    }

    private var providerSwitcher: some View {
        let extraProviders = TrackedProvider.allCases.filter { !TrackedProvider.primaryThree.contains($0) }
        let isExtraSelected = extraProviders.contains(model.selectedProvider)
        return HStack(spacing: 2) {
            ForEach(TrackedProvider.primaryThree) { prov in
                let active = model.selectedProvider == prov
                Button {
                    withAnimation(.easeOut(duration: 0.14)) {
                        model.selectedProvider = prov
                    }
                } label: {
                    HStack(spacing: 5) {
                        ProviderIconView(provider: prov, size: 14)
                        Text(prov.displayName)
                            .font(.system(size: 12, weight: active ? .semibold : .medium))
                            .lineLimit(1)
                            .fixedSize(horizontal: true, vertical: false)
                    }
                    .foregroundStyle(active ? StudioTheme.ink : StudioTheme.muted)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 6)
                    .background(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(active ? StudioTheme.raisedFill : Color.clear)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .strokeBorder(active ? StudioTheme.cardBorder : Color.clear, lineWidth: 0.8)
                    )
                    .shadow(color: active ? .black.opacity(0.10) : .clear, radius: 2, y: 1)
                }
                .buttonStyle(.plain)
            }

            Menu {
                ForEach(extraProviders) { prov in
                    Button {
                        model.selectedProvider = prov
                    } label: {
                        HStack {
                            Text(prov.displayName)
                            if model.selectedProvider == prov {
                                Image(systemName: "checkmark")
                            }
                        }
                    }
                }
            } label: {
                HStack(spacing: 4) {
                    if isExtraSelected {
                        ProviderIconView(provider: model.selectedProvider, size: 14)
                        Text(model.selectedProvider.displayName)
                    } else {
                        Text("More")
                    }
                    Image(systemName: "chevron.down")
                        .font(.system(size: 8.5, weight: .bold))
                }
                .font(.system(size: 12, weight: isExtraSelected ? .semibold : .medium))
                .foregroundStyle(isExtraSelected ? StudioTheme.ink : StudioTheme.muted)
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
                .padding(.horizontal, 9)
                .padding(.vertical, 6)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(isExtraSelected ? StudioTheme.raisedFill : Color.clear)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(isExtraSelected ? StudioTheme.cardBorder : Color.clear, lineWidth: 0.8)
                )
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
        }
        .padding(3)
        .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(StudioTheme.softFill))
        .fixedSize(horizontal: true, vertical: false)
    }

    private var contextPickers: some View {
        HStack(spacing: 10) {
            compactField("Data") {
                Picker("Data", selection: $model.dataMode) {
                    ForEach(DataPreviewMode.allCases) { mode in
                        Text(mode.rawValue).tag(mode)
                    }
                }
                .pickerStyle(.menu)
                .labelsHidden()
                .frame(width: 104)
            }

            compactField("Stage") {
                Picker("Backdrop", selection: $model.backdrop) {
                    ForEach(StageBackdrop.allCases) { b in
                        Text(b.rawValue).tag(b)
                    }
                }
                .pickerStyle(.menu)
                .labelsHidden()
                .frame(width: 92)
            }

            compactField("Theme") {
                Picker("Theme", selection: $model.appearance) {
                    ForEach(WidgetAppearanceMode.allCases) { a in
                        Text(a.rawValue).tag(a)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 186)
            }
        }
        .fixedSize(horizontal: true, vertical: false)
    }

    private func compactField<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title.uppercased())
                .font(.system(size: 8.5, weight: .bold))
                .tracking(0.8)
                .foregroundStyle(StudioTheme.muted)
            content()
        }
    }

    private var galleryGrid: some View {
        let snap = model.activeSnapshot
        let quota = snap.quota(for: model.selectedProvider)

        return LazyVGrid(
            columns: [
                GridItem(.adaptive(minimum: 320, maximum: 480), spacing: 16, alignment: .top),
            ],
            spacing: 18
        ) {
            ForEach(ShowcaseWidgetKind.allCases) { kind in
                ShowcaseCardView(
                    kind: kind,
                    snapshot: snap,
                    quota: quota,
                    now: model.clockNow,
                    backdrop: model.backdrop,
                    preferredScheme: model.appearance.scheme,
                    onInspect: { model.inspectedWidget = kind }
                )
            }
        }
    }

    private var setupFooter: some View {
        HStack(alignment: .top, spacing: 12) {
            StudioIconTile(
                systemImage: "macwindow.on.rectangle",
                gradient: [StudioTheme.accentGreen, StudioTheme.accentBlue],
                size: 32,
                radius: 9
            )
            VStack(alignment: .leading, spacing: 3) {
                Text("Add widgets to Notification Center or Desktop")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(StudioTheme.ink)
                Text("Open Notification Center → Edit Widgets → search “AgentPace”. Right-click any widget → Edit Widget to pick provider & 24h/12h clock. Click any card above to inspect Light vs. Dark and test pacing sliders.")
                    .font(.system(size: 11.5))
                    .foregroundStyle(StudioTheme.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(StudioTheme.cardFill)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(StudioTheme.cardBorder, lineWidth: 0.8)
        )
    }
}

// MARK: - Pane 2: Customize Widgets & Pacing

struct CustomizePane: View {
    @ObservedObject var model: StudioViewModel
    @State private var previewKind: ShowcaseWidgetKind = .compactAll

    private var previewKinds: [ShowcaseWidgetKind] {
        ShowcaseWidgetKind.allCases.filter { $0 != .largeAll }
    }

    var body: some View {
        let snap = model.activeSnapshot
        let quota = snap.quota(for: model.selectedProvider)

        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                StudioPageHeader(
                    eyebrow: "DESIGN",
                    title: "Customize",
                    subtitle: "Changes apply instantly to every macOS Notification Center, Desktop, and Menu Bar display."
                )

                presetRow

                previewStage(snap: snap, quota: quota)

                SettingsCard("Text & Labels") {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Window label style")
                                    .font(.system(size: 12.5, weight: .medium))
                                Text("Choose subtle icons, micro 5H/7D tags, whisper text, or full Session/Weekly labels.")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Picker("Window label style", selection: $model.displaySettings.windowLabelStyle) {
                                ForEach(WindowLabelStyle.allCases) { style in
                                    Text(style.rawValue).tag(style)
                                }
                            }
                            .pickerStyle(.menu)
                            .labelsHidden()
                            .frame(width: 175)
                        }

                        Divider()

                        LazyVGrid(columns: [GridItem(.flexible(), alignment: .leading), GridItem(.flexible(), alignment: .leading)], spacing: 10) {
                            Toggle("Header title", isOn: $model.displaySettings.showHeaderTitle)
                            Toggle("Header subtitle", isOn: $model.displaySettings.showHeaderSubtitle)
                            Toggle("Section / column headers", isOn: $model.displaySettings.showColumnHeaders)
                            Toggle("Window durations (5h / 7d)", isOn: $model.displaySettings.showWindowDurations)
                            Toggle("Provider names", isOn: $model.displaySettings.showProviderNames)
                            Toggle("Percentage numbers", isOn: $model.displaySettings.showPercentageText)
                            Toggle("Reset times", isOn: $model.displaySettings.showResetTime)
                            Toggle("Pace labels (over/on/under)", isOn: $model.displaySettings.showPaceLabels)
                            Toggle("Depletion forecast text", isOn: $model.displaySettings.showForecastText)
                        }
                        .toggleStyle(.checkbox)

                        Text("Tip: Raycast uses pure monochrome ink numerals with surgical status bars; switch to OpenAI Mono for pure ink bars too.")
                            .font(.caption)
                            .foregroundStyle(StudioTheme.muted)
                    }
                }

                SettingsCard("Visual Bar & Ring Elements") {
                    VStack(alignment: .leading, spacing: 12) {
                        LazyVGrid(columns: [GridItem(.flexible(), alignment: .leading), GridItem(.flexible(), alignment: .leading)], spacing: 10) {
                            Toggle("Provider icons", isOn: $model.displaySettings.showProviderIcons)
                            Toggle("Sculpted corner icon indent", isOn: $model.displaySettings.useSculptedIconNotch)
                            Toggle("Even-pace target tick / dot", isOn: $model.displaySettings.showPaceTick)
                            Toggle("Deficit hatch strip", isOn: $model.displaySettings.showDeficitHatch)
                            Toggle("Weekly workday ticks", isOn: $model.displaySettings.showWorkdayTicks)
                            Toggle("Warning threshold markers", isOn: $model.displaySettings.showWarningMarkers)
                        }
                        .toggleStyle(.checkbox)

                        Divider()

                        HStack {
                            Text("Color Palette")
                                .font(.system(size: 12.5, weight: .medium))
                            Spacer()
                            Picker("Color Palette", selection: $model.displaySettings.colorTheme) {
                                ForEach(PaceColorTheme.allCases) { theme in
                                    Text(theme.rawValue).tag(theme)
                                }
                            }
                            .pickerStyle(.segmented)
                            .labelsHidden()
                            .frame(width: 390)
                        }
                    }
                }

                SettingsCard("Pacing Schedule & Time Format") {
                    VStack(alignment: .leading, spacing: 12) {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Weekly pace schedule")
                                    .font(.system(size: 12.5, weight: .medium))
                                Text("Choose whether 7-day pace spreads evenly across 7 calendar days or 5 workdays (Mon–Fri).")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Picker("Pace Schedule", selection: $model.displaySettings.paceSchedule) {
                                ForEach(PaceScheduleMode.allCases) { mode in
                                    Text(mode.shortLabel).tag(mode)
                                }
                            }
                            .pickerStyle(.segmented)
                            .labelsHidden()
                            .frame(width: 190)
                        }

                        Divider()

                        HStack {
                            Text("Percentage mode")
                                .font(.system(size: 12.5, weight: .medium))
                            Spacer()
                            Picker("Percentage Mode", selection: $model.displaySettings.showUsedPercent) {
                                Text("Remaining % (left)").tag(false)
                                Text("Used % (consumed)").tag(true)
                            }
                            .pickerStyle(.segmented)
                            .labelsHidden()
                            .frame(width: 260)
                        }

                        Divider()

                        HStack {
                            Text("Reset display format")
                                .font(.system(size: 12.5, weight: .medium))
                            Spacer()
                            Picker("Reset Format", selection: $model.displaySettings.resetTimeStyle) {
                                ForEach(ResetTimeStyle.allCases) { style in
                                    Text(style.rawValue).tag(style)
                                }
                            }
                            .pickerStyle(.menu)
                            .labelsHidden()
                            .frame(width: 170)

                            Picker("Time Format", selection: $model.displaySettings.use24HourClock) {
                                Text("24h (15:02)").tag(true)
                                Text("12h (3:02pm)").tag(false)
                            }
                            .pickerStyle(.segmented)
                            .labelsHidden()
                            .frame(width: 180)
                        }
                    }
                }
            }
            .padding(.horizontal, 26)
            .padding(.vertical, 24)
            .frame(maxWidth: 840, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .center)
        }
        .onChange(of: model.displaySettings) { _, _ in
            model.applyDisplaySettings()
        }
    }

    private var presetRow: some View {
        HStack(spacing: 8) {
            Text("PRESETS")
                .font(.system(size: 9.5, weight: .bold))
                .tracking(0.9)
                .foregroundStyle(StudioTheme.muted)
                .padding(.trailing, 4)

            presetButton("Raycast", icon: "command", preset: .raycastPreset)
            presetButton("OpenAI Mono", icon: "circle.lefthalf.filled", preset: .openAIMonoPreset)
            presetButton("Minimal", icon: "minus", preset: .minimalPreset)
            presetButton("Detailed", icon: "list.bullet", preset: .detailedPreset)
            Spacer(minLength: 0)
        }
    }

    private func presetButton(_ title: String, icon: String, preset: WidgetDisplaySettings) -> some View {
        Button {
            withAnimation(.easeOut(duration: 0.15)) {
                model.displaySettings = model.displaySettings.applyingPreset(preset)
            }
            model.applyDisplaySettings()
        } label: {
            HStack(spacing: 5) {
                Image(systemName: icon)
                    .font(.system(size: 10, weight: .semibold))
                Text(title)
                    .font(.system(size: 11.5, weight: .semibold))
            }
            .foregroundStyle(StudioTheme.ink)
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(StudioTheme.cardFill)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(StudioTheme.cardBorder, lineWidth: 0.8)
            )
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private func previewStage(snap: PaceSnapshot, quota: ProviderQuota?) -> some View {
        VStack(spacing: 10) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(previewKinds) { kind in
                        let active = previewKind == kind
                        Button {
                            withAnimation(.easeOut(duration: 0.15)) {
                                previewKind = kind
                            }
                        } label: {
                            HStack(spacing: 5) {
                                Text(kind.rawValue)
                                    .font(.system(size: 9.5, weight: .bold).monospacedDigit())
                                    .foregroundStyle(active ? StudioTheme.accentBlue : StudioTheme.muted)
                                    .padding(.horizontal, 4)
                                    .padding(.vertical, 1.5)
                                    .background(
                                        RoundedRectangle(cornerRadius: 4, style: .continuous)
                                            .fill(active ? StudioTheme.accentBlue.opacity(0.16) : StudioTheme.softFill)
                                    )
                                Text(kind.chipLabel)
                                    .font(.system(size: 11.5, weight: active ? .semibold : .medium))
                                    .foregroundStyle(active ? StudioTheme.ink : StudioTheme.muted)
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 5)
                            .background(
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .fill(active ? StudioTheme.raisedFill : StudioTheme.cardFill)
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .strokeBorder(active ? StudioTheme.selectionBorder : StudioTheme.cardBorder, lineWidth: 0.8)
                            )
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.vertical, 1)
            }

            ZStack {
                RoundedRectangle(cornerRadius: 28, style: .continuous)
                    .fill(model.backdrop.gradient)

                Circle()
                    .fill(Color.white.opacity(0.14))
                    .frame(width: 220, height: 220)
                    .blur(radius: 70)
                    .offset(x: -170, y: -90)

                Circle()
                    .fill(StudioTheme.accentBlue.opacity(0.20))
                    .frame(width: 220, height: 220)
                    .blur(radius: 80)
                    .offset(x: 190, y: 90)

                WidgetKindRouter(kind: previewKind, snapshot: snap, quota: quota, now: model.clockNow)
                    .frame(width: 338, height: 158)
                    .background(
                        model.appearance == .light
                            ? LinearGradient(colors: [Color.white, Color(red: 0.961, green: 0.965, blue: 0.973)], startPoint: .top, endPoint: .bottom)
                            : LinearGradient(colors: [Color(red: 0.086, green: 0.090, blue: 0.106), Color(red: 0.063, green: 0.067, blue: 0.078)], startPoint: .top, endPoint: .bottom)
                    )
                    .environment(\.colorScheme, model.appearance == .light ? .light : .dark)
                    .clipShape(RoundedRectangle(cornerRadius: WidgetLayout.outerRadius, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: WidgetLayout.outerRadius, style: .continuous)
                            .strokeBorder(model.appearance == .light ? Color.black.opacity(0.08) : Color.white.opacity(0.12), lineWidth: 0.8)
                    )
                    .shadow(color: .black.opacity(0.28), radius: 16, y: 8)
            }
            .frame(maxWidth: .infinity)
            .frame(height: 250)
            .clipShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 28, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.12), lineWidth: 1)
            )
            .overlay(alignment: .topLeading) {
                HStack(spacing: 5) {
                    Circle()
                        .fill(StudioTheme.accentGreen)
                        .frame(width: 5.5, height: 5.5)
                    Text("LIVE PREVIEW")
                        .font(.system(size: 9, weight: .bold))
                        .tracking(0.8)
                        .foregroundStyle(.white.opacity(0.9))
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 5)
                .background(Capsule().fill(.black.opacity(0.32)))
                .padding(14)
            }
            .overlay(alignment: .topTrailing) {
                Text("\(previewKind.sizeLabel) · 338 × 158")
                    .font(.system(size: 9.5, weight: .semibold).monospacedDigit())
                    .foregroundStyle(.white.opacity(0.86))
                    .padding(.horizontal, 9)
                    .padding(.vertical, 5)
                    .background(Capsule().fill(.black.opacity(0.32)))
                    .padding(14)
            }
        }
    }
}

private extension ShowcaseWidgetKind {
    var chipLabel: String {
        switch self {
        case .compactAll: return "Raycast Matrix"
        case .dualSplitTiles: return "Monochrome Split"
        case .paceTickBars: return "Pace-Tick Bars"
        case .nativeTwinRings: return "Twin Rings"
        case .countdownTimeline: return "Timeline"
        case .largeAll: return "Large Matrix"
        }
    }
}

// MARK: - Pane 3: Menu Bar Settings

struct MenuBarSettingsPane: View {
    @ObservedObject var model: StudioViewModel

    var body: some View {
        let quota = model.menuBarQuota
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                StudioPageHeader(
                    eyebrow: "MENU BAR",
                    title: "Menu Bar",
                    subtitle: "Pin a compact, glanceable quota indicator to your macOS menu bar with a forecast-rich popover."
                )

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

                        Divider()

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

                        Divider()

                        HStack {
                            Text("Pinned account")
                            Spacer()
                            Picker("Pinned account", selection: Binding(
                                get: { model.menuBarPrefs.selectedAccountID },
                                set: { accountID in
                                    model.menuBarPrefs.selectedAccountID = accountID
                                    if let account = model.accounts.first(where: { $0.id == accountID }) {
                                        model.menuBarPrefs.selectedProvider = account.provider
                                    }
                                    model.saveMenuBarPrefs()
                                }
                            )) {
                                ForEach(model.accounts.filter { model.displaySettings.isProviderEnabled($0.provider) }) { account in
                                    Text(account.accountDisplayTitle).tag(account.id)
                                }
                            }
                            .pickerStyle(.menu)
                            .labelsHidden()
                            .frame(width: 210)
                        }

                        Divider()

                        Toggle("Show pace delta (+31% / -24%)", isOn: $model.menuBarPrefs.showPaceDelta)
                        Toggle("Color pace indicator bar (green reserve, red deficit)", isOn: $model.menuBarPrefs.colorPaceIndicator)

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

                        Divider()

                        Toggle("Refresh quotas automatically when opening menu bar popover", isOn: $model.menuBarPrefs.refreshWhenMenuOpens)
                    }
                }
            }
            .padding(.horizontal, 26)
            .padding(.vertical, 24)
            .frame(maxWidth: 840, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .center)
        }
        .onChange(of: model.menuBarPrefs) { _, _ in
            model.saveMenuBarPrefs()
        }
    }

    @ViewBuilder
    private func menuBarPreview(quota: ProviderQuota?, dark: Bool) -> some View {
        if let quota {
            Image(nsImage: MenuBarLabelRenderer.render(
                quota: quota,
                prefs: model.menuBarPrefs,
                displaySettings: model.displaySettings,
                now: model.clockNow,
                forDarkBackground: dark
            ))
            .interpolation(.high)
        } else {
            Text("—").foregroundStyle(dark ? Color.white : Color.black)
        }
    }
}

// MARK: - Pane 4: Notifications Settings

struct NotificationsSettingsPane: View {
    @ObservedObject var model: StudioViewModel

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                StudioPageHeader(
                    eyebrow: "ALERTS",
                    title: "Notifications",
                    subtitle: "Transition-based macOS alerts that fire once per crossing — never noisy."
                ) {
                    Button {
                        QuotaNotificationManager.shared.sendTestNotification(playSound: model.notificationPrefs.playSound)
                        model.showToast("Sent test notification")
                    } label: {
                        Label("Send Test Alert", systemImage: "bell.badge")
                    }
                    .buttonStyle(.bordered)
                }

                SettingsCard("Alerts") {
                    VStack(alignment: .leading, spacing: 12) {
                        toggleRow(
                            title: "Quota depleted & restored",
                            subtitle: "Notifies when a 5-hour session quota hits 0% and when it becomes available again.",
                            isOn: $model.notificationPrefs.quotaDepletedAndRestored
                        )
                        Divider()
                        toggleRow(
                            title: "Threshold warnings",
                            subtitle: "Warns when session or weekly remaining quota crosses your configured thresholds below.",
                            isOn: $model.notificationPrefs.thresholdWarnings
                        )
                        Divider()
                        toggleRow(
                            title: "Pace warnings",
                            subtitle: "Warns when current burn rate is projected to run out before the window resets.",
                            isOn: $model.notificationPrefs.paceWarnings
                        )
                        Divider()
                        toggleRow(
                            title: "Reset notifications",
                            subtitle: "Names the provider and window when a session or weekly limit refreshes.",
                            isOn: $model.notificationPrefs.resetNotifications
                        )
                        Divider()
                        Toggle("Play notification sound", isOn: $model.notificationPrefs.playSound)
                    }
                }

                SettingsCard("Default Remaining % Thresholds") {
                    VStack(alignment: .leading, spacing: 12) {
                        HStack(spacing: 14) {
                            Text("Session")
                                .font(.callout.weight(.semibold))
                                .frame(width: 68, alignment: .leading)
                            Text("Warning").font(.caption).foregroundStyle(.secondary)
                            Stepper("\(model.displaySettings.warningThresholds.sessionWarning)%", value: $model.displaySettings.warningThresholds.sessionWarning, in: 5...95, step: 5)
                                .monospacedDigit()
                                .frame(width: 96)
                            Text("Critical").font(.caption).foregroundStyle(.secondary)
                            Stepper("\(model.displaySettings.warningThresholds.sessionCritical)%", value: $model.displaySettings.warningThresholds.sessionCritical, in: 1...80, step: 5)
                                .monospacedDigit()
                                .frame(width: 96)
                            Spacer()
                        }

                        Divider()

                        HStack(spacing: 14) {
                            Text("Weekly")
                                .font(.callout.weight(.semibold))
                                .frame(width: 68, alignment: .leading)
                            Text("Warning").font(.caption).foregroundStyle(.secondary)
                            Stepper("\(model.displaySettings.warningThresholds.weeklyWarning)%", value: $model.displaySettings.warningThresholds.weeklyWarning, in: 5...95, step: 5)
                                .monospacedDigit()
                                .frame(width: 96)
                            Text("Critical").font(.caption).foregroundStyle(.secondary)
                            Stepper("\(model.displaySettings.warningThresholds.weeklyCritical)%", value: $model.displaySettings.warningThresholds.weeklyCritical, in: 1...80, step: 5)
                                .monospacedDigit()
                                .frame(width: 96)
                            Spacer()
                        }

                        Text("You can also override thresholds per provider (Global / Custom / Off) in each provider's sidebar pane.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .padding(.horizontal, 26)
            .padding(.vertical, 24)
            .frame(maxWidth: 840, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .center)
        }
        .onChange(of: model.notificationPrefs) { _, _ in
            model.saveNotificationPrefs()
        }
        .onChange(of: model.displaySettings.warningThresholds) { _, _ in
            model.applyDisplaySettings()
        }
    }

    private func toggleRow(title: String, subtitle: String, isOn: Binding<Bool>) -> some View {
        HStack(alignment: .center) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.callout.weight(.medium))
                Text(subtitle).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            Toggle("", isOn: isOn).labelsHidden()
        }
    }
}

// MARK: - Pane 5: General Settings

struct GeneralSettingsPane: View {
    @ObservedObject var model: StudioViewModel

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                StudioPageHeader(
                    eyebrow: "SYSTEM",
                    title: "General",
                    subtitle: "Startup behavior, background refresh cadence, dotfiles export, and CLI setup."
                )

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
                                .font(.callout.weight(.medium))
                            Text(model.onboardingStatusSummary)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer(minLength: 12)
                        Button(generalOnboardingActionTitle) {
                            if model.onboarding.status == .completed {
                                model.replayOnboarding()
                            } else {
                                model.presentOnboarding()
                            }
                        }
                        .buttonStyle(.bordered)
                        .accessibilityIdentifier("onboarding-general-action")
                    }
                }

                SettingsCard("System & Refreshing") {
                    VStack(alignment: .leading, spacing: 12) {
                        Toggle("Start AgentPace at login", isOn: Binding(
                            get: { model.launchAtLogin },
                            set: { model.setLaunchAtLogin($0) }
                        ))

                        Divider()

                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Refresh interval")
                                Text("Applies to both in-app polling and the background LaunchAgent.")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Picker("Refresh interval", selection: $model.generalPrefs.refreshInterval) {
                                ForEach(RefreshIntervalOption.allCases) { opt in
                                    Text(opt.label).tag(opt)
                                }
                            }
                            .pickerStyle(.menu)
                            .labelsHidden()
                            .frame(width: 110)
                        }

                        Divider()

                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Low Power Mode throttle")
                                Text("When macOS Low Power Mode is active, limits automatic background syncs to once every 30 minutes. Manual refresh stays instant.")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Toggle("", isOn: $model.generalPrefs.lowPowerModeThrottle).labelsHidden()
                        }

                        Divider()

                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Background Auto-Sync LaunchAgent")
                                Text("Keeps Notification Center widgets fresh even when AgentPace is quit.")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Button(model.launchAgentInstalled ? "Disable" : "Install") {
                                model.toggleLaunchAgent()
                            }
                            .buttonStyle(.bordered)
                        }
                    }
                }

                SettingsCard("Portable Preferences (Dotfiles-Safe)") {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack(spacing: 10) {
                            Button("Export Preferences…") {
                                model.exportPortablePreferences()
                            }
                            .buttonStyle(.bordered)

                            Button("Import Preferences…") {
                                model.importPortablePreferences()
                            }
                            .buttonStyle(.bordered)
                        }
                        Text("Saves widget layout, menu bar, and notification preferences to JSON. Credentials, server tokens, and local paths are never included.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                SettingsCard("Command Line") {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Install `agentpace` CLI")
                            Text("Symlinks AgentPace into `/opt/homebrew/bin/agentpace` (or `~/.local/bin/agentpace`) for `agentpace --sync-once`.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button("Install CLI") {
                            model.installCLI()
                        }
                        .buttonStyle(.bordered)
                    }
                }
            }
            .padding(.horizontal, 26)
            .padding(.vertical, 24)
            .frame(maxWidth: 840, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .center)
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
            VStack(alignment: .leading, spacing: 18) {
                StudioPageHeader(
                    eyebrow: "TRUST",
                    title: "Sync & Security",
                    subtitle: "Standalone by default. Zero browser cookies, strict Hardened Runtime, and opt-in loopback iPhone sync."
                )

                SettingsCard("Privacy & Data Sources") {
                    VStack(alignment: .leading, spacing: 12) {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Credential-free mode")
                                Text("Uses local quota logs, caches, and JSON hooks. Disables authenticated CLIs, credential file reads, and Keychain access.")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Toggle("", isOn: $model.disableKeychainAccess).labelsHidden()
                        }
                        .onChange(of: model.disableKeychainAccess) { _, _ in model.updateFetchPreferences() }

                        Divider()

                        Toggle("Allow direct Claude OAuth using Claude Code’s credential file or Keychain", isOn: $model.allowClaudeKeychainOAuth)
                            .disabled(!model.fetchPreferences.credentialUseAllowed)
                            .onChange(of: model.allowClaudeKeychainOAuth) { _, _ in model.updateFetchPreferences() }

                        if model.fetchPreferences.effectiveClaudeOAuth {
                            Button("Authorize Claude Keychain Access…") {
                                StandaloneQuotaFetcher.authorizeClaudeKeychain(preferences: model.fetchPreferences)
                                Task { await model.refreshNow(forceReload: true) }
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                        }
                    }
                }

                SettingsCard("Localhost HTTP Sync Server (For iPhone / Tailscale Serve)") {
                    VStack(alignment: .leading, spacing: 12) {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Enable localhost snapshot server")
                                Text("Off by default. Strictly binds to 127.0.0.1 and serves ONLY the zero-PII percentage JSON with Bearer auth.")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Toggle("", isOn: Binding(
                                get: { model.generalPrefs.httpServerEnabled },
                                set: { model.toggleHTTPServer($0) }
                            )).labelsHidden()
                        }

                        Divider()

                        HStack {
                            Text("Bind address").foregroundStyle(.secondary)
                            Spacer()
                            Text("127.0.0.1 (loopback only)").font(.system(.callout, design: .monospaced))
                        }

                        HStack {
                            Text("Port").foregroundStyle(.secondary)
                            Spacer()
                            Stepper("\(model.generalPrefs.httpServerPort)", value: $model.generalPrefs.httpServerPort, in: 1024...65535, step: 1)
                                .monospacedDigit()
                                .frame(width: 120)
                                .onChange(of: model.generalPrefs.httpServerPort) { _, _ in
                                    model.generalPrefs.saveToDefaults()
                                    if model.httpServerRunning { model.startHTTPServer() }
                                }
                        }

                        HStack(spacing: 8) {
                            Text("Bearer token").foregroundStyle(.secondary)
                            Spacer()
                            Text(model.showServerToken ? model.httpServerToken : String(repeating: "•", count: 16))
                                .font(.system(.caption, design: .monospaced))
                                .textSelection(.enabled)
                            Button(model.showServerToken ? "Hide" : "Show") {
                                model.showServerToken.toggle()
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                            Button("Rotate") {
                                model.regenerateServerToken()
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                            Button("Copy") {
                                let pb = NSPasteboard.general
                                pb.clearContents()
                                pb.setString(model.httpServerToken, forType: .string)
                                pb.setData(Data(), forType: NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType"))
                                model.showToast("Copied Bearer token")
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                        }

                        HStack {
                            Text("Status").foregroundStyle(.secondary)
                            Spacer()
                            HStack(spacing: 6) {
                                Circle()
                                    .fill(model.httpServerRunning ? Color.green : Color.secondary.opacity(0.4))
                                    .frame(width: 7, height: 7)
                                Text(model.httpServerRunning ? "Listening on http://127.0.0.1:\(model.generalPrefs.httpServerPort)/snapshot.json" : "Stopped")
                                    .font(.caption.monospaced())
                                    .foregroundStyle(.secondary)
                            }
                        }

                        Divider()

                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Tailscale HTTPS bridge for iPhone:")
                                    .font(.caption.weight(.semibold))
                                Text("tailscale serve --https=443 http://127.0.0.1:\(model.generalPrefs.httpServerPort)")
                                    .font(.system(.caption, design: .monospaced))
                                    .foregroundStyle(.secondary)
                                    .textSelection(.enabled)
                            }
                            Spacer()
                            Button("Copy Snapshot JSON") {
                                model.copySnapshotJSONToClipboard()
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                        }
                    }
                }

                SettingsCard("Security Architecture Guarantees") {
                    VStack(alignment: .leading, spacing: 7) {
                        securityBullet("Zero browser cookie scraping — never reads Chrome, Safari, Arc, or Firefox.")
                        securityBullet("WidgetKit extensions are App Sandboxed with zero network entitlements.")
                        securityBullet("Hardened Runtime enabled; zero third-party Swift dependencies.")
                        securityBullet("No `/bin/sh -c` shell execution; CLI binaries verified for ownership and non-world-writable permissions.")
                        securityBullet("Persisted widget JSON is mode `0600` (owner-only), symlink-checked, and strips all PII/emails/tokens.")
                    }
                }
            }
            .padding(.horizontal, 26)
            .padding(.vertical, 24)
            .frame(maxWidth: 840, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .center)
        }
    }

    private func securityBullet(_ text: String) -> some View {
        HStack(alignment: .top, spacing: 7) {
            Image(systemName: "checkmark.shield.fill")
                .foregroundStyle(.green)
                .font(.caption)
                .padding(.top, 2)
            Text(text)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }
}

// MARK: - Pane 7: About & Credits

struct AboutPane: View {
    @ObservedObject var model: StudioViewModel

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                StudioPageHeader(
                    eyebrow: "ABOUT",
                    title: "About AgentPace",
                    subtitle: "A clean, local-first companion for your AI coding quotas."
                )

                heroCard

                SettingsCard("Links & Open Source") {
                    VStack(alignment: .leading, spacing: 10) {
                        linkRow("GitHub Repository", url: "https://github.com/ChristianEllehammer/agent-pace", icon: "chevron.left.forwardslash.chevron.right")
                        Divider()
                        linkRow("Website & Documentation", url: "https://christianellehammer.github.io/agent-pace/", icon: "globe")
                        Divider()
                        linkRow("Security Architecture (SECURITY.md)", url: "https://github.com/ChristianEllehammer/agent-pace/blob/main/SECURITY.md", icon: "lock.shield")
                    }
                }

                SettingsCard("Acknowledgements & Inspiration") {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("AgentPace was directly inspired by CodexBar by Peter Steinberger (@steipete), who pioneered tracking AI coding quotas across macOS.")
                            .font(.callout)
                        HStack(spacing: 14) {
                            Link("CodexBar on GitHub ↗", destination: URL(string: "https://github.com/steipete/CodexBar")!)
                            Link("@steipete on GitHub ↗", destination: URL(string: "https://github.com/steipete")!)
                        }
                        .font(.caption.weight(.semibold))
                    }
                }
            }
            .padding(.horizontal, 26)
            .padding(.vertical, 24)
            .frame(maxWidth: 780, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .center)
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

                Text("Glanceable, zero-cookie AI coding quota widgets & menu bar pacing.")
                    .font(.system(size: 12.5))
                    .foregroundStyle(StudioTheme.muted)

                HStack(spacing: 6) {
                    StudioPill(text: "v1.1.0", color: StudioTheme.accentBlue)
                    StudioPill(text: "macOS 14+", color: StudioTheme.accentGreen)
                    StudioPill(text: "iOS 17+", color: StudioTheme.accentIndigo)
                    StudioPill(text: "Zero dependencies", color: StudioTheme.accentAmber)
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

struct ProviderDetailPane: View {
    @ObservedObject var model: StudioViewModel
    let provider: TrackedProvider
    @Environment(\.colorScheme) private var colorScheme

    private let colorSwatches: [String] = ["#4F5EF7", "#D97757", "#4185F4", "#10B981", "#8B5CF6", "#14B8A6", "#F59E0B", "#EC4899"]

    var body: some View {
        let enabled = model.displaySettings.isProviderEnabled(provider)
        let projected = model.liveSnapshot.projected(at: model.clockNow)
        let result = model.result(for: provider)
        let quotas = projected.quotas(for: provider)
        let quota = quotas.first
        let isLive = !quotas.isEmpty
        let accountCount = model.accounts(for: provider).count
        let palette = PacePalette(colorScheme: colorScheme, theme: model.displaySettings.colorTheme, settings: model.displaySettings)
        let overrideBinding = Binding<ProviderWarningOverride>(
            get: { model.displaySettings.providerWarningOverrides[provider.rawValue] ?? ProviderWarningOverride() },
            set: { newVal in
                model.displaySettings.providerWarningOverrides[provider.rawValue] = newVal
                model.applyDisplaySettings()
            }
        )

        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                StudioPageHeader(
                    eyebrow: "PROVIDER · \(accountCount) ACCOUNT\(accountCount == 1 ? "" : "S")",
                    title: provider.displayName,
                    subtitle: subtitleText(isLive: isLive, enabled: enabled, result: result)
                ) {
                    HStack(spacing: 8) {
                        Button {
                            Task { await model.refreshNow(forceReload: true) }
                        } label: {
                            Image(systemName: "arrow.clockwise")
                        }
                        .buttonStyle(.bordered)
                        .disabled(model.isSyncing)
                        .help("Refresh this provider's quotas")

                        Toggle("", isOn: Binding(
                            get: { enabled },
                            set: { val in
                                model.displaySettings.setProvider(provider, enabled: val)
                                model.applyDisplaySettings()
                            }
                        ))
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .help(enabled ? "Enabled in widgets" : "Disabled in widgets")
                    }
                }

                // Overview Card
                SettingsCard {
                    VStack(alignment: .leading, spacing: 12) {
                        HStack(spacing: 12) {
                            ZStack {
                                RoundedRectangle(cornerRadius: 13, style: .continuous)
                                    .fill(StudioTheme.brandGradient)
                                    .frame(width: 46, height: 46)
                                    .opacity(0.16)
                                ProviderIconView(provider: provider, size: 28)
                            }
                            VStack(alignment: .leading, spacing: 3) {
                                HStack(spacing: 6) {
                                    Text(provider.displayName)
                                        .font(.system(size: 16, weight: .bold))
                                    StudioPill(
                                        text: isLive ? "Live" : (enabled ? "No data" : "Disabled"),
                                        color: isLive ? StudioTheme.accentGreen : (enabled ? StudioTheme.accentAmber : StudioTheme.muted)
                                    )
                                }
                                Text(result?.source.rawValue ?? "Not checked yet")
                                    .font(.caption)
                                    .foregroundStyle(StudioTheme.muted)
                            }
                            Spacer()
                            if let res = result, res.quota != nil {
                                VStack(alignment: .trailing, spacing: 1) {
                                    Text("\(Int(res.elapsedMs)) ms")
                                        .font(.system(size: 13, weight: .semibold).monospacedDigit())
                                        .foregroundStyle(StudioTheme.ink)
                                    Text("fetch latency")
                                        .font(.system(size: 9.5, weight: .medium))
                                        .foregroundStyle(StudioTheme.muted)
                                }
                            }
                        }

                        if provider == .claude && !isLive && model.fetchPreferences.effectiveClaudeOAuth {
                            HStack(spacing: 10) {
                                Text("Grant one-time Keychain access to Claude Code's login to fetch live Claude quotas directly.")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                Spacer()
                                Button("Authorize Claude…") {
                                    StandaloneQuotaFetcher.authorizeClaudeKeychain(preferences: model.fetchPreferences)
                                    Task { await model.refreshNow(forceReload: true) }
                                }
                                .buttonStyle(.borderedProminent)
                                .controlSize(.small)
                            }
                            .padding(10)
                            .background(RoundedRectangle(cornerRadius: 10).fill(StudioTheme.softFill))
                        }

                        Divider()

                        HStack(spacing: 12) {
                            if let dash = provider.usageDashboardURL {
                                Link(destination: dash) {
                                    Label("Usage Dashboard", systemImage: "safari")
                                        .font(.system(size: 11.5, weight: .semibold))
                                }
                                .buttonStyle(.plain)
                            }
                            if let status = provider.statusPageURL {
                                Link(destination: status) {
                                    Label("Status Page", systemImage: "checkmark.seal")
                                        .font(.system(size: 11.5, weight: .semibold))
                                }
                                .buttonStyle(.plain)
                            }
                            Spacer()
                            Button {
                                model.menuBarPrefs.selectedProvider = provider
                                model.menuBarPrefs.selectedAccountID = provider.rawValue
                                model.saveMenuBarPrefs()
                                model.showToast("Pinned \(provider.displayName) in Menu Bar")
                            } label: {
                                let pinned = model.menuBarPrefs.selectedAccountID == provider.rawValue
                                Label(pinned ? "Pinned in Menu Bar" : "Pin in Menu Bar", systemImage: pinned ? "pin.fill" : "menubar.rectangle")
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                            .disabled(model.menuBarPrefs.selectedAccountID == provider.rawValue)
                        }
                    }
                }

                // Multiple Accounts Management Card
                ProviderAccountManagementCard(model: model, provider: provider)

                // Live Usage & Depletion Forecasts Card
                if !quotas.isEmpty {
                    SettingsCard("Live Usage & Forecast") {
                        VStack(alignment: .leading, spacing: 16) {
                            ForEach(quotas) { accountQuota in
                                VStack(alignment: .leading, spacing: 10) {
                                    if quotas.count > 1 {
                                        HStack(spacing: 7) {
                                            ProviderIconView(provider: provider, size: 14)
                                            Text(accountQuota.displayTitle)
                                                .font(.system(size: 12.5, weight: .semibold))
                                                .foregroundStyle(StudioTheme.ink)
                                            if let source = model.result(for: provider, accountID: accountQuota.accountID)?.source {
                                                StudioPill(text: source.rawValue, color: source.isStandalone ? StudioTheme.accentGreen : StudioTheme.muted)
                                            }
                                            Spacer()
                                        }
                                    }
                                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 280), spacing: 12, alignment: .top)], spacing: 12) {
                                        providerUsageTile(accountQuota.session, palette: palette)
                                        providerUsageTile(accountQuota.weekly, palette: palette)
                                    }
                                }
                            }
                        }
                    }
                } else if enabled {
                    ProviderSetupCard(model: model, provider: provider, result: result)
                }

                // Custom Accent Color Card
                SettingsCard("Brand Accent Color") {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("Used when Color Palette is set to Provider Brand.")
                            .font(.caption)
                            .foregroundStyle(StudioTheme.muted)
                        HStack(spacing: 10) {
                            ForEach(colorSwatches, id: \.self) { hex in
                                let currentHex = model.displaySettings.customAccentHex[provider.rawValue] ?? provider.defaultAccentHex
                                let isSelected = currentHex.caseInsensitiveCompare(hex) == .orderedSame
                                Button {
                                    model.displaySettings.customAccentHex[provider.rawValue] = hex
                                    model.applyDisplaySettings()
                                } label: {
                                    Circle()
                                        .fill(Color(agentPaceHex: hex) ?? provider.accentColor)
                                        .frame(width: 24, height: 24)
                                        .overlay(
                                            Circle().stroke(StudioTheme.ink, lineWidth: isSelected ? 2.5 : 0)
                                                .padding(-3)
                                        )
                                }
                                .buttonStyle(.plain)
                            }
                            Spacer()
                            Button("Reset") {
                                model.displaySettings.customAccentHex.removeValue(forKey: provider.rawValue)
                                model.applyDisplaySettings()
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                        }
                    }
                }

                // Per-Provider Warning Threshold Override
                SettingsCard("Quota Alert Thresholds") {
                    VStack(alignment: .leading, spacing: 12) {
                        HStack {
                            Text("Threshold Mode")
                                .font(.system(size: 12.5, weight: .medium))
                            Spacer()
                            Picker("Mode", selection: overrideBinding.mode) {
                                ForEach(ProviderWarningOverrideMode.allCases) { m in
                                    Text(m.rawValue).tag(m)
                                }
                            }
                            .pickerStyle(.segmented)
                            .labelsHidden()
                            .frame(width: 220)
                        }

                        if overrideBinding.wrappedValue.mode == .custom {
                            Divider()
                            HStack(spacing: 12) {
                                Text("Session").frame(width: 60, alignment: .leading)
                                Text("Warn").font(.caption).foregroundStyle(.secondary)
                                Stepper("\(overrideBinding.wrappedValue.thresholds.sessionWarning)%", value: overrideBinding.thresholds.sessionWarning, in: 5...95, step: 5)
                                    .frame(width: 92)
                                Text("Crit").font(.caption).foregroundStyle(.secondary)
                                Stepper("\(overrideBinding.wrappedValue.thresholds.sessionCritical)%", value: overrideBinding.thresholds.sessionCritical, in: 1...80, step: 5)
                                    .frame(width: 92)
                            }
                            HStack(spacing: 12) {
                                Text("Weekly").frame(width: 60, alignment: .leading)
                                Text("Warn").font(.caption).foregroundStyle(.secondary)
                                Stepper("\(overrideBinding.wrappedValue.thresholds.weeklyWarning)%", value: overrideBinding.thresholds.weeklyWarning, in: 5...95, step: 5)
                                    .frame(width: 92)
                                Text("Crit").font(.caption).foregroundStyle(.secondary)
                                Stepper("\(overrideBinding.wrappedValue.thresholds.weeklyCritical)%", value: overrideBinding.thresholds.weeklyCritical, in: 1...80, step: 5)
                                    .frame(width: 92)
                            }
                        }
                    }
                }

                // Drop-In Local Hook Documentation
                if quota != nil {
                    SettingsCard("Standalone Local Drop-In Hook") {
                        VStack(alignment: .leading, spacing: 7) {
                            Text("Drop any zero-credential JSON payload here to feed \(provider.displayName) directly without cookies or extra apps:")
                                .font(.caption)
                                .foregroundStyle(StudioTheme.muted)
                            HStack(spacing: 8) {
                                Image(systemName: "terminal")
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundStyle(StudioTheme.accentGreen)
                                Text(provider.dropInPath)
                                    .font(.system(.caption, design: .monospaced))
                                    .foregroundStyle(StudioTheme.ink)
                                Spacer()
                                Button("Copy Path") {
                                    model.copyToPasteboard(provider.dropInPath, toast: "Copied hook path")
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.mini)
                            }
                            .padding(.horizontal, 9)
                            .padding(.vertical, 7)
                            .background(RoundedRectangle(cornerRadius: 8).fill(StudioTheme.softFill))
                            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(StudioTheme.cardBorder, lineWidth: 0.7))
                        }
                    }
                }
            }
            .padding(.horizontal, 26)
            .padding(.vertical, 24)
            .frame(maxWidth: 840, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .center)
        }
    }

    private func subtitleText(isLive: Bool, enabled: Bool, result: ProviderFetchResult?) -> String {
        if isLive {
            return "Connected via \(result?.source.rawValue ?? "standalone source"). Live quotas and forecasts update automatically."
        }
        if !enabled {
            return "This provider is disabled in widgets. Enable it to include it in previews and widgets."
        }
        return "No quota data yet. Refresh to check every standalone source for \(provider.displayName)."
    }

    private func paceStatusText(_ status: PaceStatus) -> String {
        switch status {
        case .good: return "Under pace"
        case .pace: return "On pace"
        case .hot: return "Over pace"
        }
    }

    private func providerUsageTile(_ w: QuotaWindowMetrics, palette p: PacePalette) -> some View {
        var barSettings = model.displaySettings
        barSettings.showWorkdayTicks = true
        barSettings.showWarningMarkers = true
        barSettings.showPaceTick = true
        let s = barSettings
        let status = w.status(at: model.clockNow, schedule: s.paceSchedule)
        let statusTint = p.foreground(for: status, provider: provider)

        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .center) {
                HStack(spacing: 5) {
                    Image(systemName: w.isWeeklyWindow ? "calendar" : "clock")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(StudioTheme.muted)
                    Text(w.label)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(StudioTheme.muted)
                }
                Spacer()
                Text(paceStatusText(status))
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundStyle(statusTint)
                    .padding(.horizontal, 6.5)
                    .padding(.vertical, 2.5)
                    .background(Capsule().fill(p.pillBackground(for: status, provider: provider)))
            }

            HStack(alignment: .firstTextBaseline, spacing: 5) {
                Text("\(w.displayedRoundedPercent(showUsed: s.showUsedPercent))%")
                    .font(.system(size: 30, weight: .bold, design: .rounded).monospacedDigit())
                    .foregroundStyle(p.ink)
                Text(s.showUsedPercent ? "used" : "left")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.secondary)
                Spacer()
            }

            PaceTickBarView(metrics: w, provider: provider, settings: s, palette: p, now: model.clockNow, height: 8)

            HStack(spacing: 5) {
                Circle()
                    .fill(statusTint)
                    .frame(width: 5.5, height: 5.5)
                Text(w.forecastSummary(from: model.clockNow, schedule: s.paceSchedule))
                    .font(.system(size: 10.5))
                    .foregroundStyle(StudioTheme.muted)
                    .lineLimit(1)
            }

            HStack(spacing: 4) {
                Image(systemName: "arrow.clockwise")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(StudioTheme.muted)
                Text("Resets in \(w.countdownString(from: model.clockNow)) · \(w.resetClockString(from: model.clockNow, use24Hour: s.use24HourClock))")
                    .font(.system(size: 10.5).monospacedDigit())
                    .foregroundStyle(StudioTheme.muted)
                    .lineLimit(1)
            }
        }
        .padding(13)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(StudioTheme.softFill)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(StudioTheme.cardBorder, lineWidth: 0.8)
        )
    }
}

private struct ProviderAccountManagementCard: View {
    @ObservedObject var model: StudioViewModel
    let provider: TrackedProvider

    var body: some View {
        let accounts = model.accounts(for: provider)
        let projected = model.liveSnapshot.projected(at: model.clockNow)
        SettingsCard("Accounts") {
            VStack(alignment: .leading, spacing: 12) {
                Text("Track several \(provider.displayName) accounts side by side. Extra accounts use their own config folder or zero-credential JSON hook, so credentials never mix. Changes take effect on the next refresh.")
                    .font(.caption)
                    .foregroundStyle(StudioTheme.muted)
                    .fixedSize(horizontal: false, vertical: true)

                ForEach(accounts) { account in
                    ProviderAccountRow(
                        model: model,
                        provider: provider,
                        account: account,
                        quota: projected.quota(forAccountID: account.id),
                        result: model.result(for: provider, accountID: account.id)
                    )
                    if account.id != accounts.last?.id {
                        Divider().opacity(0.55)
                    }
                }

                HStack {
                    Button {
                        model.addAccount(for: provider)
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

private struct ProviderAccountRow: View {
    @ObservedObject var model: StudioViewModel
    let provider: TrackedProvider
    let account: ProviderAccount
    let quota: ProviderQuota?
    let result: ProviderFetchResult?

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

    private var dropInBinding: Binding<String> {
        Binding(
            get: { account.customDropInPath ?? "" },
            set: { newValue in
                var updated = account
                updated.customDropInPath = newValue
                model.updateAccount(updated)
            }
        )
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
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 12))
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
                    text: quota != nil ? "Live" : (result?.source == .unavailable ? "No data" : "Checking"),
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

            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Config folder (optional)")
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(StudioTheme.muted)
                    TextField(provider.configDirectoryPlaceholder, text: configBinding)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 11, design: .monospaced))
                }
                VStack(alignment: .leading, spacing: 3) {
                    Text("Drop-in JSON path (optional)")
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(StudioTheme.muted)
                    TextField(account.dropInPath, text: dropInBinding)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(size: 11, design: .monospaced))
                }
                Button {
                    model.copyToPasteboard(account.dropInPath, toast: "Copied hook path")
                } label: {
                    Image(systemName: "doc.on.doc")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(StudioTheme.muted)
                }
                .buttonStyle(.plain)
                .help("Copy drop-in JSON path")
                .padding(.top, 14)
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
        switch self {
        case .codex: return "~/.codex-work"
        case .claude: return "~/.claude-work"
        case .copilot: return "~/.config/gh-work"
        default: return "Optional — use drop-in JSON below"
        }
    }
}

private struct ProviderSetupCard: View {
    @ObservedObject var model: StudioViewModel
    let provider: TrackedProvider
    let result: ProviderFetchResult?

    var body: some View {
        let guide = provider.connectGuide
        SettingsCard {
            VStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .top, spacing: 12) {
                    StudioIconTile(
                        systemImage: "link",
                        gradient: [StudioTheme.accentAmber, StudioTheme.accentBlue],
                        size: 34,
                        radius: 9
                    )
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Connect \(provider.displayName)")
                            .font(.system(size: 15, weight: .bold))
                            .foregroundStyle(StudioTheme.ink)
                        Text(guide.summary)
                            .font(.system(size: 12))
                            .foregroundStyle(StudioTheme.muted)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 8)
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
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(model.isSyncing)
                }

                if let note = result?.note, !note.isEmpty {
                    HStack(spacing: 7) {
                        Image(systemName: "info.circle.fill")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(StudioTheme.accentAmber)
                        Text(note.replacingOccurrences(of: "`", with: ""))
                            .font(.system(size: 11.5))
                            .foregroundStyle(StudioTheme.muted)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(StudioTheme.accentAmber.opacity(0.10)))
                }

                VStack(alignment: .leading, spacing: 11) {
                    ForEach(guide.steps.indices, id: \.self) { index in
                        setupStepRow(number: index + 1, step: guide.steps[index])
                    }
                }

                if provider == .claude {
                    claudeActions
                }

                Divider().opacity(0.55)
                dropInBlock
            }
        }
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
                Text("Credential-free mode is on. Turn it off to allow direct Claude usage lookup, or use the zero-credential statusLine hook above.")
                    .font(.system(size: 11.5))
                    .foregroundStyle(StudioTheme.muted)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 8)
                Button("Sync & Security") {
                    model.selection = .security
                }
                .buttonStyle(.bordered)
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

    private var dropInBlock: some View {
        let sample = ProviderDropInSample.json()
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "curlybraces")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(StudioTheme.accentGreen)
                Text("Or use a local JSON hook")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(StudioTheme.ink)
                Spacer()
                Button("Copy Path") {
                    model.copyToPasteboard(provider.dropInPath, toast: "Copied hook path")
                }
                .buttonStyle(.bordered)
                .controlSize(.mini)
                Button("Copy JSON") {
                    model.copyToPasteboard(sample, toast: "Copied sample JSON")
                }
                .buttonStyle(.bordered)
                .controlSize(.mini)
            }
            Text("Save to \(provider.dropInPath) and update the values whenever usage changes.")
                .font(.system(size: 11))
                .foregroundStyle(StudioTheme.muted)
            Text(sample)
                .font(.system(size: 10.5, design: .monospaced))
                .foregroundStyle(StudioTheme.ink)
                .textSelection(.enabled)
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(StudioTheme.softFill))
                .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(StudioTheme.cardBorder, lineWidth: 0.7))
        }
    }
}

// MARK: - Reusable Apple Settings-Style Card

private struct SettingsCard<Content: View>: View {
    let title: String?
    @ViewBuilder let content: () -> Content

    init(_ title: String? = nil, @ViewBuilder content: @escaping () -> Content) {
        self.title = title
        self.content = content
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let title {
                Text(title.uppercased())
                    .font(.system(size: 10, weight: .bold))
                    .tracking(0.9)
                    .foregroundStyle(StudioTheme.muted)
                    .padding(.leading, 2)
            }
            VStack(alignment: .leading, spacing: 0) {
                content()
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(StudioTheme.cardFill)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(StudioTheme.cardBorder, lineWidth: 0.9)
            )
            .shadow(color: Color.black.opacity(0.05), radius: 8, y: 2)
        }
    }
}

// MARK: - Realistic Notification Center Stage Card

struct ShowcaseCardView: View {
    let kind: ShowcaseWidgetKind
    let snapshot: PaceSnapshot
    let quota: ProviderQuota?
    let now: Date
    let backdrop: StageBackdrop
    let preferredScheme: ColorScheme?
    let onInspect: () -> Void

    @State private var isHovering = false

    private var stageAspect: CGFloat {
        (kind.widgetSize.width + 24) / (kind.widgetSize.height + 24)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(alignment: .center, spacing: 6) {
                Text(kind.title)
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(StudioTheme.ink)
                    .lineLimit(1)
                Spacer(minLength: 4)
                StudioPill(text: kind.sizeLabel, color: StudioTheme.accentBlue)
                StudioPill(text: kind.isAllProviders ? "All 3" : "Editable", color: StudioTheme.muted)
            }

            Text(kind.tagline)
                .font(.system(size: 11))
                .foregroundStyle(StudioTheme.muted)
                .lineLimit(2)
                .frame(minHeight: 28, alignment: .topLeading)

            stage
        }
    }

    private var stage: some View {
        GeometryReader { geo in
            let pad: CGFloat = 12
            let available = max(80, geo.size.width - pad * 2)
            let scale = min(1, available / kind.widgetSize.width)
            ZStack {
                stageBackdrop

                renderedWidget
                    .frame(width: kind.widgetSize.width, height: kind.widgetSize.height)
                    .background(widgetSurface)
                    .clipShape(RoundedRectangle(cornerRadius: WidgetLayout.outerRadius, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: WidgetLayout.outerRadius, style: .continuous)
                            .strokeBorder(
                                preferredScheme == .dark ? Color.white.opacity(0.14) : Color.black.opacity(0.08),
                                lineWidth: 0.8
                            )
                    )
                    .shadow(color: .black.opacity(preferredScheme == .dark ? 0.20 : 0.24), radius: isHovering ? 16 : 11, y: isHovering ? 8 : 5)
                    .scaleEffect(scale * (isHovering ? 1.012 : 1.0))
            }
            .frame(width: geo.size.width, height: geo.size.height)
            .overlay(alignment: .bottomTrailing) {
                if isHovering {
                    Label("Inspect", systemImage: "slider.horizontal.3")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4)
                        .background(Capsule().fill(Color.black.opacity(0.55)))
                        .padding(10)
                        .transition(.opacity)
                }
            }
            .contentShape(Rectangle())
            .onHover { hover in
                withAnimation(.easeOut(duration: 0.14)) { isHovering = hover }
            }
            .onTapGesture(perform: onInspect)
        }
        .aspectRatio(stageAspect, contentMode: .fit)
    }

    private var stageBackdrop: some View {
        ZStack {
            RoundedRectangle(cornerRadius: WidgetLayout.stageRadius, style: .continuous)
                .fill(backdrop.gradient)

            Circle()
                .fill(Color.white.opacity(0.10))
                .frame(width: 180, height: 180)
                .blur(radius: 50)
                .offset(x: -130, y: -70)

            Circle()
                .fill(StudioTheme.accentBlue.opacity(0.14))
                .frame(width: 180, height: 180)
                .blur(radius: 60)
                .offset(x: 140, y: 80)
        }
        .clipShape(RoundedRectangle(cornerRadius: WidgetLayout.stageRadius, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: WidgetLayout.stageRadius, style: .continuous)
                .strokeBorder(Color.white.opacity(0.12), lineWidth: 1)
        )
    }

    @ViewBuilder
    private var widgetSurface: some View {
        if preferredScheme == .dark {
            LinearGradient(
                colors: [Color(red: 0.086, green: 0.090, blue: 0.106), Color(red: 0.063, green: 0.067, blue: 0.078)],
                startPoint: .top,
                endPoint: .bottom
            )
        } else if preferredScheme == .light {
            LinearGradient(
                colors: [Color.white, Color(red: 0.961, green: 0.965, blue: 0.973)],
                startPoint: .top,
                endPoint: .bottom
            )
        } else {
            Rectangle().fill(.regularMaterial)
        }
    }

    @ViewBuilder
    private var renderedWidget: some View {
        let base = WidgetKindRouter(kind: kind, snapshot: snapshot, quota: quota, now: now)
        if let preferredScheme {
            base.environment(\.colorScheme, preferredScheme)
        } else {
            base
        }
    }
}

struct WidgetKindRouter: View {
    let kind: ShowcaseWidgetKind
    let snapshot: PaceSnapshot
    let quota: ProviderQuota?
    let now: Date

    var body: some View {
        switch kind {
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
    let backdrop: StageBackdrop
    let now: Date

    @Environment(\.dismiss) private var dismiss
    @State private var sessionLeft: Double
    @State private var sessionTimeLeft: Double
    @State private var weeklyLeft: Double
    @State private var weeklyTimeLeft: Double

    init(kind: ShowcaseWidgetKind, baseSnapshot: PaceSnapshot, provider: TrackedProvider, backdrop: StageBackdrop, now: Date) {
        self.kind = kind
        self.baseSnapshot = baseSnapshot
        self.provider = provider
        self.backdrop = backdrop
        self.now = now
        let q = baseSnapshot.quota(for: provider)
        _sessionLeft = State(initialValue: q?.session.leftPercent ?? 0)
        _sessionTimeLeft = State(initialValue: q?.session.timeLeftPercent ?? 0)
        _weeklyLeft = State(initialValue: q?.weekly.leftPercent ?? 0)
        _weeklyTimeLeft = State(initialValue: q?.weekly.timeLeftPercent ?? 0)
    }

    private var simulatedQuota: ProviderQuota? {
        guard baseSnapshot.quota(for: provider) != nil else { return nil }
        let sessReset = now.addingTimeInterval((sessionTimeLeft / 100.0) * 300 * 60)
        let wkReset = now.addingTimeInterval((weeklyTimeLeft / 100.0) * 10080 * 60)
        let base = baseSnapshot.quota(for: provider)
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

            if let simulatedQuota, let q = baseSnapshot.quota(for: provider) {
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text("Interactive Pacing Lab (\(provider.displayName))")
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
        backdrop: StageBackdrop,
        colorScheme: ColorScheme,
        to url: URL
    ) -> Bool {
        let now = Date()
        let quota = snapshot.quota(for: provider)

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
                        Text("Clean, standalone macOS & iOS widgets + Menu Bar pacing for AI coding quotas")
                            .font(.system(size: 13.5, weight: .medium))
                            .foregroundStyle(.white.opacity(0.76))
                    }
                    Spacer()
                    Text("Zero cookies · Standalone · Native SwiftUI")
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
