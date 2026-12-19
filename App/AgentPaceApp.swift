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
                        sem.signal()
                        return
                    }
                }

                let start = CFAbsoluteTimeGetCurrent()
                let (snapshot, results) = await StandaloneQuotaFetcher.fetchAll(preferences: prefs)
                let totalMs = (CFAbsoluteTimeGetCurrent() - start) * 1000.0

                if snapshot.isLiveData {
                    let changed = (try? SnapshotStore.saveNormalizedSnapshot(snapshot, forceWrite: forceReload)) ?? false
                    QuotaNotificationManager.shared.evaluate(
                        snapshot: snapshot,
                        notifPrefs: NotificationPreferences.loadFromDefaults(),
                        displaySettings: snapshot.settings
                    )
                    if changed || forceReload {
                        WidgetCenter.shared.reloadAllTimelines()
                        try? await Task.sleep(nanoseconds: 120_000_000)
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
                sem.signal()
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
                snapshot = SnapshotStore.loadSnapshot() ?? PaceSnapshot.demo(.realistic)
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

        let quota = model.menuBarQuota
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
        let key = "\(quota.provider.rawValue)|\(model.menuBarPrefs.style.rawValue)|\(model.menuBarPrefs.showPaceDelta)|\(model.menuBarPrefs.colorPaceIndicator)|\(sPct)|\(wPct)|\(sDelta)|\(wDelta)|\(isDark)"
        guard key != lastRenderKey else { return }
        lastRenderKey = key

        let img = MenuBarLabelRenderer.render(
            quota: quota,
            prefs: model.menuBarPrefs,
            displaySettings: model.displaySettings,
            now: model.clockNow,
            forDarkBackground: isDark
        )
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
        case .widgets: return "Widgets Studio"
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
        [.widgets, .customize, .menuBar, .notifications, .general, .security, .about]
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

    @Published var selection: SidebarDestination? = .widgets
    @Published var sidebarSearch: String = ""

    @Published var liveSnapshot: PaceSnapshot = SnapshotStore.loadSnapshot() ?? PaceSnapshot.placeholder()
    @Published var fetchResults: [ProviderFetchResult] = []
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
        try? await Task.sleep(nanoseconds: 250_000_000)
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

    var menuBarQuota: ProviderQuota {
        let target = menuBarPrefs.selectedProvider
        if displaySettings.isProviderEnabled(target), let q = liveSnapshot.providers[target] {
            return q.projected(at: clockNow)
        }
        if let fallback = liveSnapshot.orderedProviders.first {
            return fallback.projected(at: clockNow)
        }
        return liveSnapshot.quota(for: target).projected(at: clockNow)
    }

    var enabledProviderCount: Int {
        TrackedProvider.allCases.filter { displaySettings.isProviderEnabled($0) }.count
    }

    func isProviderLive(_ provider: TrackedProvider) -> Bool {
        displaySettings.isProviderEnabled(provider) && (liveSnapshot.providers[provider] != nil)
    }

    func applyDisplaySettings() {
        displaySettings.saveToDefaults()
        let updated = liveSnapshot.withSettings(displaySettings)
        liveSnapshot = updated
        if updated.isLiveData {
            _ = try? SnapshotStore.saveNormalizedSnapshot(updated, forceWrite: true)
            WidgetCenter.shared.reloadAllTimelines()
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

    func updateFetchPreferences() {
        FetchPreferences(
            allowClaudeKeychainOAuth: allowClaudeKeychainOAuth,
            disableKeychainAccess: disableKeychainAccess
        ).saveToDefaults()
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

        let prefs = FetchPreferences(
            allowClaudeKeychainOAuth: allowClaudeKeychainOAuth,
            disableKeychainAccess: disableKeychainAccess
        )
        let start = CFAbsoluteTimeGetCurrent()
        let (snap, results) = await StandaloneQuotaFetcher.fetchAll(preferences: prefs, now: Date())
        let totalMs = Int((CFAbsoluteTimeGetCurrent() - start) * 1000)

        clockNow = Date()
        fetchResults = results
        lastSyncMs = totalMs

        if snap.isLiveData {
            let withSettings = snap.withSettings(displaySettings)
            liveSnapshot = withSettings
            let changed = (try? SnapshotStore.saveNormalizedSnapshot(withSettings, forceWrite: forceReload)) ?? false
            QuotaNotificationManager.shared.evaluate(
                snapshot: withSettings,
                notifPrefs: notificationPrefs,
                displaySettings: displaySettings,
                now: clockNow
            )
            if changed || forceReload {
                WidgetCenter.shared.reloadAllTimelines()
            }
            let standaloneCount = results.filter { $0.source.isStandalone }.count
            let activeCount = results.filter { $0.quota != nil }.count
            lastSyncSummary = "\(activeCount) live (\(standaloneCount) direct) · \(formatClockSeconds(clockNow))"
        } else {
            lastSyncSummary = "No live provider detected — showing demo"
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
            let data = try Data(contentsOf: url)
            guard data.count <= 262_144 else {
                showToast("Preferences file exceeds 256 KB limit")
                return
            }
            let env = try JSONDecoder().decode(PortablePreferencesEnvelope.self, from: data)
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
        guard let data = try? SnapshotStore.encodeNormalized(liveSnapshot.withSettings(displaySettings)),
              let text = String(data: data, encoding: .utf8) else {
            showToast("No snapshot available to copy")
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

// MARK: - Native Menu Bar Popover (Clean, Forecast-Rich, Zero Bloat)

struct MenuBarPopoverView: View {
    @ObservedObject var model: StudioViewModel
    var onOpenStudio: () -> Void = {}
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let snap = model.liveSnapshot.projected(at: model.clockNow).withSettings(model.displaySettings)
        let enabledList = TrackedProvider.allCases.filter { model.displaySettings.isProviderEnabled($0) }
        let activeProv = model.menuBarPrefs.selectedProvider
        let quota = snap.quota(for: activeProv)
        let palette = PacePalette(colorScheme: colorScheme, theme: model.displaySettings.colorTheme, settings: model.displaySettings)
        let result = model.fetchResults.first(where: { $0.provider == activeProv })

        VStack(alignment: .leading, spacing: 12) {
            // Provider Switcher Strip (with subtle horizontal edge fade mask)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 4) {
                    ForEach(enabledList) { prov in
                        let selected = prov == activeProv
                        let hasLive = snap.providers[prov] != nil
                        Button {
                            model.menuBarPrefs.selectedProvider = prov
                            model.saveMenuBarPrefs()
                        } label: {
                            HStack(spacing: 5) {
                                ProviderIconView(provider: prov, size: 13)
                                Text(prov.displayName)
                                    .font(.system(size: 11.5, weight: selected ? .semibold : .medium))
                                Circle()
                                    .fill(hasLive ? Color.green : Color.secondary.opacity(0.35))
                                    .frame(width: 5, height: 5)
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 5)
                            .background(
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .fill(selected ? Color.accentColor.opacity(0.16) : Color.primary.opacity(0.045))
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .strokeBorder(Color.primary.opacity(selected ? 0.14 : 0.06), lineWidth: 0.6)
                            )
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 2)
            }
            .mask(
                LinearGradient(
                    stops: [
                        .init(color: .clear, location: 0.0),
                        .init(color: .black, location: 0.04),
                        .init(color: .black, location: 0.94),
                        .init(color: .clear, location: 1.0),
                    ],
                    startPoint: .leading,
                    endPoint: .trailing
                )
            )

            // Provider Header
            HStack(alignment: .center) {
                HStack(spacing: 7) {
                    ProviderIconView(provider: activeProv, size: 17)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(activeProv.displayName)
                            .font(.system(size: 14, weight: .bold))
                        Text(updatedDescription(quota.updatedAt))
                            .font(.system(size: 10.5))
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer()
                if let result {
                    Text(result.source.rawValue)
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(result.source.isStandalone ? Color.green : Color.secondary)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2.5)
                        .background(Capsule().fill((result.source.isStandalone ? Color.green : Color.secondary).opacity(0.12)))
                }
            }

            Divider()

            // Session & Weekly Detailed Pace Bars with Depletion Forecasts
            VStack(alignment: .leading, spacing: 14) {
                popoverWindowRow(quota.session, provider: activeProv, palette: palette)
                popoverWindowRow(quota.weekly, provider: activeProv, palette: palette)
            }

            Divider()

            // Quick Links & Actions
            VStack(spacing: 2) {
                if let dashURL = activeProv.usageDashboardURL {
                    popoverActionRow("Usage Dashboard", systemImage: "safari") {
                        NSWorkspace.shared.open(dashURL)
                    }
                }
                if let statusURL = activeProv.statusPageURL {
                    popoverActionRow("Status Page", systemImage: "checkmark.seal") {
                        NSWorkspace.shared.open(statusURL)
                    }
                }
                popoverActionRow("Copy Snapshot JSON (iPhone)", systemImage: "doc.on.clipboard") {
                    model.copySnapshotJSONToClipboard()
                }
            }

            Divider()

            VStack(spacing: 2) {
                popoverActionRow(model.isSyncing ? "Syncing…" : "Refresh", systemImage: "arrow.clockwise", shortcut: "⌘R") {
                    Task { await model.refreshNow(forceReload: true) }
                }
                .disabled(model.isSyncing)

                popoverActionRow("Open AgentPace Studio…", systemImage: "macwindow", shortcut: "⌘,") {
                    onOpenStudio()
                }

                popoverActionRow("Quit AgentPace", systemImage: "power", shortcut: "⌘Q") {
                    NSApp.terminate(nil)
                }
            }
        }
        .padding(14)
        .frame(width: 320)
        .onAppear {
            if model.menuBarPrefs.refreshWhenMenuOpens {
                Task { await model.refreshNow(forceReload: false) }
            }
        }
    }

    private func popoverWindowRow(_ w: QuotaWindowMetrics, provider: TrackedProvider, palette p: PacePalette) -> some View {
        let s = model.displaySettings
        let status = w.status(at: model.clockNow, schedule: s.paceSchedule)
        var popoverBarSettings = s
        popoverBarSettings.showWorkdayTicks = true
        popoverBarSettings.showWarningMarkers = true
        popoverBarSettings.showPaceTick = true

        return VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline) {
                Text("\(w.label) \(w.displayedRoundedPercent(showUsed: s.showUsedPercent))% \(s.showUsedPercent ? "used" : "left")")
                    .font(.system(size: 12.5, weight: .semibold).monospacedDigit())
                    .foregroundStyle(p.ink)
                Spacer()
                Text("Resets in \(w.countdownString(from: model.clockNow)) · \(w.resetClockString(from: model.clockNow, use24Hour: s.use24HourClock))")
                    .font(.system(size: 10.5).monospacedDigit())
                    .foregroundStyle(.secondary)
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
                    .fill(p.foreground(for: status, provider: provider))
                    .frame(width: 6, height: 6)
                Text(w.forecastSummary(from: model.clockNow, schedule: s.paceSchedule))
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
    }

    private func popoverActionRow(_ title: String, systemImage: String, shortcut: String? = nil, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: systemImage)
                    .font(.system(size: 12.5, weight: .regular))
                    .frame(width: 15)
                    .foregroundStyle(.secondary)
                Text(title)
                    .font(.system(size: 12.5, weight: .regular))
                Spacer()
                if let shortcut {
                    Text(shortcut)
                        .font(.system(size: 11))
                        .foregroundStyle(.tertiary)
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func updatedDescription(_ date: Date?) -> String {
        guard let date else { return "Demo preview" }
        let sec = max(0, Int(model.clockNow.timeIntervalSince(date)))
        if sec < 45 { return "Updated just now" }
        if sec < 3600 { return "Updated \(sec / 60)m ago" }
        return "Updated \(sec / 3600)h ago"
    }
}

// MARK: - Native Sidebar Studio Root (Inspired by macOS System Settings & CodexBar)

struct StudioRootView: View {
    @ObservedObject var model: StudioViewModel

    private var filteredMainSections: [SidebarDestination] {
        let q = model.sidebarSearch.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return SidebarDestination.mainSections }
        return SidebarDestination.mainSections.filter { $0.title.lowercased().contains(q) }
    }

    private var filteredProviders: [TrackedProvider] {
        let q = model.sidebarSearch.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return TrackedProvider.allCases }
        return TrackedProvider.allCases.filter { $0.displayName.lowercased().contains(q) }
    }

    var body: some View {
        ZStack(alignment: .bottom) {
            NavigationSplitView {
                List(selection: $model.selection) {
                    Section {
                        ForEach(filteredMainSections) { dest in
                            sidebarRow(for: dest)
                                .tag(dest)
                        }
                    }

                    Section {
                        ForEach(filteredProviders) { prov in
                            providerSidebarRow(prov)
                                .tag(SidebarDestination.provider(prov))
                        }
                    } header: {
                        HStack {
                            Text("Providers")
                            Spacer()
                            Text("\(model.enabledProviderCount) on")
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                .listStyle(.sidebar)
                .searchable(text: $model.sidebarSearch, placement: .sidebar, prompt: "Search settings")
                .navigationSplitViewColumnWidth(min: 205, ideal: 228, max: 265)
            } detail: {
                detailContent
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Color(nsColor: .windowBackgroundColor))
            }
            .toolbar {
                ToolbarItemGroup(placement: .primaryAction) {
                    HStack(spacing: 6) {
                        Circle()
                            .fill(model.liveSnapshot.isLiveData ? Color.green : Color.orange)
                            .frame(width: 7, height: 7)
                        Text(model.lastSyncSummary)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        if let ms = model.lastSyncMs {
                            Text("· \(ms)ms")
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(.tertiary)
                        }
                    }
                    .padding(.trailing, 6)

                    Button {
                        model.exportShowcaseImage()
                    } label: {
                        Label("Export PNG", systemImage: "photo")
                    }
                    .help("Export Retina PNG showcase of all 6 widgets")

                    Button {
                        Task { await model.refreshNow(forceReload: true) }
                    } label: {
                        ZStack {
                            Image(systemName: "arrow.clockwise")
                                .font(.system(size: 13, weight: .medium))
                                .opacity(model.isSyncing ? 0 : 1)
                                .blur(radius: model.isSyncing ? 4 : 0)
                            ProgressView()
                                .controlSize(.small)
                                .opacity(model.isSyncing ? 1 : 0)
                                .blur(radius: model.isSyncing ? 0 : 4)
                        }
                        .animation(.easeInOut(duration: 0.2), value: model.isSyncing)
                    }
                    .disabled(model.isSyncing)
                    .help("Sync live quotas & reload macOS widgets (⌘R)")
                }
            }

            if let toast = model.toastMessage {
                Text(toast)
                    .font(.caption.weight(.medium))
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .background(.ultraThinMaterial, in: Capsule())
                    .overlay(Capsule().stroke(Color.primary.opacity(0.12), lineWidth: 1))
                    .shadow(color: .black.opacity(0.16), radius: 10, y: 4)
                    .padding(.bottom, 18)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.easeOut(duration: 0.18), value: model.toastMessage)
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
        switch model.selection ?? .widgets {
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

    private func sidebarRow(for dest: SidebarDestination) -> some View {
        let (icon, color): (String, Color) = {
            switch dest {
            case .widgets: return ("square.grid.2x2.fill", .blue)
            case .customize: return ("slider.horizontal.3", .indigo)
            case .menuBar: return ("menubar.rectangle", .teal)
            case .notifications: return ("bell.badge.fill", .red)
            case .general: return ("gearshape.fill", .gray)
            case .security: return ("lock.shield.fill", .green)
            case .about: return ("info.circle.fill", .purple)
            case .provider: return ("sparkles", .blue)
            }
        }()

        return HStack(spacing: 9) {
            ZStack {
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(color.gradient)
                    .frame(width: 22, height: 22)
                Image(systemName: icon)
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(.white)
            }
            Text(dest.title)
                .font(.system(size: 13))
        }
        .padding(.vertical, 1.5)
    }

    private func providerSidebarRow(_ prov: TrackedProvider) -> some View {
        let enabled = model.displaySettings.isProviderEnabled(prov)
        let live = model.isProviderLive(prov)
        return HStack(spacing: 8) {
            ProviderIconView(provider: prov, size: 15)
                .opacity(enabled ? 1.0 : 0.4)
            Text(prov.displayName)
                .font(.system(size: 13))
                .foregroundStyle(enabled ? .primary : .secondary)
            Spacer()
            Circle()
                .fill(live ? Color.green : (enabled ? Color.secondary.opacity(0.4) : Color.clear))
                .frame(width: 7, height: 7)
        }
        .padding(.vertical, 1)
    }
}

// MARK: - Pane 1: Widgets Studio Gallery

struct WidgetsGalleryPane: View {
    @ObservedObject var model: StudioViewModel

    var body: some View {
        VStack(spacing: 0) {
            telemetryRibbon
            Divider().opacity(0.45)

            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    controlDock
                    galleryGrid
                    setupFooter
                }
                .padding(.horizontal, 24)
                .padding(.vertical, 20)
            }
        }
    }

    private var telemetryRibbon: some View {
        let displayed = TrackedProvider.allCases.filter { prov in
            if !model.displaySettings.isProviderEnabled(prov) { return false }
            if TrackedProvider.primaryThree.contains(prov) { return true }
            return model.fetchResults.first(where: { $0.provider == prov })?.quota != nil
        }
        return HStack(spacing: 12) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 12) {
                    ForEach(displayed) { prov in
                        let result = model.fetchResults.first(where: { $0.provider == prov })
                        HStack(spacing: 6) {
                            ProviderIconView(provider: prov, size: 14)
                            Text(prov.displayName)
                                .font(.caption.weight(.semibold))
                            if let result {
                                Text(result.source.rawValue)
                                    .font(.system(size: 10.5, weight: .medium))
                                    .foregroundStyle(result.source.isStandalone ? Color.green : Color.secondary)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 1.5)
                                    .background(
                                        Capsule().fill(
                                            result.source.isStandalone
                                                ? Color.green.opacity(0.12)
                                                : Color.secondary.opacity(0.12)
                                        )
                                    )
                                if result.quota != nil {
                                    Text("\(Int(result.elapsedMs))ms")
                                        .font(.system(size: 10).monospacedDigit())
                                        .foregroundStyle(.tertiary)
                                }
                            } else {
                                Text("Checking…")
                                    .font(.caption2)
                                    .foregroundStyle(.tertiary)
                            }
                        }
                        .onTapGesture {
                            model.selection = .provider(prov)
                        }
                    }
                }
            }
            .mask(
                LinearGradient(
                    stops: [
                        .init(color: .black, location: 0.0),
                        .init(color: .black, location: 0.94),
                        .init(color: .clear, location: 1.0),
                    ],
                    startPoint: .leading,
                    endPoint: .trailing
                )
            )

            HStack(spacing: 5) {
                Image(systemName: model.launchAgentInstalled ? "checkmark.circle.fill" : "circle.dashed")
                    .foregroundStyle(model.launchAgentInstalled ? .green : .secondary)
                    .font(.caption)
                Text(model.launchAgentInstalled ? "Auto-sync ON" : "Auto-sync OFF")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize()
            }
            .onTapGesture { model.selection = .general }
            .help("Configure background auto-sync")
        }
        .padding(.horizontal, 22)
        .padding(.vertical, 8)
        .background(Color.primary.opacity(0.025))
    }

    private var controlDock: some View {
        let extraProviders = TrackedProvider.allCases.filter { !TrackedProvider.primaryThree.contains($0) }
        let isExtraSelected = extraProviders.contains(model.selectedProvider)

        return HStack(spacing: 12) {
            HStack(spacing: 3) {
                ForEach(TrackedProvider.primaryThree) { prov in
                    let active = model.selectedProvider == prov
                    Button {
                        withAnimation(.easeOut(duration: 0.14)) {
                            model.selectedProvider = prov
                        }
                    } label: {
                        HStack(spacing: 5) {
                            ProviderIconView(provider: prov, size: 13.5)
                            Text(prov.displayName)
                                .font(.system(size: 12, weight: active ? .semibold : .medium))
                                .lineLimit(1)
                                .fixedSize(horizontal: true, vertical: false)
                        }
                        .padding(.horizontal, 9)
                        .padding(.vertical, 5.5)
                        .background(
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .fill(active ? Color(nsColor: .controlBackgroundColor) : Color.clear)
                                .shadow(color: active ? .black.opacity(0.08) : .clear, radius: 2, y: 1)
                        )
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
                            ProviderIconView(provider: model.selectedProvider, size: 13.5)
                            Text(model.selectedProvider.displayName)
                        } else {
                            Text("More")
                        }
                        Image(systemName: "chevron.down")
                            .font(.system(size: 9, weight: .semibold))
                    }
                    .font(.system(size: 12, weight: isExtraSelected ? .semibold : .medium))
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 5.5)
                    .background(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .fill(isExtraSelected ? Color(nsColor: .controlBackgroundColor) : Color.clear)
                            .shadow(color: isExtraSelected ? .black.opacity(0.08) : .clear, radius: 2, y: 1)
                    )
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
            }
            .padding(3)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.primary.opacity(0.06)))
            .fixedSize(horizontal: true, vertical: false)

            Spacer(minLength: 10)

            HStack(spacing: 10) {
                HStack(spacing: 4) {
                    Text("Data")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Picker("Data", selection: $model.dataMode) {
                        ForEach(DataPreviewMode.allCases) { mode in
                            Text(mode.rawValue).tag(mode)
                        }
                    }
                    .pickerStyle(.menu)
                    .labelsHidden()
                    .frame(width: 104)
                }

                HStack(spacing: 4) {
                    Text("Stage")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Picker("Backdrop", selection: $model.backdrop) {
                        ForEach(StageBackdrop.allCases) { b in
                            Text(b.rawValue).tag(b)
                        }
                    }
                    .pickerStyle(.menu)
                    .labelsHidden()
                    .frame(width: 94)
                }

                Picker("Theme", selection: $model.appearance) {
                    ForEach(WidgetAppearanceMode.allCases) { a in
                        Text(a.rawValue).tag(a)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 156)
            }
            .fixedSize(horizontal: true, vertical: false)
        }
    }

    private var galleryGrid: some View {
        let snap = model.activeSnapshot
        let quota = snap.quota(for: model.selectedProvider)

        return LazyVGrid(
            columns: [
                GridItem(.flexible(minimum: 340), spacing: 18, alignment: .top),
                GridItem(.flexible(minimum: 340), spacing: 18, alignment: .top),
            ],
            spacing: 20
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
        HStack(spacing: 14) {
            Image(systemName: "macwindow.on.rectangle")
                .font(.title3)
                .foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 2) {
                Text("Add to macOS Notification Center or Desktop")
                    .font(.callout.weight(.semibold))
                Text("Open Notification Center → Edit Widgets → search \"AgentPace\". Right-click any widget → Edit Widget to pick provider & 24h/12h clock. Click any card above to inspect Light vs. Dark & test pacing sliders.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.primary.opacity(0.04)))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(Color.primary.opacity(0.07), lineWidth: 1))
    }
}

// MARK: - Pane 2: Customize Widgets & Pacing

struct CustomizePane: View {
    @ObservedObject var model: StudioViewModel
    @State private var previewKind: ShowcaseWidgetKind = .compactAll

    var body: some View {
        let snap = model.activeSnapshot
        let quota = snap.quota(for: model.selectedProvider)

        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Customize Widgets")
                            .font(.title2.bold())
                        Text("Changes apply immediately to all macOS Notification Center, Desktop & Menu Bar displays.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    HStack(spacing: 6) {
                        Button("Raycast") {
                            model.displaySettings = model.displaySettings.applyingPreset(.raycastPreset)
                            model.applyDisplaySettings()
                        }
                        .buttonStyle(.bordered)
                        Button("OpenAI Mono") {
                            model.displaySettings = model.displaySettings.applyingPreset(.openAIMonoPreset)
                            model.applyDisplaySettings()
                        }
                        .buttonStyle(.bordered)
                        Button("Minimal") {
                            model.displaySettings = model.displaySettings.applyingPreset(.minimalPreset)
                            model.applyDisplaySettings()
                        }
                        .buttonStyle(.bordered)
                        Button("Detailed") {
                            model.displaySettings = model.displaySettings.applyingPreset(.detailedPreset)
                            model.applyDisplaySettings()
                        }
                        .buttonStyle(.bordered)
                    }
                }

                // Live Preview Stage
                VStack(spacing: 10) {
                    Picker("Preview Widget", selection: $previewKind) {
                        ForEach(ShowcaseWidgetKind.allCases.filter { $0 != .largeAll }) { kind in
                            Text(kind.title).tag(kind)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()

                    ZStack {
                        RoundedRectangle(cornerRadius: 36, style: .continuous)
                            .fill(model.backdrop.gradient)
                            .overlay(
                                RoundedRectangle(cornerRadius: 36, style: .continuous)
                                    .strokeBorder(Color.white.opacity(0.12), lineWidth: 1)
                            )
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
                            .shadow(color: .black.opacity(0.24), radius: 12, y: 5)
                            .padding(12)
                    }
                }

                SettingsCard("Text & Labels") {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Window label style")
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
                        Text("Tip: Raycast uses pure monochrome ink numerals with surgical status bars; switch to OpenAI Mono for pure ink bars too.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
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
                        Divider()
                        HStack {
                            Text("Color Palette")
                                .font(.callout)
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
            .padding(24)
            .frame(maxWidth: 800, alignment: .leading)
        }
        .onChange(of: model.displaySettings) { _, _ in
            model.applyDisplaySettings()
        }
    }
}

// MARK: - Pane 3: Menu Bar Settings

struct MenuBarSettingsPane: View {
    @ObservedObject var model: StudioViewModel

    var body: some View {
        let quota = model.menuBarQuota
        let darkPreview = MenuBarLabelRenderer.render(
            quota: quota,
            prefs: model.menuBarPrefs,
            displaySettings: model.displaySettings,
            now: model.clockNow,
            forDarkBackground: true
        )
        let lightPreview = MenuBarLabelRenderer.render(
            quota: quota,
            prefs: model.menuBarPrefs,
            displaySettings: model.displaySettings,
            now: model.clockNow,
            forDarkBackground: false
        )

        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Menu Bar")
                        .font(.title2.bold())
                    Text("Pin a compact, glanceable stacked quota indicator to your macOS menu bar with a forecast-rich popover.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                // Live Menu Bar Preview Strip
                SettingsCard("Live Menu Bar Preview") {
                    HStack(spacing: 16) {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("Dark Menu Bar")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(.secondary)
                            HStack(spacing: 14) {
                                Image(nsImage: darkPreview)
                                    .interpolation(.high)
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
                                Image(nsImage: lightPreview)
                                    .interpolation(.high)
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
                            Text("Pinned provider")
                            Spacer()
                            Picker("Pinned provider", selection: $model.menuBarPrefs.selectedProvider) {
                                ForEach(TrackedProvider.allCases.filter { model.displaySettings.isProviderEnabled($0) }) { prov in
                                    Text(prov.displayName).tag(prov)
                                }
                            }
                            .pickerStyle(.menu)
                            .labelsHidden()
                            .frame(width: 170)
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
            .padding(24)
            .frame(maxWidth: 760, alignment: .leading)
        }
        .onChange(of: model.menuBarPrefs) { _, _ in
            model.saveMenuBarPrefs()
        }
    }
}

// MARK: - Pane 4: Notifications Settings

struct NotificationsSettingsPane: View {
    @ObservedObject var model: StudioViewModel

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Notifications")
                            .font(.title2.bold())
                        Text("Transition-based macOS alerts that fire once per crossing — never noisy.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("Send Test Alert") {
                        QuotaNotificationManager.shared.sendTestNotification(playSound: model.notificationPrefs.playSound)
                        model.showToast("Sent test notification")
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
            .padding(24)
            .frame(maxWidth: 760, alignment: .leading)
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
                VStack(alignment: .leading, spacing: 2) {
                    Text("General")
                        .font(.title2.bold())
                    Text("Startup behavior, background refresh cadence, dotfiles export, and CLI setup.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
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
            .padding(24)
            .frame(maxWidth: 760, alignment: .leading)
        }
        .onChange(of: model.generalPrefs) { _, _ in
            model.saveGeneralPrefs()
        }
    }
}

// MARK: - Pane 6: Sync & Security

struct SyncAndSecurityPane: View {
    @ObservedObject var model: StudioViewModel

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Sync & Security")
                        .font(.title2.bold())
                    Text("Standalone by default. Zero browser cookies, strict Hardened Runtime, and opt-in loopback iPhone sync.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                SettingsCard("Privacy & Data Sources") {
                    VStack(alignment: .leading, spacing: 12) {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Disable Keychain access (Privacy Kill-Switch)")
                                Text("Blocks all macOS Security.framework reads. Only zero-credential CLIs and local JSON drop-in hooks will run.")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Toggle("", isOn: $model.disableKeychainAccess).labelsHidden()
                        }
                        .onChange(of: model.disableKeychainAccess) { _, _ in model.updateFetchPreferences() }

                        Divider()

                        Toggle("Allow direct Claude OAuth Usage API via macOS Keychain (TLS 1.3, no redirects)", isOn: $model.allowClaudeKeychainOAuth)
                            .disabled(model.disableKeychainAccess)
                            .onChange(of: model.allowClaudeKeychainOAuth) { _, _ in model.updateFetchPreferences() }

                        if model.allowClaudeKeychainOAuth && !model.disableKeychainAccess {
                            Button("Authorize Claude Keychain Access…") {
                                _ = StandaloneQuotaFetcher.readClaudeOAuthTokenFromKeychain(interactive: true)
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
                                NSPasteboard.general.clearContents()
                                NSPasteboard.general.setString(model.httpServerToken, forType: .string)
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
            .padding(24)
            .frame(maxWidth: 760, alignment: .leading)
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
                VStack(spacing: 10) {
                    if let icon = Bundle.main.url(forResource: "AppIcon", withExtension: "icns").flatMap(NSImage.init(contentsOf:)) ?? NSApp.applicationIconImage {
                        Image(nsImage: icon)
                            .resizable()
                            .interpolation(.high)
                            .frame(width: 84, height: 84)
                    }
                    Text("AgentPace")
                        .font(.title2.bold())
                    Text("Version 1.1.0 · macOS + Free iOS · MIT Open Source")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text("Glanceable, zero-cookie AI coding quota widgets & menu bar pacing.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 22)
                .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.primary.opacity(0.035)))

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
            .padding(24)
            .frame(maxWidth: 680, alignment: .leading)
        }
    }

    private func linkRow(_ title: String, url: String, icon: String) -> some View {
        Link(destination: URL(string: url)!) {
            HStack {
                Label(title, systemImage: icon)
                    .font(.callout)
                Spacer()
                Image(systemName: "arrow.up.right")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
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
        let result = model.fetchResults.first(where: { $0.provider == provider })
        let quota = model.liveSnapshot.projected(at: model.clockNow).quota(for: provider)
        let isLive = model.liveSnapshot.providers[provider] != nil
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
                // Header Card
                SettingsCard {
                    VStack(alignment: .leading, spacing: 12) {
                        HStack(spacing: 12) {
                            ProviderIconView(provider: provider, size: 32)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(provider.displayName)
                                    .font(.title3.bold())
                                Text(isLive ? "Live · \(result?.source.rawValue ?? "Connected")" : (enabled ? "Not detected locally (showing preview)" : "Disabled"))
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Button {
                                Task { await model.refreshNow(forceReload: true) }
                            } label: {
                                Image(systemName: "arrow.clockwise")
                            }
                            .buttonStyle(.bordered)
                            .disabled(model.isSyncing)

                            Toggle("Enabled", isOn: Binding(
                                get: { enabled },
                                set: { val in
                                    model.displaySettings.setProvider(provider, enabled: val)
                                    model.applyDisplaySettings()
                                }
                            ))
                            .labelsHidden()
                            .toggleStyle(.switch)
                        }

                        Divider()

                        HStack {
                            Text("Data Source").foregroundStyle(.secondary)
                            Spacer()
                            Text(result?.source.rawValue ?? "Not checked")
                                .font(.callout.weight(.medium))
                        }
                        if let res = result, res.quota != nil {
                            HStack {
                                Text("Fetch Latency").foregroundStyle(.secondary)
                                Spacer()
                                Text("\(Int(res.elapsedMs)) ms")
                                    .font(.callout.monospacedDigit())
                            }
                        }

                        if provider == .claude && !isLive && model.allowClaudeKeychainOAuth && !model.disableKeychainAccess {
                            HStack(spacing: 10) {
                                Text("Grant one-time Keychain access to Claude Code's login to fetch live Claude quotas directly.")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                Spacer()
                                Button("Authorize Claude…") {
                                    _ = StandaloneQuotaFetcher.readClaudeOAuthTokenFromKeychain(interactive: true)
                                    Task { await model.refreshNow(forceReload: true) }
                                }
                                .buttonStyle(.borderedProminent)
                                .controlSize(.small)
                            }
                        }

                        HStack(spacing: 12) {
                            if let dash = provider.usageDashboardURL {
                                Link("Usage Dashboard ↗", destination: dash)
                                    .font(.caption.weight(.semibold))
                            }
                            if let status = provider.statusPageURL {
                                Link("Status Page ↗", destination: status)
                                    .font(.caption.weight(.semibold))
                            }
                            Spacer()
                            Button("Pin in Menu Bar") {
                                model.menuBarPrefs.selectedProvider = provider
                                model.saveMenuBarPrefs()
                                model.showToast("Pinned \(provider.displayName) in Menu Bar")
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                        }
                    }
                }

                // Live Usage & Depletion Forecasts Card
                SettingsCard("Live Usage & Forecast") {
                    VStack(alignment: .leading, spacing: 14) {
                        providerUsageRow(quota.session, palette: palette)
                        Divider()
                        providerUsageRow(quota.weekly, palette: palette)
                    }
                }

                // Custom Accent Color Card
                SettingsCard("Brand Accent Color") {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("Used when Color Palette is set to Provider Brand.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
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
                                            Circle().stroke(Color.primary, lineWidth: isSelected ? 2.5 : 0)
                                                .padding(-2)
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
                SettingsCard("Standalone Local Drop-In Hook") {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Drop any zero-credential JSON payload here to feed \(provider.displayName) directly without cookies or extra apps:")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Text("~/.config/agentpace/providers/\(provider.rawValue).json")
                            .font(.system(.caption, design: .monospaced))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 5)
                            .background(RoundedRectangle(cornerRadius: 6).fill(Color.primary.opacity(0.06)))
                            .textSelection(.enabled)
                    }
                }
            }
            .padding(24)
            .frame(maxWidth: 760, alignment: .leading)
        }
    }

    private func providerUsageRow(_ w: QuotaWindowMetrics, palette p: PacePalette) -> some View {
        var barSettings = model.displaySettings
        barSettings.showWorkdayTicks = true
        barSettings.showWarningMarkers = true
        barSettings.showPaceTick = true
        let status = w.status(at: model.clockNow, schedule: barSettings.paceSchedule)

        return VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text("\(w.label) \(w.displayedRoundedPercent(showUsed: barSettings.showUsedPercent))% \(barSettings.showUsedPercent ? "used" : "left")")
                    .font(.callout.weight(.semibold).monospacedDigit())
                Spacer()
                Text("Resets in \(w.countdownString(from: model.clockNow)) · \(w.resetClockString(from: model.clockNow, use24Hour: barSettings.use24HourClock))")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            PaceTickBarView(metrics: w, provider: provider, settings: barSettings, palette: p, now: model.clockNow, height: 8)
            HStack(spacing: 6) {
                Circle()
                    .fill(p.foreground(for: status, provider: provider))
                    .frame(width: 6, height: 6)
                Text(w.forecastSummary(from: model.clockNow, schedule: barSettings.paceSchedule))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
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
                Text(title)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.primary)
            }
            VStack(alignment: .leading, spacing: 0) {
                content()
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color(nsColor: .controlBackgroundColor)))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(Color.primary.opacity(0.07), lineWidth: 1))
        }
    }
}

// MARK: - Realistic Notification Center Stage Card

struct ShowcaseCardView: View {
    let kind: ShowcaseWidgetKind
    let snapshot: PaceSnapshot
    let quota: ProviderQuota
    let now: Date
    let backdrop: StageBackdrop
    let preferredScheme: ColorScheme?
    let onInspect: () -> Void

    @State private var isHovering = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text(kind.title)
                    .font(.system(size: 13, weight: .semibold))
                Spacer()
                HStack(spacing: 5) {
                    Text(kind.sizeLabel)
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(Color.primary.opacity(0.07)))
                    Text(kind.isAllProviders ? "All 3" : "Editable")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(Color.primary.opacity(0.05)))
                }
            }

            Text(kind.tagline)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)

            ZStack {
                // Concentric outer stage: 24pt widget + 12pt padding = 36pt outer radius
                RoundedRectangle(cornerRadius: 36, style: .continuous)
                    .fill(backdrop.gradient)
                    .overlay(
                        RoundedRectangle(cornerRadius: 36, style: .continuous)
                            .strokeBorder(Color.white.opacity(0.10), lineWidth: 1)
                    )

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
                    .shadow(color: .black.opacity(preferredScheme == .dark ? 0.18 : 0.22), radius: isHovering ? 16 : 11, y: isHovering ? 8 : 5)
                    .scaleEffect(isHovering ? 1.012 : 1.0)
                    .padding(12)
            }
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
    let quota: ProviderQuota
    let now: Date

    var body: some View {
        switch kind {
        case .paceTickBars:
            PaceTickBarsWidgetView(quota: quota, now: now, settings: snapshot.settings)
        case .dualSplitTiles:
            DualSplitTilesWidgetView(quota: quota, now: now, settings: snapshot.settings)
        case .nativeTwinRings:
            NativeTwinRingsWidgetView(quota: quota, now: now, settings: snapshot.settings)
        case .countdownTimeline:
            CountdownTimelineWidgetView(quota: quota, now: now, settings: snapshot.settings)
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
        _sessionLeft = State(initialValue: q.session.leftPercent)
        _sessionTimeLeft = State(initialValue: q.session.timeLeftPercent)
        _weeklyLeft = State(initialValue: q.weekly.leftPercent)
        _weeklyTimeLeft = State(initialValue: q.weekly.timeLeftPercent)
    }

    private var simulatedQuota: ProviderQuota {
        let sessReset = now.addingTimeInterval((sessionTimeLeft / 100.0) * 300 * 60)
        let wkReset = now.addingTimeInterval((weeklyTimeLeft / 100.0) * 10080 * 60)
        return ProviderQuota(
            provider: provider,
            session: QuotaWindowMetrics(label: "Session", shortWindow: "5h", leftPercent: sessionLeft, timeLeftPercent: sessionTimeLeft, resetsAt: sessReset, windowMinutes: 300),
            weekly: QuotaWindowMetrics(label: "Weekly", shortWindow: "7d", leftPercent: weeklyLeft, timeLeftPercent: weeklyTimeLeft, resetsAt: wkReset, windowMinutes: 10080),
            updatedAt: now
        )
    }

    private var simulatedSnapshot: PaceSnapshot {
        var map = baseSnapshot.providers
        map[provider] = simulatedQuota
        return PaceSnapshot(generatedAt: now, providers: map, isLiveData: baseSnapshot.isLiveData, settings: baseSnapshot.settings)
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
                        let q = baseSnapshot.quota(for: provider)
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
                            DualSplitTilesWidgetView(quota: quota, now: now, settings: snapshot.settings)
                        }
                        exportCard("01 · Pace-Tick Bars", size: CGSize(width: 338, height: 158), scheme: colorScheme) {
                            PaceTickBarsWidgetView(quota: quota, now: now, settings: snapshot.settings)
                        }
                    }

                    VStack(spacing: 18) {
                        exportCard("03 · Native Twin Rings", size: CGSize(width: 338, height: 158), scheme: colorScheme) {
                            NativeTwinRingsWidgetView(quota: quota, now: now, settings: snapshot.settings)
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
