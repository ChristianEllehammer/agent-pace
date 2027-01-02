import AppKit
import Foundation
import SwiftUI
import UniformTypeIdentifiers
import WidgetKit

// MARK: - Entry Point (CLI + Studio + Menu Bar)

#if !AGENTPACE_STUDIO_TESTS
@main
#endif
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
                let fetchNow = Date()
                let accounts = ProviderAccountStore.loadFromDefaults()
                let destination = SnapshotPaths.hostNormalizedSnapshotURL
                // The host can read other candidates, but can prune only its normalized widget destination.
                let previous = SnapshotStore.loadNormalizedSnapshot(at: destination, now: fetchNow)
                let (snapshot, results) = await StandaloneQuotaFetcher.fetchAll(
                    preferences: prefs, now: fetchNow, forceRefresh: forceReload, accounts: accounts
                )
                let totalMs = (CFAbsoluteTimeGetCurrent() - start) * 1000.0
                let published = Date()
                let publication: (changed: Bool, shouldReloadWidgets: Bool, alertSnapshot: PaceSnapshot)
                do {
                    publication = try StandaloneQuotaFetcher.publishHelperSnapshot(
                        snapshot, results: results, previous: previous, accounts: accounts, at: published,
                        to: destination, forceWrite: forceReload, currentAccounts: ProviderAccountStore.loadFromDefaults,
                        currentSettings: WidgetDisplaySettings.loadFromDefaults
                    )
                } catch {
                    fputs("AgentPace: could not update the quota snapshot: \(error.localizedDescription)\n", stderr)
                    return
                }

                if snapshot.isLiveData {
                    if publication.alertSnapshot.isLiveData {
                        QuotaNotificationManager.shared.evaluate(
                            snapshot: publication.alertSnapshot,
                            notifPrefs: NotificationPreferences.loadFromDefaults(),
                            displaySettings: publication.alertSnapshot.settings, now: published
                        )
                    }
                    if publication.shouldReloadWidgets { reloadWidgetsBeforeExit() }
                    let summary = results.map { r in
                        "\(r.provider.rawValue)=\(r.source.rawValue)(\(Int(r.elapsedMs))ms)"
                    }.joined(separator: " ")
                    print("AgentPace synced in \(Int(totalMs))ms [\(summary)] written=\(publication.changed)")
                    fflush(stdout)
                    exitCode = 0
                } else {
                    if publication.shouldReloadWidgets { reloadWidgetsBeforeExit() }
                    fputs("AgentPace: no provider quota available.\n", stderr)
                    exitCode = 1
                }
            }

            // Claude Code may need up to 30 s to report usage on a busy Mac.
            _ = sem.wait(timeout: .now() + 45)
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

        if args.contains("--export-snapshot") || args.contains("--list-snapshots") {
            let _ = NSApplication.shared
            NSApp.setActivationPolicy(.prohibited)
            let code = MainActor.assumeIsolated {
                OffscreenSnapshots.run(arguments: args)
            }
            exit(code)
        }

        AgentPaceApp.main()
    }
}

/// `reloadAllTimelines()` only queues a message, and a one-shot sync that exits right away loses it.
/// A reply to a later request on the same connection shows the reload was delivered.
private func reloadWidgetsBeforeExit() {
    let answered = DispatchSemaphore(value: 0)
    WidgetCenter.shared.reloadAllTimelines()
    WidgetCenter.shared.getCurrentConfigurations { _ in answered.signal() }
    _ = answered.wait(timeout: .now() + 3)
}

// MARK: - SwiftUI macOS App (Static Scene Graph + Native AppKit Menu Bar Controller)

struct AgentPaceApp: App {
    @NSApplicationDelegateAdaptor(AgentPaceAppDelegate.self) private var appDelegate

