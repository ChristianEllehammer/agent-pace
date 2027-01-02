import AppKit
import SwiftUI

/// Set while the process is rendering deterministic offscreen snapshots.
/// Views with appear-time animations can use this to start in their final state.
enum SnapshotRendering {
    static var isActive = false
}

@MainActor
enum OffscreenSnapshots {
    static let fixtureNow = Date(timeIntervalSince1970: 1_767_225_600)

    enum CodexFixture {
        case standard, partial, go, proWeekly

        var plan: ResetPlan {
            switch self {
            case .standard, .partial: .plus
            case .go: .go
            case .proWeekly: .pro200
            }
        }

        var supportedWindow: ResetWindow? {
            switch self {
            case .standard, .partial: nil
            case .go: .monthly
            case .proWeekly: .weekly
            }
        }
    }

    static let usage = """
    usage: AgentPace --export-snapshot <surface> <output.png> [options]
    surfaces:
      studio | overview
      providers
      provider:<codex|claude|antigravity|copilot|openrouter>
      accounts:<codex|claude|antigravity|copilot|openrouter>
      account-name:<new|rename>
      widgets
      pacing
      settings | settings:<general|appearance|menuBar|alerts|sync|security|about>
      onboarding | onboarding:<welcome|providers|menuBar|background|finish>
      popover | popover:list
      menubar
      connect:openrouter
      update | update:<single|many|about|about-many>
    options:
      --dark | --light     color scheme (default: light)
      --scenario <name>    realistic (default) | burningHot | freshReset | empty
      --width <pt> --height <pt>
      --scale <factor>     output scale (default: 2)
      --demo-accounts      name the primary Codex account and add a second one
      --demo-reset-evidence  add synthetic reset history and divergent named accounts
                             select with provider:<account-id> or pacing:<account-id>
      --demo-reset-evidence-stale  use that fixture with a stale primary Codex credit check
      --demo-partial-codex  use the reset fixture with only a Weekly reading for primary Codex
      --demo-codex-go      use the reset fixture with a verified Go Monthly reading
      --demo-codex-pro-weekly  use the reset fixture with a verified Pro 200 Weekly reading
      --demo-public-signals <off|quiet|signal|outage|error>
                             set the Codex public reset signals card fixture
      --menubar-style <stacked|single|dots|icon|appIcon>
                             set the menu bar display style for settings/menubar snapshots
      --menubar-accounts <id1,id2,...>
                             select specific account IDs for the pace dots menu bar style
      --menubar-dot-mode <single|windows|bars>
                             choose the per-provider indicator inside pace dots mode
      --hide-provider-icons  hide provider logos in demo snapshots
      --popover-summary <on|off>
                             show or hide the top pace summary bar in popover snapshots
      --popover-subnames <badge+name|badge|duplicates|always>
                             choose account subname / duplicate badge style in popover snapshots
      --weekly             start Pacing snapshots on the Weekly window
    """

