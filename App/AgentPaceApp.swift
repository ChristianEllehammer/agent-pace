import AppKit
import Foundation
import SwiftUI
import WidgetKit

// MARK: - Entry Point (Ultra-Fast Headless CLI + Showcase Studio App)

@main
enum AgentPaceEntryPoint {
    static func main() {
        let args = CommandLine.arguments

        if args.contains("--sync-once") {
            let sem = DispatchSemaphore(value: 0)
            var exitCode: Int32 = 1
            let noCodexBar = args.contains("--no-codexbar")
            let forceReload = args.contains("--force")

            Task.detached(priority: .userInitiated) {
                var prefs = FetchPreferences.loadFromDefaults()
                if noCodexBar {
                    prefs.allowCodexBarFallback = false
                }
                let start = CFAbsoluteTimeGetCurrent()
                let (snapshot, results) = await StandaloneQuotaFetcher.fetchAll(preferences: prefs)
                let totalMs = (CFAbsoluteTimeGetCurrent() - start) * 1000.0

                if snapshot.isLiveData {
                    let changed = (try? SnapshotStore.saveNormalizedSnapshot(snapshot, forceWrite: forceReload)) ?? false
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
            let _ = NSApplication.shared
            let snapshot: PaceSnapshot
            if args.contains("--demo") {
                snapshot = PaceSnapshot.demo(.realistic)
            } else {
                snapshot = SnapshotStore.loadSnapshot() ?? PaceSnapshot.demo(.realistic)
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

// MARK: - SwiftUI macOS App

struct AgentPaceApp: App {
    @StateObject private var model = StudioViewModel()

    var body: some Scene {
        WindowGroup("AgentPace") {
            StudioRootView(model: model)
                .frame(minWidth: 860, idealWidth: 920, minHeight: 740, idealHeight: 860)
        }
        .windowStyle(.hiddenTitleBar)
        .windowResizability(.contentMinSize)
    }
}

// MARK: - Studio State & Real-Time Controller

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
    case paceTickBars = "01"
    case dualSplitTiles = "02"
    case nativeTwinRings = "03"
    case countdownTimeline = "08"
    case compactAll = "09"
    case largeAll = "10"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .paceTickBars: return "01 · Pace-Tick Bars"
        case .dualSplitTiles: return "02 · Dual Split Tiles"
        case .nativeTwinRings: return "03 · Native Twin Rings"
        case .countdownTimeline: return "08 · Countdown Timeline"
        case .compactAll: return "09 · 3-in-1 Compact Stack"
        case .largeAll: return "10 · All-in-One Overview"
        }
    }

    var tagline: String {
        switch self {
        case .paceTickBars: return "Remaining %, even-pace tick, hatched deficit, exact reset."
        case .dualSplitTiles: return "Side-by-side Session & Weekly hero numerals."
        case .nativeTwinRings: return "Apple Watch rings with an even-pace dot on each track."
        case .countdownTimeline: return "Reset schedule front-and-center with quota & pace."
        case .compactAll: return "All 3 providers in a single Medium widget."
        case .largeAll: return "One Large widget with full resets & pace for all 3."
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

@MainActor
final class StudioViewModel: ObservableObject {
    @Published var liveSnapshot: PaceSnapshot = SnapshotStore.loadSnapshot() ?? PaceSnapshot.placeholder()
    @Published var fetchResults: [ProviderFetchResult] = []
    @Published var selectedProvider: TrackedProvider = .codex
    @Published var dataMode: DataPreviewMode = .live
    @Published var backdrop: StageBackdrop = .sequoia
    @Published var appearance: WidgetAppearanceMode = .light
    @Published var isSyncing: Bool = false
    @Published var lastSyncSummary: String = "Starting…"
    @Published var lastSyncMs: Int?
    @Published var launchAgentInstalled: Bool = false
    @Published var allowClaudeKeychainOAuth: Bool = FetchPreferences.loadFromDefaults().allowClaudeKeychainOAuth
    @Published var allowCodexBarFallback: Bool = FetchPreferences.loadFromDefaults().allowCodexBarFallback
    @Published var displaySettings: WidgetDisplaySettings = WidgetDisplaySettings.loadFromDefaults()
    @Published var inspectedWidget: ShowcaseWidgetKind?
    @Published var showSourcesSheet: Bool = false
    @Published var showCustomizeSheet: Bool = false
    @Published var toastMessage: String?
    @Published var clockNow: Date = Date()

    private let watcher = SnapshotDirectoryWatcher()
    private var clockTimer: Timer?

    init() {
        checkLaunchAgent()
        startWatchers()
        Task { await refreshNow(forceReload: true) }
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

    func applyDisplaySettings() {
        displaySettings.saveToDefaults()
        let updated = liveSnapshot.withSettings(displaySettings)
        liveSnapshot = updated
        if updated.isLiveData {
            _ = try? SnapshotStore.saveNormalizedSnapshot(updated, forceWrite: true)
            WidgetCenter.shared.reloadAllTimelines()
        }
    }

    func updatePreferences() {
        FetchPreferences(
            allowClaudeKeychainOAuth: allowClaudeKeychainOAuth,
            allowCodexBarFallback: allowCodexBarFallback
        ).saveToDefaults()
        Task { await refreshNow(forceReload: true) }
    }

    func refreshNow(forceReload: Bool = false) async {
        guard !isSyncing else { return }
        isSyncing = true
        defer { isSyncing = false }

        let prefs = FetchPreferences(
            allowClaudeKeychainOAuth: allowClaudeKeychainOAuth,
            allowCodexBarFallback: allowCodexBarFallback
        )
        let start = CFAbsoluteTimeGetCurrent()
        let (snap, results) = await StandaloneQuotaFetcher.fetchAll(preferences: prefs, now: Date())
        let totalMs = Int((CFAbsoluteTimeGetCurrent() - start) * 1000)

        clockNow = Date()
        fetchResults = results
        lastSyncMs = totalMs

        if snap.isLiveData {
            liveSnapshot = snap
            let changed = (try? SnapshotStore.saveNormalizedSnapshot(snap, forceWrite: forceReload)) ?? false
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
    }

    func toggleLaunchAgent() {
        do {
            if launchAgentInstalled {
                try SnapshotStore.uninstallLaunchAgent()
                showToast("Background auto-sync disabled")
            } else {
                try SnapshotStore.installLaunchAgent()
                showToast("Auto-sync LaunchAgent installed (every 3 min)")
            }
        } catch {
            showToast("LaunchAgent error: \(error.localizedDescription)")
        }
        checkLaunchAgent()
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
        if let codexBarURL = SnapshotPaths.codexBarSnapshotURL {
            watcher.start(watching: codexBarURL) { [weak self] in
                Task { @MainActor [weak self] in
                    await self?.refreshNow(forceReload: false)
                }
            }
        }
        clockTimer = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.clockNow = Date()
            }
        }
    }
}

// MARK: - Studio Root View

struct StudioRootView: View {
    @ObservedObject var model: StudioViewModel

    var body: some View {
        ZStack(alignment: .bottom) {
            VStack(spacing: 0) {
                headerBar
                Divider().opacity(0.6)
                telemetryRibbon
                Divider().opacity(0.45)

                ScrollView {
                    VStack(alignment: .leading, spacing: 22) {
                        controlDock
                        galleryGrid
                        setupFooter
                    }
                    .padding(.horizontal, 24)
                    .padding(.vertical, 20)
                }
            }
            .background(Color(nsColor: .windowBackgroundColor))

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
        .sheet(isPresented: $model.showSourcesSheet) {
            SourcesAndSecuritySheet(model: model)
        }
        .sheet(isPresented: $model.showCustomizeSheet) {
            CustomizeWidgetsSheet(model: model)
        }
    }

    private var headerBar: some View {
        HStack(spacing: 12) {
            HStack(spacing: 10) {
                if let icon = NSApp.applicationIconImage {
                    Image(nsImage: icon)
                        .resizable()
                        .frame(width: 30, height: 30)
                        .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                }
                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 7) {
                        Text("AgentPace")
                            .font(.system(size: 16, weight: .bold))
                        Text("STUDIO")
                            .font(.system(size: 9, weight: .bold))
                            .tracking(0.8)
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Capsule().fill(Color.primary.opacity(0.07)))
                    }
                    HStack(spacing: 6) {
                        Circle()
                            .fill(model.liveSnapshot.isLiveData ? Color.green : Color.orange)
                            .frame(width: 7, height: 7)
                        Text(model.lastSyncSummary)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        if let ms = model.lastSyncMs {
                            Text("· \(ms) ms")
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(.tertiary)
                        }
                    }
                }
            }

            Spacer()

            HStack(spacing: 8) {
                Button {
                    model.showCustomizeSheet = true
                } label: {
                    Label("Customize", systemImage: "slider.horizontal.3")
                }
                .buttonStyle(.bordered)

                Button {
                    model.showSourcesSheet = true
                } label: {
                    Label("Sources & Security", systemImage: "lock.shield")
                }
                .buttonStyle(.bordered)

                Button {
                    model.exportShowcaseImage()
                } label: {
                    Label("Export PNG", systemImage: "photo")
                }
                .buttonStyle(.bordered)

                Button {
                    Task { await model.refreshNow(forceReload: true) }
                } label: {
                    HStack(spacing: 5) {
                        if model.isSyncing {
                            ProgressView().controlSize(.small)
                        } else {
                            Image(systemName: "arrow.clockwise")
                        }
                        Text("Sync & Reload")
                    }
                }
                .buttonStyle(.borderedProminent)
                .disabled(model.isSyncing)
            }
        }
        .padding(.horizontal, 22)
        .padding(.top, 16)
        .padding(.bottom, 12)
    }

    private var telemetryRibbon: some View {
        let displayed = TrackedProvider.allCases.filter { prov in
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
                    }
                }
            }

            HStack(spacing: 5) {
                Image(systemName: model.launchAgentInstalled ? "checkmark.circle.fill" : "circle.dashed")
                    .foregroundStyle(model.launchAgentInstalled ? .green : .secondary)
                    .font(.caption)
                Text(model.launchAgentInstalled ? "Auto-sync ON" : "Auto-sync OFF")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize()
            }
            .onTapGesture { model.showSourcesSheet = true }
            .help("Click to configure background sync and security")
        }
        .padding(.horizontal, 22)
        .padding(.vertical, 8)
        .background(Color.primary.opacity(0.025))
    }

    private var controlDock: some View {
        let extraProviders = TrackedProvider.allCases.filter { !TrackedProvider.primaryThree.contains($0) }
        let isExtraSelected = extraProviders.contains(model.selectedProvider)

        return HStack(spacing: 12) {
            // Core 3 quick pills + "More" menu for Gemini, Copilot, Cursor, Windsurf, OpenRouter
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
                    .frame(width: 108)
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
                    .frame(width: 98)
                }

                Picker("Theme", selection: $model.appearance) {
                    ForEach(WidgetAppearanceMode.allCases) { a in
                        Text(a.rawValue).tag(a)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 162)
            }
            .fixedSize(horizontal: true, vertical: false)
        }
    }