    var body: some Scene {
        WindowGroup(AppVariant.displayName, id: "studio") {
            StudioRootView(model: StudioViewModel.shared)
                .frame(minWidth: 960, idealWidth: 1080, minHeight: 700, idealHeight: 820)
                .task {
                    await StudioViewModel.shared.refreshOnLaunchIfNeeded()
                }
                .task {
                    await StudioViewModel.shared.runAutomaticUpdateCheckIfNeeded()
                }
        }
        .defaultSize(width: 1210, height: 820)
        .windowStyle(.hiddenTitleBar)
        .windowResizability(.contentMinSize)
        .commands {
            CommandGroup(replacing: .appSettings) {
                Button("Settings…") {
                    StudioViewModel.shared.openSettings()
                }
                .keyboardShortcut(",", modifiers: .command)
            }
        }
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

    func applicationDidBecomeActive(_ notification: Notification) {
        StudioViewModel.shared.refreshResetEvidenceOnActivation()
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

        if model.menuBarPrefs.style.usesAppIcon {
            let iconStyle = model.menuBarPrefs.appIconStyle
            let key = "appIcon|\(iconStyle.rawValue)|\(DevBuild.isMarked && isDark)"
            guard key != lastRenderKey else { return }
            lastRenderKey = key
            statusItem?.button?.title = ""
            statusItem?.button?.toolTip = "\(AppVariant.displayName): All Accounts"
            statusItem?.button?.image = DevBuild.isMarked
                ? MenuBarLabelRenderer.devTagged(MenuBarLabelRenderer.renderAppIcon(style: iconStyle, tint: isDark ? .white : .black))
                : MenuBarLabelRenderer.renderAppIcon(style: iconStyle)
            return
        }

        if model.menuBarPrefs.style.isMultiAccountPace {
            let presentation = model.menuBarPaceDotsPresentation(isDark: isDark)
            guard presentation.renderKey != lastRenderKey else { return }
            lastRenderKey = presentation.renderKey
            let img = MenuBarLabelRenderer.renderMultiAccountPaceDots(
                entries: presentation.entries,
                prefs: model.menuBarPrefs,
                displaySettings: model.displaySettings,
                now: model.clockNow,
                forDarkBackground: isDark
            )
            statusItem?.button?.title = ""
            statusItem?.button?.toolTip = DevBuild.isMarked ? "\(DevBuild.label)\n\(presentation.toolTip)" : presentation.toolTip
            statusItem?.button?.image = DevBuild.isMarked ? MenuBarLabelRenderer.devTagged(img) : img
            return
        }

        guard let quota = model.menuBarQuota else {
            lastRenderKey = ""
            statusItem?.button?.image = DevBuild.isMarked ? MenuBarLabelRenderer.devTagged(nil) : nil
            statusItem?.button?.imagePosition = .imageLeading
            statusItem?.button?.title = "--"
            statusItem?.button?.toolTip = "\(AppVariant.displayName): No quota data"
            return
        }
        let label = model.menuBarLabelPresentation(for: quota, isDark: isDark)
        guard label.renderKey != lastRenderKey else { return }
        lastRenderKey = label.renderKey

        let img = MenuBarLabelRenderer.render(
            quota: quota,
            prefs: label.preferences,
            displaySettings: model.displaySettings,
            now: model.clockNow,
            forDarkBackground: isDark
        )
        statusItem?.button?.title = ""
        statusItem?.button?.toolTip = DevBuild.isMarked ? "\(DevBuild.label)\n\(label.toolTip)" : label.toolTip
        statusItem?.button?.image = DevBuild.isMarked ? MenuBarLabelRenderer.devTagged(img) : img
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
        if let window = pop.contentViewController?.view.window {
            window.initialFirstResponder = nil
            window.makeKey()
            window.makeFirstResponder(nil)
            DispatchQueue.main.async { [weak window] in
                window?.makeFirstResponder(nil)
            }
        }
    }

    func popoverDidShow(_ notification: Notification) {
        if let window = popover?.contentViewController?.view.window {
            window.initialFirstResponder = nil
            window.makeFirstResponder(nil)
        }
    }

    func popoverDidClose(_ notification: Notification) {
        // Release the SwiftUI hosting tree immediately when closed so background RAM stays minimal.
        popover?.contentViewController = nil
        popover = nil
    }

    func openStudioWindow() {
        NSApp.activate(ignoringOtherApps: true)
        for win in NSApp.windows where !(win is NSPanel) && win.title == AppVariant.displayName {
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
        win.title = AppVariant.displayName
        win.setContentSize(NSSize(width: 1080, height: 820))
        win.styleMask = [.titled, .closable, .miniaturizable, .resizable]
        win.isReleasedWhenClosed = false
        win.center()
        win.makeKeyAndOrderFront(nil)
        fallbackStudioWindow = win
    }

    private func installNativeMenuItems() {
        guard let mainMenu = NSApp.mainMenu else { return }
        if mainMenu.items.contains(where: { $0.title == AppVariant.displayName && $0 != mainMenu.items.first }) {
            return
        }
        let item = NSMenuItem(title: AppVariant.displayName, action: nil, keyEquivalent: "")
        let submenu = NSMenu(title: AppVariant.displayName)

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
    case overview, providers, widgets, pacing, customize
    case provider(TrackedProvider)

    var id: String { title }

    var title: String {
        switch self {
        case .overview: return "Overview"
        case .providers: return "Providers"
        case .widgets: return "Widgets"
        case .pacing: return "Pacing"
        case .customize: return "Settings"
        case .provider(let provider): return provider.displayName
        }
    }

    var symbol: String {
        switch self {
        case .overview: return "square.grid.2x2"
        case .providers, .provider: return "square.stack.3d.up"
        case .widgets: return "rectangle.3.group"
        case .pacing: return "chart.xyaxis.line"
        case .customize: return "gearshape"
        }
    }

    static let mainSections: [Self] = [.overview, .providers, .widgets]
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
        case .compactAll: return "Four named accounts with percentages, reset times, and pace bars."
        case .dualSplitTiles: return "Two-column monochrome layout with large percentages and reset times."
        case .paceTickBars: return "Session and weekly bars with pace ticks and reset times."
        case .nativeTwinRings: return "Circular rings with an even-pace dot on each track."
        case .countdownTimeline: return "Shows reset countdowns first, along with remaining quota and pace."
        case .largeAll: return "Your accounts with both limits, reset times, and whether each one lasts until its reset."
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

struct StudioQuotaRefresh: Sendable {
    fileprivate let id = UUID()
    fileprivate let profiles: [String: ResetProfileKey]
    fileprivate let revisions: [String: UUID]
    let excludingCachedAccountIDs: Set<String>
    let dropInCutoffs: [String: Date]
    fileprivate(set) var codexHistoryFailureIDs: Set<String> = []
    fileprivate let codexGeneration: UUID
}

private struct StudioCodexReplacement {
    let observedAt: Date
    let windows: [ResetWindow: QuotaWindowMetrics]
    var supportedWindows: Set<ResetWindow>?
}

@MainActor
final class StudioViewModel: ObservableObject {
    static let shared = AppVariant.isDev
        ? OffscreenSnapshots.makeDemoModel(
            snapshot: .demo(.realistic), appearance: .dark, now: Date())
        : StudioViewModel()

    @Published var selection: SidebarDestination? = .overview
    @Published var isSettingsPresented: Bool = false
    @Published var settingsPage: SettingsPage = .general
    @Published var sidebarSearch: String = ""

    @Published var liveSnapshot: PaceSnapshot = .unavailable {
        didSet {
            if oldValue.providers != liveSnapshot.providers { reconcileStudioCodexSnapshot() }
            // Partial sync results share a single ledger reload at completion.
            if !isSyncing, oldValue.generatedAt != liveSnapshot.generatedAt || oldValue.providers != liveSnapshot.providers {
                reloadResetEvidence()
            }
        }
    }
    @Published var fetchResults: [ProviderFetchResult] = []
    @Published var accounts: [ProviderAccount] = [] {
        didSet {
            reconcileStudioQuotaProfiles(previous: oldValue)
            if oldValue != accounts { invalidateResetEvidence() }
        }
    }
    @Published private(set) var quotaAccountsAwaitingProfileReading: Set<String> = [] {
        didSet { studioSnapshotCacheEntry = nil }
    }
    @Published var resetEvidence: [String: ResetAccountEvidence] = [:] {
        didSet { rememberStudioCodexReplacementPlans() }
    }
    @Published private var studioCodexPartials: [ResetProfileKey: CodexPartialQuota] = [:]
    @Published private var studioClaudePartials: [ResetProfileKey: ProviderPartialQuota] = [:]
    @Published var detailAccountID = ""
    @Published var managingAccounts = false
    @Published var nameRequest: AccountNameRequest?
    @Published var widgetAccountID = ""
    @Published var labAccountID = ""
    @Published var pacingReturn: SidebarDestination = .overview
    @Published var widgetKind: ShowcaseWidgetKind = .paceTickBars
    @Published var lastCheck: Date?
    @Published var dataMode: DataPreviewMode = .live {
        didSet {
            guard oldValue != dataMode else { return }
            invalidateResetEvidence()
            clearStudioCodexPartials()
            studioClaudePartials.removeAll()
        }
    }
    @Published var backdrop: StageBackdrop = .sequoia
    @Published var appearance: WidgetAppearanceMode = .light
    @Published var isSyncing: Bool = false
    @Published var lastSyncSummary: String = "Ready"
    @Published var lastSyncMs: Int?
    @Published var launchAgentInstalled: Bool = false
    @Published var launchAtLogin: Bool = false

    @Published var allowClaudeKeychainOAuth: Bool = false {
        didSet { if oldValue != allowClaudeKeychainOAuth { invalidateResetEvidence() } }
    }
    @Published var disableKeychainAccess: Bool = false {
        didSet {
            guard oldValue != disableKeychainAccess else { return }
            invalidateResetEvidence()
            clearStudioCodexPartials()
        }
    }

    @Published var displaySettings: WidgetDisplaySettings = .defaultInstance {
        didSet {
            if oldValue.isProviderEnabled(.codex) != displaySettings.isProviderEnabled(.codex) {
                clearStudioCodexPartials()
            }
            if [.codex, .claude].contains(where: {
                oldValue.isProviderEnabled($0) != displaySettings.isProviderEnabled($0)
            }) {
                invalidateResetEvidence()
            }
        }
    }
    @Published var menuBarPrefs: MenuBarPreferences = .defaultInstance
    @Published var notificationPrefs: NotificationPreferences = .defaultInstance
    @Published var generalPrefs: GeneralPreferences = .defaultInstance
    @Published var updateChannel: UpdateChannel = .stable
    @Published var updateState: UpdateCheckState = .idle
    @Published var codexPublicSignalState: CodexPublicSignalState = .disabled
    var codexPublicSignalTask: Task<Void, Never>?
    var lastCodexPublicSignalFetchAt: Date?
    @Published var onboarding: OnboardingProgress = .defaultInstance
    @Published var onboardingPrefs: OnboardingPreferences = .defaultInstance
    @Published var isOnboardingPresented: Bool = false

    @Published var httpServerRunning: Bool = false
    @Published var httpServerToken: String = ""
    @Published var showServerToken: Bool = false

    @Published var inspectedWidget: ShowcaseWidgetKind?
    @Published var toastMessage: String?
    @Published var clockNow: Date = Date()

    let usesLiveData: Bool
    private static let partialQuotaFreshFor: TimeInterval = 10 * 60
    private var studioCodexGeneration = UUID()
    private var studioCodexFullDates: [ResetProfileKey: Date] = [:]
    private var codexFullQuotaCutoffs: [ResetProfileKey: Date] = [:]
    private var codexProfilesWithUnreadableHistory: Set<ResetProfileKey> = []
    private var codexServerQuotasDuringHistoryFailure: [ResetProfileKey: ProviderQuota] = [:]
    private var studioCodexReplacements: [ResetProfileKey: StudioCodexReplacement] = [:]
    private var quotaProfileRevisions: [String: UUID] = [:]
    private var invalidatedSavedQuotaIDs: Set<String> = []
    private var remappedQuotaIDs: Set<String> = []
    private var reverifiedSavedQuotas: [String: ProviderQuota] = [:]
    private var firstQuotaVerificationAfterChange: [String: Date] = [:]
    private var clearedQuotaBefore: [String: Date] = [:]
    private var activeStudioQuotaRefresh: UUID?
    private var completedStudioQuotaRefresh: UUID?
    private var resetEvidenceLoad: Task<Void, Never>?
    private var lastResetEvidenceRequest: Date?
    private let watcher = SnapshotDirectoryWatcher()
    private var clockTimer: Timer?
    private var autoRefreshTimer: Timer?
    private var hasRunInitialLaunchSync: Bool = false
    var hasRunAutomaticUpdateCheck: Bool = false
    var lastAutomaticUpdateCheck: Date?
    private var pendingRefresh = false
    private var pendingForceRefresh = false
    var studioSnapshotCacheEntry: StudioSnapshotCacheEntry?

    /// Pass `loadStoredState: false` and `startBackgroundServices: false` for
    /// deterministic offscreen rendering that must not read the user's prefs,
    /// snapshots, timers, or local HTTP server.
    init(loadStoredState: Bool = true, startBackgroundServices: Bool = true) {
        usesLiveData = loadStoredState && !AppVariant.isDev && !SnapshotRendering.isActive
        if usesLiveData {
            accounts = ProviderAccountStore.loadFromDefaults()
            installUnboundStartupQuota(SnapshotStore.loadSnapshot() ?? .unavailable)
            launchAtLogin = SystemIntegrationHelper.isLaunchAtLoginEnabled
            let fetch = FetchPreferences.loadFromDefaults()
            allowClaudeKeychainOAuth = fetch.allowClaudeKeychainOAuth
            disableKeychainAccess = fetch.disableKeychainAccess
            displaySettings = WidgetDisplaySettings.loadFromDefaults()
            menuBarPrefs = MenuBarPreferences.loadFromDefaults()
            notificationPrefs = NotificationPreferences.loadFromDefaults()
            generalPrefs = GeneralPreferences.loadFromDefaults()
            codexPublicSignalState = generalPrefs.codexPublicResetSignalsEnabled ? .idle : .disabled
            updateChannel = AppUpdateChecker.loadSavedChannel()
            onboarding = .loadFromDefaults()
            onboardingPrefs = .loadFromDefaults()
            httpServerToken = LocalSnapshotHTTPServer.shared.currentToken()
            reconcileStudioCodexSnapshot()
            reloadResetEvidence()
        }
        if usesLiveData && startBackgroundServices {
            checkLaunchAgent()
            startWatchers()
            if generalPrefs.httpServerEnabled {
                startHTTPServer()
            }
        }
    }

    func refreshOnLaunchIfNeeded() async {
        guard usesLiveData, !hasRunInitialLaunchSync else { return }
        hasRunInitialLaunchSync = true
        QuotaNotificationManager.shared.requestAuthorizationIfNeeded()
        // Respect the recent-snapshot reuse window at launch: the LaunchAgent
        // usually synced seconds ago, and a forced refetch would stall startup
        // on slow CLI/network round trips for identical data.
        await refreshNow(forceReload: false)
    }

    /// Manual reset actions must obtain the ledger here at the time of the action.
    var resetHistoryStore: ResetHistoryStore? {
        guard usesLiveData, dataMode == .live else { return nil }
        return .shared
    }

    /// Re-read the local ledger after a quota sync or a manual change.
    func reloadResetEvidence() {
        resetEvidenceLoad?.cancel()
        guard let store = resetHistoryStore else { return }
        let resetAccounts = enabledAccounts.filter { $0.provider == .codex || $0.provider == .claude }
        let preferences = fetchPreferences
        let now = Date()
        lastResetEvidenceRequest = now
        resetEvidenceLoad = Task.detached(priority: .utility) { [weak self] in
            var evidence: [String: ResetAccountEvidence] = [:]
            for account in resetAccounts {
                guard !Task.isCancelled else { return }
                evidence[account.id] = try? store.evidence(
                    for: account, credentialUseAllowed: preferences.credentialUseAllowed, at: now
                )
            }
            let loaded = evidence
            await MainActor.run { [weak self] in
                // Input changes cancel this exact task, even if a disk read is already in progress.
                guard !Task.isCancelled, let self else { return }
                if self.clockNow < now { self.clockNow = now }
                self.resetEvidence = loaded
            }
        }
    }

    private func invalidateResetEvidence() {
        guard usesLiveData else { return }
        resetEvidence = [:]
        reloadResetEvidence()
    }

    func refreshResetEvidenceOnActivation() {
        let now = Date()
        guard resetHistoryStore != nil,
              lastResetEvidenceRequest.map({ !(0..<15).contains(now.timeIntervalSince($0)) }) ?? true else { return }
        reloadResetEvidence()
    }

    /// Studio-only quota from one observation. An expired or missing sibling stays unknown.
    func studioPartialQuota(for accountID: String) -> CodexPartialQuota? {
        guard let profile = studioCodexProfile(for: accountID), let reading = studioCodexPartials[profile],
              (0...Self.partialQuotaFreshFor).contains(clockNow.timeIntervalSince(reading.observedAt)) else { return nil }
        func currentWindow(_ metric: QuotaWindowMetrics?) -> QuotaWindowMetrics? {
            guard let metric, metric.resetsAt.map({ $0 > clockNow }) ?? true,
                  QuotaWindowMetrics.hasValidTiming(windowMinutes: metric.windowMinutes,
                                                    resetEpoch: metric.resetsAt?.timeIntervalSince1970, at: clockNow) else { return nil }
            return metric.projected(at: clockNow)
        }
        let session = currentWindow(reading.session)
        let weekly = currentWindow(reading.weekly)
        guard session != nil || weekly != nil else { return nil }
        return CodexPartialQuota(profile: profile, session: session, weekly: weekly,
                                 observedAt: reading.observedAt, source: reading.source)
    }

    func studioClaudePartialQuota(for accountID: String) -> ProviderPartialQuota? {
        guard dataMode == .live, displaySettings.isProviderEnabled(.claude),
              let account = accounts.first(where: { $0.id == accountID && $0.provider == .claude }),
              let profile = ResetProfileKey(account: account), let reading = studioClaudePartials[profile],
              (0..<7 * 86_400).contains(clockNow.timeIntervalSince(reading.observedAt)) else { return nil }
        return ProviderPartialQuota(profile: profile, session: reading.session?.projected(at: clockNow),
            weekly: reading.weekly?.projected(at: clockNow), observedAt: reading.observedAt, source: reading.source)
    }

    func seedDemoStudioPartialQuota(_ reading: CodexPartialQuota, accountID: String) {
        guard !usesLiveData, let profile = studioCodexProfile(for: accountID) else { return }
        acceptStudioCodexPartial(reading, profile: profile, at: clockNow)
    }

    private func quotaProfiles(in accounts: [ProviderAccount]) -> [String: ResetProfileKey] {
        Dictionary(accounts.compactMap { account in
            guard let profile = ResetProfileKey(account: account) else { return nil }
            return (account.id, profile)
        }, uniquingKeysWith: { first, _ in first })
    }

    private func codexProfile(for account: ProviderAccount) -> ResetProfileKey? {
        guard account.provider == .codex, account.isDefault || account.expandedConfigDirectoryURL != nil else { return nil }
        return ResetProfileKey(account: account)
    }

    private func studioCodexProfile(for accountID: String) -> ResetProfileKey? {
        guard dataMode == .live, displaySettings.isProviderEnabled(.codex),
              let account = accounts.first(where: { $0.id == accountID }) else { return nil }
        return codexProfile(for: account)
    }

    func installUnboundStartupQuota(_ snapshot: PaceSnapshot) {
        // The persisted format cannot distinguish a dedicated profile from a prior default profile.
        quotaAccountsAwaitingProfileReading.formUnion(quotaProfiles(in: accounts).keys)
        liveSnapshot = snapshotWithQuotas(snapshot.providers.filter {
            !quotaAccountsAwaitingProfileReading.contains($0.key)
        }, from: snapshot)
    }

    private func reconcileStudioQuotaProfiles(previous: [ProviderAccount]) {
        let old = quotaProfiles(in: previous)
        let current = quotaProfiles(in: accounts)
        let removed = Set(previous.map(\.id)).subtracting(accounts.map(\.id))
        let changedUnscoped = previous.filter { prior in
            guard old[prior.id] == nil, let next = accounts.first(where: { $0.id == prior.id }) else { return false }
            return prior.provider != next.provider || prior.configDirectory != next.configDirectory
                || prior.customDropInPath != next.customDropInPath
        }.map(\.id)
        let changed = Set(old.keys).union(usesLiveData ? Set(current.keys) : []).filter { old[$0] != current[$0] }
            .union(removed).union(changedUnscoped)
        guard !changed.isEmpty else { return }
        let invalidated = changed.filter { old[$0] != nil || removed.contains($0) || changedUnscoped.contains($0) }
        invalidatedSavedQuotaIDs.formUnion(invalidated)
        remappedQuotaIDs.formUnion(invalidated)
        for id in changed {
            // A new revision also rejects an in-flight reply after switching away and back.
            quotaProfileRevisions[id] = UUID()
            clearedQuotaBefore.removeValue(forKey: id)
            reverifiedSavedQuotas.removeValue(forKey: id)
            firstQuotaVerificationAfterChange.removeValue(forKey: id)
            if let profile = old[id] {
                studioCodexPartials.removeValue(forKey: profile)
                studioClaudePartials.removeValue(forKey: profile)
                studioCodexFullDates.removeValue(forKey: profile)
                studioCodexReplacements.removeValue(forKey: profile)
                codexFullQuotaCutoffs.removeValue(forKey: profile)
                codexProfilesWithUnreadableHistory.remove(profile)
                codexServerQuotasDuringHistoryFailure.removeValue(forKey: profile)
            }
        }
        quotaAccountsAwaitingProfileReading.formUnion(changed)
        fetchResults.removeAll { changed.contains($0.accountID) }
        liveSnapshot = snapshotWithQuotas(liveSnapshot.providers.filter { !changed.contains($0.key) }, from: liveSnapshot)
        if isSyncing { pendingRefresh = true }
    }

    private func clearStudioCodexPartials() {
        studioCodexGeneration = UUID()
        studioCodexPartials.removeAll()
        studioCodexFullDates.removeAll()
        reconcileStudioCodexSnapshot()
    }

    private func reconcileStudioCodexSnapshot() {
        let now = usesLiveData ? Date() : clockNow
        for (id, quota) in liveSnapshot.providers where quota.provider == .codex
            && !quotaAccountsAwaitingProfileReading.contains(id) && !studioQuotaWasSuperseded(quota) {
            guard let profile = studioCodexProfile(for: id), let observedAt = quota.updatedAt, observedAt <= now else { continue }
            acceptStudioCodexFull(at: observedAt, profile: profile)
        }
    }

    private func acceptStudioCodexFull(at observedAt: Date, profile: ResetProfileKey) {
        guard studioCodexFullDates[profile].map({ $0 < observedAt }) ?? true,
              studioCodexReplacements[profile].map({ $0.observedAt < observedAt }) ?? true else { return }
        studioCodexFullDates[profile] = observedAt
        studioCodexReplacements[profile]?.supportedWindows = nil
        if let partial = studioCodexPartials[profile], partial.observedAt <= observedAt {
            studioCodexPartials.removeValue(forKey: profile)
        }
    }

    private func acceptStudioCodexPartial(_ reading: CodexPartialQuota, profile: ResetProfileKey, at now: Date) {
        guard reading.profile == profile,
              reading.source == .codexSessionLog || (reading.source == .codexAppServer && fetchPreferences.credentialUseAllowed),
              reading.session != nil || reading.weekly != nil,
              (0...Self.partialQuotaFreshFor).contains(now.timeIntervalSince(reading.observedAt)),
              studioCodexFullDates[profile].map({ $0 < reading.observedAt }) ?? true,
              studioCodexReplacements[profile].map({ $0.observedAt < reading.observedAt }) ?? true else { return }
        if clockNow < reading.observedAt { clockNow = reading.observedAt }
        var windows: [ResetWindow: QuotaWindowMetrics] = [:]
        if let primary = reading.session {
            let window: ResetWindow = (28 * 1440...31 * 1440).contains(primary.windowMinutes) ? .monthly : .session
            windows[window] = primary
        }
        windows[.weekly] = reading.weekly
        studioCodexReplacements[profile] = StudioCodexReplacement(observedAt: reading.observedAt, windows: windows)
        rememberStudioCodexReplacementPlans()
        studioCodexPartials[profile] = reading
    }

    private func rememberStudioCodexReplacementPlans() {
        for (id, profile) in quotaProfiles(in: accounts) {
            guard var replacement = studioCodexReplacements[profile],
                  studioCodexFullDates[profile].map({ $0 <= replacement.observedAt }) ?? true,
                  let evidence = studioResetEvidence(for: id), let scope = evidence.activeScope,
                  let expected = ResetAdvice.expectedWindows(for: scope),
                  let history = evidence.activeHistory, history.samples.last?.observedAt == replacement.observedAt else { continue }
            let samples = history.samples.filter { $0.observedAt == replacement.observedAt }
            guard Set(samples.map(\.window)) == Set(replacement.windows.keys),
                  samples.allSatisfy({ sample in
                      guard let metric = replacement.windows[sample.window] else { return false }
                      return metric.windowMinutes == sample.windowMinutes && metric.resetsAt == sample.resetsAt
                          && abs(metric.leftPercent - sample.leftPercent) < 0.01
                  }) else { continue }
            replacement.supportedWindows = expected
            studioCodexReplacements[profile] = replacement
        }
    }

    func studioReplacementWindows(for accountID: String) -> Set<ResetWindow>? {
        guard let profile = studioCodexProfile(for: accountID) else { return nil }
        return studioCodexReplacements[profile]?.supportedWindows
    }

    func studioQuotaWasSuperseded(_ quota: ProviderQuota) -> Bool {
        guard let account = accounts.first(where: { $0.id == quota.id && $0.provider == quota.provider }),
              let profile = ResetProfileKey(account: account) else { return false }
        let observedAt = quota.updatedAt ?? .distantPast
        if quota.provider == .claude { return studioClaudePartials[profile].map { observedAt <= $0.observedAt } == true }
        if codexProfilesWithUnreadableHistory.contains(profile),
           !fetchPreferences.credentialUseAllowed
            || codexServerQuotasDuringHistoryFailure[profile].map({ SnapshotStore.sameStoredQuota(quota, $0) }) != true { return true }
        return StandaloneQuotaFetcher.isSupersededByCodexCutoff(quota, cutoff: codexFullQuotaCutoffs[profile])
            || studioCodexReplacements[profile].map { observedAt <= $0.observedAt } == true
    }

    private func acceptStudioCodexResult(
        _ result: ProviderFetchResult, profile: ResetProfileKey?, generation: UUID, at now: Date
    ) {
        guard generation == studioCodexGeneration, result.provider == .codex, let profile,
              studioCodexProfile(for: result.accountID) == profile else { return }
        if let reading = result.codexPartialQuota,
           codexFullQuotaCutoffs[profile].map({ reading.observedAt > $0
               || (reading.observedAt == $0 && reading.source == .codexAppServer) }) ?? true,
           clearedQuotaBefore[result.accountID].map({ $0 < reading.observedAt }) ?? true {
            acceptStudioCodexPartial(reading, profile: profile, at: now)
        }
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

    func menuBarLabelPresentation(for quota: ProviderQuota, isDark: Bool)
        -> (preferences: MenuBarPreferences, toolTip: String, renderKey: String) {
        var preferences = menuBarPrefs
        let isNumeric = !preferences.style.showsAllAccounts && preferences.style != .iconOnly
        let savedOnly = isNumeric && StudioAccountQuota(quota, model: self).isStale(at: clockNow)
        var toolTip = quota.displayTitle
        if savedOnly {
            preferences.showPaceDelta = false
            preferences.colorPaceIndicator = false
            toolTip += " · Saved reading"
            if let checked = quota.updatedAt { toolTip += " · \(checked.formatted(date: .abbreviated, time: .shortened))" }
        }
        let windows = quota.activeWindows
        let known = windows.map { quota.isKnown($0, at: clockNow) }
        let amounts = windows.map { $0.displayedRoundedPercent(showUsed: displaySettings.showUsedPercent) }
        let deltas = preferences.showPaceDelta ? zip(windows, known).map { window, isKnown in
            isKnown ? window.signedPaceDeltaString(reserveIsPositive: preferences.reserveIsPositive, at: clockNow,
                                                   schedule: displaySettings.paceSchedule) : ""
        } : []
        let key = "\(quota.id)|\(quota.planWindowLayout.rawValue)|\(toolTip)|\(preferences.style.rawValue)|\(preferences.showPaceDelta)|"
            + "\(preferences.colorPaceIndicator)|\(amounts)|\(known)|\(deltas)|\(savedOnly)|\(isDark)"
        return (preferences, toolTip, key)
    }

    /// Enabled accounts in the user's preferred top-to-bottom menu bar popover order.
    var orderedPopoverAccounts: [ProviderAccount] {
        let base = enabledAccounts
        guard let custom = menuBarPrefs.accountOrderIDs, !custom.isEmpty else { return base }
        let rank = Dictionary(uniqueKeysWithValues: custom.enumerated().map { ($1, $0) })
        return base.enumerated().sorted { lhs, rhs in
            let lRank = rank[lhs.element.id] ?? Int.max
            let rRank = rank[rhs.element.id] ?? Int.max
            if lRank != rRank { return lRank < rRank }
            return lhs.offset < rhs.offset
        }.map(\.element)
    }

    func reorderPopoverAccount(from sourceID: String, to targetID: String) {
        let currentIDs = orderedPopoverAccounts.map(\.id)
        menuBarPrefs.reorderAccount(
            from: sourceID,
            to: targetID,
            currentIDs: currentIDs,
            defaultPaceDotIDs: defaultPaceDotAccountIDs
        )
        saveMenuBarPrefs()
    }

    /// Default account IDs displayed in `paceDots` mode when the user has not customized the list.
    var defaultPaceDotAccountIDs: [String] {
        let liveSet = Set(studioSnapshot.orderedProviders.map(\.id))
        if !liveSet.isEmpty {
            let orderedLive = orderedPopoverAccounts.map(\.id).filter { liveSet.contains($0) }
            if !orderedLive.isEmpty { return orderedLive }
            return studioSnapshot.orderedProviders.map(\.id)
        }
        return orderedPopoverAccounts
            .prefix(4)
            .map(\.id)
    }

    /// Ordered account IDs currently active in `Pace Dots` mode (preserves explicit left-to-right order).
    var orderedPaceDotAccountIDs: [String] {
        let enabledIDs = Set(displayAccounts.filter { displaySettings.isProviderEnabled($0.provider) }.map(\.id))
        let raw = menuBarPrefs.paceDotAccountIDs ?? defaultPaceDotAccountIDs
        var seen = Set<String>()
        return raw.filter { enabledIDs.contains($0) && seen.insert($0).inserted }
    }

    /// Enabled accounts available to toggle in the `Pace Dots` menu bar picker.
    /// Currently displayed accounts come first in their exact left-to-right menu bar order.
    var paceDotSelectableAccounts: [ProviderAccount] {
        let enabled = displayAccounts.filter { displaySettings.isProviderEnabled($0.provider) }
        let selectedOrder = Dictionary(uniqueKeysWithValues: orderedPaceDotAccountIDs.enumerated().map { ($1, $0) })
        let liveOrder = Dictionary(uniqueKeysWithValues: studioSnapshot.orderedProviders.enumerated().map { ($1.id, $0) })
        return enabled.sorted { lhs, rhs in
            let lSel = selectedOrder[lhs.id] ?? Int.max
            let rSel = selectedOrder[rhs.id] ?? Int.max
            if lSel != rSel { return lSel < rSel }
            let lIdx = liveOrder[lhs.id] ?? Int.max
            let rIdx = liveOrder[rhs.id] ?? Int.max
            if lIdx != rIdx { return lIdx < rIdx }
            return lhs.accountDisplayTitle.localizedCaseInsensitiveCompare(rhs.accountDisplayTitle) == .orderedAscending
        }
    }

    func menuBarPaceDotsPresentation(isDark: Bool)
        -> (entries: [MenuBarLabelRenderer.PaceDotEntry], toolTip: String, renderKey: String) {
        let snapshot = studioSnapshot
        let enabledByID = Dictionary(
            uniqueKeysWithValues: displayAccounts
                .filter { displaySettings.isProviderEnabled($0.provider) }
                .map { ($0.id, $0) }
        )
        let orderedIDs = orderedPaceDotAccountIDs

        let entries: [MenuBarLabelRenderer.PaceDotEntry] = orderedIDs.compactMap { id in
            guard let account = enabledByID[id] else { return nil }
            let quota = snapshot.quota(forAccountID: id)
            let stale = quota.map { StudioAccountQuota($0, model: self).isStale(at: clockNow) } ?? false
            return MenuBarLabelRenderer.PaceDotEntry(account: account, quota: quota, isStale: stale)
        }

        let schedule = displaySettings.paceSchedule
        let showUsed = displaySettings.showUsedPercent
        let dotMode = menuBarPrefs.paceDotMode
        var keyParts: [String] = [
            "paceDots",
            dotMode.rawValue,
            "\(menuBarPrefs.colorPaceIndicator)",
            "\(showUsed)",
            "\(menuBarPrefs.appIconStyle.rawValue)",
            "\(isDark)",
        ]
        var tipLines: [String] = []
        for entry in entries {
            if let quota = entry.quota, !entry.isStale {
                let windowKeys = quota.activeWindows.map { window -> String in
                    guard quota.isKnown(window, at: clockNow) else { return "u" }
                    let status = window.status(at: clockNow, schedule: schedule).rawValue
                    if dotMode == .miniBars {
                        let pct = window.displayedRoundedPercent(showUsed: showUsed)
                        let tgt = Int(window.displayedTargetPercent(showUsed: showUsed, schedule: schedule, now: clockNow).rounded())
                        return "\(status):\(pct)/\(tgt)"
                    }
                    return status
                }
                keyParts.append("\(entry.account.id):\(entry.account.shortName):\(quota.planWindowLayout.rawValue):\(windowKeys.joined(separator: ","))")
                let summary = quota.activeWindows.map { window -> String in
                    guard quota.isKnown(window, at: clockNow) else { return "\(window.label) —" }
                    let pct = window.displayedRoundedPercent(showUsed: showUsed)
                    let label = window.status(at: clockNow, schedule: schedule).label
                    return "\(window.label) \(pct)% (\(label))"
                }.joined(separator: " · ")
                tipLines.append("\(entry.account.accountDisplayTitle): \(summary)")
            } else {
                keyParts.append("\(entry.account.id):\(entry.account.shortName):\(entry.isStale ? "stale" : "none")")
                tipLines.append("\(entry.account.accountDisplayTitle): \(entry.isStale ? "Saved reading" : "No reading")")
            }
        }
        let toolTip = tipLines.isEmpty
            ? "\(AppVariant.displayName): All Accounts"
            : tipLines.joined(separator: "\n")
        return (entries, toolTip, keyParts.joined(separator: "|"))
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
        let result: ProviderFetchResult?
        if let accountID {
            result = fetchResults.first { $0.accountID == accountID }
        } else {
            result = fetchResults.first(where: { $0.provider == provider && $0.accountID == provider.rawValue })
                ?? fetchResults.first(where: { $0.provider == provider })
        }
        guard let result, result.provider == .codex, result.source.isStandalone,
              let fallback = liveSnapshot.quota(forAccountID: result.accountID),
              result.quota == nil || result.quota?.updatedAt != fallback.updatedAt else { return result }
        // The source of a new partial observation is unrelated to the saved full quota.
        return ProviderFetchResult(provider: .codex, accountID: result.accountID, accountLabel: result.accountLabel,
                                   quota: fallback, source: .cached, elapsedMs: result.elapsedMs, note: result.note)
    }

    private func snapshotWithQuotas(_ quotas: [String: ProviderQuota], from snapshot: PaceSnapshot) -> PaceSnapshot {
        PaceSnapshot(generatedAt: snapshot.generatedAt, providers: quotas,
                     isLiveData: snapshot.isLiveData && !quotas.isEmpty, settings: snapshot.settings,
                     customProviders: snapshot.customProviders)
    }

    func beginStudioQuotaRefresh(accounts: [ProviderAccount]) -> StudioQuotaRefresh {
        let profiles = quotaProfiles(in: accounts)
        let dropInCutoffs = clearedQuotaBefore.filter { id, _ in
            profiles[id] == nil && !remappedQuotaIDs.contains(id)
        }
        let request = StudioQuotaRefresh(profiles: profiles, revisions: quotaProfileRevisions,
                                         excludingCachedAccountIDs: quotaAccountsAwaitingProfileReading,
                                         dropInCutoffs: dropInCutoffs,
                                         codexGeneration: studioCodexGeneration)
        activeStudioQuotaRefresh = request.id
        return request
    }

    func beginStudioQuotaRefresh(accounts: [ProviderAccount], historyStore: ResetHistoryStore?) async -> StudioQuotaRefresh {
        var request = beginStudioQuotaRefresh(accounts: accounts)
        guard let historyStore else { return request }
        guard displaySettings.isProviderEnabled(.codex) else { return request }
        let profiles = request.profiles.filter { $0.value.provider == .codex }
        let history = await Task.detached(priority: .utility) {
            profiles.mapValues { CodexQuotaHistoryCheck.read(for: $0, store: historyStore) }
        }.value
        for (id, check) in history where acceptsStudioQuota(accountID: id, provider: .codex, request: request) {
            guard let profile = profiles[id] else { continue }
            if check.readFailed {
                request.codexHistoryFailureIDs.insert(id)
                suppressCodexFallbacks(for: profile, restarting: true)
            } else {
                codexProfilesWithUnreadableHistory.remove(profile)
                codexServerQuotasDuringHistoryFailure.removeValue(forKey: profile)
            }
            if let cutoff = check.cutoff { rememberCodexFullQuotaCutoff(cutoff, for: profile, accountID: id) }
        }
        if activeStudioQuotaRefresh == request.id {
            liveSnapshot = snapshotWithQuotas(liveSnapshot.providers.filter { !studioQuotaWasSuperseded($0.value) },
                                             from: liveSnapshot)
            fetchResults.removeAll { $0.quota.map(studioQuotaWasSuperseded) == true }
        }
        return request
    }

    private func suppressCodexFallbacks(for profile: ResetProfileKey, restarting: Bool = false) {
        let newlyBlocked = codexProfilesWithUnreadableHistory.insert(profile).inserted
        guard newlyBlocked || restarting else { return }
        codexServerQuotasDuringHistoryFailure.removeValue(forKey: profile)
        studioCodexPartials.removeValue(forKey: profile)
        studioCodexFullDates.removeValue(forKey: profile)
        studioCodexReplacements.removeValue(forKey: profile)
        studioSnapshotCacheEntry = nil
    }

    private func rememberCodexFullQuotaCutoff(_ cutoff: Date, for profile: ResetProfileKey, accountID: String) {
        guard codexFullQuotaCutoffs[profile].map({ $0 < cutoff }) ?? true else { return }
        codexFullQuotaCutoffs[profile] = cutoff
        if studioCodexFullDates[profile].map({ $0 <= cutoff }) == true { studioCodexFullDates.removeValue(forKey: profile) }
        if let partial = studioCodexPartials[profile],
           partial.observedAt < cutoff || (partial.observedAt == cutoff && partial.source != .codexAppServer) {
            studioCodexPartials.removeValue(forKey: profile)
        }
        if let quota = reverifiedSavedQuotas[accountID], studioQuotaWasSuperseded(quota) {
            reverifiedSavedQuotas.removeValue(forKey: accountID)
        }
        studioSnapshotCacheEntry = nil
    }

    private func acceptsStudioQuota(accountID: String, provider: TrackedProvider, request: StudioQuotaRefresh) -> Bool {
        activeStudioQuotaRefresh == request.id && quotaRequestStillMatches(accountID: accountID, provider: provider, request: request)
    }

    private func quotaRequestStillMatches(accountID: String, provider: TrackedProvider, request: StudioQuotaRefresh) -> Bool {
        guard request.revisions[accountID] == quotaProfileRevisions[accountID] else { return false }
        let account = accounts.first { $0.id == accountID }
        if provider == .codex || provider == .claude {
            guard let account, account.provider == provider, let profile = request.profiles[accountID] else { return false }
            return ResetProfileKey(account: account) == profile && displaySettings.isProviderEnabled(provider)
        }
        return request.profiles[accountID] == nil && (account == nil || account?.provider == provider)
    }

    private func quotaWasCleared(_ quota: ProviderQuota) -> Bool {
        guard let clearedAt = clearedQuotaBefore[quota.id] else { return false }
        return quota.updatedAt.map { $0 <= clearedAt } ?? true
    }

    private func profileBoundStudioQuota(_ result: ProviderFetchResult, account: ProviderAccount, at now: Date) -> ProviderQuota? {
        guard let quota = result.quota, quota.provider == account.provider, quota.accountID == account.id,
              quota.hasValidTiming(at: now), let observedAt = quota.updatedAt, observedAt <= now,
              !studioQuotaWasSuperseded(quota), !quotaWasCleared(quota) else { return nil }
        switch (account.provider, result.source) {
        case (.codex, .codexAppServer), (.codex, .codexSessionLog), (.claude, .claudeCodeUsage), (.claude, .claudeOAuthAPI):
            return quota
        case (.claude, .claudeLocalCache):
            // ClaudeSources uses the explicit directory first, even for the primary ID.
            let scoped = account.isDefault || account.expandedConfigDirectoryURL != nil
            let age = now.timeIntervalSince(observedAt)
            let savedCurrentWeek = age < 7 * 86_400 && quota.weekly.resetsAt.map { $0 > now } == true
            return scoped && (age < StandaloneQuotaFetcher.claudeUsageInterval || savedCurrentWeek) ? quota : nil
        default:
            return nil
        }
    }

    private func applyStudioQuotaResult(_ result: ProviderFetchResult, request: StudioQuotaRefresh,
                                        quotas: inout [String: ProviderQuota], at now: Date) -> ProviderFetchResult? {
        let id = result.accountID
        guard acceptsStudioQuota(accountID: id, provider: result.provider, request: request) else { return nil }
        guard let profile = request.profiles[id], let account = accounts.first(where: { $0.id == id }) else {
            guard let quota = result.quota else {
                if result.source == .unavailable, invalidatedSavedQuotaIDs.contains(id), let visible = quotas[id],
                   reusableReverifiedQuota(visible, at: now) == nil {
                    quotas.removeValue(forKey: id)
                }
                return result
            }
            guard quota.id == id, quota.provider == result.provider, !quotaWasCleared(quota) else { return nil }
            if invalidatedSavedQuotaIDs.contains(id) {
                guard displayAccounts.contains(where: { $0.id == id && $0.provider == quota.provider }),
                      let observedAt = quota.updatedAt, observedAt <= now, quota.hasValidTiming(at: now) else { return nil }
                if result.source == .cached {
                    guard let witness = reverifiedSavedQuotas[id],
                          let verified = reusableReverifiedQuota(witness, at: now) else { return nil }
                    quotas[id] = verified
                    return ProviderFetchResult(provider: result.provider, accountID: id, accountLabel: result.accountLabel,
                                               quota: verified, source: .cached, elapsedMs: result.elapsedMs, note: result.note)
                }
                guard result.source.isStandalone,
                      result.source != .localDropIn || request.dropInCutoffs[id].map({ observedAt > $0 }) == true,
                      reverifiedSavedQuotas[id]?.updatedAt.map({ $0 <= observedAt }) ?? true else { return nil }
                rememberReverifiedSavedQuota(quota, at: now)
                quotas[id] = StandaloneQuotaFetcher.newerReading(quota, quotas[id])
            }
            if result.source != .cached { quotaAccountsAwaitingProfileReading.remove(id) }
            guard !quotaAccountsAwaitingProfileReading.contains(id) else { return nil }
            return result
        }
        if account.provider == .codex {
            if let cutoff = result.codexFullQuotaCutoff {
                rememberCodexFullQuotaCutoff(cutoff, for: profile, accountID: id)
            }
            if result.codexHistoryReadFailed { suppressCodexFallbacks(for: profile) }
            if codexProfilesWithUnreadableHistory.contains(profile) {
                guard fetchPreferences.credentialUseAllowed, result.verifiedCodexServerProfile == profile,
                      result.source == .codexAppServer else {
                    if let existing = quotas[id], studioQuotaWasSuperseded(existing) { quotas.removeValue(forKey: id) }
                    return ProviderFetchResult(provider: .codex, accountID: id, accountLabel: result.accountLabel,
                                               quota: nil, source: .unavailable, elapsedMs: result.elapsedMs, note: result.note)
                }
                if let quota = result.quota, quota.provider == .codex, quota.id == id,
                   quota.hasValidTiming(at: now), let observedAt = quota.updatedAt, observedAt <= now, !quotaWasCleared(quota) {
                    codexServerQuotasDuringHistoryFailure[profile] = quota
                }
            }
            if let existing = quotas[id], studioQuotaWasSuperseded(existing) { quotas.removeValue(forKey: id) }
        }
        let full = profileBoundStudioQuota(result, account: account, at: now)
        if full == nil, let fallback = quotas[id], !canReuseStudioQuota(fallback, at: now) {
            quotas.removeValue(forKey: id)
        }
        if let full {
            quotas[id] = StandaloneQuotaFetcher.newerReading(full, quotas[id])
            quotaAccountsAwaitingProfileReading.remove(id)
            rememberReverifiedSavedQuota(full, at: now)
            if result.provider == .codex, let observedAt = quotas[id]?.updatedAt {
                acceptStudioCodexFull(at: observedAt, profile: profile)
            }
            if result.provider == .claude { studioClaudePartials.removeValue(forKey: profile) }
        }
        if let reading = result.claudePartialQuota,
           account.provider == .claude, reading.profile == profile, dataMode == .live,
           (reading.source == .claudeLocalCache || fetchPreferences.effectiveClaudeOAuth),
           reading.observedAt <= now, clearedQuotaBefore[id].map({ $0 < reading.observedAt }) ?? true,
           quotas[id]?.updatedAt.map({ $0 <= reading.observedAt }) ?? true,
           studioClaudePartials[profile].map({ $0.observedAt < reading.observedAt }) ?? true {
            if clockNow < reading.observedAt { clockNow = reading.observedAt }
            studioClaudePartials[profile] = reading
            studioSnapshotCacheEntry = nil
        }
        acceptStudioCodexResult(result, profile: profile, generation: request.codexGeneration, at: now)
        if let latest = quotas[id], studioQuotaWasSuperseded(latest) { quotas.removeValue(forKey: id) }
        if let saved = reverifiedSavedQuotas[id], studioQuotaWasSuperseded(saved) { reverifiedSavedQuotas.removeValue(forKey: id) }
        let isSavedClaude = result.source == .claudeLocalCache && full?.updatedAt.map {
            now.timeIntervalSince($0) >= StandaloneQuotaFetcher.claudeUsageInterval
        } == true
        guard result.quota != nil, isSavedClaude || full == nil || full?.updatedAt != quotas[id]?.updatedAt else { return result }
        // The fetcher's ID-keyed cache cannot establish the profile of a reading.
        let trusted = quotas[id]
        return ProviderFetchResult(provider: result.provider, accountID: id, accountLabel: result.accountLabel,
                                   quota: trusted, source: trusted == nil ? .unavailable : .cached,
                                   elapsedMs: result.elapsedMs, note: nil)
    }

    func applyStudioQuotaProgress(_ result: ProviderFetchResult, request: StudioQuotaRefresh, at now: Date) {
        var quotas = liveSnapshot.providers
        guard let accepted = applyStudioQuotaResult(result, request: request, quotas: &quotas, at: now) else { return }
        if request.profiles[result.accountID] == nil, !invalidatedSavedQuotaIDs.contains(result.accountID),
           let quota = accepted.quota, quota.hasValidTiming(at: now) {
            quotas[result.accountID] = quota
        }
        if quotas != liveSnapshot.providers {
            liveSnapshot = PaceSnapshot(generatedAt: liveSnapshot.generatedAt ?? now, providers: quotas,
                                        isLiveData: !quotas.isEmpty, settings: displaySettings,
                                        customProviders: liveSnapshot.customProviders)
        }
        fetchResults.removeAll { $0.accountID == accepted.accountID }
        fetchResults.append(accepted)
    }

    func finishStudioQuotaRefresh(_ snapshot: PaceSnapshot, results: [ProviderFetchResult],
                                          request: StudioQuotaRefresh, at now: Date) -> PaceSnapshot? {
        guard activeStudioQuotaRefresh == request.id else { return nil }
        defer { activeStudioQuotaRefresh = nil }
        completedStudioQuotaRefresh = request.id
        // Only in-process full readings are available as fallback for these providers.
        var quotas = liveSnapshot.providers.filter { id, quota in
            guard !quotaAccountsAwaitingProfileReading.contains(id),
                  request.profiles[id] != nil, !studioQuotaWasSuperseded(quota), !quotaWasCleared(quota),
                  acceptsStudioQuota(accountID: id, provider: quota.provider, request: request) else { return false }
            return canReuseStudioQuota(quota, at: now)
        }
        let accepted = results.compactMap { applyStudioQuotaResult($0, request: request, quotas: &quotas, at: now) }
        fetchResults = accepted
        for (id, quota) in snapshot.providers where quota.provider != .codex && quota.provider != .claude
            && !quotaAccountsAwaitingProfileReading.contains(id) && !quotaWasCleared(quota)
            && acceptsStudioQuota(accountID: id, provider: quota.provider, request: request) {
            if invalidatedSavedQuotaIDs.contains(id) {
                // This was an outage fallback from the fetcher's merge. Keep the failed source.
                guard quotas[id] == nil, accepted.contains(where: {
                    $0.accountID == id && $0.provider == quota.provider && $0.source == .unavailable && $0.quota == nil
                }) else { continue }
                if let verified = reusableReverifiedQuota(quota, at: now) {
                    quotas[id] = verified
                } else if canPreserveNewerPublication(quota, generatedAt: snapshot.generatedAt, at: now),
                          let witness = reverifiedSavedQuotas[id] {
                    quotas[id] = reusableReverifiedQuota(witness, at: now)
                }
            } else {
                quotas[id] = quota
            }
        }
        return PaceSnapshot(generatedAt: snapshot.generatedAt, providers: quotas, isLiveData: !quotas.isEmpty,
                            settings: displaySettings, customProviders: snapshot.customProviders).naming(accounts)
    }

    func studioLiveReadingsForAlerts(_ snapshot: PaceSnapshot, at now: Date) -> PaceSnapshot {
        let readings = snapshot.providers.filter { id, quota in
            guard !studioQuotaWasSuperseded(quota),
                  StandaloneQuotaFetcher.canEvaluateAlerts(quota, results: fetchResults, at: now) else { return false }
            guard invalidatedSavedQuotaIDs.contains(id), quota.provider != .codex, quota.provider != .claude else { return true }
            return fetchResults.contains { result in
                result.accountID == id && result.source.isStandalone
                    && result.quota.map { SnapshotStore.sameStoredQuota(quota, $0) } == true
            }
        }
        return snapshotWithQuotas(readings, from: snapshot)
    }

    func showsSavedQuotaOnly(_ quota: ProviderQuota) -> Bool {
        guard quota.provider != .codex, quota.provider != .claude, invalidatedSavedQuotaIDs.contains(quota.id) else {
            return false
        }
        return fetchResults.contains { result in
            guard result.accountID == quota.id, result.provider == quota.provider else { return false }
            if result.source == .cached { return result.quota.map { SnapshotStore.sameStoredQuota(quota, $0) } == true }
            return result.source == .unavailable && result.quota == nil && matchingReverifiedQuota(quota) != nil
        }
    }

    private func rememberReverifiedSavedQuota(_ quota: ProviderQuota, at now: Date) {
        guard invalidatedSavedQuotaIDs.contains(quota.id) else { return }
        reverifiedSavedQuotas[quota.id] = StandaloneQuotaFetcher.newerReading(quota, reverifiedSavedQuotas[quota.id])
        if firstQuotaVerificationAfterChange[quota.id] == nil { firstQuotaVerificationAfterChange[quota.id] = now }
    }

    private func savedStudioQuotas(in snapshot: PaceSnapshot?, at now: Date) -> [String: ProviderQuota] {
        guard let snapshot else { return [:] }
        return snapshot.providers.filter { id, quota in
            guard !quotaWasCleared(quota), !studioQuotaWasSuperseded(quota) else { return false }
            guard invalidatedSavedQuotaIDs.contains(id) else { return true }
            return matchingReverifiedQuota(quota) != nil
                || canPreserveNewerPublication(quota, generatedAt: snapshot.generatedAt, at: now)
        }
    }

    // A newer publication can survive a write, but the file cannot verify a Studio mapping.
    private func canPreserveNewerPublication(_ quota: ProviderQuota, generatedAt: Date?, at now: Date) -> Bool {
        guard quota.provider != .codex, quota.provider != .claude,
              !quotaAccountsAwaitingProfileReading.contains(quota.id), !quotaWasCleared(quota),
              displayAccounts.contains(where: { $0.id == quota.id && $0.provider == quota.provider }),
              let witness = reverifiedSavedQuotas[quota.id], let verifiedAt = witness.updatedAt,
              let firstVerified = firstQuotaVerificationAfterChange[quota.id], let observed = quota.updatedAt,
              let generatedAt, generatedAt <= now, observed <= generatedAt else { return false }
        return observed.timeIntervalSince1970 > max(verifiedAt.timeIntervalSince1970, firstVerified.timeIntervalSince1970)
    }

    private func matchingReverifiedQuota(_ quota: ProviderQuota) -> ProviderQuota? {
        guard displayAccounts.contains(where: { $0.id == quota.id && $0.provider == quota.provider }),
              let verified = reverifiedSavedQuotas[quota.id], SnapshotStore.sameStoredQuota(quota, verified) else { return nil }
        return verified
    }

    private func reusableReverifiedQuota(_ quota: ProviderQuota, at now: Date) -> ProviderQuota? {
        guard !quotaAccountsAwaitingProfileReading.contains(quota.id), !quotaWasCleared(quota),
              let verified = matchingReverifiedQuota(quota), canReuseStudioQuota(verified, at: now) else { return nil }
        return verified
    }

    private func canReuseStudioQuota(_ quota: ProviderQuota, at now: Date) -> Bool {
        guard let observedAt = quota.updatedAt, observedAt <= now, quota.hasValidTiming(at: now) else { return false }
        return StandaloneQuotaFetcher.canRetainReading(quota, snapshotDate: nil, at: now)
    }

    @discardableResult
    func persistStudioQuotaRefresh(
        _ verified: PaceSnapshot, results: [ProviderFetchResult], request: StudioQuotaRefresh, at now: Date,
        to destination: URL = SnapshotPaths.hostNormalizedSnapshotURL, forceWrite: Bool = false
    ) throws -> Bool {
        guard activeStudioQuotaRefresh == nil, completedStudioQuotaRefresh == request.id else { return false }
        // Consume this publication once. A later refresh, forget or remap cannot replay it.
        completedStudioQuotaRefresh = nil
        return try SnapshotStore.updateStudioSnapshot(at: destination, now: now, forceWrite: forceWrite) { existing in
            let configuredIDs = Set(accounts.map(\.id) + verified.customProviders.map(\.id))
            let previous = existing.map { snapshotWithQuotas(savedStudioQuotas(in: $0, at: now), from: $0) }
            var quotas = StandaloneQuotaFetcher.mergedQuotaReadings([], previous: previous, configuredIDs: configuredIDs,
                                                                   excludingCachedAccountIDs: [], now: now)
            // A legacy hook can supply the shared snapshot for an unchanged account, without certifying a Studio profile.
            for result in results where result.source == .localDropIn && !invalidatedSavedQuotaIDs.contains(result.accountID) {
                guard let quota = result.quota, quota.id == result.accountID, quota.provider == result.provider,
                      verified.providers[quota.id] == nil, !studioQuotaWasSuperseded(quota),
                      !quotaWasCleared(quota), quota.hasValidTiming(at: now),
                      quotaRequestStillMatches(accountID: quota.id, provider: quota.provider, request: request) else { continue }
                quotas[quota.id] = StandaloneQuotaFetcher.newerReading(quota, quotas[quota.id])
            }
            for (id, quota) in verified.providers {
                guard quotaRequestStillMatches(accountID: id, provider: quota.provider, request: request),
                      !quotaWasCleared(quota), !studioQuotaWasSuperseded(quota) else { continue }
                quotas[id] = StandaloneQuotaFetcher.newerReading(quota, quotas[id])
            }
            guard !quotas.isEmpty else { return nil }
            let names = accounts.filter { account in
                guard let prior = existing?.providers[account.id], let selected = quotas[account.id],
                      canPreserveNewerPublication(prior, generatedAt: existing?.generatedAt, at: now) else { return true }
                return !SnapshotStore.sameStoredQuota(prior, selected)
            }
            let generatedAt = max(verified.generatedAt ?? now, existing?.generatedAt ?? .distantPast)
            return PaceSnapshot(generatedAt: generatedAt, providers: quotas, isLiveData: true,
                                settings: displaySettings, customProviders: verified.customProviders).naming(names)
        }
    }

    @discardableResult
    func persistStudioDisplaySettings(at now: Date, to destination: URL = SnapshotPaths.hostNormalizedSnapshotURL) throws -> Bool {
        liveSnapshot = liveSnapshot.withSettings(displaySettings)
        return try SnapshotStore.updateStudioSnapshot(at: destination, now: now) { existing in
            guard let existing else { return nil }
            let quotas = savedStudioQuotas(in: existing, at: now)
            guard !quotas.isEmpty else { return nil }
            return snapshotWithQuotas(quotas, from: existing).withSettings(displaySettings)
        }
    }

    @discardableResult
    func clearStudioQuota(accountID: String, at now: Date, to destination: URL = SnapshotPaths.hostNormalizedSnapshotURL) throws -> Bool {
        clearedQuotaBefore[accountID] = now
        invalidatedSavedQuotaIDs.insert(accountID)
        reverifiedSavedQuotas.removeValue(forKey: accountID)
        firstQuotaVerificationAfterChange.removeValue(forKey: accountID)
        quotaProfileRevisions[accountID] = UUID()
        quotaAccountsAwaitingProfileReading.insert(accountID)
        if let account = accounts.first(where: { $0.id == accountID }), let profile = codexProfile(for: account) {
            studioCodexPartials.removeValue(forKey: profile)
            studioCodexFullDates.removeValue(forKey: profile)
            studioCodexReplacements.removeValue(forKey: profile)
            codexServerQuotasDuringHistoryFailure.removeValue(forKey: profile)
        }
        if let account = accounts.first(where: { $0.id == accountID && $0.provider == .claude }),
           let profile = ResetProfileKey(account: account) { studioClaudePartials.removeValue(forKey: profile) }
        fetchResults.removeAll { $0.accountID == accountID }
        liveSnapshot = snapshotWithQuotas(liveSnapshot.providers.filter { $0.key != accountID }, from: liveSnapshot)
        return try SnapshotStore.updateStudioSnapshot(at: destination, now: now) { existing in
            guard let existing else { return nil }
            let quotas = savedStudioQuotas(in: existing, at: now).filter { $0.key != accountID }
            guard !quotas.isEmpty else { return nil }
            return snapshotWithQuotas(quotas, from: existing)
        }
    }

    @discardableResult
    func addAccount(for provider: TrackedProvider, label: String = "") -> ProviderAccount? {
        guard !provider.isCustom else {
            showToast("Custom providers use a single drop-in JSON file")
            return nil
        }
        guard let added = ProviderAccountStore.addAccount(for: provider, label: label, to: accounts) else {
            showToast("Up to \(ProviderAccountStore.maxAccountsPerProvider) accounts per provider")
            return nil
        }
        detailAccountID = added.account.id
        accounts = added.accounts
        ProviderAccountStore.saveToDefaults(accounts)
        showToast("Added a new \(provider.displayName) account")
        Task { await refreshNow(forceReload: true) }
        return added.account
    }

    /// An empty name restores the default. Widgets and synced devices read the saved
    /// snapshot, so it is rewritten right away instead of waiting for the next refresh.
    func renameAccount(_ account: ProviderAccount, to name: String) {
        var renamed = account
        renamed.label = name
        updateAccount(renamed)
        liveSnapshot = liveSnapshot.naming(accounts)
        do {
            if try SnapshotStore.renameStoredReadings(accounts) {
                WidgetCenter.shared.reloadAllTimelines()
            }
        } catch {
            showToast("Name saved, but widgets could not be updated: \(error.localizedDescription)")
        }
        StatusBarBridge.shared.notifyChanged()
    }

    func updateAccount(_ account: ProviderAccount) {
        guard let idx = accounts.firstIndex(where: { $0.id == account.id }) else { return }
        let previousProfile = ResetProfileKey(account: accounts[idx])
        accounts[idx] = ProviderAccount(
            id: account.id,
            provider: account.provider,
            label: account.label,
            configDirectory: account.configDirectory,
            customDropInPath: account.customDropInPath
        )
        accounts = ProviderAccountStore.sorted(accounts)
        ProviderAccountStore.saveToDefaults(accounts)
        if usesLiveData, previousProfile != accounts.first(where: { $0.id == account.id }).flatMap(ResetProfileKey.init(account:)) {
            // Remove the previous profile's shared quota even if Studio closes before the next refresh.
            do {
                if try persistStudioDisplaySettings(at: Date()) { WidgetCenter.shared.reloadAllTimelines() }
            } catch {
                showToast("Could not clear previous profile quota: \(error.localizedDescription)")
            }
        }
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
        if usesLiveData { forgetQuota(accountID: id) }
        var menuBarChanged = false
        if menuBarPrefs.selectedAccountID == id {
            menuBarPrefs.selectedAccountID = target.provider.rawValue
            menuBarChanged = true
        }
        if var paceIDs = menuBarPrefs.paceDotAccountIDs, paceIDs.contains(id) {
            paceIDs.removeAll { $0 == id }
            menuBarPrefs.paceDotAccountIDs = paceIDs
            menuBarChanged = true
        }
        if var orderIDs = menuBarPrefs.accountOrderIDs, orderIDs.contains(id) {
            orderIDs.removeAll { $0 == id }
            menuBarPrefs.accountOrderIDs = orderIDs
            menuBarChanged = true
        }
        if menuBarChanged {
            saveMenuBarPrefs()
        }
        showToast("Removed account")
        Task { await refreshNow(forceReload: true) }
    }

    /// Drops an account's reading immediately so an explicit Disconnect/Clear is not
    /// resurrected by the fetcher's 15-minute transient-failure fallback.
    func forgetQuota(accountID: String) {
        guard usesLiveData else { return }
        do {
            if try clearStudioQuota(accountID: accountID, at: Date()) { WidgetCenter.shared.reloadAllTimelines() }
        } catch {
            showToast("Could not clear saved quota: \(error.localizedDescription)")
        }
        StatusBarBridge.shared.notifyChanged()
    }

    func applyDisplaySettings() {
        guard usesLiveData else {
            liveSnapshot = liveSnapshot.withSettings(displaySettings)
            return
        }
        displaySettings.saveToDefaults()
        do {
            if try persistStudioDisplaySettings(at: Date()) { WidgetCenter.shared.reloadAllTimelines() }
        } catch {
            showToast("Snapshot save failed: \(error.localizedDescription)")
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
        guard usesLiveData else { return }
        if isSyncing {
            // Coalesce overlapping requests (watcher + timer) instead of dropping them,
            // and preserve whether the queued request actually needs a forced fetch.
            pendingRefresh = true
            pendingForceRefresh = pendingForceRefresh || forceReload
            return
        }
        isSyncing = true
        defer {
            activeStudioQuotaRefresh = nil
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
        let refreshAccounts = accounts
        let request = await beginStudioQuotaRefresh(accounts: refreshAccounts, historyStore: resetHistoryStore)
        let (snap, results) = await StandaloneQuotaFetcher.fetchAll(
            preferences: fetchPreferences,
            now: fetchNow,
            forceRefresh: forceReload,
            accounts: refreshAccounts,
            excludingCachedAccountIDs: request.excludingCachedAccountIDs,
            excludingUnboundInputsAccountIDs: invalidatedSavedQuotaIDs,
            dropInCutoffs: request.dropInCutoffs,
            codexHistoryFailureIDs: request.codexHistoryFailureIDs,
            onPartial: { [weak self] result in
                Task { @MainActor [weak self] in
                    self?.applyStudioQuotaProgress(result, request: request, at: Date())
                }
            }
        )
        let totalMs = Int((CFAbsoluteTimeGetCurrent() - start) * 1000)

        clockNow = Date()
        lastCheck = clockNow
        guard let withSettings = finishStudioQuotaRefresh(snap, results: results, request: request, at: clockNow) else { return }
        lastSyncMs = totalMs
        liveSnapshot = withSettings
        do {
            if try persistStudioQuotaRefresh(withSettings, results: results, request: request, at: clockNow, forceWrite: forceReload) {
                WidgetCenter.shared.reloadAllTimelines()
            }
        } catch {
            showToast("Snapshot save failed: \(error.localizedDescription)")
        }

        if withSettings.isLiveData {
            let alertSnapshot = studioLiveReadingsForAlerts(withSettings, at: clockNow)
            let activeCount = fetchResults.filter { $0.quota != nil && alertSnapshot.providers[$0.accountID] != nil }.count
            let clock = String(formatClockSeconds(clockNow).prefix(5))
            lastSyncSummary = activeCount > 0 ? "\(activeCount) live · updated \(clock)" : "No live provider detected"
            if alertSnapshot.isLiveData {
                QuotaNotificationManager.shared.evaluate(
                    snapshot: alertSnapshot,
                    notifPrefs: notificationPrefs,
                    displaySettings: displaySettings,
                    now: clockNow
                )
            }
        } else {
            lastSyncSummary = "No live provider detected"
        }
        reloadResetEvidence()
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
              let data = try? SnapshotStore.encodeNormalized(liveSnapshot.naming(accounts).withSettings(displaySettings)),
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
                self?.runScheduledAutomaticUpdateCheckIfNeeded()
                self?.refreshCodexPublicSignalsIfNeeded()
                StatusBarBridge.shared.notifyChanged()
            }
        }
        scheduleAutoRefreshTimer()
    }

    private var automaticSyncNotBefore: Date? {
        guard generalPrefs.lowPowerModeThrottle, ProcessInfo.processInfo.isLowPowerModeEnabled else {
            return nil
        }
        return liveSnapshot.generatedAt?.addingTimeInterval(30 * 60)
    }

    /// The next eligible tick while the app runs. Background sync is scheduled by launchd.
    func nextInAppSyncDate(at now: Date) -> Date? {
        guard !AppVariant.isDev, let timer = autoRefreshTimer, timer.isValid else { return nil }
        let next = timer.fireDate
        guard let eligible = automaticSyncNotBefore, next < eligible else {
            return max(next, now)
        }

        let interval = timer.timeInterval
        let ticks = ceil(eligible.timeIntervalSince(next) / interval)
        return max(next.addingTimeInterval(ticks * interval), now)
    }

    private func scheduleAutoRefreshTimer() {
        autoRefreshTimer?.invalidate()
        let baseSec = Double(generalPrefs.refreshInterval.rawValue)
        autoRefreshTimer = Timer.scheduledTimer(withTimeInterval: baseSec, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                if let eligible = self.automaticSyncNotBefore, Date() < eligible {
                    return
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
        .focusEffectDisabled()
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
            .blur(radius: model.isSettingsPresented ? 6 : 0)
            .allowsHitTesting(!model.isSettingsPresented)
            .animation(.easeInOut(duration: 0.18), value: model.isSettingsPresented)

            if model.isSettingsPresented {
                SettingsOverlayView(model: model)
                    .transition(.opacity)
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
        .overlay {
            if DevBuild.isMarked {
                VStack(alignment: .trailing, spacing: 6) {
                    DevBuildStripe()
                    DevBuildBadge()
                        .frame(maxWidth: 460, alignment: .trailing)
                        .padding(.trailing, 12)
                    Spacer(minLength: 0)
                }
                .frame(maxWidth: .infinity, alignment: .trailing)
                .ignoresSafeArea()
                .allowsHitTesting(false)
            }
        }
        .animation(.easeInOut(duration: 0.2), value: model.isOnboardingPresented)
        .animation(.easeInOut(duration: 0.18), value: model.isSettingsPresented)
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
            OverviewPane(model: model, resetEvidence: model.resetEvidence)
        case .widgets:
            WidgetsGalleryPane(model: model)
        case .customize:
            OverviewPane(model: model, resetEvidence: model.resetEvidence)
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

// MARK: - Account naming

/// A pending rename, or a new account when `account` is nil.
struct AccountNameRequest: Identifiable {
    let provider: TrackedProvider
    let account: ProviderAccount?
    var id: String { account?.id ?? "new-\(provider.rawValue)" }
}

struct AccountNameSheet: View {
    let request: AccountNameRequest
    let onSave: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var name: String

    init(request: AccountNameRequest, onSave: @escaping (String) -> Void) {
        self.request = request
        self.onSave = onSave
        _name = State(initialValue: request.account?.customName ?? "")
    }

    private var isNew: Bool { request.account == nil }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(isNew ? "Add \(request.provider.displayName) account" : "Rename account")
                .studioHeading(17)
            TextField("Account name, e.g. Work", text: $name)
                .textFieldStyle(.roundedBorder)
                .onSubmit(save)
                .onChange(of: name) { _, value in
                    if value.count > 32 { name = String(value.prefix(32)) }
                }
            Text("Shown in the menu bar popover, widgets and synced devices. Leave empty to use the default name.")
                .font(.caption)
                .foregroundStyle(StudioTheme.muted)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button(isNew ? "Add account" : "Save", action: save).keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 340)
    }

    private func save() {
        onSave(name)
        dismiss()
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
                            model.nameRequest = AccountNameRequest(provider: provider, account: nil)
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
                Text(account.displayName)
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(StudioTheme.ink)
                    .lineLimit(1)
                if account.isDefault {
                    StudioPill(text: "Primary", color: StudioTheme.accentBlue)
                }
                if !provider.isCustom {
                    Button {
                        model.nameRequest = AccountNameRequest(provider: provider, account: account)
                    } label: {
                        Image(systemName: "pencil")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(StudioTheme.muted)
                    }
                    .buttonStyle(.plain)
                    .help("Rename this account")
                    .accessibilityLabel("Rename \(account.displayName)")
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
                            .disabled(AppVariant.isDev && provider.connectionStyle == .openRouterSignIn)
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
                Button("Credential-free mode is on · Open Security") {
                    model.openSettings(.security)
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
                Button("Security") {
                    model.openSettings(.security)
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
