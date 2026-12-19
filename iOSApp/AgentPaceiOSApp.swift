import Security
import SwiftUI
import UIKit
import WidgetKit

// MARK: - Keychain-Backed Sync Token Storage (Never Plaintext UserDefaults)

private enum SyncTokenKeychain {
    private static let service = "com.christian.agentpace.sync"
    private static let account = "bearer-token"

    static func load() -> String {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
            kSecUseDataProtectionKeychain as String: true,
        ]
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data,
              let token = String(data: data, encoding: .utf8) else {
            return ""
        }
        return token
    }

    static func save(_ token: String) {
        let trimmed = token.trimmingCharacters(in: .whitespacesAndNewlines)
        let base: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecUseDataProtectionKeychain as String: true,
        ]
        if trimmed.isEmpty {
            SecItemDelete(base as CFDictionary)
            return
        }
        let attrs: [String: Any] = [
            kSecValueData as String: Data(trimmed.utf8),
            kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly,
            kSecAttrSynchronizable as String: kCFBooleanFalse as Any,
        ]
        let status = SecItemUpdate(base as CFDictionary, attrs as CFDictionary)
        if status != errSecSuccess {
            SecItemDelete(base as CFDictionary)
            var add = base
            add.merge(attrs) { _, new in new }
            SecItemAdd(add as CFDictionary, nil)
        }
    }
}

@main
struct AgentPaceiOSApp: App {
    @StateObject private var model = MobileStudioViewModel()

    var body: some Scene {
        WindowGroup {
            MobileRootTabView(model: model)
        }
    }
}

@MainActor
final class MobileStudioViewModel: ObservableObject {
    @Published var snapshot: PaceSnapshot = SnapshotStore.loadSnapshot() ?? .unavailable
    @Published var selectedProvider: TrackedProvider = .codex
    @Published var selectedAccountID: String?
    @Published var demoMode: Bool = false
    @Published var demoScenario: PaceSnapshot.DemoScenario = .realistic
    @Published var displaySettings: WidgetDisplaySettings = WidgetDisplaySettings.loadFromDefaults()
    @Published var syncURLString: String = UserDefaults.standard.string(forKey: "agentpace.syncURL") ?? ""
    @Published var syncBearerToken: String = ""
    @Published var statusMessage: String?
    @Published var isSyncing: Bool = false

    init() {
        // Migrate legacy plaintext UserDefaults bearer token into the iPhone Keychain once.
        let legacy = UserDefaults.standard.string(forKey: "agentpace.syncBearerToken") ?? ""
        let stored = SyncTokenKeychain.load()
        if stored.isEmpty && !legacy.isEmpty {
            SyncTokenKeychain.save(legacy)
            syncBearerToken = legacy
        } else {
            syncBearerToken = stored
        }
        if !legacy.isEmpty {
            UserDefaults.standard.removeObject(forKey: "agentpace.syncBearerToken")
        }
    }

    var activeSnapshot: PaceSnapshot {
        let base = demoMode ? PaceSnapshot.demo(demoScenario) : snapshot.projected(at: Date())
        return base.withSettings(displaySettings)
    }

    func applyDisplaySettings() {
        displaySettings.saveToDefaults()
        let updated = snapshot.withSettings(displaySettings)
        snapshot = updated
        if updated.isLiveData {
            do {
                try SnapshotStore.saveNormalizedSnapshot(updated, forceWrite: true)
                if SnapshotPaths.hasSharedContainer {
                    WidgetCenter.shared.reloadAllTimelines()
                }
            } catch {
                statusMessage = "Snapshot save failed: \(error.localizedDescription)"
            }
        }
    }

    func syncFromURL() async {
        let trimmed = syncURLString.trimmingCharacters(in: .whitespacesAndNewlines)
        let token = syncBearerToken.trimmingCharacters(in: .whitespacesAndNewlines)
        UserDefaults.standard.set(trimmed, forKey: "agentpace.syncURL")
        SyncTokenKeychain.save(token)
        guard let url = URL(string: trimmed), url.scheme?.lowercased() == "https" else {
            statusMessage = "Enter a valid https:// snapshot URL."
            return
        }
        isSyncing = true
        defer { isSyncing = false }

        do {
            let loaded = try await SnapshotStore.syncFromHTTPS(url: url, bearerToken: token.isEmpty ? nil : token)
            snapshot = loaded
            demoMode = false
            statusMessage = "Synced live quotas."
            if SnapshotPaths.hasSharedContainer {
                WidgetCenter.shared.reloadAllTimelines()
            }
        } catch {
            statusMessage = "Sync failed: \(error.localizedDescription)"
        }
    }

