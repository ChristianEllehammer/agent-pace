import Security
import SwiftUI
import UIKit
import WidgetKit

// Older builds stored an iPhone sync bearer token in the Keychain and legacy
// plaintext values in UserDefaults. The standalone sign-in flow no longer uses
// them, so remove them on launch rather than leaving stale credentials behind.
private enum LegacySyncCredentialCleanup {
    static func run() {
        let defaults = UserDefaults.standard
        defaults.removeObject(forKey: "agentpace.syncBearerToken")
        defaults.removeObject(forKey: "agentpace.syncURL")

        let baseQuery: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "com.christian.agentpace.sync",
            kSecAttrAccount as String: "bearer-token",
        ]
        var dataProtectionQuery = baseQuery
        dataProtectionQuery[kSecUseDataProtectionKeychain as String] = true
        SecItemDelete(dataProtectionQuery as CFDictionary)
        SecItemDelete(baseQuery as CFDictionary)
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
    @Published var providerMessages: [TrackedProvider: String] = [:]
    @Published var connectedProviders: Set<TrackedProvider> = []
    @Published var providerEmails: [TrackedProvider: String] = [:]
    @Published var deviceAuth: MobileCodexDeviceAuth?
    @Published var claudePending: MobilePendingOAuth?
    @Published var antigravityPending: MobilePendingOAuth?
    @Published var connectingProvider: TrackedProvider?
    @Published var isSyncing: Bool = false
    @Published var statusMessage: String?

    private var codexPollTask: Task<Void, Never>?

    init() {
        LegacySyncCredentialCleanup.run()
        reloadConnectionState()
    }

    var availableProviders: [TrackedProvider] {
        snapshot.availableProviders
    }

    func activeSnapshot(at now: Date) -> PaceSnapshot {
        let base = demoMode ? PaceSnapshot.demo(demoScenario, now: now) : snapshot.projected(at: now)
        return base.withSettings(displaySettings)
    }

    func reloadConnectionState() {
        let auth = MobileAuthFileStore.load()
        connectedProviders = Set(MobileQuotaService.coreProviders.filter { auth.isConnected($0) })
        var emails: [TrackedProvider: String] = [:]
        for provider in MobileQuotaService.coreProviders {
            if let email = auth.email(for: provider), !email.isEmpty {
                emails[provider] = email
            }
        }
        providerEmails = emails
    }

    func bootstrap() async {
        reloadConnectionState()
        if connectedProviders.isEmpty {
            // Keep synced custom provider snapshots even when no built-in provider is signed in.
            if snapshot.isLiveData && snapshot.customProviders.isEmpty {
                snapshot = PaceSnapshot.unavailable.withSettings(displaySettings)
                SnapshotStore.removeSnapshot()
                if SnapshotPaths.hasSharedContainer {
                    WidgetCenter.shared.reloadAllTimelines()
                }
            }
            return
        }
        if snapshot.generatedAt == nil || snapshot.isStale(at: Date()) {
            await refreshAll()
        }
    }

    func handleBecameActive() async {
        reloadConnectionState()
        if let device = deviceAuth, codexPollTask == nil || codexPollTask?.isCancelled == true {
            startCodexPolling(device)
        }
        if !connectedProviders.isEmpty {
            if let last = snapshot.generatedAt, Date().timeIntervalSince(last) < 60 { return }
            await refreshAll()
        }
    }

    func applyDisplaySettings() {
        displaySettings.saveToDefaults()
        let updated = snapshot.withSettings(displaySettings)
        snapshot = updated
        if updated.isLiveData {
            try? SnapshotStore.saveNormalizedSnapshot(updated, forceWrite: true)
            if SnapshotPaths.hasSharedContainer {
                WidgetCenter.shared.reloadAllTimelines()
            }
        }
    }