    static func run(arguments: [String]) -> Int32 {
        if arguments.contains("--list-snapshots") {
            print(usage)
            return 0
        }
        guard let flagIndex = arguments.firstIndex(of: "--export-snapshot") else {
            fputs(usage + "\n", stderr)
            return 2
        }
        let rest = Array(arguments[(flagIndex + 1)...])
        guard rest.count >= 2, !rest[0].hasPrefix("--") else {
            fputs(usage + "\n", stderr)
            return 2
        }
        let surface = rest[0]
        let outputPath = rest[1]

        var dark = false
        var scenario = "realistic"
        var width: CGFloat?
        var height: CGFloat?
        var scale: CGFloat = 2.0
        var demoAccounts = false
        var demoResetEvidence = false
        var staleResetCredits = false
        var codexFixture: CodexFixture = .standard
        var publicSignalsFixture: String? = nil
        var menuBarStyleOverride: MenuBarDisplayStyle? = nil
        var menuBarAccountIDsOverride: [String]? = nil
        var menuBarDotModeOverride: MenuBarPaceDotMode? = nil
        var popoverSummaryOverride: Bool? = nil
        var hideProviderIcons = false
        var popoverSubnamesOverride: PopoverAccountSubnameMode? = nil
        var startPacingWeekly = false

        let options = Array(rest.dropFirst(2))
        var index = 0
        while index < options.count {
            let option = options[index]
            switch option {
            case "--dark":
                dark = true
            case "--light":
                dark = false
            case "--scenario":
                index += 1
                guard index < options.count else { return fail("--scenario requires a value") }
                scenario = options[index]
            case "--width":
                index += 1
                guard index < options.count, let value = Double(options[index]), value > 0 else {
                    return fail("--width requires a positive number")
                }
                width = CGFloat(value)
            case "--height":
                index += 1
                guard index < options.count, let value = Double(options[index]), value > 0 else {
                    return fail("--height requires a positive number")
                }
                height = CGFloat(value)
            case "--scale":
                index += 1
                guard index < options.count, let value = Double(options[index]), value > 0 else {
                    return fail("--scale requires a positive number")
                }
                scale = CGFloat(value)
            case "--demo":
                break
            case "--demo-accounts":
                demoAccounts = true
            case "--demo-reset-evidence":
                demoResetEvidence = true
            case "--demo-reset-evidence-stale":
                demoResetEvidence = true
                staleResetCredits = true
            case "--demo-partial-codex":
                demoResetEvidence = true
                codexFixture = .partial
            case "--demo-codex-go":
                demoResetEvidence = true
                codexFixture = .go
            case "--demo-codex-pro-weekly":
                demoResetEvidence = true
                codexFixture = .proWeekly
            case "--demo-public-signals":
                index += 1
                guard index < options.count else { return fail("--demo-public-signals requires a value") }
                publicSignalsFixture = options[index].lowercased()
            case "--menubar-style":
                index += 1
                guard index < options.count else { return fail("--menubar-style requires a value") }
                switch options[index].lowercased() {
                case "stacked": menuBarStyleOverride = .stackedTwoLine
                case "single", "compact": menuBarStyleOverride = .singleLine
                case "dots", "pacedots", "pace-dots": menuBarStyleOverride = .paceDots
                case "icon", "icononly": menuBarStyleOverride = .iconOnly
                case "appicon", "app-icon", "all": menuBarStyleOverride = .appIcon
                default: return fail("unknown --menubar-style: \(options[index])")
                }
            case "--menubar-accounts":
                index += 1
                guard index < options.count else { return fail("--menubar-accounts requires a comma-separated list") }
                menuBarAccountIDsOverride = options[index]
                    .split(separator: ",")
                    .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                    .filter { !$0.isEmpty }
            case "--menubar-dot-mode":
                index += 1
                guard index < options.count else { return fail("--menubar-dot-mode requires a value") }
                switch options[index].lowercased() {
                case "single", "dot", "singledot": menuBarDotModeOverride = .singleDot
                case "windows", "dots", "windowdots": menuBarDotModeOverride = .windowDots
                case "bars", "minibars", "mini-bars": menuBarDotModeOverride = .miniBars
                default: return fail("unknown --menubar-dot-mode: \(options[index])")
                }
            case "--popover-summary":
                index += 1
                guard index < options.count else { return fail("--popover-summary requires on or off") }
                switch options[index].lowercased() {
                case "on", "true", "1", "show": popoverSummaryOverride = true
                case "off", "false", "0", "hide": popoverSummaryOverride = false
                default: return fail("unknown --popover-summary: \(options[index])")
                }
            case "--hide-provider-icons": hideProviderIcons = true
            case "--popover-subnames":
                index += 1
                guard index < options.count else { return fail("--popover-subnames requires a value") }
                switch options[index].lowercased() {
                case "badge+name", "both": popoverSubnamesOverride = .duplicatesBadgeAndText
                case "badge", "icon": popoverSubnamesOverride = .duplicatesBadge
                case "duplicates", "text": popoverSubnamesOverride = .duplicatesText
                case "always", "all": popoverSubnamesOverride = .always
                default: return fail("unknown --popover-subnames: \(options[index])")
                }
            case "--weekly":
                startPacingWeekly = true
            default:
                return fail("unknown option: \(option)")
            }
            index += 1
        }

        SnapshotRendering.isActive = true
        let scheme: ColorScheme = dark ? .dark : .light
        let appearance: WidgetAppearanceMode = dark ? .dark : .light
        // @AppStorage values read from the volatile argument domain without
        // touching the user's persistent preferences.
        UserDefaults.standard.setVolatileDomain(
            [
                "studioAppearance": appearance.rawValue,
                "studioSidebarProvidersExpanded": true,
            ],
            forName: UserDefaults.argumentDomain
        )
        NSApp.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)

        let snapshot: PaceSnapshot
        switch scenario.lowercased() {
        case "realistic", "balanced", "demo":
            snapshot = PaceSnapshot.demo(.realistic, now: fixtureNow)
        case "burninghot", "burning_hot", "heavy":
            snapshot = PaceSnapshot.demo(.burningHot, now: fixtureNow)
        case "freshreset", "fresh_reset":
            snapshot = PaceSnapshot.demo(.freshReset, now: fixtureNow)
        case "empty", "unavailable":
            snapshot = .unavailable
        default:
            return fail("unknown scenario: \(scenario)")
        }