    func importFromClipboard() {
        guard let text = UIPasteboard.general.string,
              text.utf8.count <= SnapshotPaths.maxSnapshotBytes,
              let data = text.data(using: .utf8) else {
            statusMessage = "Clipboard does not contain snapshot JSON under 256 KB."
            return
        }
        do {
            let loaded = try SnapshotStore.importJSON(data: data)
            snapshot = loaded
            demoMode = false
            statusMessage = "Imported snapshot."
            if SnapshotPaths.hasSharedContainer {
                WidgetCenter.shared.reloadAllTimelines()
            }
        } catch {
            statusMessage = "Import error: \(error.localizedDescription)"
        }
    }
}

struct MobileRootTabView: View {
    @ObservedObject var model: MobileStudioViewModel

    var body: some View {
        TabView {
            MobileWidgetsGalleryView(model: model)
                .tabItem { Label("Widgets", systemImage: "square.grid.2x2.fill") }

            MobileSyncView(model: model)
                .tabItem { Label("Sync", systemImage: "arrow.triangle.2.circlepath") }

            MobileSecurityView()
                .tabItem { Label("Security", systemImage: "lock.shield.fill") }
        }
    }
}

struct MobileWidgetsGalleryView: View {
    @ObservedObject var model: MobileStudioViewModel
    @State private var forceDark = false