    func refreshAll() async {
        guard !isSyncing else { return }
        isSyncing = true
        defer { isSyncing = false }
        let now = Date()
        let result = await MobileQuotaService.refreshAll(now: now, settings: displaySettings)
        snapshot = result.snapshot.withSettings(displaySettings)
        providerMessages = result.messages
        reloadConnectionState()
        if !result.messages.isEmpty {
            let names = result.messages.keys.map(\.displayName).sorted().joined(separator: ", ")
            statusMessage = "Needs attention: \(names)."
        } else if result.snapshot.isLiveData {
            let count = result.snapshot.providers.count
            statusMessage = "Updated \(count) provider\(count == 1 ? "" : "s")."
        } else if connectedProviders.isEmpty {
            statusMessage = nil
        }
        if SnapshotPaths.hasSharedContainer {
            WidgetCenter.shared.reloadAllTimelines()
        }
    }

    // MARK: - Codex Device Sign-In

    func startCodexSignIn() {
        guard connectingProvider == nil else { return }
        connectingProvider = .codex
        providerMessages[.codex] = nil
        Task {
            do {
                let device = try await MobileQuotaService.startCodexDeviceLogin()
                connectingProvider = nil
                deviceAuth = device
                await UIApplication.shared.open(device.verificationURL)
                startCodexPolling(device)
            } catch {
                connectingProvider = nil
                providerMessages[.codex] = describe(error)
            }
        }
    }

    private func startCodexPolling(_ device: MobileCodexDeviceAuth) {
        codexPollTask?.cancel()
        codexPollTask = Task { [weak self] in
            guard let self else { return }
            let deadline = Date().addingTimeInterval(15 * 60)
            while !Task.isCancelled && Date() < deadline {
                try? await Task.sleep(nanoseconds: UInt64(max(2, device.intervalSeconds)) * 1_000_000_000)
                if Task.isCancelled { return }
                do {
                    if try await MobileQuotaService.pollCodexDeviceLogin(device) != nil {
                        deviceAuth = nil
                        codexPollTask = nil
                        providerMessages[.codex] = nil
                        reloadConnectionState()
                        await refreshAll()
                        return
                    }
                } catch {
                    deviceAuth = nil
                    codexPollTask = nil
                    providerMessages[.codex] = describe(error)
                    return
                }
            }
            if deviceAuth?.deviceAuthID == device.deviceAuthID {
                deviceAuth = nil
                codexPollTask = nil
                providerMessages[.codex] = "Sign-in timed out. Try again."
            }
        }
    }

    func cancelCodexSignIn() {
        codexPollTask?.cancel()
        codexPollTask = nil
        deviceAuth = nil
        connectingProvider = nil
        providerMessages[.codex] = nil
    }

    // MARK: - Claude OAuth (Paste Code)

    func startClaudeSignIn() {
        let pending = MobileQuotaService.startClaudeLogin()
        claudePending = pending
        providerMessages[.claude] = nil
        UIApplication.shared.open(pending.url)
    }

    func finishClaudeSignIn(_ input: String) async {
        guard let pending = claudePending, connectingProvider == nil else { return }
        connectingProvider = .claude
        defer { connectingProvider = nil }
        do {
            _ = try await MobileQuotaService.completeClaudeLogin(input: input, pending: pending)
            claudePending = nil
            providerMessages[.claude] = nil
            reloadConnectionState()
            await refreshAll()
        } catch {
            providerMessages[.claude] = describe(error)
        }
    }

    func cancelClaudeSignIn() {
        claudePending = nil
        connectingProvider = nil
        providerMessages[.claude] = nil
    }

    // MARK: - Antigravity OAuth (Paste Code)

    func startAntigravitySignIn() {
        do {
            let pending = try MobileQuotaService.startAntigravityLogin()
            antigravityPending = pending
            providerMessages[.antigravity] = nil
            UIApplication.shared.open(pending.url)
        } catch {
            providerMessages[.antigravity] = describe(error)
        }
    }

    func finishAntigravitySignIn(_ input: String) async {
        guard let pending = antigravityPending, connectingProvider == nil else { return }
        connectingProvider = .antigravity
        defer { connectingProvider = nil }
        do {
            _ = try await MobileQuotaService.completeAntigravityLogin(input: input, pending: pending)
            antigravityPending = nil
            providerMessages[.antigravity] = nil
            reloadConnectionState()
            await refreshAll()
        } catch {
            providerMessages[.antigravity] = describe(error)
        }
    }

    func cancelAntigravitySignIn() {
        antigravityPending = nil
        connectingProvider = nil
        providerMessages[.antigravity] = nil
    }