        let model = makeDemoModel(snapshot: snapshot, appearance: appearance)
        if demoResetEvidence {
            do { try seedResetEvidence(into: model, staleCredits: staleResetCredits, codexFixture: codexFixture) }
            catch { return fail("invalid synthetic reset evidence: \(error)") }
        } else if demoAccounts {
            addDemoAccounts(to: model, provider: .codex)
        }
        if let publicSignalsFixture {
            switch publicSignalsFixture {
            case "off", "disabled":
                model.generalPrefs.codexPublicResetSignalsEnabled = false
                model.codexPublicSignalState = .disabled
            case "quiet":
                model.generalPrefs.codexPublicResetSignalsEnabled = true
                model.codexPublicSignalState = .loaded(CodexPublicSignalsClient.demoQuiet(now: model.clockNow))
            case "signal", "banked":
                model.generalPrefs.codexPublicResetSignalsEnabled = true
                model.codexPublicSignalState = .loaded(CodexPublicSignalsClient.demoActiveSignal(now: model.clockNow))
            case "outage", "degraded":
                model.generalPrefs.codexPublicResetSignalsEnabled = true
                model.codexPublicSignalState = .loaded(CodexPublicSignalsClient.demoOutage(now: model.clockNow))
            case "error", "failed":
                model.generalPrefs.codexPublicResetSignalsEnabled = true
                model.codexPublicSignalState = .failed(message: "Couldn’t reach codex-reset.com.", previous: nil)
            default:
                return fail("unknown --demo-public-signals state: \(publicSignalsFixture)")
            }
        }
        if let menuBarStyleOverride {
            model.menuBarPrefs.style = menuBarStyleOverride
        }
        if let menuBarAccountIDsOverride {
            model.menuBarPrefs.paceDotAccountIDs = menuBarAccountIDsOverride
        }
        if let menuBarDotModeOverride {
            model.menuBarPrefs.paceDotMode = menuBarDotModeOverride
        }
        if let popoverSummaryOverride {
            model.menuBarPrefs.showPopoverPaceSummary = popoverSummaryOverride
        }
        if hideProviderIcons { model.displaySettings.showProviderIcons = false }
        if let popoverSubnamesOverride {
            model.menuBarPrefs.popoverAccountSubnameMode = popoverSubnamesOverride
        }
        guard let surfaceView = makeView(
            for: surface,
            model: model,
            scheme: scheme,
            width: width,
            height: height,
            startPacingWeekly: startPacingWeekly
        ) else {
            return fail("unknown surface: \(surface)\n\n\(usage)")
        }