    var body: some View {
        let now = Date()
        let snap = model.activeSnapshot
        let selectedQuotas = snap.quotas(for: model.selectedProvider)
        let quota = selectedQuotas.first(where: { $0.accountID == model.selectedAccountID })
            ?? selectedQuotas.first
            ?? snap.quota(for: model.selectedProvider)

        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    // Scrollable provider selector for all 8 supported providers
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach(TrackedProvider.allCases) { prov in
                                let active = model.selectedProvider == prov
                                Button {
                                    withAnimation(.easeOut(duration: 0.15)) {
                                        model.selectedProvider = prov
                                        model.selectedAccountID = nil
                                    }
                                } label: {
                                    HStack(spacing: 6) {
                                        ProviderIconView(provider: prov, size: 15)
                                        Text(prov.displayName)
                                            .font(.subheadline.weight(active ? .semibold : .medium))
                                    }
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 8)
                                    .background(
                                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                                            .fill(active ? Color(.secondarySystemBackground) : Color.clear)
                                    )
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(4)
                    }
                    .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color(.tertiarySystemFill)))

                    if selectedQuotas.count > 1 {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 6) {
                                ForEach(selectedQuotas) { accountQuota in
                                    let active = quota?.accountID == accountQuota.accountID
                                    Button {
                                        withAnimation(.easeOut(duration: 0.15)) {
                                            model.selectedAccountID = accountQuota.accountID
                                        }
                                    } label: {
                                        HStack(spacing: 5) {
                                            Circle()
                                                .fill(active ? Color.accentColor : Color.secondary.opacity(0.4))
                                                .frame(width: 6, height: 6)
                                            Text(accountQuota.displayTitle)
                                                .font(.caption.weight(active ? .semibold : .medium))
                                        }
                                        .padding(.horizontal, 10)
                                        .padding(.vertical, 6)
                                        .background(
                                            RoundedRectangle(cornerRadius: 9, style: .continuous)
                                                .fill(active ? Color(.secondarySystemBackground) : Color.clear)
                                        )
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                            .padding(4)
                        }
                        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color(.tertiarySystemFill)))
                    }

                    // Lock Screen Preview Strip
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Lock Screen Widgets")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                        HStack(spacing: 14) {
                            quotaWidgetContent(quota) {
                                LockScreenRectangularWidgetView(quota: $0, now: now, settings: snap.settings)
                            }
                                .foregroundStyle(.white)
                                .frame(width: 168, height: 64)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 8)
                                .background(
                                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                                        .fill(LinearGradient(colors: [Color(red: 0.10, green: 0.18, blue: 0.24), Color(red: 0.14, green: 0.12, blue: 0.26)], startPoint: .topLeading, endPoint: .bottomTrailing))
                                )

                            quotaWidgetContent(quota) {
                                LockScreenCircularWidgetView(quota: $0, settings: snap.settings)
                            }
                                .foregroundStyle(.white)
                                .frame(width: 64, height: 64)
                                .padding(8)
                                .background(
                                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                                        .fill(LinearGradient(colors: [Color(red: 0.10, green: 0.18, blue: 0.24), Color(red: 0.14, green: 0.12, blue: 0.26)], startPoint: .topLeading, endPoint: .bottomTrailing))
                                )
                            Spacer()
                        }
                    }

                    // All 6 Home Screen Widgets
                    widgetPreview("09 · Raycast Matrix (All 3)", height: 158) {
                        CompactAllWidgetView(snapshot: snap, now: now)
                    }
                    widgetPreview("02 · Monochrome Split", height: 158) {
                        quotaWidgetContent(quota) {
                            DualSplitTilesWidgetView(quota: $0, now: now, settings: snap.settings)
                        }
                    }
                    widgetPreview("01 · Pace-Tick Bars", height: 158) {
                        quotaWidgetContent(quota) {
                            PaceTickBarsWidgetView(quota: $0, now: now, settings: snap.settings)
                        }
                    }
                    widgetPreview("03 · Native Twin Rings", height: 158) {
                        quotaWidgetContent(quota) {
                            NativeTwinRingsWidgetView(quota: $0, now: now, settings: snap.settings)
                        }
                    }
                    widgetPreview("08 · Countdown Timeline", height: 158) {
                        quotaWidgetContent(quota) {
                            CountdownTimelineWidgetView(quota: $0, now: now, settings: snap.settings)
                        }
                    }
                    widgetPreview("10 · Raycast Matrix Large", height: 332) {
                        LargeAllWidgetView(snapshot: snap, now: now)
                    }
                }
                .padding(16)
            }
            .navigationTitle("AgentPace")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        forceDark.toggle()
                    } label: {
                        Image(systemName: forceDark ? "sun.max.fill" : "moon.fill")
                    }
                }
            }
        }
    }

    private func widgetPreview<Content: View>(_ title: String, height: CGFloat, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
            ZStack {
                RoundedRectangle(cornerRadius: WidgetLayout.stageRadius, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [Color(red: 0.14, green: 0.25, blue: 0.19), Color(red: 0.09, green: 0.15, blue: 0.23)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                content()
                    .environment(\.colorScheme, forceDark ? .dark : .light)
                    .frame(maxWidth: .infinity)
                    .frame(height: height)
                    .background(
                        forceDark
                            ? LinearGradient(colors: [Color(red: 0.086, green: 0.090, blue: 0.106), Color(red: 0.063, green: 0.067, blue: 0.078)], startPoint: .top, endPoint: .bottom)
                            : LinearGradient(colors: [Color.white, Color(red: 0.961, green: 0.965, blue: 0.973)], startPoint: .top, endPoint: .bottom)
                    )
                    .clipShape(RoundedRectangle(cornerRadius: WidgetLayout.outerRadius, style: .continuous))
                    .shadow(color: .black.opacity(0.24), radius: 12, y: 6)
                    .padding(12)
            }
        }
    }
}

struct MobileSyncView: View {
    @ObservedObject var model: MobileStudioViewModel