    private var galleryGrid: some View {
        let snap = model.activeSnapshot
        let quota = snap.quota(for: model.selectedProvider)

        return LazyVGrid(
            columns: [
                GridItem(.flexible(minimum: 360), spacing: 18, alignment: .top),
                GridItem(.flexible(minimum: 360), spacing: 18, alignment: .top),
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
                Text("Open Notification Center → Edit Widgets → search \"AgentPace\". Right-click 01, 02, 03, or 08 → Edit Widget to choose Codex, Claude, or Antigravity. Click any card above to inspect Light vs. Dark & test pacing sliders.")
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
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .fill(backdrop.gradient)

                renderedWidget
                    .frame(width: kind.widgetSize.width, height: kind.widgetSize.height)
                    .background(widgetSurface)
                    .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 22, style: .continuous)
                            .stroke(Color.white.opacity(preferredScheme == .dark ? 0.14 : 0.7), lineWidth: 1)
                    )
                    .shadow(color: .black.opacity(0.24), radius: isHovering ? 16 : 11, y: isHovering ? 8 : 5)
                    .scaleEffect(isHovering ? 1.012 : 1.0)
                    .padding(14)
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
            Color(red: 0.118, green: 0.125, blue: 0.149).opacity(0.94)
        } else if preferredScheme == .light {
            Color(red: 0.988, green: 0.988, blue: 0.996).opacity(0.95)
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

// MARK: - Customize Widgets Sheet (Live Applied to All macOS Widgets)

struct CustomizeWidgetsSheet: View {
    @ObservedObject var model: StudioViewModel
    @Environment(\.dismiss) private var dismiss
    @State private var previewKind: ShowcaseWidgetKind = .compactAll

    var body: some View {
        let snap = model.activeSnapshot
        let quota = snap.quota(for: model.selectedProvider)

        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Label("Customize Widgets", systemImage: "slider.horizontal.3")
                    .font(.title3.bold())
                Spacer()
                HStack(spacing: 6) {
                    Button("Minimal") {
                        model.displaySettings = .minimalPreset
                        model.applyDisplaySettings()
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)

                    Button("Ultra-Zen") {
                        model.displaySettings = .ultraZenPreset
                        model.applyDisplaySettings()
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)

                    Button("Detailed") {
                        model.displaySettings = .detailedPreset
                        model.applyDisplaySettings()
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
                Button("Done") { dismiss() }
                    .keyboardShortcut(.cancelAction)
            }

            // Live preview switcher + rendered widget
            VStack(spacing: 8) {
                Picker("Preview Widget", selection: $previewKind) {
                    ForEach(ShowcaseWidgetKind.allCases.filter { $0 != .largeAll }) { kind in
                        Text(kind.rawValue).tag(kind)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()

                ZStack {
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .fill(model.backdrop.gradient)
                    WidgetKindRouter(kind: previewKind, snapshot: snap, quota: quota, now: model.clockNow)
                        .frame(width: 338, height: 158)
                        .background(Color(nsColor: .windowBackgroundColor).opacity(0.95))
                        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
                        .shadow(color: .black.opacity(0.22), radius: 10, y: 4)
                        .padding(12)
                }
            }

            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    GroupBox("Text & Labels") {
                        LazyVGrid(columns: [GridItem(.flexible(), alignment: .leading), GridItem(.flexible(), alignment: .leading)], spacing: 8) {
                            Toggle("Header title", isOn: $model.displaySettings.showHeaderTitle)
                            Toggle("Header subtitle", isOn: $model.displaySettings.showHeaderSubtitle)
                            Toggle("Section / column headers", isOn: $model.displaySettings.showColumnHeaders)
                            Toggle("Window durations (5h / 7d)", isOn: $model.displaySettings.showWindowDurations)
                            Toggle("Provider names", isOn: $model.displaySettings.showProviderNames)
                            Toggle("Percentage numbers", isOn: $model.displaySettings.showPercentageText)
                            Toggle("Reset times", isOn: $model.displaySettings.showResetTime)
                            Toggle("Pace labels (over/on/under)", isOn: $model.displaySettings.showPaceLabels)
                        }
                        .padding(6)
                    }

                    GroupBox("Visual Elements") {
                        VStack(alignment: .leading, spacing: 10) {
                            HStack(spacing: 18) {
                                Toggle("Provider icons", isOn: $model.displaySettings.showProviderIcons)
                                Toggle("Pace tick / dot", isOn: $model.displaySettings.showPaceTick)
                                Toggle("Deficit hatch", isOn: $model.displaySettings.showDeficitHatch)
                            }
                            Divider()
                            Picker("Color Palette", selection: $model.displaySettings.colorTheme) {
                                ForEach(PaceColorTheme.allCases) { theme in
                                    Text(theme.rawValue).tag(theme)
                                }
                            }
                            .pickerStyle(.segmented)
                        }
                        .padding(6)
                    }

                    GroupBox("Numbers & Time Format") {
                        VStack(alignment: .leading, spacing: 10) {
                            Picker("Percentage Mode", selection: $model.displaySettings.showUsedPercent) {
                                Text("Remaining % (left)").tag(false)
                                Text("Used % (consumed)").tag(true)
                            }
                            .pickerStyle(.segmented)

                            HStack(spacing: 12) {
                                Picker("Reset Format", selection: $model.displaySettings.resetTimeStyle) {
                                    ForEach(ResetTimeStyle.allCases) { style in
                                        Text(style.rawValue).tag(style)
                                    }
                                }
                                .pickerStyle(.menu)

                                Picker("Time Format", selection: $model.displaySettings.use24HourClock) {
                                    Text("24h (15:02)").tag(true)
                                    Text("12h (3:02pm)").tag(false)
                                }
                                .pickerStyle(.segmented)
                                .labelsHidden()
                                .frame(width: 175)
                            }
                        }
                        .padding(6)
                    }
                }
            }
            .frame(maxHeight: 330)
        }
        .padding(20)
        .frame(width: 540)
        .onChange(of: model.displaySettings) { _, _ in
            model.applyDisplaySettings()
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

            // Side-by-side macOS Light & Dark live comparison
            HStack(spacing: 16) {
                inspectorStage(title: "macOS Light", scheme: .light)
                inspectorStage(title: "macOS Dark", scheme: .dark)
            }

            // Interactive 120fps What-If Pacing Lab
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("Interactive Pacing Lab (\(provider.displayName))")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Spacer()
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
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(backdrop.gradient)
                WidgetKindRouter(kind: kind, snapshot: simulatedSnapshot, quota: simulatedQuota, now: now)
                    .environment(\.colorScheme, scheme)
                    .frame(width: kind.widgetSize.width, height: kind.widgetSize.height)
                    .background(
                        scheme == .dark
                            ? Color(red: 0.118, green: 0.125, blue: 0.149).opacity(0.94)
                            : Color(red: 0.988, green: 0.988, blue: 0.996).opacity(0.95)
                    )
                    .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 22, style: .continuous)
                            .stroke(Color.white.opacity(scheme == .dark ? 0.14 : 0.72), lineWidth: 1)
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

// MARK: - Data Sources & Security Architecture Sheet

struct SourcesAndSecuritySheet: View {
    @ObservedObject var model: StudioViewModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Label("Data Sources & Security", systemImage: "lock.shield.fill")
                    .font(.title3.bold())
                Spacer()
                Button("Done") { dismiss() }
                    .keyboardShortcut(.cancelAction)
            }

            GroupBox("Standalone Provider Sources (No CodexBar Required)") {
                VStack(alignment: .leading, spacing: 10) {
                    sourceRow(provider: .codex, desc: "Official `codex app-server` JSON-RPC (`account/rateLimits/read`), with read-only `~/.codex/sessions` fallback.")
                    Divider()
                    sourceRow(provider: .antigravity, desc: "Official `agy usage --json` CLI over stdio pipes. Zero credential access.")
                    Divider()
                    sourceRow(provider: .claude, desc: "Local drop-in hook (`~/.config/agentpace/providers/claude.json`) or opt-in Anthropic OAuth Usage API (TLS 1.3).")
                    Divider()
                    sourceRow(provider: .copilot, desc: "Direct GitHub Copilot API via `gh auth token` (TLS 1.3), or drop-in JSON for Gemini, Cursor, Windsurf & OpenRouter.")
                }
                .padding(6)
            }

            GroupBox("Options") {
                VStack(alignment: .leading, spacing: 10) {
                    Toggle("Allow direct Claude OAuth API via macOS Keychain (TLS 1.3, no redirects)", isOn: $model.allowClaudeKeychainOAuth)
                        .onChange(of: model.allowClaudeKeychainOAuth) { _, _ in model.updatePreferences() }

                    if model.allowClaudeKeychainOAuth {
                        Button("Authorize Claude Keychain Access…") {
                            _ = StandaloneQuotaFetcher.readClaudeOAuthTokenFromKeychain(interactive: true)
                            Task { await model.refreshNow(forceReload: true) }
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }

                    Toggle("Allow passive CodexBar snapshot fallback (only if direct source unavailable)", isOn: $model.allowCodexBarFallback)
                        .onChange(of: model.allowCodexBarFallback) { _, _ in model.updatePreferences() }

                    Divider()

                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Background Auto-Sync LaunchAgent")
                                .font(.callout.weight(.medium))
                            Text("Refreshes quotas every 3 minutes without keeping an app running in your Dock or menu bar.")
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
                .padding(6)
            }

            GroupBox("Security Guarantees") {
                VStack(alignment: .leading, spacing: 5) {
                    securityBullet("Zero browser cookie scraping — never touches Chrome, Safari, Arc, or Firefox.")
                    securityBullet("WidgetKit extension is App Sandboxed with zero network entitlements.")
                    securityBullet("Host app runs with macOS Hardened Runtime; zero third-party dependencies.")
                    securityBullet("No shell execution; CLI paths verified for ownership and non-world-writable permissions.")
                    securityBullet("Persisted widget JSON is mode 0600 (owner-only), symlink-checked, and strips all PII/tokens/account IDs.")
                }
                .padding(6)
            }

            HStack(spacing: 4) {
                Text("Inspired by")
                Link("CodexBar", destination: URL(string: "https://github.com/steipete/CodexBar")!)
                Text("by")
                Link("Peter Steinberger (@steipete)", destination: URL(string: "https://github.com/steipete")!)
                Text("· MIT Open Source")
            }
            .font(.caption)
            .foregroundStyle(.secondary)
        }
        .padding(22)
        .frame(width: 580)
    }

    private func sourceRow(provider: TrackedProvider, desc: String) -> some View {
        let res = model.fetchResults.first(where: { $0.provider == provider })
        return HStack(alignment: .top, spacing: 10) {
            ProviderIconView(provider: provider, size: 18)
                .padding(.top, 2)
            VStack(alignment: .leading, spacing: 2) {
                HStack {
                    Text(provider.displayName).font(.callout.weight(.semibold))
                    if let res {
                        Text(res.source.rawValue)
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(res.source.isStandalone ? .green : .secondary)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1.5)
                            .background(Capsule().fill((res.source.isStandalone ? Color.green : Color.secondary).opacity(0.14)))
                    }
                }
                Text(desc)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func securityBullet(_ text: String) -> some View {
        HStack(alignment: .top, spacing: 6) {
            Image(systemName: "checkmark.shield.fill")
                .foregroundStyle(.green)
                .font(.caption)
                .padding(.top, 1)
            Text(text)
                .font(.caption)
                .foregroundStyle(.secondary)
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
                HStack {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("AgentPace")
                            .font(.system(size: 26, weight: .bold))
                            .foregroundStyle(.white)
                        Text("Clean, standalone macOS Notification Center widgets for Codex, Claude & Antigravity")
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
                        exportCard("01 · Pace-Tick Bars", size: CGSize(width: 338, height: 158), scheme: colorScheme) {
                            PaceTickBarsWidgetView(quota: quota, now: now, settings: snapshot.settings)
                        }
                        exportCard("02 · Dual Split Tiles", size: CGSize(width: 338, height: 158), scheme: colorScheme) {
                            DualSplitTilesWidgetView(quota: quota, now: now, settings: snapshot.settings)
                        }
                        exportCard("03 · Native Twin Rings", size: CGSize(width: 338, height: 158), scheme: colorScheme) {
                            NativeTwinRingsWidgetView(quota: quota, now: now, settings: snapshot.settings)
                        }
                    }

                    VStack(spacing: 18) {
                        exportCard("08 · Countdown Timeline", size: CGSize(width: 338, height: 158), scheme: colorScheme) {
                            CountdownTimelineWidgetView(quota: quota, now: now, settings: snapshot.settings)
                        }
                        exportCard("09 · 3-in-1 Compact Stack", size: CGSize(width: 338, height: 158), scheme: colorScheme) {
                            CompactAllWidgetView(snapshot: snapshot, now: now)
                        }
                        exportCard("10 · All-in-One Overview (Large)", size: CGSize(width: 338, height: 332), scheme: colorScheme) {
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
                        ? Color(red: 0.118, green: 0.125, blue: 0.149).opacity(0.95)
                        : Color(red: 0.988, green: 0.988, blue: 0.996).opacity(0.96)
                )
                .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 22, style: .continuous)
                        .stroke(Color.white.opacity(scheme == .dark ? 0.15 : 0.72), lineWidth: 1)
                )
                .shadow(color: .black.opacity(0.32), radius: 14, y: 7)
        }
    }
}