        let appearanceObject = NSAppearance(named: dark ? .darkAqua : .aqua)
        let head = surface.lowercased().split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false).first.map(String.init)
        let isPopover = head == "popover" || head == "menubar" || head == "connect" || head == "account-name"
            || (head == "update" && !surface.lowercased().hasPrefix("update:about"))
        let explicitSize: CGSize? = isPopover
            ? nil
            : CGSize(width: width ?? 1210, height: height ?? 820)
        guard let rendered = renderOffscreen(
            view: surfaceView,
            appearance: appearanceObject,
            scale: scale,
            fixedSize: explicitSize
        ) else {
            return fail("offscreen renderer produced no image for \(surface)")
        }
        let bitmap = NSBitmapImageRep(cgImage: rendered.image)
        guard let png = bitmap.representation(using: .png, properties: [:]) else {
            return fail("could not encode PNG for \(surface)")
        }
        let url = URL(fileURLWithPath: outputPath)
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try png.write(to: url, options: .atomic)
        } catch {
            return fail("could not write \(outputPath): \(error.localizedDescription)")
        }
        print("Saved \(surface) snapshot: \(outputPath) (\(rendered.image.width)x\(rendered.image.height))")
        return 0
    }

    /// Renders real AppKit/SwiftUI controls (ScrollView, TextField, borderless
    /// buttons, SF Symbols) through NSHostingView without putting any window on
    /// screen. ImageRenderer leaves those controls blank or shows placeholders.
    private static func renderOffscreen(
        view: AnyView,
        appearance: NSAppearance?,
        scale: CGFloat,
        fixedSize: CGSize?
    ) -> (image: CGImage, size: CGSize)? {
        let hosting = NSHostingView(rootView: view)
        hosting.appearance = appearance
        let window: NSWindow
        let points: CGSize
        if let fixedSize {
            points = fixedSize
            let frame = NSRect(x: -30000, y: -30000, width: fixedSize.width, height: fixedSize.height)
            window = NSWindow(contentRect: frame, styleMask: [.borderless], backing: .buffered, defer: false)
            window.contentView = hosting
            hosting.frame = NSRect(origin: .zero, size: points)
        } else {
            let fitted = hosting.fittingSize
            points = CGSize(
                width: fitted.width > 0 ? fitted.width : 340,
                height: fitted.height > 0 ? fitted.height : 200
            )
            let frame = NSRect(x: -30000, y: -30000, width: points.width, height: points.height)
            window = NSWindow(contentRect: frame, styleMask: [.borderless], backing: .buffered, defer: false)
            window.contentView = hosting
            hosting.frame = NSRect(origin: .zero, size: points)
        }
        window.isReleasedWhenClosed = false
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = false
        window.ignoresMouseEvents = true
        window.collectionBehavior = [.transient, .ignoresCycle]
        window.appearance = appearance
        hosting.layoutSubtreeIfNeeded()
        window.displayIfNeeded()

        let pixelWidth = Int((points.width * scale).rounded())
        let pixelHeight = Int((points.height * scale).rounded())
        guard pixelWidth > 0, pixelHeight > 0,
              let rep = NSBitmapImageRep(
                bitmapDataPlanes: nil,
                pixelsWide: pixelWidth,
                pixelsHigh: pixelHeight,
                bitsPerSample: 8,
                samplesPerPixel: 4,
                hasAlpha: true,
                isPlanar: false,
                colorSpaceName: .deviceRGB,
                bytesPerRow: 0,
                bitsPerPixel: 0
              ) else {
            window.orderOut(nil)
            window.close()
            return nil
        }
        rep.size = points
        hosting.cacheDisplay(in: NSRect(origin: .zero, size: points), to: rep)
        window.orderOut(nil)
        window.close()
        guard let cgImage = rep.cgImage else { return nil }
        return (cgImage, points)
    }

    private static func fail(_ message: String) -> Int32 {
        fputs("dev-headless: \(message)\n", stderr)
        return 1
    }

    static func makeDemoModel(
        snapshot: PaceSnapshot, appearance: WidgetAppearanceMode, now: Date = fixtureNow
    ) -> StudioViewModel {
        let model = StudioViewModel(loadStoredState: false, startBackgroundServices: false)
        model.clockNow = now
        let demo = snapshot
        model.liveSnapshot = demo.isLiveData ? demo : PaceSnapshot(
            generatedAt: Date(),
            providers: demo.providers,
            isLiveData: demo.isLiveData,
            settings: demo.settings,
            customProviders: demo.customProviders
        )
        model.accounts = ProviderAccountStore.defaultAccounts()
        model.dataMode = .live
        model.displaySettings = .defaultInstance
        model.menuBarPrefs = .defaultInstance
        model.menuBarPrefs.refreshWhenMenuOpens = false
        model.notificationPrefs = .defaultInstance
        model.generalPrefs = .defaultInstance
        model.appearance = appearance
        model.backdrop = .sequoia
        model.lastCheck = Date()
        model.lastSyncSummary = "Synced 3 providers"
        model.lastSyncMs = 42
        model.onboarding = OnboardingProgress(status: .completed, step: .finish)
        model.onboardingPrefs = OnboardingPreferences(hidesSidebarResumeCard: true)
        model.fetchResults = snapshot.providers.values.map { quota in
            ProviderFetchResult(
                provider: quota.provider,
                accountID: quota.accountID,
                quota: quota,
                source: source(for: quota.provider),
                elapsedMs: 24,
                note: nil
            )
        }
        let firstQuota = snapshot.orderedProviders.first
        model.widgetAccountID = firstQuota?.accountID ?? ""
        model.labAccountID = firstQuota?.accountID ?? ""
        return model
    }

    private static func addDemoAccounts(to model: StudioViewModel, provider: TrackedProvider) {
        let workID = "\(provider.rawValue)-work"
        if let index = model.accounts.firstIndex(where: { $0.id == provider.rawValue }) {
            model.accounts[index].label = "Personal"
        }
        guard !model.accounts.contains(where: { $0.id == workID }) else { return }
        model.accounts.append(ProviderAccount(id: workID, provider: provider, label: "Work"))
        guard let primary = model.liveSnapshot.providers[provider.rawValue] else { return }
        var readings = model.liveSnapshot.providers
        readings[workID] = ProviderQuota(
            provider: provider,
            accountID: workID,
            accountLabel: "Work",
            session: primary.session,
            weekly: primary.weekly,
            updatedAt: primary.updatedAt
        )
        model.liveSnapshot = PaceSnapshot(
            generatedAt: model.liveSnapshot.generatedAt,
            providers: readings,
            isLiveData: model.liveSnapshot.isLiveData,
            settings: model.liveSnapshot.settings,
            customProviders: model.liveSnapshot.customProviders
        )
    }

    static func seedResetEvidence(into model: StudioViewModel, staleCredits: Bool = false, codexFixture: CodexFixture = .standard) throws {
        let now = model.clockNow
        let hour: TimeInterval = 3_600
        func at(_ hours: Double) -> Date { now.addingTimeInterval(hours * hour) }

        let codex = ProviderAccount(id: "codex", provider: .codex, label: "Personal development & research")
        let work = ProviderAccount(id: "codex-work", provider: .codex, label: "Work release engineering review",
                                   configDirectory: "/demo/codex-work")
        let claude = ProviderAccount.defaultAccount(for: .claude)
        let archive = ProviderAccount(id: "claude-archive", provider: .claude, label: "Archive without a quota snapshot",
                                      configDirectory: "/demo/claude-archive")
        let resetAccounts = [codex, work, claude, archive]
        let resetIDs = Set(resetAccounts.map(\.id))
        model.accounts = ProviderAccountStore.sorted(model.accounts.filter { !resetIDs.contains($0.id) } + resetAccounts)

        let snapshot = model.liveSnapshot
        let primaryQuota = snapshot.quota(forAccountID: codex.id)
        let singleWindow: (ResetWindow, QuotaWindowMetrics)?
        switch codexFixture {
        case .go:
            singleWindow = (.monthly, .make(label: "Monthly", shortWindow: "30d", windowMinutes: 43_200,
                                          leftPercent: 4, resetsAt: at(9 * 24), now: now))
        case .proWeekly:
            singleWindow = (.weekly, .make(label: "Weekly", shortWindow: "7d", windowMinutes: 10_080,
                                         leftPercent: 4, resetsAt: at(3 * 24), now: now))
        case .partial:
            singleWindow = primaryQuota.map { (.weekly, $0.weekly) }
        case .standard:
            singleWindow = nil
        }
        var quotas = snapshot.providers
        if quotas[codex.id] != nil {
            // The work reading is two hours old and its Session renewal has already passed.
            quotas[work.id] = ProviderQuota(
                provider: .codex, accountID: work.id, accountLabel: work.displayName,
                session: .make(label: "Session", shortWindow: "5h", windowMinutes: 300,
                               leftPercent: 28, resetsAt: at(-1), now: at(-2)),
                weekly: .make(label: "Weekly", shortWindow: "7d", windowMinutes: 10_080,
                              leftPercent: 82, resetsAt: at(24), now: at(-2)),
                updatedAt: at(-2)
            )
        }
        if codexFixture == .partial {
            quotas.removeValue(forKey: codex.id)
        } else if codexFixture == .go, let (_, metric) = singleWindow {
            let unusedWeekly = QuotaWindowMetrics.make(label: "Weekly", shortWindow: "7d", windowMinutes: 10_080,
                                                       leftPercent: 100, resetsAt: nil, now: now).markingUnknown()
            quotas[codex.id] = ProviderQuota(
                provider: .codex, accountID: codex.id, accountLabel: codex.displayName,
                session: metric, weekly: unusedWeekly, updatedAt: now, planWindowLayout: .sessionOnly
            )
        } else if codexFixture == .proWeekly, let (_, metric) = singleWindow {
            let unusedSession = QuotaWindowMetrics.make(label: "Session", shortWindow: "5h", windowMinutes: 300,
                                                        leftPercent: 100, resetsAt: nil, now: now).markingUnknown()
            quotas[codex.id] = ProviderQuota(
                provider: .codex, accountID: codex.id, accountLabel: codex.displayName,
                session: unusedSession, weekly: metric, updatedAt: now, planWindowLayout: .weeklyOnly
            )
        }
        model.liveSnapshot = PaceSnapshot(generatedAt: snapshot.generatedAt, providers: quotas,
                                         isLiveData: snapshot.isLiveData, settings: snapshot.settings,
                                         customProviders: snapshot.customProviders).naming(model.accounts)
        model.fetchResults.removeAll { resetIDs.contains($0.accountID) }
        for account in resetAccounts {
            let quota = model.liveSnapshot.quota(forAccountID: account.id)
            let hasPartial = account.id == codex.id && singleWindow != nil
            let source: ProviderDataSource = if hasPartial { .codexAppServer }
                else if quota == nil { .unavailable }
                else if account.id == work.id { .cached }
                else if account.provider == .codex { .codexAppServer }
                else { .claudeCodeUsage }
            model.fetchResults.append(ProviderFetchResult(provider: account.provider, accountID: account.id,
                                                         accountLabel: account.customName, quota: quota, source: source,
                                                         elapsedMs: 24, note: hasPartial && codexFixture == .partial
                                                            ? "One Codex quota window is unavailable" : nil))
        }

        func history(for account: ProviderAccount, plan: ResetPlan) throws -> ResetHistory {
            guard let profile = ResetProfileKey(account: account) else { throw ResetHistoryError.invalidEvidence }
            let login = profile.provider == .codex ? resetEvidenceKey("demo-provider-account", account.id) : nil
            return ResetHistory(scope: ResetScope(profile: profile, providerAccountKey: login, plan: plan))
        }
        let refillCoverage = codexFixture.supportedWindow.map(ResetCoverage.init(window:)) ?? .weekly
        let availableCoverage = codexFixture.supportedWindow.map(ResetCoverage.init(window:)) ?? .sessionAndWeekly
        let expired = ResetCredit(id: "demo-expired", coverage: refillCoverage, grantedAt: at(-72),
                                  expiry: .deadline(at(-2)), source: .codexAppServer)
        let available = [
            ResetCredit(id: "demo-credit", coverage: availableCoverage, grantedAt: at(-3),
                        expiry: .deadline(at(18)), source: .codexAppServer),
            ResetCredit(id: "demo-unknown", coverage: .unknown, grantedAt: nil,
                        expiry: .unknown, source: .codexAppServer),
        ]
        let checkedAt = staleCredits ? now.addingTimeInterval(-15 * 60) : now
        let primaryCheck = ResetCreditCheck(checkedAt: checkedAt, availableCount: available.count,
                                            detailCompleteness: .complete, details: available)
        var primary = try history(for: codex, plan: codexFixture.plan)
        primary.observe(ResetCreditCheck(checkedAt: at(-6), availableCount: 1,
                                         detailCompleteness: .complete, details: [expired]))
        try primary.confirm(.providerRefill, id: UUID(), coverage: refillCoverage, from: at(-5.25), through: at(-5),
                            recordedAt: at(-4), creditID: nil, replacing: nil)
        primary.observe(primaryCheck)
        let windows: [(ResetWindow, QuotaWindowMetrics, Double, Double)]
        if codexFixture.supportedWindow != nil, let (window, metric) = singleWindow {
            windows = [(window, metric, 23, 12)]
        } else if let quota = primaryQuota {
            windows = [(.session, quota.session, 2, 1), (.weekly, quota.weekly, 23, 12)]
        } else {
            windows = []
        }
        if !windows.isEmpty {
            // Sample the same time of day on two matching past days and the current day.
            let calendar = Calendar.current
            let past = [-14, -7].compactMap { calendar.date(byAdding: .day, value: $0, to: now) }.map {
                max($0, calendar.startOfDay(for: $0).addingTimeInterval(30 * 60))
            }
            let continuousWindows = Set(windows.map { $0.0 })
            for sampleEnd in past + [now] {
                let isCurrent = sampleEnd == now
                for step in (0...6).reversed() {
                    let elapsedHours = Double(step) / 12
                    let observed = sampleEnd.addingTimeInterval(-elapsedHours * hour)
                    let readings = windows.compactMap { window, metric, currentRate, pastRate -> ResetWindowReading? in
                        if isCurrent, codexFixture == .partial, window == .session { return nil }
                        let due = isCurrent ? metric.resetsAt : sampleEnd.addingTimeInterval(hour)
                        guard let due, observed >= due.addingTimeInterval(-Double(metric.windowMinutes) * 60) else { return nil }
                        let left = isCurrent ? metric.leftPercent + elapsedHours * currentRate : 35 + elapsedHours * pastRate
                        return ResetWindowReading(window: window, leftPercent: min(100, left),
                                                  windowMinutes: metric.windowMinutes, resetsAt: due, observedAt: observed)
                    }
                    primary.observe(readings, at: observed, source: .codexAppServer,
                                    activeSince: at(-21 * 24), continuousWindows: continuousWindows)
                }
            }
        }

        let secondary = try history(for: work, plan: .pro)
        let workCheck = ResetCreditCheck(checkedAt: now, availableCount: 0, detailCompleteness: .complete, details: [])
        var manual = try history(for: claude, plan: .max5x)
        let used = try manual.recordGrant(id: UUID(), coverage: .weekly, expiry: .none,
                                          grantedAt: at(-30), recordedAt: at(-30))
        try manual.confirm(.confirmedUse, id: UUID(), coverage: .weekly, from: at(-24), through: at(-24),
                           recordedAt: at(-23), creditID: used.id, replacing: nil)
        try manual.recordGrant(id: UUID(), coverage: .weekly, expiry: .unknown, grantedAt: at(-12), recordedAt: at(-12))
        var missing = try history(for: archive, plan: .pro)
        try missing.recordGrant(id: UUID(), coverage: .session, expiry: .deadline(at(6)),
                                grantedAt: at(-8), recordedAt: at(-8))

        model.resetEvidence = [
            codex.id: .init(activeScope: primary.scope, histories: [primary],
                            providerCredits: staleCredits ? .stale(primaryCheck) : .current(primaryCheck)),
            work.id: .init(activeScope: secondary.scope, histories: [secondary], providerCredits: .current(workCheck)),
            claude.id: .init(activeScope: manual.scope, histories: [manual], providerCredits: .manualOnly),
            archive.id: .init(activeScope: missing.scope, histories: [missing], providerCredits: .manualOnly),
        ]
        if let (window, metric) = singleWindow {
            let reading = CodexPartialQuota(profile: primary.scope.profile,
                                           session: window == .monthly ? metric : nil, weekly: window == .weekly ? metric : nil,
                                           observedAt: now, source: .codexAppServer)
            model.seedDemoStudioPartialQuota(reading, accountID: codex.id)
        }
        model.lastCheck = now
        model.labAccountID = codex.id
    }

    private static func source(for provider: TrackedProvider) -> ProviderDataSource {
        switch provider {
        case .codex: return .codexSessionLog
        case .claude: return .claudeOAuthAPI
        case .antigravity: return .antigravityCLI
        case .copilot: return .copilotAPI
        case .openrouter: return .openRouterAPI
        default: return .localDropIn
        }
    }

    /// Made-up releases in the format GitHub generates.
    private static func demoUpdate(earlier: Int) -> AvailableUpdate? {
        let root = "https://github.com/\(AppUpdateChecker.repository)"
        func release(run: Int, age: TimeInterval, changes: [String]) -> UpdateRelease? {
            let tag = "v1.1.1-beta.20251231.\(run)"
            guard let version = AppVersion(raw: tag),
                  let page = URL(string: "\(root)/releases/tag/\(tag)"),
                  let zip = URL(string: "\(root)/releases/download/\(tag)/AgentPace-macos.zip") else { return nil }
            let list = changes.map { "* \($0) in \(root)/pull/1" }.joined(separator: "\n")
            return UpdateRelease(
                version: version,
                tagName: tag,
                name: tag,
                notes: "## What's Changed\n\(list)\n\n**Full Changelog**: \(root)/compare/a...b",
                htmlURL: page,
                assets: [UpdateAsset(name: "AgentPace-macos.zip", downloadURL: zip, size: nil)],
                publishedAt: fixtureNow.addingTimeInterval(-age)
            )
        }
        let older = [
            ["feat: run multiple labelled AgentPace builds by @octocat", "fix: keep Claude usage visible while Claude Code is idle by @octocat"],
            ["fix: remove next-sync countdown from sidebar tooltip by @octocat"],
        ]
        guard let latest = release(run: 12, age: 3_900, changes: [
            "feat: let users name any provider account by @octocat",
            "feat: show every account by name with live Claude usage by @octocat",
            "chore(deps): bump the actions group with 4 updates by @dependabot[bot]",
        ]) else { return nil }
        return AvailableUpdate(latest: latest, earlier: (0..<earlier).compactMap { index in
            release(run: 11 - index, age: Double(index + 3) * 86_400, changes: older[index % older.count])
        })
    }

    private static func makeView(
        for surface: String,
        model: StudioViewModel,
        scheme: ColorScheme,
        width: CGFloat?,
        height: CGFloat?,
        startPacingWeekly: Bool
    ) -> AnyView? {
        let lower = surface.lowercased()
        let parts = lower.split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false).map(String.init)
        let head = parts[0]
        let argument = parts.count > 1 ? parts[1] : nil

        var fullWindow = true
        let content: AnyView

        switch head {
        case "studio", "overview":
            model.selection = .overview
            content = AnyView(StudioRootView(model: model))
        case "providers":
            model.selection = .providers
            content = AnyView(StudioRootView(model: model))
        case "provider":
            guard let raw = argument,
                  let provider = model.accounts.first(where: { $0.id == raw })?.provider ?? TrackedProvider(rawValue: raw) else {
                return nil
            }
            model.detailAccountID = raw
            model.selection = .provider(provider)
            content = AnyView(StudioRootView(model: model))
        case "accounts":
            // Provider page with the account manager open and two demo accounts.
            guard let raw = argument, let provider = TrackedProvider(rawValue: raw) else {
                return nil
            }
            addDemoAccounts(to: model, provider: provider)
            model.detailAccountID = provider.rawValue
            model.managingAccounts = true
            model.selection = .provider(provider)
            content = AnyView(StudioRootView(model: model))
        case "account-name":
            guard argument == "new" || argument == "rename" else { return nil }
            fullWindow = false
            let account = argument == "rename"
                ? ProviderAccount(id: "codex-work", provider: .codex, label: "Work")
                : nil
            content = AnyView(
                AccountNameSheet(request: AccountNameRequest(provider: .codex, account: account)) { _ in }
                    .background(StudioTheme.cardFill)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            )
        case "widgets":
            model.selection = .widgets
            content = AnyView(StudioRootView(model: model))
        case "pacing":
            if let argument {
                guard model.studioSnapshot.quota(forAccountID: argument) != nil
                    || model.studioPartialQuota(for: argument) != nil
                    || model.resetEvidence[argument] != nil else { return nil }
                model.labAccountID = argument
            }
            model.selection = .pacing
            content = AnyView(StudioRootView(model: model).environment(\.studioPacingStartsWeekly, startPacingWeekly))
        case "settings":
            let page: SettingsPage
            if let argument {
                guard let match = SettingsPage.allCases.first(where: { $0.rawValue.lowercased() == argument }) else {
                    return nil
                }
                page = match
            } else {
                page = .general
            }
            model.selection = .overview
            model.settingsPage = page
            model.isSettingsPresented = true
            content = AnyView(StudioRootView(model: model))
        case "onboarding":
            let step: OnboardingStep
            if let argument {
                guard let match = OnboardingStep.allCases.first(where: { $0.rawValue.lowercased() == argument }) else {
                    return nil
                }
                step = match
            } else {
                step = .welcome
            }
            model.selection = .overview
            model.onboarding = OnboardingProgress(status: .inProgress, step: step)
            model.isOnboardingPresented = true
            content = AnyView(StudioRootView(model: model))
        case "popover":
            if argument == "list" || argument == "all" {
                if !model.menuBarPrefs.style.showsAllAccounts {
                    model.menuBarPrefs.style = .appIcon
                }
            } else if let argument, argument != "single" {
                return nil
            }
            fullWindow = false
            content = AnyView(
                MenuBarPopoverView(model: model, close: {}, onOpenStudio: {})
                    .background(StudioTheme.cardFill)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            )
        case "update":
            // "many" goes past the version limit; "about" shows the same update in Settings.
            let earlier: Int
            switch argument {
            case nil, "about": earlier = 2
            case "single": earlier = 0
            case "many", "about-many": earlier = 11
            default: return nil
            }
            guard let update = demoUpdate(earlier: earlier) else { return nil }
            model.updateChannel = .beta
            model.updateState = .available(update)
            if argument?.hasPrefix("about") == true {
                model.settingsPage = .about
                model.isSettingsPresented = true
                content = AnyView(StudioRootView(model: model))
            } else {
                fullWindow = false
                content = AnyView(UpdateReleasePopover(model: model, update: update, close: {}))
            }
        case "connect":
            guard argument == "openrouter",
                  let account = model.accounts.first(where: { $0.provider == .openrouter }) else { return nil }
            fullWindow = false
            content = AnyView(
                ProviderConnectionSheet(model: model, provider: .openrouter, account: account)
                    .background(StudioTheme.cardFill)
            )
        case "menubar":
            let dark = scheme == .dark
            var image: NSImage
            if model.menuBarPrefs.style.isMultiAccountPace {
                let presentation = model.menuBarPaceDotsPresentation(isDark: dark)
                image = MenuBarLabelRenderer.renderMultiAccountPaceDots(
                    entries: presentation.entries,
                    prefs: model.menuBarPrefs,
                    displaySettings: model.displaySettings,
                    now: model.clockNow,
                    forDarkBackground: dark
                )
            } else if model.menuBarPrefs.style.usesAppIcon {
                image = MenuBarLabelRenderer.renderAppIcon(
                    style: model.menuBarPrefs.appIconStyle,
                    tint: dark ? .white : NSColor(white: 0.1, alpha: 1)
                )
            } else {
                guard let quota = model.menuBarQuota else { return nil }
                let label = model.menuBarLabelPresentation(for: quota, isDark: dark)
                image = MenuBarLabelRenderer.render(
                    quota: quota, prefs: label.preferences, displaySettings: model.displaySettings,
                    now: model.clockNow, forDarkBackground: dark
                )
            }
            if DevBuild.isMarked { image = MenuBarLabelRenderer.devTagged(image) }
            fullWindow = false
            content = AnyView(
                Image(nsImage: image)
                    .padding(.horizontal, 14).padding(.vertical, 2)
                    .background(Color(white: dark ? 0.15 : 0.93))
            )
        default:
            return nil
        }

        let sized: AnyView
        if fullWindow {
            sized = AnyView(content.frame(width: width ?? 1210, height: height ?? 820))
        } else if let width {
            sized = AnyView(content.frame(width: width).fixedSize(horizontal: false, vertical: true))
        } else {
            sized = AnyView(content.fixedSize(horizontal: true, vertical: true))
        }

        return AnyView(
            sized
                .environment(\.colorScheme, scheme)
                .transaction { $0.disablesAnimations = true }
        )
    }
}