    var body: some View {
        NavigationStack {
            Form {
                Section("Presets") {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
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
                }

                Section("Text & Labels") {
                    Picker("Window Label Style", selection: $model.displaySettings.windowLabelStyle) {
                        ForEach(WindowLabelStyle.allCases) { style in
                            Text(style.rawValue).tag(style)
                        }
                    }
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

                Section("Visuals & Format") {
                    Toggle("Provider icons", isOn: $model.displaySettings.showProviderIcons)
                    Toggle("Sculpted corner icon indent", isOn: $model.displaySettings.useSculptedIconNotch)
                    Toggle("Even-pace target tick", isOn: $model.displaySettings.showPaceTick)
                    Toggle("Deficit hatch strip", isOn: $model.displaySettings.showDeficitHatch)
                    Toggle("Weekly workday ticks", isOn: $model.displaySettings.showWorkdayTicks)
                    Toggle("Warning threshold markers", isOn: $model.displaySettings.showWarningMarkers)
                    Toggle("Show used % instead of left %", isOn: $model.displaySettings.showUsedPercent)
                    Picker("Weekly Pace Schedule", selection: $model.displaySettings.paceSchedule) {
                        ForEach(PaceScheduleMode.allCases) { mode in
                            Text(mode.shortLabel).tag(mode)
                        }
                    }
                    .pickerStyle(.segmented)
                    Picker("Time Format", selection: $model.displaySettings.use24HourClock) {
                        Text("24h (15:02)").tag(true)
                        Text("12h (3:02pm)").tag(false)
                    }
                    .pickerStyle(.segmented)
                    Picker("Reset Format", selection: $model.displaySettings.resetTimeStyle) {
                        ForEach(ResetTimeStyle.allCases) { style in
                            Text(style.rawValue).tag(style)
                        }
                    }
                    Picker("Color Palette", selection: $model.displaySettings.colorTheme) {
                        ForEach(PaceColorTheme.allCases) { theme in
                            Text(theme.rawValue).tag(theme)
                        }
                    }
                }
                .onChange(of: model.displaySettings) { _, _ in
                    model.applyDisplaySettings()
                }

                Section("Mode") {
                    Toggle("Preview with Demo Data", isOn: $model.demoMode)
                    if model.demoMode {
                        Picker("Scenario", selection: $model.demoScenario) {
                            ForEach(PaceSnapshot.DemoScenario.allCases) { s in
                                Text(s.rawValue).tag(s)
                            }
                        }
                    }
                }

                Section {
                    TextField("https://your-mac.ts.net/snapshot.json", text: $model.syncURLString)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .keyboardType(.URL)
                    SecureField("Bearer token (optional)", text: $model.syncBearerToken)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    Button {
                        Task { await model.syncFromURL() }
                    } label: {
                        HStack {
                            Text("Pull Snapshot via TLS 1.3")
                            Spacer()
                            if model.isSyncing { ProgressView() }
                        }
                    }
                    .disabled(model.isSyncing)
                } header: {
                    Text("Private Mac → iPhone Sync")
                } footer: {
                    Text("Enable AgentPace's localhost HTTP server on macOS + Tailscale Serve, then paste your HTTPS URL and Bearer token here, or use Universal Clipboard below.")
                }

                Section("Universal Clipboard Import") {
                    Button {
                        model.importFromClipboard()
                    } label: {
                        Label("Paste Snapshot JSON from Clipboard", systemImage: "doc.on.clipboard")
                    }
                }

                if model.statusMessage != nil || !SnapshotPaths.hasSharedContainer {
                    Section("Status") {
                        if let msg = model.statusMessage {
                            Text(msg).font(.footnote).foregroundStyle(.secondary)
                        }
                        if !SnapshotPaths.hasSharedContainer {
                            Label("Shared storage unavailable. Snapshots are saved in this app only.", systemImage: "exclamationmark.triangle")
                                .font(.footnote)
                        }
                    }
                }
            }
            .navigationTitle("Sync")
        }
    }
}

struct MobileSecurityView: View {
    var body: some View {
        NavigationStack {
            List {
                Section("100% Free & Open Source") {
                    Label("MIT Licensed on GitHub — zero subscriptions, zero ads", systemImage: "heart.fill")
                    Label("Zero analytics, telemetry, or third-party SDKs", systemImage: "eye.slash.fill")
                }
                Section("Security Architecture") {
                    Label("Widgets are App Sandboxed with zero network access", systemImage: "lock.shield.fill")
                    Label("Zero browser cookie access or API keys stored on iPhone", systemImage: "key.slash.fill")
                    Label("Sync bearer token stored in iPhone Keychain (This Device Only)", systemImage: "key.fill")
                    Label("Strict TLS 1.3 ephemeral networking with redirects blocked", systemImage: "network.badge.shield.half.filled")
                    Label("Snapshot JSON strips all PII, emails, and provider account IDs", systemImage: "checkmark.seal.fill")
                }
                Section("Credits") {
                    Link(destination: URL(string: "https://github.com/steipete/CodexBar")!) {
                        Label("Inspired by CodexBar by Peter Steinberger (@steipete)", systemImage: "sparkles")
                    }
                    Link(destination: URL(string: "https://github.com/ChristianEllehammer/agent-pace")!) {
                        Label("AgentPace on GitHub", systemImage: "chevron.left.forwardslash.chevron.right")
                    }
                }
            }
            .navigationTitle("Security")
        }
    }
}
