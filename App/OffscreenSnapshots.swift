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
        if demoAccounts { addDemoAccounts(to: model, provider: .codex) }
        guard let surfaceView = makeView(
            for: surface,
            model: model,
            scheme: scheme,
            width: width,
            height: height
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
        height: CGFloat?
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
            guard let raw = argument, let provider = TrackedProvider(rawValue: raw) else {
                return nil
            }
            model.detailAccountID = provider.rawValue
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
            model.selection = .pacing
            content = AnyView(StudioRootView(model: model))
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
                model.menuBarPrefs.style = .appIcon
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
            guard let quota = model.menuBarQuota else { return nil }
            let dark = scheme == .dark
            var image = MenuBarLabelRenderer.render(
                quota: quota, prefs: model.menuBarPrefs, displaySettings: model.displaySettings,
                now: fixtureNow, forDarkBackground: dark
            )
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