    func signOut(_ provider: TrackedProvider) {
        MobileAuthFileStore.clear(provider)
        if provider == .codex { cancelCodexSignIn() }
        if provider == .claude { cancelClaudeSignIn() }
        if provider == .antigravity { cancelAntigravitySignIn() }
        providerMessages[provider] = nil
        reloadConnectionState()
        Task { await refreshAll() }
    }

    private func describe(_ error: Error) -> String {
        (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
    }
}

struct MobileRootTabView: View {
    @ObservedObject var model: MobileStudioViewModel
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        TabView {
            MobileWidgetsGalleryView(model: model)
                .tabItem { Label("Widgets", systemImage: "square.grid.2x2.fill") }

            MobileProvidersView(model: model)
                .tabItem { Label("Providers", systemImage: "person.2.fill") }

            MobileSettingsView(model: model)
                .tabItem { Label("Settings", systemImage: "slider.horizontal.3") }

            MobileSecurityView()
                .tabItem { Label("Security", systemImage: "lock.shield.fill") }
        }
        .task {
            await model.bootstrap()
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                Task { await model.handleBecameActive() }
            }
        }
    }
}

// MARK: - Providers (iPhone-Only Sign-In & Sync)

struct MobileProvidersView: View {
    @ObservedObject var model: MobileStudioViewModel
    @State private var claudeInput = ""
    @State private var antigravityInput = ""

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Text("Sign in on this iPhone to fetch quotas directly from your providers.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }

                ForEach(MobileQuotaService.coreProviders) { provider in
                    providerSection(provider)
                }

                Section {
                    Text("Copilot, Gemini, Cursor, Windsurf, OpenRouter, and multiple accounts per provider are available in AgentPace on macOS.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                } header: {
                    Text("More Providers")
                }

                if let message = model.statusMessage {
                    Section("Status") {
                        Text(message)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .navigationTitle("Providers")
            .refreshable {
                await model.refreshAll()
            }
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        Task { await model.refreshAll() }
                    } label: {
                        if model.isSyncing {
                            ProgressView()
                        } else {
                            Image(systemName: "arrow.clockwise")
                        }
                    }
                    .disabled(model.isSyncing)
                    .accessibilityLabel(model.isSyncing ? "Refreshing quotas" : "Refresh quotas")
                }
            }
        }
    }

    @ViewBuilder
    private func providerSection(_ provider: TrackedProvider) -> some View {
        let connected = model.connectedProviders.contains(provider)
        let quota = model.snapshot.quota(for: provider)
        let message = model.providerMessages[provider]
        Section {
            HStack(spacing: 10) {
                ProviderIconView(provider: provider, size: 22)
                    .frame(width: 30, height: 30)
                    .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color(.tertiarySystemFill)))
                VStack(alignment: .leading, spacing: 2) {
                    Text(provider.displayName)
                        .font(.headline)
                    if connected {
                        if let email = model.providerEmails[provider], !email.isEmpty {
                            Text(email)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        } else {
                            Text("Connected")
                                .font(.caption)
                                .foregroundStyle(.green)
                        }
                    } else {
                        Text(providerSubtitle(provider))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer()
                if connected {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                }
            }

            if connected {
                TimelineView(.periodic(from: .now, by: 60)) { _ in
                    MobileResetPlanView(
                        plan: QuotaResetPlan(quota: quota, now: .now),
                        settings: model.displaySettings
                    )
                }
                Button("Sign Out", role: .destructive) {
                    model.signOut(provider)
                }
            } else {
                signInControls(provider)
                if let message {
                    Text(message)
                        .font(.caption)
                        .foregroundStyle(.red)
                }
            }
        }
    }

    private func providerSubtitle(_ provider: TrackedProvider) -> String {
        switch provider.rawValue {
        case "codex": return "Sign in with your ChatGPT account"
        case "claude": return "Sign in with your Claude account"
        case "antigravity": return "Sign in with your Google account"
        default: return provider.isCustom ? "Synced from your Mac drop-in file" : "Not connected"
        }
    }

    @ViewBuilder
    private func signInControls(_ provider: TrackedProvider) -> some View {
        switch provider.rawValue {
        case "codex":
            if let device = model.deviceAuth {
                VStack(alignment: .leading, spacing: 10) {
                    Text("Enter this code on the Codex sign-in page:")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    HStack {
                        Text(device.userCode)
                            .font(.title3.monospaced().weight(.bold))
                        Spacer()
                        Button("Copy Code") {
                            UIPasteboard.general.string = device.userCode
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }
                    Button {
                        UIApplication.shared.open(device.verificationURL)
                    } label: {
                        Label("Open Sign-In Page", systemImage: "safari")
                    }
                    HStack(spacing: 8) {
                        ProgressView()
                        Text("Waiting for approval…")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                    Button("Cancel", role: .cancel) {
                        model.cancelCodexSignIn()
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
            } else {
                Button {
                    model.startCodexSignIn()
                } label: {
                    HStack(spacing: 8) {
                        if model.connectingProvider == .codex {
                            ProgressView()
                        }
                        Text("Sign in with ChatGPT")
                    }
                }
                .disabled(model.connectingProvider != nil)
            }

        case "claude":
            if let pending = model.claudePending {
                VStack(alignment: .leading, spacing: 10) {
                    Button {
                        UIApplication.shared.open(pending.url)
                    } label: {
                        Label("Open Claude Sign-In Page", systemImage: "safari")
                    }
                    Text("After signing in, copy the code shown on the page (or the callback URL) and paste it here.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    TextField("Paste code or callback URL", text: $claudeInput)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    Button {
                        Task {
                            await model.finishClaudeSignIn(claudeInput)
                            claudeInput = ""
                        }
                    } label: {
                        HStack(spacing: 8) {
                            if model.connectingProvider == .claude {
                                ProgressView()
                            }
                            Text("Connect Claude")
                        }
                    }
                    .disabled(claudeInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || model.connectingProvider != nil)
                    Button("Cancel", role: .cancel) {
                        model.cancelClaudeSignIn()
                        claudeInput = ""
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
            } else {
                Button {
                    model.startClaudeSignIn()
                } label: {
                    Text("Sign in with Claude")
                }
                .disabled(model.connectingProvider != nil)
            }

        case "antigravity":
            if let pending = model.antigravityPending {
                VStack(alignment: .leading, spacing: 10) {
                    Button {
                        UIApplication.shared.open(pending.url)
                    } label: {
                        Label("Open Google Sign-In Page", systemImage: "safari")
                    }
                    Text("After signing in, copy the authorization code shown on the page (or the full callback URL) and paste it here.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    TextField("Paste code or callback URL", text: $antigravityInput)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    Button {
                        Task {
                            await model.finishAntigravitySignIn(antigravityInput)
                            antigravityInput = ""
                        }
                    } label: {
                        HStack(spacing: 8) {
                            if model.connectingProvider == .antigravity {
                                ProgressView()
                            }
                            Text("Connect Antigravity")
                        }
                    }
                    .disabled(antigravityInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || model.connectingProvider != nil)
                    Button("Cancel", role: .cancel) {
                        model.cancelAntigravitySignIn()
                        antigravityInput = ""
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
            } else {
                Button {
                    model.startAntigravitySignIn()
                } label: {
                    Text("Sign in with Google")
                }
                .disabled(model.connectingProvider != nil)
            }

        default:
            EmptyView()
        }
    }
}

// MARK: - Widgets Gallery

struct MobileWidgetsGalleryView: View {
    @ObservedObject var model: MobileStudioViewModel
    @State private var forceDark = false

    var body: some View {
        TimelineView(.periodic(from: .now, by: 60)) { _ in
            gallery(at: .now)
        }
    }

    private func gallery(at now: Date) -> some View {
        let snap = model.activeSnapshot(at: now)
        let selectedQuotas = snap.quotas(for: model.selectedProvider)
        let quota = selectedQuotas.first(where: { $0.accountID == model.selectedAccountID })
            ?? selectedQuotas.first
            ?? snap.quota(for: model.selectedProvider)

        return NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach(model.availableProviders) { prov in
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

                    VStack(alignment: .leading, spacing: 12) {
                        Text(quota?.displayTitle ?? model.selectedProvider.displayName)
                            .font(.subheadline.weight(.semibold))
                            .accessibilityAddTraits(.isHeader)
                        MobileResetPlanView(
                            plan: QuotaResetPlan(quota: quota, now: now),
                            settings: snap.settings,
                            isDemo: model.demoMode,
                            showsRefreshLocation: true
                        )
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(14)
                    .background(Color(.secondarySystemFill), in: RoundedRectangle(cornerRadius: 16))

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

                            quotaWidgetContent(quota, compact: true) {
                                LockScreenCircularWidgetView(quota: $0, now: now, settings: snap.settings)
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

private struct MobileResetPlanView: View {
    let plan: QuotaResetPlan
    let settings: WidgetDisplaySettings
    var isDemo = false
    var showsRefreshLocation = false

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(isDemo ? "Demo · \(plan.headline)" : plan.headline)
                .font(.headline)
                .accessibilityAddTraits(.isHeader)
            Text(guidance)
                .font(.subheadline)
                .fixedSize(horizontal: false, vertical: true)

            if !plan.windows.isEmpty {
                Divider()
                ForEach(plan.windows.indices, id: \.self) { index in
                    let window = plan.windows[index]
                    let layout = dynamicTypeSize.isAccessibilitySize
                        ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2))
                        : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 8))
                    layout {
                        Text(window.name)
                            .font(.subheadline.weight(.semibold))
                            .frame(maxWidth: .infinity, alignment: .leading)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(window.exhausted ? "0% left · Used up" : window.status)
                                .font(.subheadline.monospacedDigit())
                            if window.state == .current && settings.showResetTime {
                                Text("Resets \(window.resetTime(settings: settings))")
                                    .font(.caption)
                                    .foregroundStyle(Color.primary.opacity(0.82))
                            }
                            if window.state == .current,
                               let tightest = plan.limitingWindow,
                               !tightest.exhausted, window.metrics != tightest.metrics {
                                Text(window.budgetDescription)
                                    .font(.caption)
                                    .foregroundStyle(Color.primary.opacity(0.82))
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .accessibilityElement(children: .combine)
                }
            }
        }
    }

    private var guidance: String {
        if showsRefreshLocation {
            if plan.quota == nil { return "Open Providers to sign in or refresh your readings." }
            if plan.staleAge != nil { return "Refresh in Providers before planning." }
            if plan.limitingWindow == nil && plan.windows.contains(where: { $0.state == .crossedReset }) {
                return "Refresh in Providers to confirm what refilled."
            }
        }
        return plan.guidance(settings: settings)
    }
}

// MARK: - Settings

struct MobileSettingsView: View {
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
                            Text(style.displayLabel).tag(style)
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
                    Toggle("Per-window budgets in Pace-Tick Bars", isOn: $model.displaySettings.showForecastText)
                }

                Section("Visuals & Format") {
                    Toggle("Provider icons", isOn: $model.displaySettings.showProviderIcons)
                    Toggle("Corner icon cutout", isOn: $model.displaySettings.useSculptedIconNotch)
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
            .navigationTitle("Settings")
        }
    }
}

// MARK: - Security

struct MobileSecurityView: View {
    var body: some View {
        NavigationStack {
            List {
                Section("Free & Open Source") {
                    Label("MIT licensed on GitHub. No subscriptions or ads.", systemImage: "heart.fill")
                    Label("No analytics, telemetry, or third-party SDKs.", systemImage: "eye.slash.fill")
                }
                Section("Security") {
                    Label("Signs in directly to providers on this iPhone without a Mac or sync server.", systemImage: "iphone.gen3")
                    Label("Credentials stay in a protected App Group file (iOS Data Protection, 0600, excluded from backups).", systemImage: "key.fill")
                    Label("TLS 1.3 requests with cookies, caches, redirects, and proxies disabled.", systemImage: "network.badge.shield.half.filled")
                    Label("Widget snapshot JSON omits emails, tokens, and provider account IDs.", systemImage: "checkmark.seal.fill")
                    Label("Legacy sync tokens are purged from Keychain and UserDefaults on launch.", systemImage: "trash")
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
